# Issue #378: A slide on the iPad key `.` types `.` instead of `>`

## Current status

- Issue: https://github.com/lime-ime/limeime/issues/378
- State: **confirmed with real slides on two iPad simulators; repaired on a local branch; not merged and not in a release yet**
- Repair: commit `031a25ee`
- Classification: a gesture that types the wrong character. No data is lost.
- Affected releases: 6.1.28 to 6.1.38, by reading the code. The run used master `606af34e`, which has the same code for this gesture as 6.1.38. 6.1.27 does not have the fault, because its key `.` had no popup.
- Platforms: iPad. The keys of the iPhone and of Android have no character that a slide down types.
- Related: `IPAD_KEYBOARD.md` section 4.5 (slide keys), `MINI_POPUP_KB.md` (popup)
- Last reconciled: 2026-12-25

## Problem statement

An iPad key that shows two characters types the lower one with a tap and the upper one with a slide down. The key `>` over `.` types `.` for both.

## Evidence

Real touches in the LIME keyboard on simulators with iOS 27.2. A tap and a slide on every key whose tap and slide characters are both shown:

| iPad | Keyboard | Code | Keys | Slide types the upper character | Tap types the lower one |
|---|---|---|---|---|---|
| Pro 13-inch | English | before | 21 | 20, not on `.` | 21 |
| Pro 13-inch | English | repaired | 21 | 21 | 21 |
| Pro 13-inch | LIME+數字列, 許氏 in Chinese | before | 21 | 20, not on `.` | 21 |
| Pro 13-inch | LIME+數字列, 許氏 in Chinese | repaired | 21 | 21 | 21 |
| mini | English | before | 17 | 16, not on `.` | 17 |
| mini | English | repaired | 17 | 17 | 17 |

One tap and three slides on the key `.` gave `....` before and `.>>>` with the repair. A finger that slides within the first 0.4 seconds and then rests for 4 seconds also types `>`. With the repair, a long press opens the popup and types nothing.

For the Chinese run, the test set the layout of 許氏 to LIME+數字列 in the stored settings. The other Chinese keyboards were checked with the unit test below, not with real slides.

## Root cause

The key has both a slide character and a popup for the long press. It is the only iPad key with both, in 28 keyboard files: English and Chinese, large and small.

`KeyboardView.ownerTouchBehavior` gives each touch one behaviour and asks for the popup first. A popup key ignored every movement until its popup was open. `updateDualRowSlide` also refused keys with a popup. So the slide was never read, and lifting the finger typed the tap character.

Commit `869304a2` (2026-07-08, first in 6.1.28) gave the key its popup in the iPad files. Before that, no key had both. #349 and #367 did not change this.

| Keyboard files | Key `.` |
|---|---|
| English, LIME, LIME with digits or symbols, 倉頡, 大易, 許氏, 倚天 26, 華象, large and small | slide and popup: affected |
| 標準注音, 倚天 41, 行列, 輕鬆, 大易字根 | popup, no slide character: not affected |
| Every other key with a slide character, 625 in 86 files | no popup: works |

The 倉頡 keyboards with a semicolon key are made from the 倉頡 files at run time, so they had the fault too.

## Repair

- `KeyboardGesturePolicy.hasSlideCharacter` says whether a key has a slide character, with or without a popup.
- Until the popup opens, a popup key follows the slide like every other key with two characters.
- A slide of more than 24 points (16 in landscape) stops the timer of the popup. If the popup is already open, the finger chooses in it as before.
- The keyboard files do not change.

## Consequences

- A tap and a long press on the key do what they did before.
- A very slow slide, which has not moved that far after 0.4 seconds, still opens the popup.

## Why no regression test found it

- `KeyboardViewControllerTest` asked the rule for the slide only with keys that have no popup.
- No test moved a finger on the key view, and none compared all keys that show two characters with what they type.
- The tests with the real keyboard run on an iPhone, which has no such keys.

## Regression tests

| Test | Protects |
|---|---|
| `TouchLayerGestureTests/testSlideTypesTheSecondCharacterOfAKeyWithAPopup` | tap, slide, slide and back, and long press on the key `.` in four keyboards; on the iPhone a slide stays a tap |
| `TouchLayerGestureTests/testEverySecondCharacterOfTheIPadCanBeTypedWithASlide` | tap and slide on all 653 keys with a slide character in the 86 iPad files |

Both send touches to the real key view and are in the required list of the gate.

| Run on the iPad simulator | Result |
|---|---|
| Both tests with the old code | fail; the second one names the key `.` in exactly 28 files |
| `TouchLayerGestureTests`, `TouchTrackerTests`, `KeyDetectorTests`, `KeyboardViewControllerTest` with the repair | 208 passed, no failure |

## Still open

- [x] The branch compiles together with the repair of #376.
- [ ] Run the gate on the final files. The two tests ran on an iPad simulator, not yet on the iPhone simulator of the gate.
- [ ] Slide on a real iPad.
- [ ] Merge and release.
