# #470 macOS: Shift switches 中文/英數 inside LIME, with the floating indicator

## Request
- Shift alone switches 中文 and 英數 in both directions, with either Shift key. LIME stays the selected input source.
- A small floating window shows the new state at each switch. A click on it still switches.
- The setting 中英切換熱鍵 and the setting 在桌面模式顯示浮動中英切換視窗 are removed.
- One new switch, 以 Shift 鍵切換中／英, on by default, kept for each method. The floating window belongs to it.
- Control+Space and the 中/英 key belong to macOS and stay as they are.

## Cause of the broken Shift setting
macOS sends LIME a Shift press or release (`flagsChanged`) only if `recognizedEvents` asks for it. LIME asked for it only if a method had a Shift setting at the moment of the question, and the application asks only when its input session starts. The default setting (system) has no Shift. So an application that was open before the setting was changed sent key presses only, and Shift did nothing there. A click on the floating window does not use these events, so it switched to 英數, and Shift could not switch back.

## Chosen behaviour
- LIME always asks for `flagsChanged`, whatever is stored, so a change of the switch applies at once.
- Shift pressed and released alone toggles. It does not toggle if a key was typed or a mouse button pressed meanwhile, or if Control, Option or Command is held.
- Switch on: either Shift switches both ways. The floating window shows at each switch, and as before after a focus change and after a pause. A click on it switches.
- Switch off: Shift does not switch and the floating window does not show. Control+Space still switches, without the window.

## What stays
- Control+Space as LIME handles it when macOS gives it to LIME, the 中/英 and Caps Lock keys, Control+Shift+Space (method), Shift-Space (全形/半形), Control+Shift+\ (繁簡).
- Shift英數模式 (typing with Shift held) and its two settings.
- 預設輸入模式 and the 中英 state of each application.

## Settings and backups
Stored values of the two removed settings are ignored. A backup no longer writes `MacEnglishShortcut` or `ShowNotifyDesktop`. A restore accepts older backups that have them. The new switch is `MacShiftSwitchesEnglish`.

## Tests
- Either Shift alone toggles, in 中文 and in 英數.
- Shift with a letter or a symbol, with a click, or with another modifier does not toggle.
- A lost release does not lose the next tap.
- The floating window shows at each switch. The removed row does not turn it off.
- With the switch off, Shift does not switch and no window shows, for that method only.
- `flagsChanged` is requested whatever is stored.

## Limits compared with the previous build and DIME 2
- The choices "left Shift only", "right Shift only" and "only Control+Space" are gone.
- The floating window cannot be turned off alone, and Shift switching cannot be turned on without it.

## Why no test found it
The tests gave Shift events to the controller directly. No test checked which events LIME asks the application for.

## Result
Coded. The Shift, switch, floating window and backup tests pass. `testThePauseDoesNotReplaceTheCodesOfAWord` and `testAChangedSettingAppliesInTheOpenApplication` fail at the same four assertions with and without this change, on the private test database.

Not verified: typing with Shift in TextEdit and in a browser field, and the cause above in a running application. The cause was found by reading the code. The check VM could not be driven while the screen of the host Mac was locked. The package was not installed or tried.
