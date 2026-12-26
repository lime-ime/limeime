import Foundation
import CLime

public enum Database {
    public enum Failure: Error { case version, open }

    public static func prepare(seed: URL, directory: URL) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("lime.db")
        if !manager.fileExists(atPath: file.path) {
            let temporary = directory.appendingPathComponent(UUID().uuidString)
            defer { try? manager.removeItem(at: temporary) }
            try manager.copyItem(at: seed, to: temporary)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            if renamex_np(temporary.path, file.path, UInt32(RENAME_EXCL)) != 0 {
                let error = errno
                if error != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
            }
        }
        return file
    }

    static func checkVersion() throws {
        guard lime_core_version() == LIME_CORE_VERSION, lime_sqlite_version(nil).code == LIME_OK
        else { throw Failure.version }
    }

}

extension String {
    func withUTF8View<T>(_ body: (LimeUtf8) -> T) -> T {
        withCString { body(LimeUtf8(data: $0, size: utf8.count)) }
    }

    func withText<T>(_ body: (LimeDeskText) -> T) -> T {
        Array(utf16).withUnsafeBufferPointer { body(LimeDeskText(data: $0.baseAddress, size: $0.count)) }
    }
}

extension LimeDeskText {
    var string: String { String(decoding: UnsafeBufferPointer(start: data, count: size), as: UTF16.self) }
}

/// Call each model on one thread. Visitors must copy the borrowed strings before returning.
public final class Model {
    let handle: OpaquePointer

    let readOnly: Bool
    let file: URL

    public init(file: URL, readOnly: Bool = false) throws {
        self.file = file
        self.readOnly = readOnly
        try Database.checkVersion()
        guard let opened = file.path.withText({ lime_model_open($0, LimeDeskText(), readOnly ? 1 : 0, 0) })
        else { throw Database.Failure.open }
        handle = opened
    }

    deinit { lime_model_close(handle) }

    public var availableInputMethods: [InputMethod] {
        let hasDayi = InputMethod.dayi.rawValue.withText { name in
            var source = LimeDeskTableSource(name: name, order: Int32(LimeDeskTableOrderTable), supplied: 0)
            return lime_model_table_rows(handle, &source, 1, Int32(LimeDeskTableSearchExact),
                                         LimeDeskText(), nil, nil) == LimeDeskTableStateComplete
        }
        return InputMethod.allCases.filter { $0 != .dayi || hasDayi }
    }

    func info(_ table: String, _ key: String) -> String? {
        var value: String?
        let result = table.withText { source in
            key.withText { name in
                withUnsafeMutablePointer(to: &value) { output in
                    lime_model_table_info(handle, source, name, { context, text in
                        context!.assumingMemoryBound(to: String?.self).pointee = text.string
                    }, output)
                }
            }
        }
        return result == 1 ? value : nil
    }

    private func collect(codes: Bool, _ call: (LimeDeskTableVisit, UnsafeMutableRawPointer) -> Int32) -> [String] {
        var result: [String] = []
        let word: LimeDeskTableVisit = { context, row in
            context!.assumingMemoryBound(to: [String].self).pointee.append(row!.pointee.word.string)
            return 1
        }
        let code: LimeDeskTableVisit = { context, row in
            context!.assumingMemoryBound(to: [String].self).pointee.append(row!.pointee.code.string)
            return 1
        }
        let status = withUnsafeMutablePointer(to: &result) { call(codes ? code : word, $0) }
        return status == LimeDeskTableStateComplete ? result : []
    }

    func words(_ table: String, _ code: String, reverse: Bool = false) -> [String] {
        let search = reverse ? LimeDeskTableSearchWord :
            (code.contains("*") || code.contains("?") ? LimeDeskTableSearchPattern : LimeDeskTableSearchExact)
        return table.withText { name in
            var source = LimeDeskTableSource(name: name, order: Int32(LimeDeskTableOrderTable), supplied: 0)
            return code.withText { text in
                collect(codes: reverse) { lime_model_table_rows(handle, &source, 1, Int32(search), text, $0, $1) }
            }
        }
    }

    func array(_ code: String, mode: Int = LimeDeskArrayConvert, extensions: Int = 0) -> [String] {
        code.withText { text in
            collect(codes: mode == LimeDeskArrayWord || mode == LimeDeskArraySpecialWord) {
                lime_model_array_rows(handle, Int32(mode), Int32(extensions), text, $0, $1)
            }
        }
    }
}

/// This handle has its own read connection to the same database. Requests
/// run on a serial background queue and carry the document revision.
public final class NextWords {
    private let handle: OpaquePointer
    private let queue = DispatchQueue(label: "org.limeime.LIME.next", qos: .userInitiated)

    public init(file: URL) throws {
        try Database.checkVersion()
        var result: OpaquePointer?
        guard file.path.withUTF8View({ lime_next_open($0, &result) }).code == LIME_OK,
              let opened = result else { throw Database.Failure.open }
        handle = opened
    }

    deinit { lime_next_close(handle) }

    func words(_ text: String, last: Int) -> [String] {
        var result: [String] = []
        let status = text.withUTF8View { before in
            withUnsafeMutablePointer(to: &result) { output in
                lime_next_words(handle, before, Int32(last), nil, 0, 100, { context, words, count in
                    context!.assumingMemoryBound(to: [String].self).pointee =
                        UnsafeBufferPointer(start: words, count: count).map {
                            String(decoding: UnsafeRawBufferPointer(start: $0.text.data, count: $0.text.size), as: UTF8.self)
                        }
                }, output)
            }
        }
        return status.code == LIME_OK ? result : []
    }

    public func request(_ text: String, last: Int, completion: @escaping ([String]) -> Void) {
        queue.async { [self] in
            let result = words(text, last: last)
            DispatchQueue.main.async { completion(result) }
        }
    }
}
