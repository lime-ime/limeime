# Issue #405 — Close the iOS keyboard test database before deleting its fixture

`KeyboardViewControllerTest.testTypedKeysOfAnOlderListAreTheWholeInput` passed its typing assertions while SQLite reported that the fixture database, WAL or SHM had been unlinked with open handles. The test sends the tenth digit and Space back to back. Its pending candidate and input-end work can outlive the test body. The trace identified the GRDB queue, two native candidate-search connections and a next-word connection alive at deletion.

XCTest originally asserted committed text and empty composing state. Its teardown tried to delete the fixture directory without closing the database and ignored removal errors. SQLite could report the failure after the XCTest pass.

The test-only correction keeps the original key sequence, waits for learning and search ownership to drain, closes the native sessions and GRDB queue, and checks for open descriptors. The regression reopens the same fixture, compares the ordered mappings and model and learned-score rows, checks `PRAGMA quick_check` and a synthetic score of 7, closes the reader, then verifies directory and sidecar removal. The expected committed text remains `0912345678`.

The saved baseline passed its typing assertions in 10 of 10 standalone runs, and all ten reported SQLite teardown diagnostics. The negative control omitted only the explicit close and failed with a live native session and ten open descriptors. With the close restored, 10 of 10 standalone runs and all 20 tests in the companion selection passed. An additional traced candidate run passed. The patched keyboard fixture retained its mappings and scores and left no open descriptors, files or teardown warnings.

The patch changes only `LimeIME-iOS/LimeTests/KeyboardViewControllerTest.swift`. No product, package, model or schema change is required. These runtime results came from a saved development build with private import and download changes. The clean-branch result is a source applicability check. See the accompanying applicability note for the available retest selection.
