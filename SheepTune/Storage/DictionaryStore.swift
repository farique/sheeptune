import Foundation
import Observation

/// A term the user wants spelled a particular way, optionally with the
/// misheard variants that should be corrected into it.
struct DictionaryTerm: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var term: String
    /// Phrases the transcriber tends to produce instead of `term`.
    var soundsLike: [String] = []

    var soundsLikeText: String {
        soundsLike.joined(separator: ", ")
    }
}

/// The personal dictionary. Terms are fed to the polish prompt and applied as a
/// literal fallback pass so they hold even when polishing is off.
@Observable
final class DictionaryStore {
    static let shared = DictionaryStore()

    private(set) var terms: [DictionaryTerm] = []

    private let fileURL: URL

    init(fileURL: URL = AppPaths.file("dictionary.json")) {
        self.fileURL = fileURL
        terms = Self.load(from: fileURL)
    }

    func add(term: String, soundsLike: [String] = []) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard !terms.contains(where: { $0.term.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        terms.append(DictionaryTerm(term: trimmed, soundsLike: Self.normalize(soundsLike)))
        persist()
    }

    func update(_ term: DictionaryTerm) {
        guard let index = terms.firstIndex(where: { $0.id == term.id }) else { return }
        var updated = term
        updated.soundsLike = Self.normalize(term.soundsLike)
        terms[index] = updated
        persist()
    }

    func remove(ids: Set<UUID>) {
        terms.removeAll { ids.contains($0.id) }
        persist()
    }

    /// Applies the `soundsLike` substitutions to `text`, matching on word
    /// boundaries and case-insensitively.
    func applySubstitutions(to text: String) -> String {
        var result = text
        for entry in terms {
            for variant in entry.soundsLike where !variant.isEmpty {
                let pattern = "\\b\(NSRegularExpression.escapedPattern(for: variant))\\b"
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
                result = regex.stringByReplacingMatches(
                    in: result,
                    range: NSRange(result.startIndex..., in: result),
                    withTemplate: NSRegularExpression.escapedTemplate(for: entry.term)
                )
            }
        }
        return result
    }

    private static func normalize(_ variants: [String]) -> [String] {
        variants
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func load(from url: URL) -> [DictionaryTerm] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([DictionaryTerm].self, from: data)) ?? []
    }

    private func persist() {
        let snapshot = terms
        let url = fileURL
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            guard let data = try? encoder.encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Locations SheepTune writes to inside Application Support.
enum AppPaths {
    nonisolated static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        let directory = base.appending(path: "SheepTune", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    nonisolated static func file(_ name: String) -> URL {
        supportDirectory.appending(path: name)
    }
}
