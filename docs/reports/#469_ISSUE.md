# #469 macOS: ␣ is shown beside the first candidate although Space takes the highlighted one

## Steps
大易, 智慧選字, with 車車 picked once before: type `6`, Space, `6`, Space, Down.

## Actual
The highlight is on 車車 and Space takes 車車, but ␣ is beside the first entry, 車門.

## Expected
␣ does not tell the user that Space takes an entry that Space does not take.

## Cause
The candidate window treated ␣ as the label of the first place, because Space is the first 大易 selection key. Space takes the highlighted entry, or turns the page.

## DIME on Windows
Space takes the highlighted candidate, or turns the page where 以空白鍵換頁 applies. The first 大易 selection key is drawn as a blank.

## Fix
- ␣ is on the highlighted entry. The first entry keeps it while it is highlighted. Other highlighted entries show ␣ and their own selection key, for example `␣'`.
- Where Space turns the page, no entry shows ␣.
- Key handling, highlight, learning, order and lime-core are unchanged.
- Files: `CandidateView.swift` (labels), `Document.swift` and `Keyboard.swift` (`Page.spaceTakes` tells the window whether Space pages).

## Limits compared with the previous build and DIME 2
No function is removed. The appearance differs: the first entry is blank when it is not highlighted (as DIME 2), and 大易 columns are a little wider to make room for ␣ beside a key. DIME 2 shows no ␣.

## Test
`SpaceKeyTests.testTheSpaceMarkIsOnTheWordThatSpaceTakes` checks the labels before and after the highlight moves, and in a list where Space turns the page. It passes. Only this test was run.

It was run on a copy of the committed source with this fix, and a private `lime.db` with the 大易 table added, because the supplied `lime.db` has no input tables (#457). The change was not checked in the installed app.

## Why no test found it
The Space tests check which word Space takes, and the window tests check size and controls. No test checked the label of a candidate.
