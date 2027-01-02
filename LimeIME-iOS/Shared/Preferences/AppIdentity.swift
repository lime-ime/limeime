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

import Foundation

/// The names that separate this app from another LIME on the same phone. The values are in Version.xcconfig.
enum AppIdentity {
    static let id = value("LIMEAppID")
    static let group = value("LIMEAppGroup")
    static let urlScheme = value("LIMEURLScheme")
    static let tableBranch = value("LIMETableBranch")

    /// The version as the app shows it. A nightly says so before the number. Its build sets LIMENightly in
    /// Info.plist; the version fields stay numbers.
    static func shownVersion(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        return info?["LIMENightly"] as? Bool == true ? "(nightly build) " + version : version
    }

    /// There is no default. With the values of another LIME, the app would use the data of that LIME.
    private static func value(_ key: String) -> String {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else {
            fatalError("Info.plist has no \(key)")
        }
        return value
    }
}
