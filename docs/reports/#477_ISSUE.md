# #477: an update drops the old 中英切換熱鍵 choice

Issue: https://github.com/lime-ime/limeime/issues/477

## Fault
After an update from build 5 with 僅 Control–空白鍵, Shift switches to 英數.

## Fix
Not made. The owner decides whether the old choice is carried over.

## Why no test found it
No test starts from the settings of an earlier build.

## Which check finds it now
The update step of the separate install check.
