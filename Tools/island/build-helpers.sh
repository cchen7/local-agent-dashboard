#!/bin/sh
# Xcode runs this phase on every build so a changed Swift file cannot leave
# a stale approval helper in a newly signed App. Compile the tools as self-contained
# Mach-O executables: package-product embedding can introduce a private @rpath
# that is not resolvable when agents use the external stable symlinks.
set -eu
src="$SRCROOT/Packages/AgentDashKit/Sources"
out="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
stage="$DERIVED_FILE_DIR/island-helpers"
mkdir -p "$stage/cache" "$out"
for name in adb-hook adb-hooks; do
    case "$name" in adb-hook) target=ADHookCLI;; adb-hooks) target=ADHooksCLI;; esac
    # Only the user-run installer carries the installer library.
    if [ "$name" = adb-hooks ]; then set -- "$src"/ADHooksKit/*.swift; else set --; fi
    /usr/bin/xcrun swiftc -swift-version 6 -target "arm64-apple-macos${MACOSX_DEPLOYMENT_TARGET}" \
      -sdk "$SDKROOT" -module-cache-path "$stage/cache" -O -whole-module-optimization \
      -D ADBRIDGE_EMBEDDED -module-name "$target" -package-name AgentDashKit \
      "$src"/ADBridgeKit/*.swift "$@" "$src/$target"/*.swift -o "$stage/$name"
    if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]; then
        /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --options runtime \
          --identifier "com.chenxin.AgentDashboard.$name" "$stage/$name"
    fi
    /usr/bin/install -m 755 "$stage/$name" "$out/$name"
done
