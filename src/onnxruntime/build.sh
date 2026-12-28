#!/bin/sh

set -e # Exit immediately if a command exits with a non-zero status.
set -u # Treat unset variables as an error.

# Set same default compilation flags as abuild.
export CFLAGS="-O2 -fomit-frame-pointer"
# FlatBuffers enables locale-independent parsers when _XOPEN_VERSION >= 700.
# Those entry points are not usable on musl, so force the plain strtod path.
# Clang warns about a deprecated Abseil attribute, and ONNX Runtime builds with -Werror.
export CXXFLAGS="$CFLAGS -DFLATBUFFERS_LOCALE_INDEPENDENT=0 -Wno-deprecated-attributes"
export LDFLAGS="-Wl,--as-needed,--sort-common"

export CC=xx-clang
export CXX=xx-clang++

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

log() {
    echo ">>> $*"
}

ONNXRUNTIME_URL="${1:-}"

if [ -z "$ONNXRUNTIME_URL" ]; then
    log "ERROR: ONNX Runtime URL missing."
    exit 1
fi

#
# Install required packages.
#
HOST_PKGS=" \
    bash \
    build-base \
    clang \
    cmake \
    curl \
    linux-headers \
    lld \
    llvm \
    patch \
    python3 \
    samurai \
"

TARGET_PKGS="\
    g++ \
    linux-headers \
"

cross_cmake=
case "$(xx-info arch)" in
    amd64)
        cmake_processor=x86_64
        ;;
    arm64)
        cmake_processor=aarch64
        ;;
    arm)
        cmake_processor=arm
        CXXFLAGS="$CXXFLAGS -Wno-overflow"
        ;;
    *)
        log "ERROR: Unsupported architecture: $(xx-info arch)"
        exit 1
        ;;
esac

if xx-info is-cross; then
    # protoc has to run on the build machine. When cross-compiling, ONNX Runtime
    # downloads the host protoc and builds the target libraries with xx-clang.
    cross_cmake="\
        -DCMAKE_SYSTEM_NAME=Linux \
        -DCMAKE_SYSTEM_PROCESSOR=$cmake_processor \
        -Donnxruntime_CROSS_COMPILING=ON \
    "
fi

log "Installing required Alpine packages..."
apk --no-cache add $HOST_PKGS
xx-apk --no-cache --no-scripts add $TARGET_PKGS

#
# Download sources.
#
log "Downloading ONNX Runtime package..."
mkdir /tmp/onnxruntime
curl -# -L -f "$ONNXRUNTIME_URL" | tar xz --strip 1 -C /tmp/onnxruntime

#
# Compile ONNX Runtime.
#
log "Configuring ONNX Runtime..."
cmake \
    -S /tmp/onnxruntime/cmake \
    -B /tmp/onnxruntime/build \
    -G Ninja \
    $(xx-clang --print-cmake-defines) \
    -DCMAKE_FIND_ROOT_PATH=$(xx-info sysroot) \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
    -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -Donnxruntime_BUILD_SHARED_LIB=ON \
    -Donnxruntime_BUILD_UNIT_TESTS=OFF \
    -Donnxruntime_BUILD_BENCHMARKS=OFF \
    -Donnxruntime_ENABLE_PYTHON=OFF \
    -Donnxruntime_ENABLE_LTO=OFF \
    $cross_cmake

log "Compiling ONNX Runtime..."
cmake --build /tmp/onnxruntime/build --parallel "$(nproc)"

log "Installing ONNX Runtime..."
DESTDIR=/tmp/onnxruntime-install cmake --install /tmp/onnxruntime/build
rm -rf \
    /tmp/onnxruntime-install/usr/include \
    /tmp/onnxruntime-install/usr/share \
    /tmp/onnxruntime-install/usr/bin \
    /tmp/onnxruntime-install/usr/lib/cmake \
    /tmp/onnxruntime-install/usr/lib/pkgconfig
find /tmp/onnxruntime-install/usr/lib -name '*.a' -delete
find /tmp/onnxruntime-install/usr/lib -type f -name 'libonnxruntime*.so*' -exec "$(xx-info)-strip" --strip-unneeded {} +
