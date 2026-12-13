#!/usr/bin/env bash
# Build HakiOS for lancelot. Runs INSIDE WSL (Ubuntu 24.04) as root, or on any Ubuntu/Debian: never on Git Bash.
# Started by tools/install/build.sh (Windows), which hands it the folders.
#
#   build-wsl.sh --inputs DIR --out DIR [--gpu] [--secs N] [--steps LIST] [--only LIST]
#
# The port's own scripts do the work, from RichkovGit/hakios-lancelot at one pinned commit (read before it was
# pinned; a different commit is never fetched silently). Steps, each done once and skipped when done (its stamp in
# $WORK/.done-STEP; --steps redoes the ones named; --only runs those alone, e.g. --only deps,theos,port,src,kernel):
#   deps      apt packages (compilers, 7-Zip 23+, ...)
#   theos     ~/theos: the iOS cross toolchain (cctools, ld64) and the iOS 16.5 SDK
#   port      the port's tree at PORT_COMMIT, in $WORK/port
#   src       Apple's XNU source + the port's patch (xnu/apply.sh), the build's dependencies (xnu-deps/setup.sh)
#   kernel    the XNU kernel (xnu-build.sh)
#   ios       iOS 16.5 (20F66) files out of Apple's IPSW (ios165/fetch.sh): 7.4 GB from Apple, ~30 min
#   userland  root.apfs and system.apfs (userland/build.sh), --gpu: with Mesa/Metal (GL=1 METAL=1 RC=rc.launchd.metal)
#   loader    the touch firmware from your phone, the payload, mtkloader, packed into YOUR Magisk boot image
#   out       the results and their SHA-256 into --out
#
# Inputs (--inputs, made by tools/install/check.sh on Windows): boot-magisk.img (the phone's rooted boot, which the
# loader is packed into) and fts/*.bin (the touch controller's firmware from the phone's /vendor/firmware).
# Nothing here is ever sent anywhere: Apple's files and your phone's stay on this computer.
set -euo pipefail

PORT_URL=https://github.com/RichkovGit/hakios-lancelot.git
PORT_COMMIT=5adbcea4fe1354c087af81b6ae45fcb11e70466e
SDK_URL=https://github.com/theos/sdks/releases/download/master-146e41f/iPhoneOS16.5.sdk.tar.xz
THEOS_URL=https://github.com/theos/theos.git
TOOLCHAIN_URL=https://github.com/L1ghtmann/llvm-project/releases/latest/download/iOSToolchain-x86_64.tar.xz
WORK=${HAKIOS_WORK:-$HOME/hakios-build}
export THEOS=${THEOS:-$HOME/theos}

INPUTS="" OUT="" GPU=0 SECS=120 STEPS="" ONLY=""
while [ $# -gt 0 ]; do
	case $1 in
	--inputs) INPUTS=$2; shift 2 ;;
	--out) OUT=$2; shift 2 ;;
	--gpu) GPU=1; shift ;;
	--secs) SECS=$2; shift 2 ;;
	--steps) STEPS=$2; shift 2 ;;
	--only) ONLY=$2; shift 2 ;;
	-h | --help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "build-wsl.sh: pilihan tidak dikenali: $1" >&2; exit 2 ;;
	esac
done
case $SECS in '' | *[!0-9]*) echo "build-wsl.sh: --secs mesti nombor" >&2; exit 2 ;; esac

say() { printf '\n[build] %s\n' "$*"; }
die() { printf '\n[build][x] %s\n' "$*" >&2; exit 1; }
[ "$(uname -s)" = Linux ] || die "ini untuk WSL/Linux sahaja"
[ "$(id -u)" = 0 ] || die "jalankan sebagai root (tools/install/build.sh melakukannya: wsl -u root)"
case $WORK in *' '*) die "folder kerja tidak boleh ada ruang: $WORK" ;; esac
mkdir -p "$WORK"
PORT=$WORK/port
K=$PORT/xnu-src/xnu-8796.121.2/BUILD/obj/DEVELOPMENT_ARM64_BCM2837/mach.development.bcm2837

active() { # step -> 0 unless --only leaves it out
	[ -z "$ONLY" ] && return 0
	case ",$ONLY," in *",$1,"*) return 0 ;; esac
	return 1
}
wanted() { # step -> 0 if it is to run now
	active "$1" || return 1
	case ",$STEPS," in *",$1,"*) return 0 ;; esac
	[ ! -f "$WORK/.done-$1" ]
}
done_step() { { date '+%F %T'; [ -z "${2:-}" ] || echo "$2"; } > "$WORK/.done-$1"; } # step [what it was built with]
stamp_key() { sed -n 2p "$WORK/.done-$1" 2>/dev/null; }
need_free_gb() { # GB folder
	local free
	free=$(df -Pk "$2" | awk 'NR == 2 { print int($4 / 1048576) }')
	[ "$free" -ge "$1" ] || die "ruang cakera tidak cukup di $2: perlu $1 GB, ada $free GB"
}

# ---- deps ------------------------------------------------------------------------------------------------------------
if wanted deps; then
	say "1/9 pakej Ubuntu"
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -q
	# xnu-deps/setup.sh's list (git curl tar xz make cc clang flex bison m4 perl python3 autoconf automake), tcsh's
	# curses, 7zip (23+, it reads APFS) for ios165/fetch.sh, and what tools/mk-mesa.sh needs for --gpu (meson,
	# ninja, python3 venv, llvm-ar)
	apt-get install -y -q build-essential git curl ca-certificates clang lld llvm python3 perl xz-utils 7zip \
		bison flex m4 autoconf automake libtool pkg-config patch cpio rsync unzip file uuid-runtime \
		libncurses-dev libbsd-dev meson ninja-build python3-venv zlib1g-dev
	done_step deps
fi
if active ios; then
	SEVENZ=$(command -v 7z || command -v 7zz) || die "7-Zip tiada"
	"$SEVENZ" 2>/dev/null | head -n 3 | grep -Eq '7-Zip[^0-9]*(2[3-9]|[3-9][0-9])\.' || die "7-Zip 23 atau lebih baru diperlukan ($SEVENZ)"
fi

# ---- theos -----------------------------------------------------------------------------------------------------------
if wanted theos; then
	say "2/9 theos: toolchain iOS dan SDK iOS 16.5"
	[ -d "$THEOS/.git" ] || git clone --depth 1 --recursive "$THEOS_URL" "$THEOS"
	# the cctools linker is "ld" in this toolchain; the port's xnu-deps/setup.sh links it as host/bin/ld64
	if [ ! -x "$THEOS/toolchain/linux/iphone/bin/ld" ]; then
		mkdir -p "$THEOS/toolchain"
		# .part kept when the transfer breaks: the next run carries on from there (-C -)
		curl -fL --retry 3 -C - -o "$WORK/toolchain.tar.xz.part" "$TOOLCHAIN_URL" || die "muat turun toolchain terputus: jalankan semula (ia bersambung)"
		mv -f "$WORK/toolchain.tar.xz.part" "$WORK/toolchain.tar.xz"
		tar -xJf "$WORK/toolchain.tar.xz" -C "$THEOS/toolchain"
		rm -f "$WORK/toolchain.tar.xz"
	fi
	[ -x "$THEOS/toolchain/linux/iphone/bin/ld" ] || die "toolchain theos tiada ld di $THEOS/toolchain/linux/iphone/bin"
	if [ ! -d "$THEOS/sdks/iPhoneOS16.5.sdk" ]; then
		mkdir -p "$THEOS/sdks"
		# .part kept when the transfer breaks: the next run carries on from there (-C -)
		curl -fL --retry 3 -C - -o "$WORK/sdk.tar.xz.part" "$SDK_URL" || die "muat turun sdk terputus: jalankan semula (ia bersambung)"
		mv -f "$WORK/sdk.tar.xz.part" "$WORK/sdk.tar.xz"
		tar -xJf "$WORK/sdk.tar.xz" -C "$THEOS/sdks"
		rm -f "$WORK/sdk.tar.xz"
	fi
	[ -d "$THEOS/sdks/iPhoneOS16.5.sdk" ] || die "SDK iOS 16.5 tiada di $THEOS/sdks"
	done_step theos
fi
# The toolchain is never put on PATH: its clang and ld would stand in for the system's. The port finds it through
# THEOS; ldid (to sign the test programs that need an entitlement) is named for userland/build.sh.
export LDID=$THEOS/toolchain/linux/iphone/bin/ldid

# ---- the port, pinned ------------------------------------------------------------------------------------------------
if wanted port || { active port && [ ! -d "$PORT/.git" ]; }; then
	say "3/9 kod port (RichkovGit/hakios-lancelot @ ${PORT_COMMIT:0:7})"
	[ -d "$PORT/.git" ] || git clone "$PORT_URL" "$PORT"
	git -C "$PORT" cat-file -e "$PORT_COMMIT^{commit}" 2>/dev/null || git -C "$PORT" fetch origin
	git -C "$PORT" checkout -q --detach "$PORT_COMMIT"
	done_step port
fi
[ -n "$ONLY" ] && [ ! -d "$PORT/.git" ] && { say "selesai (--only)"; exit 0; }
[ "$(git -C "$PORT" rev-parse HEAD)" = "$PORT_COMMIT" ] || die "kod port bukan commit yang disemak ($PORT_COMMIT)"
cd "$PORT"

# ---- src, kernel -----------------------------------------------------------------------------------------------------
if wanted src; then
	say "4/9 sumber XNU Apple + patch port, dan kebergantungan binaan"
	need_free_gb 3 "$WORK"
	xnu/apply.sh
	xnu-deps/setup.sh
	done_step src
fi
if wanted kernel || { active kernel && [ ! -f "$K" ]; }; then
	say "5/9 kernel XNU (beberapa minit)"
	# -k: the lldbmacros step ends make with code 2 although the kernel is built (the port's docs)
	./xnu-build.sh -j"$(nproc)" -k || true
	[ -s "$K" ] || die "kernel tidak terbina: lihat output di atas"
	done_step kernel
fi

# ---- iOS, userland ---------------------------------------------------------------------------------------------------
if wanted ios; then
	say "6/9 fail iOS 16.5 dari pelayan Apple (7.4 GB, ~30 minit; jika terputus, jalankan semula: ia bersambung)"
	need_free_gb 12 "$WORK"
	ios165/fetch.sh
	done_step ios
fi
SYSIMG=$PORT/userland/system.apfs ROOTIMG=$PORT/userland/root.apfs
# built again when --gpu changed since the last build (the loader and out below always run: boot, --secs, firmware)
ULKEY="gpu=$GPU"
if wanted userland || { active userland && { [ ! -s "$SYSIMG" ] || [ ! -s "$ROOTIMG" ] || [ "$(stamp_key userland)" != "$ULKEY" ]; }; }; then
	say "7/9 imej sistem iOS (system.apfs ~2.5 GB) dan root.apfs"
	need_free_gb 6 "$WORK"
	[ -x xnu-deps/host/bin/ld64 ] || die "xnu-deps/host/bin/ld64 tiada (langkah src tidak lengkap): --steps src"
	# --gpu: Mesa with the Mali's driver (panfrost), as the port's notes give for this GPU family
	if [ $GPU = 1 ]; then DRIVERS=softpipe,panfrost GL=1 METAL=1 RC=rc.launchd.metal userland/build.sh; else userland/build.sh; fi
	{ [ -s "$SYSIMG" ] && [ -s "$ROOTIMG" ]; } || die "imej tidak terbina: lihat output di atas"
	[ "$(dd if="$SYSIMG" bs=1 skip=32 count=4 2>/dev/null)" = NXSB ] || die "system.apfs bukan bekas APFS (tiada NXSB)"
	done_step userland "$ULKEY"
fi

if ! active loader; then say "selesai (--only $ONLY)"; exit 0; fi
# ---- loader ----------------------------------------------------------------------------------------------------------
# boot-args of the port's lancelot "demo" profile; graphics through the GPU only when built with --gpu
ARGS="cpus=4 touchscreen=3 fbscale=2 fbfit=0 fb_filter=0 fb_threads=6 fb_beat=0 mtkbatt=2 mtktorch=3"
[ $GPU = 1 ] && ARGS="$ARGS mali=1 gl=1 metal=1"
CORES=4
WATCH=$((SECS + 240))
say "8/9 loader"
{ [ -n "$INPUTS" ] && [ -f "$INPUTS/boot-magisk.img" ]; } || die "tiada $INPUTS/boot-magisk.img: jalankan menu 13 (Semak & sediakan) dahulu"
[ "$(head -c 8 "$INPUTS/boot-magisk.img")" = 'ANDROID!' ] || die "boot-magisk.img bukan imej boot Android"
rm -f mtkloader/ftsfw.h
fw=$(find "$INPUTS/fts" -maxdepth 1 -name '*.bin' 2>/dev/null | sort | head -n 1)
if [ -n "$fw" ]; then
	python3 tools/mkftsfw.py "$fw" mtkloader/ftsfw.h
	echo "firmware sentuh: $(basename "$fw")"
else
	echo "AMARAN: tiada firmware sentuh dari phone: skrin sentuh tidak akan berfungsi dalam iOS"
fi
XL_RAMDISK=$ROOTIMG tools/xnu-payload.sh
mtkloader/build.sh -DMENU_DEFAULT_XNU=1 -DXNU_ROOT_EMMC=1 -DXNU_WDT_SECONDS=0 -DXNU_CORES=$CORES \
	-DXNU_WATCH_SECONDS=$WATCH "-DXNU_RETURN_AFTER=\"$SECS\"" "-DXNU_EXTRA_ARGS=\"$ARGS epoch=$(date +%s)\""
python3 mtkloader/build_flashed.py "$INPUTS/boot-magisk.img"
[ "$(head -c 8 xnu-flashed-slot_a.img)" = 'ANDROID!' ] || die "imej boot HakiOS tidak terbina"

# ---- out -------------------------------------------------------------------------------------------------------------
say "9/9 hasil ke $OUT"
[ -n "$OUT" ] || die "--out tidak diberi"
mkdir -p "$OUT"
cp -f xnu-flashed-slot_a.img "$OUT/hakios-boot.img"
cp -f "$SYSIMG" "$OUT/system.apfs"
(cd "$OUT" && sha256sum hakios-boot.img system.apfs > SHA256SUMS)
{
	echo "port=$PORT_URL"
	echo "commit=$PORT_COMMIT"
	echo "built=$(date '+%F %T')"
	echo "gpu=$GPU"
	echo "secs=$SECS"
	echo "args=$ARGS"
	echo "touch_fw=$(basename "${fw:-tiada}")"
	echo "boot_magisk_sha256=$(sha256sum "$INPUTS/boot-magisk.img" | cut -d' ' -f1)"
	echo "kernel_sha256=$(sha256sum "$K" | cut -d' ' -f1)"
} > "$OUT/BUILD-INFO.txt"
say "SIAP. Seterusnya, di Windows: menu 15 (Pasang HakiOS ke phone)."
