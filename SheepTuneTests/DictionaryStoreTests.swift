import Foundation
import Testing

@testable import SheepTune

@MainActor
struct DictionaryStoreTests {
    private func makeStore() -> DictionaryStore {
        let url = URL.temporaryDirectory.appending(path: "sheeptune-dictionary-\(UUID().uuidString).json")
        return DictionaryStore(fileURL: url)
    }

    @Test func addsTrimmedTermsAndIgnoresDuplicates() {
        let store = makeStore()

        store.add(term: "  SheepTune  ")
        store.add(term: "sheeptune")
        store.add(term: "   ")

        #expect(store.terms.map(\.term) == ["SheepTune"])
    }

    @Test func substitutesSoundsLikeVariants() {
        let store = makeStore()
        store.add(term: "SheepTune", soundsLike: ["sheep tune", "cheap tune"])

        let result = store.applySubstitutions(to: "I opened cheap tune and then sheep tune again.")

        #expect(result == "I opened SheepTune and then SheepTune again.")
    }

    @Test func matchesOnWordBoundariesOnly() {
        let store = makeStore()
        store.add(term: "Kubernetes", soundsLike: ["k8"])

        #expect(store.applySubstitutions(to: "use k8 here") == "use Kubernetes here")
        #expect(store.applySubstitutions(to: "use k8s here") == "use k8s here")
    }

    @Test func leavesTextAloneWhenThereAreNoVariants() {
        let store = makeStore()
        store.add(term: "Farique")

        #expect(store.applySubstitutions(to: "hello farique") == "hello farique")
    }

    @Test func treatsSpecialCharactersInVariantsAsLiterals() {
        let store = makeStore()
        store.add(term: "C++", soundsLike: ["see plus plus"])

        #expect(store.applySubstitutions(to: "I write see plus plus") == "I write C++")
    }

    @Test func removesSelectedTermsAndDropsEmptyVariants() {
        let store = makeStore()
        store.add(term: "One", soundsLike: ["won", "  ", ""])
        store.add(term: "Two")

        #expect(store.terms.first?.soundsLike == ["won"])

        let id = try! #require(store.terms.first?.id)
        store.remove(ids: [id])

        #expect(store.terms.map(\.term) == ["Two"])
    }
}

@MainActor
struct HistoryStoreTests {
    private func makeStore() -> HistoryStore {
        let suffix = UUID().uuidString
        return HistoryStore(
            fileURL: URL.temporaryDirectory.appending(path: "sheeptune-history-\(suffix).json"),
            statsURL: URL.temporaryDirectory.appending(path: "sheeptune-stats-\(suffix).json")
        )
    }

    private func record(_ text: String, daysAgo: Int = 0) -> DictationRecord {
        DictationRecord(
            date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!,
            rawText: text,
            finalText: text,
            appName: "Slack",
            appBundleID: "com.tinyspeck.slackmacgap",
            engine: "whisperkit",
            polishModel: nil,
            audioDuration: 2,
            latency: 1
        )
    }

    @Test func keepsNewestFirstAndTrimsToTheLimit() {
        let store = makeStore()

        store.add(record("one"), limit: 2)
        store.add(record("two"), limit: 2)
        store.add(record("three"), limit: 2)

        #expect(store.records.map(\.finalText) == ["three", "two"])
    }

    @Test func totalWordsSurvivesTrimming() {
        let store = makeStore()

        store.add(record("a b c"), limit: 1)
        store.add(record("d e"), limit: 1)

        #expect(store.records.count == 1)
        #expect(store.totalWords == 5)
    }

    @Test func weeklyCountIgnoresOlderDictations() {
        let store = makeStore()

        store.add(record("recent words here", daysAgo: 1), limit: 100)
        store.add(record("old words", daysAgo: 30), limit: 100)

        #expect(store.wordsThisWeek == 3)
    }

    @Test func clearingKeepsTheLifetimeTotal() {
        let store = makeStore()
        store.add(record("a b"), limit: 100)

        store.clear()

        #expect(store.records.isEmpty)
        #expect(store.totalWords == 2)
    }
}
