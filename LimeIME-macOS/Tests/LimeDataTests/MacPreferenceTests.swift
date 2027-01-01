import XCTest
@testable import LimeIME

/// Item 206, part 1: a restore raises the number of the database, also where the preferences have no suite.
final class MacPreferenceTests: XCTestCase {
    func testAReplacedDatabaseIsCountedWithoutASuite() {
        let key = "lime_db_generation"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.set(7, forKey: key)
        // Foundation gives no suite for this name, as for the name of the own process.
        DBServer().markDatabaseReplaced(suite: UserDefaults.globalDomain)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: key), 8)
    }
}
