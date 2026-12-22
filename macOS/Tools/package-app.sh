#!/bin/zsh

set -euo pipefail

SCRIPT_DIR=${0:A:h}
PROJECT_DIR=${SCRIPT_DIR:h}
SCRATCH_DIR=${OVO_SCRATCH_DIR:-"$PROJECT_DIR/.build"}
BUILD_CONFIGURATION=${OVO_BUILD_CONFIGURATION:-debug}
BUILD_ARCH=${OVO_BUILD_ARCH:-$(uname -m)}
APP_DIR=${1:-"$PROJECT_DIR/.build/app/OVO.app"}

case "$BUILD_ARCH" in
    arm64|x86_64) REQUIRED_ARCHS=("$BUILD_ARCH") ;;
    universal) REQUIRED_ARCHS=(arm64 x86_64) ;;
    *)
        print -u2 "Unsupported OVO_BUILD_ARCH: $BUILD_ARCH (use arm64, x86_64 or universal)"
        exit 1
        ;;
esac

if [[ -n "${OVO_BUILD_DIR:-}" ]]; then
    BUILD_DIR="$OVO_BUILD_DIR"
else
    BUILD_ARGUMENTS=(
        --package-path "$PROJECT_DIR" --scratch-path "$SCRATCH_DIR"
        --configuration "$BUILD_CONFIGURATION" --show-bin-path --manifest-cache local
    )
    for BUILD_TARGET in "${REQUIRED_ARCHS[@]}"; do
        BUILD_ARGUMENTS+=(--arch "$BUILD_TARGET")
    done
    BUILD_DIR=$(swift build "${BUILD_ARGUMENTS[@]}")
fi

if [[ ! -x "$BUILD_DIR/Ovo" ]]; then
    print -u2 "OVO executable not found at $BUILD_DIR/Ovo"
    print -u2 "Run swift build before packaging."
    exit 1
fi

if [[ ! -x "$BUILD_DIR/OvoPortService" ]]; then
    print -u2 "OVO port service not found at $BUILD_DIR/OvoPortService"
    print -u2 "Run swift build before packaging."
    exit 1
fi

if [[ ! -f "$PROJECT_DIR/App/AppIcon.icns" ]]; then
    print -u2 "OVO application icon not found at App/AppIcon.icns"
    exit 1
fi

for EXECUTABLE in Ovo OvoPortService; do
    for REQUIRED_ARCH in "${REQUIRED_ARCHS[@]}"; do
        if ! /usr/bin/lipo "$BUILD_DIR/$EXECUTABLE" -verify_arch "$REQUIRED_ARCH"; then
            print -u2 "$EXECUTABLE does not contain the requested $REQUIRED_ARCH architecture."
            exit 1
        fi
    done
done

if [[ ! -d "$BUILD_DIR/Ovo_Ovo.bundle" ]]; then
    print -u2 "OVO resources not found at $BUILD_DIR/Ovo_Ovo.bundle"
    exit 1
fi

mkdir -p \
    "$APP_DIR/Contents/MacOS" \
    "$APP_DIR/Contents/Resources" \
    "$APP_DIR/Contents/Library/LaunchDaemons"
ditto "$BUILD_DIR/Ovo" "$APP_DIR/Contents/MacOS/Ovo"
ditto "$BUILD_DIR/OvoPortService" "$APP_DIR/Contents/MacOS/OvoPortService"
ditto "$PROJECT_DIR/App/Info.plist" "$APP_DIR/Contents/Info.plist"
ditto "$PROJECT_DIR/App/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
ditto \
    "$PROJECT_DIR/App/dev.ovo.port-service.plist" \
    "$APP_DIR/Contents/Library/LaunchDaemons/dev.ovo.port-service.plist"
ditto "$BUILD_DIR/Ovo_Ovo.bundle" "$APP_DIR/Contents/Resources/Ovo_Ovo.bundle"
chmod 755 "$APP_DIR/Contents/MacOS/Ovo" "$APP_DIR/Contents/MacOS/OvoPortService"

SIGNING_IDENTITY=${OVO_CODESIGN_IDENTITY:--}
/usr/bin/codesign --force --sign "$SIGNING_IDENTITY" "$APP_DIR/Contents/MacOS/OvoPortService"
/usr/bin/codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_DIR"
/usr/bin/codesign --verify --deep --strict --all-architectures "$APP_DIR"

print "$APP_DIR"
