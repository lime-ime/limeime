import Foundation
import Combine

#if os(macOS)
/// What the downloads and switches of the 輸入法 tab do. Call on the main thread.
final class MethodsModel: ObservableObject {
    @Published private(set) var installed: [String: MacTables.Installed] = [:]
    /// The table that downloads or is written now. One at a time.
    @Published private(set) var busy: String?
    @Published private(set) var downloading = false
    @Published private(set) var message: [String: String] = [:]
    private var task: URLSessionDownloadTask?
    /// The share of the download that is here.
    @Published private(set) var progress = 0.0
    private var watch: NSKeyValueObservation?

    /// A downloaded table that waits for the answer of the user.
    struct Question {
        let source: MacTables.Source
        let file: URL
        let preserveLearning: Bool
    }
    @Published private(set) var question: Question?

    typealias Write = (URL) throws -> Void
    var database: () -> URL? = { MacSettings.database() }
    var supplied: () -> URL? = { MacSettings.supplied() }
    var change: (@escaping Write, @escaping (Error?) -> Void) -> Void = { MacSettings.change($0, $1) }

    func refresh() {
        guard let live = database() else { return }
        for table in MacTables.tables {
            do { installed[table] = try MacTables.installed(table, in: live, supplied: supplied()) }
            catch { message[table] = error.localizedDescription }
        }
    }

    /// The present table stays until the whole file is here and checked.
    func download(_ source: MacTables.Source, preserveLearning: Bool) {
        guard busy == nil else { return }
        let table = source.table
        busy = table
        downloading = true
        message[table] = nil
        progress = 0
        task = MacTables.download(source) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.task = nil
                self.watch = nil
                self.downloading = false
                switch result {
                case .failure(let error):
                    self.finish(table, (error as? URLError)?.code == .cancelled ? nil : error)
                case .success(let file):
                    let next = Question(source: source, file: file, preserveLearning: preserveLearning)
                    if MacTables.replacementNeedsQuestion(file, present: self.installed[table]) { self.question = next }
                    else { self.install(next) }
                }
            }
        }
        watch = task?.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let share = progress.fractionCompleted
            DispatchQueue.main.async { self?.progress = share }
        }
    }

    private func install(_ next: Question) {
        change({ live in try MacTables.install(next.file, next.source, preserveLearning: next.preserveLearning, into: live) }) { error in
            try? FileManager.default.removeItem(at: next.file.deletingLastPathComponent())
            self.finish(next.source.table, error)
        }
    }

    /// The answer: the downloaded table takes the place of the present one.
    func replaceTable() {
        guard let next = question else { return }
        question = nil
        install(next)
    }

    /// The answer: the present table stays, and the download goes.
    func keepTable() {
        guard let next = question else { return }
        question = nil
        try? FileManager.default.removeItem(at: next.file.deletingLastPathComponent())
        finish(next.source.table, nil)
    }

    func cancel() { task?.cancel() }

    func remove(_ table: String, preserveLearning: Bool) {
        apply(table) { try MacTables.remove(table, preserveLearning: preserveLearning, from: $0) }
    }

    func setOn(_ table: String, _ on: Bool) {
        apply(table) { try MacTables.setOn(table, on, in: $0) }
    }

    /// As on the iPad, every method can be turned off, also the last one. The switch waits only for a change that runs.
    func canSwitch(_ table: String) -> Bool { busy == nil }

    private func apply(_ table: String, _ write: @escaping Write) {
        guard busy == nil else { return }
        busy = table
        message[table] = nil
        change(write) { self.finish(table, $0) }
    }

    private func finish(_ table: String, _ error: Error?) {
        busy = nil
        message[table] = error.map(MacSettings.message)
        refresh()
    }
}
#endif
