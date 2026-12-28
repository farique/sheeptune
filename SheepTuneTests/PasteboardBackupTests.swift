import AppKit
import Testing

@testable import SheepTune

/// Uses a private pasteboard so the tests never disturb the real clipboard.
@MainActor
struct PasteboardBackupTests {
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("SheepTuneTests-\(UUID().uuidString)"))
    }

    @Test func restoresPlainText() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        pasteboard.setString("original", forType: .string)

        let backup = PasteboardBackup(capturing: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString("dictated text", forType: .string)
        #expect(pasteboard.string(forType: .string) == "dictated text")

        backup.restore(to: pasteboard)

        #expect(pasteboard.string(forType: .string) == "original")
    }

    @Test func restoresEveryRepresentationOfAnItem() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("plain", forType: .string)
        item.setData(Data("<b>rich</b>".utf8), forType: .html)
        pasteboard.writeObjects([item])

        let backup = PasteboardBackup(capturing: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString("dictated text", forType: .string)
        backup.restore(to: pasteboard)

        #expect(pasteboard.string(forType: .string) == "plain")
        #expect(pasteboard.data(forType: .html) == Data("<b>rich</b>".utf8))
    }

    @Test func restoresMultipleItems() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        let first = NSPasteboardItem()
        first.setString("one", forType: .string)
        let second = NSPasteboardItem()
        second.setString("two", forType: .string)
        pasteboard.writeObjects([first, second])

        let backup = PasteboardBackup(capturing: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString("dictated text", forType: .string)
        backup.restore(to: pasteboard)

        #expect(pasteboard.pasteboardItems?.count == 2)
        #expect(pasteboard.pasteboardItems?.compactMap { $0.string(forType: .string) } == ["one", "two"])
    }

    @Test func anEmptyClipboardStaysEmpty() {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()

        let backup = PasteboardBackup(capturing: pasteboard)
        #expect(backup.isEmpty)

        pasteboard.clearContents()
        pasteboard.setString("dictated text", forType: .string)
        backup.restore(to: pasteboard)

        #expect(pasteboard.string(forType: .string) == nil)
    }
}
