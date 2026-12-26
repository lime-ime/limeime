/*
 *
 *  *
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 *  *
 *  **    This program is distributed in the hope that it will be useful,
 *  **    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  **    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  **    GNU General Public License for more details.
 *  *
 *  **    You should have received a copy of the GNU General Public License
 *  **    along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *  *
 *
 */

// EngineLatencyBenchmark.swift
// LimeTests — unit-test target (host: LimeIME.app)
//
// Benchmarks the SearchServer/LimeDB candidate-generation engine directly
// without involving the keyboard UI or XCUITest. This sidesteps the iOS 26
// simulator EXC_GUARD crash that prevents XCUITest-based profiling
// (see docs/IOS_PROFILING.md §10).
//
// Results appear in Xcode's test navigator with baseline tracking.
// Additionally, every getMappingByCode call emits os_signpost intervals
// under the same subsystem/category as Profiling.swift so that a run
// under xctrace captures them identically to a live-keyboard trace.
//
// To capture a trace (simulator or device):
//
//   xcrun xctrace record --template 'Time Profiler' \
//     --output bench.trace --target-stdout - \
//     --launch -- xcodebuild test \
//       -project LimeIME-iOS/LimeIME.xcodeproj \
//       -scheme LimeIME \
//       -destination 'platform=iOS Simulator,id=<UDID>' \
//       -only-testing:LimeTests/EngineLatencyBenchmark \
//       test-without-building
//
// Then export signposts:
//
//   xcrun xctrace export --input bench.trace \
//     --xpath "/trace-toc/run/data/table[@schema='os-signpost']" \
//     --output bench-signposts.xml
//
// Simulator limitation: SRCROOT env is set by Xcode for simulator tests
// (the test process is a native macOS binary), allowing direct access to
// IM archive files in the source tree. This benchmark does NOT run on
// physical devices via standard `xcodebuild test` unless the IM archives
// are embedded as bundle resources.

import XCTest
import os.signpost
@testable import LimeIME

final class EngineLatencyBenchmark: XCTestCase {

    // Same subsystem/category as Profiling.swift so profile_keyboard.py's
    // xctrace xpath query captures both sources together.
    private static let log = OSLog(
        subsystem: "tw.jeremy.limeime.keyboard",
        category: "PointsOfInterest"
    )

    // Representative input codes per IM.
    // These are the raw keystroke strings passed to SearchServer.getMappingByCode()
    // — the same values KeyboardViewController sends after composing key presses.
    //
    // Cangjie: a=日 b=月 c=金 d=木 e=水 (standard cangjie root codes)
    private static let cangjieStrokes: [String] = ["a", "ab", "abd", "d", "di", "b", "bg", "c", "ce", "e"]
    // Array30: codes are 1-3 ascii characters from the array keyboard layout
    private static let arrayStrokes: [String]   = ["c", "cp", "cpu", "w", "wp", "wpu", "g", "g.", "g.;", "f"]
    // Phonetic: standard bopomofo key codes (ㄅ=1 ㄆ=q ㄇ=a ㄈ=z ...)
    private static let phoneticStrokes: [String] = ["su3", "hk3", "cl3", "ej3", "gj4", "ji4", "dk4", "ru4", "su4", "bm"]
    // Dayi: 1-4 character codes using digits, letters, and punctuation
    // (e.g. q=石部首, q2i=硃, q3q=硯, q5.=砡)
    private static let dayiStrokes: [String]     = ["q", "q2", "q2i", "q3", "q3q", "q5", "q5.", "1", "1a", "2"]

    // Paths to IM archive files in the repo's Database/ folder.
    // Uses #file (compile-time source path) to navigate up to the repo root.
    // This works on iOS simulator (the test process is a native macOS binary
    // with full filesystem access) but NOT on physical devices.
    // #file: …/LimeIME-iOS/LimeTests/EngineLatencyBenchmark.swift
    //         → up 2 dirs → LimeIME-iOS/ → up 1 → repo root → Database/
    private static let dbDir: URL = URL(fileURLWithPath: #file)
        .deletingLastPathComponent()  // LimeTests/
        .deletingLastPathComponent()  // LimeIME-iOS/
        .deletingLastPathComponent()  // repo root
        .appendingPathComponent("Database")

    // Shared state per test method.
    private var tempURL: URL!
    private var limeDB: LimeDB!
    private var server: SearchServer!

    // MARK: - Setup / Teardown

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        // Each test method allocates its own fresh DB so table imports don't interfere.
        tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bench-\(UUID().uuidString).db")
    }

    override func tearDownWithError() throws {
        server = nil
        limeDB = nil
        try? FileManager.default.removeItem(at: tempURL)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: tempURL.path + "-wal"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: tempURL.path + "-shm"))
        try super.tearDownWithError()
    }

    // Create a LimeDB+SearchServer pair seeded with a real IM archive.
    // `imFile`: file name inside Database/ (e.g. "cj.zip", "phonetic.zip")
    // `tableName`: IM table to import and query (e.g. "cj", "phonetic")
    private func makeServer(imFile: String, tableName: String) throws -> SearchServer {
        let srcPath = Self.dbDir.appendingPathComponent(imFile).path
        guard FileManager.default.fileExists(atPath: srcPath) else {
            throw XCTSkip("IM database not found at \(srcPath) — only runs on iOS simulator, not physical device")
        }
        limeDB = try LimeDB(path: tempURL.path)
        let dbServer = DBServer(_testDatasource: limeDB)
        dbServer.importZippedDb(sourceDbFile: URL(fileURLWithPath: srcPath), tableName: tableName)
        let ss = SearchServer(db: limeDB)
        ss.setTableName(tableName, hasNumberMapping: false, hasSymbolMapping: false)
        ss.initialCache()
        return ss
    }

    // MARK: - The search

    func testBenchmarkCangjie() throws { try benchmark("cj", Self.cangjieStrokes) }
    func testBenchmarkArray() throws { try benchmark("array", Self.arrayStrokes) }
    func testBenchmarkPhonetic() throws { try benchmark("phonetic", Self.phoneticStrokes) }
    func testBenchmarkDayi() throws { try benchmark("dayi", Self.dayiStrokes) }

    /// The lists of all codes, on the thread of the keyboard's search. The first pass is not measured: it opens lime-core.
    private func benchmark(_ table: String, _ codes: [String]) throws {
        try XCTSkipUnless(SuppliedDatabase.hasModel, "only for a build with the language model")
        let server = try makeServer(imFile: "\(table).zip", tableName: table)
        self.server = server
        func run() {
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInteractive).async { // `sync` would stay on the main thread.
                for code in codes {
                    let id = OSSignpostID(log: Self.log)
                    os_signpost(.begin, log: Self.log, name: "Search", signpostID: id, "%{public}s:%{public}s", table, code)
                    _ = server.getMappingByCode(code)
                    os_signpost(.end, log: Self.log, name: "Search", signpostID: id)
                }
                done.signal()
            }
            done.wait()
        }
        run()
        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], block: run)
    }
}
