#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Shifter"
BUNDLE_ID="com.riccardo.shifter"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

echo "==> Uninstalling ${APP_NAME}..."

# Quit running instance if active
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "    Closing running ${APP_NAME}..."
    osascript -e "tell application \"${APP_NAME}\" to quit" >/dev/null 2>&1 || true
    sleep 0.5
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        pkill -x "$APP_NAME" >/dev/null 2>&1 || true
    fi
fi

REMOVED_ANY=false

remove_path() {
    local target="$1"
    if [[ -e "$target" || -L "$target" ]]; then
        if rm -rf "$target" 2>/dev/null; then
            echo "    Removed: $target"
            REMOVED_ANY=true
        else
            echo "    Requires admin privileges to remove: $target"
            sudo rm -rf "$target"
            echo "    Removed: $target"
            REMOVED_ANY=true
        fi
    fi
}

# Unregister from Launch Services and remove app bundles
for app_path in "/Applications/${APP_NAME}.app" "${HOME}/Applications/${APP_NAME}.app"; do
    if [[ -d "$app_path" ]]; then
        if [[ -x "$LSREGISTER" ]]; then
            "$LSREGISTER" -u "$app_path" >/dev/null 2>&1 || true
        fi
        remove_path "$app_path"
    fi
done

# Remove preferences, caches, and saved state (never touches user media files)
remove_path "${HOME}/Library/Preferences/${BUNDLE_ID}.plist"
remove_path "${HOME}/Library/Caches/${BUNDLE_ID}"
remove_path "${HOME}/Library/Saved Application State/${BUNDLE_ID}.savedState"
remove_path "${HOME}/Library/Application Support/${APP_NAME}"

if [[ "$REMOVED_ANY" == true ]]; then
    echo "==> ${APP_NAME} has been uninstalled."
else
    echo "==> ${APP_NAME} was not found in Applications or Library."
fi
