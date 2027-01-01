#!/bin/bash
# Removes LIME from this account and the entries that stay after it: input source settings, Launch Services
# records of copies that are gone, and the input source cache of System Settings (blank rows).
# It never touches ~/Library/Application Support/LIME, the settings of LIME, or other input methods.
#   remove_orphans.sh            shows what it would do
#   remove_orphans.sh --apply    does it
#   --package                    also the copy and receipt of the package, with sudo (Remove.command).
#                                Without it, they are only printed.
set -uo pipefail

apply=false
package=false
for argument in "$@"; do
    case "$argument" in
        --apply) apply=true ;;
        --package) package=true ;;
        *) echo "usage: $0 [--apply] [--package]"; exit 2 ;;
    esac
done
[[ $EUID -ne 0 ]] || { echo "Run this as the user, without sudo."; exit 2; }

ids=(org.limeime.inputmethod.LIME org.limeime.inputmethod.LIME.development)
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
receipt=org.limeime.inputmethod.LIME.pkg
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
failed=0
moved=false

is_lime() { local id; for id in "${ids[@]}"; do [[ "$1" == "$id" ]] && return 0; done; return 1; }
bundle_id() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null; }
run() { if $apply; then "$@" || { echo "  failed: $*"; failed=1; }; fi; }

for app in "/Library/Input Methods/"*.app; do
    [[ -d "$app" ]] && is_lime "$(bundle_id "$app")" || continue
    trash="$HOME/.Trash/LIME-package-$(date +%Y%m%d-%H%M%S).app"
    if ! $package; then
        echo "The package copy is still installed. Remove it first (administrator password), then run this again:"
        echo "  sudo mv \"$app\" \"$trash\""
        exit 1
    fi
    echo "to the Trash (administrator password): $app"
    if $apply; then
        pkill -TERM -U "$EUID" -f "^$app/Contents/MacOS/LIME" && sleep 2
        # Without the administrator password nothing else is changed.
        sudo mv -n "$app" "$trash" || exit 1
        # So that the user can empty the Trash.
        sudo chown -R "$EUID" "$trash"
        "$lsregister" -u "$app" >/dev/null 2>&1
        moved=true
    fi
done

# The user copies go to the Trash. LIME gets SIGTERM first, so that it writes its waiting learned words.
for app in "$HOME/Library/Input Methods/"*.app "$HOME/Library/Input Methods/"*.app-backup; do
    [[ -d "$app" && ! -L "$app" ]] && is_lime "$(bundle_id "$app")" || continue
    echo "to the Trash: $app"
    if $apply; then
        pkill -TERM -U "$EUID" -f "^$app/Contents/MacOS/LIME" && sleep 2
        "$lsregister" -u "$app" >/dev/null 2>&1
    fi
    run mv -n "$app" "$HOME/.Trash/$(basename "${app%.*}")-$(date +%Y%m%d-%H%M%S).app"
    moved=true
done
# macOS registers the copy again under its path in the Trash.
if $apply && $moved; then sleep 3; fi

# Records of copies that are gone or in the Trash. Copies that exist elsewhere stay.
"$lsregister" -dump | awk '
    /^-----/ { path = "" }
    /^path:/ { sub(/^path: */, ""); sub(/ \(0x[0-9a-f]+\)$/, ""); path = $0 }
    /^identifier:/ { if (path != "") print $2 "\t" path; path = "" }' | sort -u > "$work/records"
while IFS=$'\t' read -r id path; do
    is_lime "$id" || continue
    if [[ ! -d "$path" || "$path" == "$HOME/.Trash/"* ]]; then
        echo "unregister: $path"
        # For a path that is gone, lsregister removes the record but may still report an error.
        $apply && "$lsregister" -u "$path" >/dev/null 2>&1
    else
        echo "kept (this copy exists): $path"
    fi
done < "$work/records"

# The list of input sources: only the entries of LIME.
settings="$work/HIToolbox.plist"
changed=false
defaults export com.apple.HIToolbox "$settings" || exit 1
for key in AppleEnabledInputSources AppleInputSourceHistory AppleSelectedInputSources; do
    i=0
    while /usr/libexec/PlistBuddy -c "Print :$key:$i" "$settings" >/dev/null 2>&1; do
        id=$(/usr/libexec/PlistBuddy -c "Print :$key:$i:'Bundle ID'" "$settings" 2>/dev/null)
        if is_lime "$id"; then
            echo "input source setting: $key $id"
            /usr/libexec/PlistBuddy -c "Delete :$key:$i" "$settings"
            changed=true
        else
            i=$((i + 1))
        fi
    done
done
$changed && run defaults import com.apple.HIToolbox "$settings"

# macOS keeps which input methods the user allowed. It protects this list, so it is only reported.
for id in "${ids[@]}"; do
    defaults read com.apple.inputsources AppleEnabledThirdPartyInputSources 2>/dev/null | grep -qF "\"$id\"" &&
        echo "kept by macOS (makes no row): permission of $id"
done

# The Keyboard settings keep removed input methods in memory and in a cache file of their own, and show them as
# blank rows, also after a restart of System Settings. macOS makes the cache again from what is installed.
cache="$(getconf DARWIN_USER_CACHE_DIR)com.apple.Keyboard-Settings.extension"
stale=false
for file in "$cache"/com.apple.IntlDataCache*; do
    [[ -f "$file" ]] && grep -qaF org.limeime.inputmethod.LIME "$file" && stale=true
done
if $stale || pgrep -U "$EUID" -x KeyboardSettings >/dev/null || pgrep -U "$EUID" -x "System Settings" >/dev/null; then
    echo "close System Settings"
    if $apply; then
        pkill -U "$EUID" -x "System Settings"
        pkill -U "$EUID" -x KeyboardSettings
        sleep 2
    fi
fi
if $stale; then
    echo "remove the input source cache of the Keyboard settings: $cache"
    run rm -f "$cache"/com.apple.IntlDataCache*
fi

# macOS makes the cache of the system at startup, so it has the package copy until the next one.
if grep -qaF org.limeime.inputmethod.LIME /System/Library/Caches/com.apple.IntlDataCache* 2>/dev/null; then
    echo "Restart the Mac: until then the cache of the system may still show a blank row."
fi

if pkgutil --pkg-info "$receipt" >/dev/null 2>&1; then
    if $package; then
        echo "forget the receipt of the package (administrator password): $receipt"
        run sudo pkgutil --forget "$receipt"
    else
        echo "The receipt of the package stays (administrator password): sudo pkgutil --forget $receipt"
    fi
fi
$apply || echo "Nothing was changed. Add --apply to do it."
exit $failed
