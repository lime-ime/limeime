# Issue #331: Android: a download that hangs cannot be cancelled

Issue: https://github.com/lime-ime/limeime/issues/331

Android, found in the code of LIME 6.1.38, since the download was moved to its present place, 6.0.0 or later. Repaired with pull request #320, not in a release yet.

## Problem

A download without data never ends, and the user has no way to stop it except to close LIME.

- Read in the code of 6.1.38: there is no time limit and no button.
- Real app with the repair: a download was cancelled. The old app was not tried.
- A run with only this repair taken back showed it: a download without an answer was still waiting after 60 seconds, and the user could not start anything else.

## Root cause

`LIMEUtilities.downloadRemoteFile` opens the connection without a limit for connecting or reading. It can stop on request, but no screen makes this request, and a blocked read does not see it.

## Fix

- 15 seconds without a connection or 30 seconds without data end the download with a message.
- The progress has a cancel button until the import starts.

Not changed: the addresses and the files of the downloads.

## Why no test found it

- `SetupImControllerFlowsTest` looks only if `downloadRemoteFile` exists.
- The integration tests download with their own code, which has a limit of 30 seconds. So they did not notice that the app has none.
- For 6.1.38, GitHub ran no app tests at all.

## Tests

| Test | Platform | On the old code | On GitHub for each pull request |
|---|---|---|---|
| `task_downloadThatHangsCanBeCancelled` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |
| `task_downloadThatHangsEndsByItself` | Android | yes, in a run with only this repair taken back | yes, after the merge of #320: the gate runs all tests of `DataSafetyTest` |

## Verification

- [x] Cancel in the real app after the repair.
- [x] Complete test set on the final code: Android 1,347 passed, 0 failed, 8 not run.

## Known limits

- A very slow download that still sends data goes on.
