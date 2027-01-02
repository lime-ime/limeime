# #476: the Android nightly build fails its version label check

Issue: https://github.com/lime-ime/limeime/issues/476

## Fault
Run 53339554791 built and signed the APK, then failed: the check in build-lime7-android.yml expected "(nightly build pre-release) 7.0.1", the app has "(nightly build) 7.0.1".

## Fix
The expected label in the workflow is now "(nightly build) ".

## Why no test found it
The label and the workflow are on different branches (lime7 and master). The app test of the label (#474) does not read the workflow.

## Which check finds it now
The same workflow step, on the next run.
