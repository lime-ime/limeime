# Issue #407 — Close the iOS ZIP import destination before deleting its fixture

`SetupImControllerTest.testAsyncImportDBFileImportsZippedLimedb` passed its import, progress and lifecycle assertions while SQLite reported an in-use destination `lime.db` unlink. The trace placed metadata close before the warning. The destination `LimeDB` GRDB connection reached `close_v2` after unlink. The old test's deletion defer had no explicit close or descriptor assertion, so the warning did not fail XCTest.

The test-only correction gives this case one owned fixture directory and closes the archive source after export. It awaits the real ZIP import and progress dismissal, scopes the metadata reader, closes the destination and checks descriptor absence. It reopens the fixture and verifies `abc → 測試`, table revision 1, publication generation 1 and `PRAGMA quick_check = ok`. It closes its verification connections and checks descriptor absence again before removing the fixture directory.

The negative control omitted only the destination close. It failed on five open descriptors and retained the failed fixture. All five isolated patched runs, one traced patched run and all three tests in the companion selection passed. The checks found intact imported data and metadata, no remaining successful-run fixture files or descriptors, and no SQLite teardown diagnostics.

The fresh master companion run also reproduced early deletion in the failure-dismissal and install-lifecycle fixtures. Both now close the destination, assert that no fixture handles remain and remove the owned directory after their existing assertions.

The patch changes only `LimeIME-iOS/LimeTests/SetupImControllerTest.swift`. The application ZIP import, progress, publication and download paths remain in place. No product or package change is required. The runtime evidence came from a saved LIME 6 comparison build with private download changes. The clean-branch result is a source applicability check. See the accompanying applicability note for the available retest selection.
