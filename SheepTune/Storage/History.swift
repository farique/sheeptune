import Foundation
import Observation

struct DictationRecord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var date: Date
    var rawText: String
    var finalText: String
    var appName: String?
    var appBundleID: String?
    var engine: String
    var polishModel: String?
    /// Seconds of audio captured.
    var audioDuration: TimeInterval
    /// Seconds from key release to text insertion.
    var latency: TimeInterval

    var wordCount: Int {
        finalText.split(whereSeparator: \.isWhitespace).count
    }

    var wasPolished: Bool {
        polishModel != nil && rawText != finalText
    }
}

/// Rolling log of past dictations plus lifetime word counts.
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var records: [DictationRecord] = []
    private(set) var totalWords: Int = 0

    private let fileURL: URL
    private let statsURL: URL

    init(
        fileURL: URL = AppPaths.file("history.json"),
        statsURL: URL = AppPaths.file("stats.json")
    ) {
        self.fileURL = fileURL
        self.statsURL = statsURL
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode([DictationRecord].self, from: data) {
            records = decoded
        }
        if let data = try? Data(contentsOf: statsURL),
           let decoded = try? JSONDecoder().decode(Stats.self, from: data) {
            totalWords = decoded.totalWords
        }
    }

    var wordsThisWeek: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: .now) ?? .distantPast
        return records.filter { $0.date >= cutoff }.reduce(0) { $0 + $1.wordCount }
    }

    func add(_ record: DictationRecord, limit: Int) {
        records.insert(record, at: 0)
        if records.count > limit {
            records.removeLast(records.count - limit)
        }
        totalWords += record.wordCount
        persist()
    }

    func clear() {
        records.removeAll()
        persist()
    }

    private func persist() {
        let snapshot = records
        let stats = Stats(totalWords: totalWords)
        let historyURL = fileURL
        let statsFileURL = statsURL
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: historyURL, options: .atomic)
            }
            if let data = try? encoder.encode(stats) {
                try? data.write(to: statsFileURL, options: .atomic)
            }
        }
    }

}

/// Lifetime counters, kept separate from the trimmed record list so clearing
/// history does not reset them. Declared outside `HistoryStore` so its
/// `Codable` conformance is not main-actor isolated.
nonisolated struct Stats: Codable {
    var totalWords: Int
}
