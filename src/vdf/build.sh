#!/bin/sh

set -e # Exit immediately if a command exits with a non-zero status.
set -u # Treat unset variables as an error.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

log() {
    echo ">>> $*"
}

VIDEO_DUPLICATE_FINDER_URL="${1:-}"
VIDEO_DUPLICATE_FINDER_VERSION="${2:-}"

if [ -z "$VIDEO_DUPLICATE_FINDER_URL" ]; then
    log "ERROR: Video Duplicate Finder URL missing."
    exit 1
fi

if [ -z "$VIDEO_DUPLICATE_FINDER_VERSION" ]; then
    log "ERROR: Video Duplicate Finder version missing."
    exit 1
fi

#
# Install required packages.
#
apk --no-cache add \
    curl \
    patch \
    dotnet11-sdk \

#
# Download sources.
#

log "Downloading Video Duplicate Finder package..."
mkdir /tmp/vdf
curl -# -L -f ${VIDEO_DUPLICATE_FINDER_URL} | tar xz --strip 1 -C /tmp/vdf

#
# Compile Video Duplicate Finder.
#

log "Patching Video Duplicate Finder..."
PATCHES="\
    disable-appearance-settings.patch \
    disable-latest-release.patch \
    disable-drag-and-drop-hint.patch \
    fix-about-window-owner.patch \
    set-current-folder.patch \
    file-picker-suggested-start-location.patch \
    disable-ffmpeg-download.patch \
    use-system-onnxruntime.patch \
"
for PATCH in $PATCHES; do
    echo "Applying $PATCH..."
    patch -p1 -d /tmp/vdf < "$SCRIPT_DIR"/"$PATCH"
done

# Determine the dotnet arch.
case "$(xx-info arch)" in
    amd64) dotnet_arch=x64;;
    arm64) dotnet_arch=arm64;;
    arm)   dotnet_arch=arm;;
    *) echo "ERROR: Unsupported arch: $(xx-info arch)." && exit 1;;
esac

log "Building Video Duplicate Finder..."
(
    cd /tmp/vdf && \
    dotnet nuget add source https://www.myget.org/F/sixlabors/api/v3/index.json
    dotnet publish VDF.GUI/VDF.GUI.csproj \
        -c Release \
        --self-contained \
        -r "linux-musl-$dotnet_arch" \
        -p:VersionPrefix="$VIDEO_DUPLICATE_FINDER_VERSION" \
        -o /tmp/vdf-install
)

# The bundled libHarfBuzzSharp.so embeds HarfBuzz and its hb_* symbols collide
# with the system HarfBuzz loaded by FreeType. HarfBuzzSharp can use the system
# library through this name.
log "Using system HarfBuzz..."
rm -f /tmp/vdf-install/libHarfBuzzSharp.so
ln -s /usr/lib/libharfbuzz.so.0 /tmp/vdf-install/libHarfBuzzSharp.so
