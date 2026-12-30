#!/bin/bash
# Builds Clipboard Plus.app into the project root.
#
# Optional environment variable:
#   SIGN_IDENTITY  Code signing identity (default: "-", ad-hoc)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Clipboard Plus"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
STAGE_DIR="$(mktemp -d)"
STAGE_APP="${STAGE_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${STAGE_APP}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICONSET_DIR="${STAGE_DIR}/AppIcon.iconset"
APP_ICONS="${SCRIPT_DIR}/App/Assets.xcassets/AppIcon.appiconset"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
TARGET="$(uname -m)-apple-macosx15.0"

trap 'rm -rf "${STAGE_DIR}"' EXIT

# The Command Line Tools alone can't compile SwiftUI's macros or register Shortcuts actions.
if ! PROCESSOR="$(xcrun -f appintentsmetadataprocessor 2>/dev/null)"; then
    echo "Building needs Xcode. If it is installed, select it with: sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi

echo "Building ${APP_NAME}.app..."

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}" "${ICONSET_DIR}"

# 1. Compile the core library
swiftc \
    -O \
    -whole-module-optimization \
    -parse-as-library \
    -swift-version 5 \
    -target "${TARGET}" \
    -module-name ClipboardCore \
    -emit-module -emit-module-path "${STAGE_DIR}/ClipboardCore.swiftmodule" \
    -emit-library -static \
    "${SCRIPT_DIR}"/Core/Sources/ClipboardCore/*.swift \
    -o "${STAGE_DIR}/libClipboardCore.a"

# 2. Compile the app. The constant values describe its Shortcuts actions for step 3.
echo '["AppIntent","AppEntity","AppEnum","AppShortcutsProvider"]' > "${STAGE_DIR}/protocols.json"
find "${SCRIPT_DIR}/App" -name '*.swift' | sort > "${STAGE_DIR}/sources.txt"
SOURCES=()
while IFS= read -r SOURCE; do SOURCES+=("${SOURCE}"); done < "${STAGE_DIR}/sources.txt"
swiftc \
    -O \
    -whole-module-optimization \
    -swift-version 5 \
    -target "${TARGET}" \
    -module-name Clipboard_Plus \
    -I "${STAGE_DIR}" -L "${STAGE_DIR}" -lClipboardCore \
    -emit-const-values-path "${STAGE_DIR}/app.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "${STAGE_DIR}/protocols.json" \
    "${SOURCES[@]}" \
    -o "${MACOS_DIR}/${APP_NAME}"

# 3. Register the Shortcuts actions
echo "${STAGE_DIR}/app.swiftconstvalues" > "${STAGE_DIR}/constvalues.txt"
if ! "${PROCESSOR}" \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "${PROCESSOR}")")")" \
    --module-name Clipboard_Plus \
    --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
    --platform-family macOS \
    --deployment-target 15.0 \
    --bundle-identifier "$(plutil -extract CFBundleIdentifier raw "${SCRIPT_DIR}/Resources/Info.plist")" \
    --target-triple "${TARGET}" \
    --binary-file "${MACOS_DIR}/${APP_NAME}" \
    --source-file-list "${STAGE_DIR}/sources.txt" \
    --swift-const-vals-list "${STAGE_DIR}/constvalues.txt" \
    --output "${RESOURCES_DIR}" \
    --force --compile-time-extraction --deployment-aware-processing \
    > "${STAGE_DIR}/intents.log" 2>&1; then
    cat "${STAGE_DIR}/intents.log" >&2
    exit 1
fi

# 4. Generate AppIcon.icns from the images in the asset catalog
for SIZE in 16 32 128 256 512; do
    cp "${APP_ICONS}/icon_${SIZE}@1x.png" "${ICONSET_DIR}/icon_${SIZE}x${SIZE}.png"
    cp "${APP_ICONS}/icon_${SIZE}@2x.png" "${ICONSET_DIR}/icon_${SIZE}x${SIZE}@2x.png"
done
iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"

# 5. Copy Info.plist
cp "${SCRIPT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

# 6. Strip extended attributes and sign in clean staging dir (avoids external-drive xattr issues)
xattr -cr "${STAGE_APP}"
codesign --force --deep --options runtime --sign "${SIGN_IDENTITY}" "${STAGE_APP}"
codesign --verify --deep --strict "${STAGE_APP}"

# 7. Copy signed bundle into project directory
rm -rf "${APP_BUNDLE}"
ditto --norsrc "${STAGE_APP}" "${APP_BUNDLE}"

echo "Built successfully: ${APP_BUNDLE}"
