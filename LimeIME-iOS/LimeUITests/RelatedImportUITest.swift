/*
 *  **    Copyright 2026, The LimeIME Open Source Project
 *  **
 *  **    Project Url: http://github.com/lime-ime/limeime/
 *  **
 *  **    This program is free software: you can redistribute it and/or modify
 *  **    it under the terms of the GNU General Public License as published by
 *  **    the Free Software Foundation, either version 3 of the License, or
 *  **    (at your option) any later version.
 */

import XCTest

final class RelatedImportUITest: LimeUITestSupport {

    /// LIME fills the related words at every start. The import was locked as soon as there were any.
    @MainActor
    func testRelatedWordsCanBeImportedAlthoughThereAreSome() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["輸入法"].waitForExistence(timeout: 15))
        app.tabBars.buttons["輸入法"].tap()
        XCTAssertTrue(app.buttons["im_install_fab"].waitForExistence(timeout: 30))
        app.buttons["im_install_fab"].tap()

        let title = app.staticTexts["關聯字庫"].firstMatch
        XCTAssertTrue(app.staticTexts["下載 / 匯入輸入法"].firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<20 where !(title.exists && title.isHittable) { app.swipeUp() }
        title.tap()
        let importButton = app.buttons["import_related"]
        if !importButton.waitForExistence(timeout: 3) || !importButton.isHittable { app.swipeUp() }
        importButton.tap()

        let alert = app.alerts["匯入關聯字庫"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the user must know what happens to the present words")
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS '會保留'")).firstMatch.exists)
        alert.buttons["繼續"].tap()
        XCTAssertTrue(app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'取消', 'Cancel'}"))
            .firstMatch.waitForExistence(timeout: 10), "the file picker must open")
    }
}
