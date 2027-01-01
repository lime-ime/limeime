# Issue 447: 備份資料庫 asks for access to the Documents folder

- Issue: https://github.com/lime-ime/limeime/issues/447
- Branch: `lime7`

## Problem

A backup into the Documents folder made macOS ask for access to that folder.

## Cause

`DatabaseActions.backup` wrote a hidden temporary file `.lime-<UUID>.zip` beside the chosen file, and renamed it.
The save panel gives the app access to the chosen file only, not to the folder.

## Fix

The temporary file is written in the item replacement folder that macOS gives for the volume of the chosen file.
Only the chosen name appears in the chosen folder, and only for a complete file.

## Why no test found it

The tests back up into a temporary folder, which needs no permission, and checked only the result.

## Test

`DatabasePageTests.testABackupNeedsNoOtherFileBesideTheChosenOne`: the folder is so deep that the chosen name fits
in a path and the name of the old temporary file does not. The permission request itself is checked by hand in a
new account.
