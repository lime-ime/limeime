# macOS: setup guide at the end of the first installation

## Decision
No standalone settings app for now. The installer opens LIME.app, so its window shows before LIME is added to macOS and guides the setup.

## Behaviour
| Case | Window |
|---|---|
| First installation, LIME not added | 設定 page with the guide |
| Update, LIME added | none |
| Nobody signed in | none; the installation succeeds |
| The user opens LIME.app later | 設定 page, as before |

- `postinstall` starts LIME without `--background`. The app decides from the input source list, as it does at every start.
- `postinstall` does not open a LIME that already runs: that is a reopen, which always shows the window.
- The guide is the existing 設定 page: 1 add, 2 select, 3 download or import. The first step that is not done is marked 下一步.
- The iPhone and iPad page is unchanged.

## Checks
`SetupGuideTests`: the installer script with stand-in commands; window at start and reopen; pictures of the guide's states (`SETUP_RENDER=<folder>`).
A real first installation and update on a virtual machine are still to be done (the test Mac was locked). So is this one: after a first installation, close the window without adding LIME, log out and in, and see if Spotlight finds LIME.app and if opening it shows the guide. macOS does not start LIME before it is added.

## Limits
- A macOS start of LIME between the script's check and its `open` would show the window after an update.
- If macOS ends and restarts LIME while it is not added, the window shows again.
