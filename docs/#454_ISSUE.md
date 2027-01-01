# Issue 454: LIME is not listed after the package, and blank input source rows stay after removal

- Issue: https://github.com/lime-ime/limeime/issues/454
- Branch: `lime7`

## Problem

After the LIME 7 macOS package, System Settings > Keyboard > Input Sources did not list LIME until the next login or
restart, and the installer did not say so. After LIME was removed, blank rows could stay in that list, and the minus
button could not remove them.

## Cause

Nothing registered the input method. Keyboard settings reads the input source cache of the system
(`/System/Library/Caches/com.apple.IntlDataCache*`), which macOS makes at startup. A registration as the user
updates only the cache of the user: the Text Input Sources API then lists LIME, and Keyboard settings does not. `Remove.command` removed only the copy in the user
folder. Keyboard settings keeps input methods in memory and in its `com.apple.IntlDataCache` files, and does not
check that the app is still there.

## Fix

- `postinstall` runs `LIME --register` as root, for the cache of the system, and as the signed-in user. The option calls `TISRegisterInputSource` and ends
  without an input server.
- The package is a product package. Its last page says to log out and in if LIME is not listed.
- `Remove.command` runs `scripts/remove_orphans.sh --apply --package` and asks for a restart: the user and package
  copies go to the Trash, the receipt is forgotten, and the entries of LIME in the input source settings, Launch
  Services and the input source cache are removed. `~/Library/Application Support/LIME` stays.

An upgrade over a running LIME had a second fault: the old LIME ended and the apps that were open typed plain
letters, because nothing started the new one. `postinstall` now starts it. The package also turns off the version
check of Installer, which keeps an installed `LIME.app` of a higher version and still reports success.

## Why no test found it

The typing test installs with `Install.command` and selects LIME through the Text Input Sources API, which
registers it. No test installed the package, looked at the list of System Settings, or removed LIME.

## Test

`InputSourceRegistrationTests`: the option registers the app, and `postinstall` runs it as root and as the
signed-in user.
The list of System Settings needs a virtual machine, by hand: install the package and open Input Sources without
logging out; run `Remove.command`, restart, and look for blank rows.
