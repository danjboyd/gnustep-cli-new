#!/bin/sh
set -eu

PREFIX="/tmp/gnustep-cli-ubuntu2404-arm64-toolchain/install"
SOURCES_DIR="/tmp/gnustep-cli-ubuntu2404-arm64-toolchain/sources"
BUILD_ROOT="/tmp/gnustep-cli-ubuntu2404-arm64-toolchain/build"
HOST_OS="linux"
JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"

RECIPE_DIR=$(CDPATH= cd "$(dirname "$0")" && pwd)
mkdir -p "$PREFIX" "$SOURCES_DIR" "$BUILD_ROOT"

if [ ! -d "$SOURCES_DIR/libobjc2/.git" ]; then
  git clone "https://github.com/gnustep/libobjc2.git" "$SOURCES_DIR/libobjc2"
fi
git -C "$SOURCES_DIR/libobjc2" fetch --tags origin
git -C "$SOURCES_DIR/libobjc2" reset -q --hard
git -C "$SOURCES_DIR/libobjc2" checkout --detach "b67709ad7851973fde127022d8ac6a710c82b1d5"
# Carried libobjc2 patch (source-lock.json libobjc2 patches): build the block
# trampolines (imp_implementationWithBlock) with libdispatch's blocks runtime.
libobjc2_patch_file="$RECIPE_DIR/../patches/libobjc2/0001-Build-block-trampolines-with-an-external-blocks-runtime.patch"
if command -v sha256sum >/dev/null 2>&1; then
  libobjc2_patch_sha=$(sha256sum "$libobjc2_patch_file" | awk '{print $1}')
else
  libobjc2_patch_sha=$(sha256 -q "$libobjc2_patch_file")
fi
if [ "$libobjc2_patch_sha" != "a572d628ef80b647a325cb05907069d1809df42dce5f9a680e316930734d9df3" ]; then
  echo "libobjc2 patch digest mismatch: 0001-Build-block-trampolines-with-an-external-blocks-runtime.patch $libobjc2_patch_sha" >&2
  exit 1
fi
git -C "$SOURCES_DIR/libobjc2" apply -p1 "$libobjc2_patch_file"
# Carried libobjc2 patch 0002 (source-lock.json): build the weak-reference table in
# init_arc so it outlives libgnustep-base's exit cleanup (quit-time heap corruption).
libobjc2_patch_file="$RECIPE_DIR/../patches/libobjc2/0002-Build-the-weak-reference-table-in-init_arc.patch"
if command -v sha256sum >/dev/null 2>&1; then
  libobjc2_patch_sha=$(sha256sum "$libobjc2_patch_file" | awk '{print $1}')
else
  libobjc2_patch_sha=$(sha256 -q "$libobjc2_patch_file")
fi
if [ "$libobjc2_patch_sha" != "88a441fbbc2af17cb46c8f1143fc450958bef8c6b2e6800412bb298a336dfc40" ]; then
  echo "libobjc2 patch digest mismatch: 0002-Build-the-weak-reference-table-in-init_arc.patch $libobjc2_patch_sha" >&2
  exit 1
fi
git -C "$SOURCES_DIR/libobjc2" apply -p1 "$libobjc2_patch_file"

if [ ! -d "$SOURCES_DIR/libdispatch/.git" ]; then
  git clone "https://github.com/swiftlang/swift-corelibs-libdispatch.git" "$SOURCES_DIR/libdispatch"
fi
git -C "$SOURCES_DIR/libdispatch" fetch --tags origin
git -C "$SOURCES_DIR/libdispatch" checkout --detach "4ce40128f607a6eb7b58077a06b7464c1518a30d"

if [ ! -d "$SOURCES_DIR/tools-make/.git" ]; then
  git clone "https://github.com/gnustep/tools-make.git" "$SOURCES_DIR/tools-make"
fi
git -C "$SOURCES_DIR/tools-make" fetch --tags origin
git -C "$SOURCES_DIR/tools-make" checkout --detach "50cf9619e672fb2ff6825f239b5a172c5dc55630"

if [ ! -d "$SOURCES_DIR/libs-base/.git" ]; then
  git clone "https://github.com/gnustep/libs-base.git" "$SOURCES_DIR/libs-base"
fi
git -C "$SOURCES_DIR/libs-base" fetch --tags origin
git -C "$SOURCES_DIR/libs-base" reset -q --hard
git -C "$SOURCES_DIR/libs-base" checkout --detach "d898f703e618b86f9b7ecb0f05a257cb6ed3ffac"
# Carried upstream TLS backport (source-lock.json libs-base patches), applied in order.
for libs_base_patch in \
  "0001-Turn-on-strict-host-verification-by-default.patch:f1a8a5a5ce5f288c5325e5ab0c636e76054002eec2ce76f00b3862d787c73c0f" \
  "0002-Fix-error-message-and-disable-server-validation-fo.patch:81f9478edf50d8ecbbac6566bdeb2bd2968414663e587c4ca4de2fdcfc3fd659" \
  "0003-More-TLS-improvements.patch:fa8861096cfb476130e0af8d773be2953c20df92454bd8d2be9b9167e217dc82" \
  "0004-Improve-TLS-handling.patch:e0e5241a6e137fd54e370b3a698627ab42d52df829b9d989c4ef41246076a92e" \
  "0005-Add-notification-for-verify-failure.patch:67790903ed79fc544eee1319d346c5b942cb7e3b0721fe97cbf2f4bfd8fca9dd" \
  "0006-tweak-tls-notification-posting.patch:4904926e1a5b24a83ab647aa1fe43e8c82e7107dde04401e1ba0e6a160d3167b" \
  "0007-Security-improvement.patch:e2aaf06465b1622fb1312faa4e49aed37823061cd140d4083f9084f68aa9c5e8" \
  "0008-Fix-for-TLS-host-verification-when-we-have-a-host-ad.patch:93ccc028d223452db6bd99f4066a3644e7364270b13039c35308491c7de1c9dc"; do
  libs_base_patch_name=${libs_base_patch%%:*}
  libs_base_patch_expected=${libs_base_patch##*:}
  libs_base_patch_file="$RECIPE_DIR/../patches/libs-base/$libs_base_patch_name"
  if command -v sha256sum >/dev/null 2>&1; then
    libs_base_patch_sha=$(sha256sum "$libs_base_patch_file" | awk '{print $1}')
  else
    libs_base_patch_sha=$(sha256 -q "$libs_base_patch_file")
  fi
  if [ "$libs_base_patch_sha" != "$libs_base_patch_expected" ]; then
    echo "libs-base patch digest mismatch: $libs_base_patch_name $libs_base_patch_sha" >&2
    exit 1
  fi
  git -C "$SOURCES_DIR/libs-base" apply -p1 "$libs_base_patch_file"
done

if [ ! -d "$SOURCES_DIR/libs-corebase/.git" ]; then
  git clone "https://github.com/gnustep/libs-corebase.git" "$SOURCES_DIR/libs-corebase"
fi
git -C "$SOURCES_DIR/libs-corebase" fetch --tags origin
git -C "$SOURCES_DIR/libs-corebase" checkout --detach "e5983493d5ddf9c5b7e562f166855d9517a3f179"

if [ ! -d "$SOURCES_DIR/libs-gui/.git" ]; then
  git clone "https://github.com/gnustep/libs-gui.git" "$SOURCES_DIR/libs-gui"
fi
git -C "$SOURCES_DIR/libs-gui" fetch --tags origin
git -C "$SOURCES_DIR/libs-gui" checkout --detach "7892137bdedd007eba8425f766e41481ddb4fda6"

if [ ! -d "$SOURCES_DIR/libs-back/.git" ]; then
  git clone "https://github.com/gnustep/libs-back.git" "$SOURCES_DIR/libs-back"
fi
git -C "$SOURCES_DIR/libs-back" fetch --tags origin
git -C "$SOURCES_DIR/libs-back" checkout --detach "bf3b3ced525f08415a20d109f05be1f91492414c"

case "$HOST_OS" in
  linux)
    : "${MAKE:=make}"
    export MAKE
    ;;
  openbsd)
    export MAKE=gmake
    export PKG_CONFIG=pkg-config
    export AUTOCONF_VERSION=${AUTOCONF_VERSION:-2.72}
    export AUTOMAKE_VERSION=${AUTOMAKE_VERSION:-1.17}
    ;;
esac

# One blocks runtime (#104). libdispatch always builds and installs its own
# libBlocksRuntime on Linux, so libobjc2 must use that one, not an embedded copy:
# two runtimes in one process let blocks copied by one be copied again by the
# other, which doesn't retain captured objects or blocks (use-after-free).
# libdispatch is built first with its private headers, and libobjc2 is built
# against it (EMBEDDED_BLOCKS_RUNTIME=OFF), registering ObjC retain/release with
# _Block_use_RR2 and making the block classes ObjC classes. This is the
# configuration libobjc2's own CI tests.
cd "$SOURCES_DIR/libdispatch"
rm -rf build
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_PREFIX_PATH="$PREFIX" \
  -DINSTALL_PRIVATE_HEADERS=ON \
  -DBUILD_TESTING=OFF
cmake --build build -j"$JOBS"
cmake --install build

cd "$SOURCES_DIR/libobjc2"
rm -rf build
cmake -S . -B build \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_OBJC_COMPILER=clang \
  -DCMAKE_OBJCXX_COMPILER=clang++ \
  -DGNUSTEP_INSTALL_TYPE=NONE \
  -DEMBEDDED_BLOCKS_RUNTIME=OFF \
  -DBlocksRuntime_INCLUDE_DIR="$PREFIX/include" \
  -DBlocksRuntime_LIBRARIES="$PREFIX/lib/libBlocksRuntime.so"
cmake --build build -j"$JOBS"
cmake --install build

export CC=clang
export CXX=clang++
export OBJC=clang
export OBJCXX=clang++
export PATH="$PREFIX/System/Tools:$PREFIX/bin:$PATH"
export LD_LIBRARY_PATH="$PREFIX/lib:$PREFIX/lib64:${LD_LIBRARY_PATH:-}"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/lib64/pkgconfig:${PKG_CONFIG_PATH:-}"
export CPPFLAGS="-I$PREFIX/include ${CPPFLAGS:-}"
# GNUstep Make takes its default compile flags (OPTFLAG) from CFLAGS at configure
# time, so CFLAGS must carry the optimisation level, or everything built with this
# toolchain's GNUstep Make, its own libraries included, is compiled without it.
export CFLAGS="-g -O2 -I$PREFIX/include ${CFLAGS:-}"
export CXXFLAGS="-I$PREFIX/include ${CXXFLAGS:-}"
export OBJCFLAGS="-I$PREFIX/include ${OBJCFLAGS:-}"
export OBJCXXFLAGS="-I$PREFIX/include ${OBJCXXFLAGS:-}"
export LDFLAGS="-L$PREFIX/lib -L$PREFIX/lib64 ${LDFLAGS:-}"

cd "$SOURCES_DIR/tools-make"
./configure --prefix="$PREFIX" --with-layout=gnustep --enable-native-objc-exceptions --enable-objc-arc --with-library-combo=ng-gnu-gnu
"${MAKE:-make}" -j"$JOBS"
"${MAKE:-make}" install

export GNUSTEP_SYSTEM_ROOT="$PREFIX/System"
export GNUSTEP_LOCAL_ROOT="$PREFIX/Local"
export GNUSTEP_NETWORK_ROOT="$PREFIX/Network"
export GNUSTEP_MAKEFILES="$PREFIX/System/Library/Makefiles"
set +u
. "$GNUSTEP_MAKEFILES/GNUstep.sh"
set -u
unset GNUSTEP_SYSTEM_ROOT GNUSTEP_LOCAL_ROOT GNUSTEP_NETWORK_ROOT

# Expose the managed Objective-C runtime headers through the GNUstep header domain.
mkdir -p "$PREFIX/Local/Library/Headers"
ln -sfn "$PREFIX/include/objc" "$PREFIX/Local/Library/Headers/objc"
cp -f "$PREFIX/include/Block.h" "$PREFIX/Local/Library/Headers/Block.h"
cp -f "$PREFIX/include/Block_private.h" "$PREFIX/Local/Library/Headers/Block_private.h"

for lib in libs-base libs-corebase libs-gui libs-back; do
  cd "$SOURCES_DIR/$lib"
  "${MAKE:-make}" distclean >/dev/null 2>&1 || true
  ./configure --prefix="$PREFIX"
  "${MAKE:-make}" -j"$JOBS"
  "${MAKE:-make}" install
done

printf "%s\n" "$HOST_OS managed toolchain build completed at $PREFIX"
