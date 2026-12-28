import AppKit
import SwiftUI

/// Recent dictations, mostly as a safety net for when insertion lands somewhere
/// unexpected and the user needs to recover the text.
struct HistoryView: View {
    @Environment(HistoryStore.self) private var history

    @State private var selection: DictationRecord.ID?
    @State private var showRaw = false

    var body: some View {
        HSplitView {
            list
                .frame(minWidth: 240, idealWidth: 260)
            detail
                .frame(minWidth: 280)
        }
        .frame(minWidth: 600, minHeight: 420)
    }

    private var list: some View {
        VStack(spacing: 0) {
            if history.records.isEmpty {
                ContentUnavailableView(
                    "No dictations yet",
                    systemImage: "waveform",
                    description: Text("Hold your dictation key and start talking.")
                )
            } else {
                List(history.records, selection: $selection) { record in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.finalText)
                            .lineLimit(2)
                            .font(.callout)
                        HStack(spacing: 6) {
                            Text(record.date, format: .dateTime.hour().minute().day().month())
                            if let app = record.appName {
                                Text("\u{00B7} \(app)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .tag(record.id)
                }
            }

            Divider()

            HStack {
                Text("\(history.records.count) kept")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    history.clear()
                    selection = nil
                }
                .disabled(history.records.isEmpty)
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let record = history.records.first(where: { $0.id == selection }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(showRaw ? record.rawText : record.finalText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        row("When", record.date.formatted(date: .abbreviated, time: .standard))
                        row("App", record.appName ?? "Unknown")
                        row("Engine", record.engine)
                        if let model = record.polishModel {
                            row("Cleanup", model)
                        }
                        row("Audio", String(format: "%.1fs", record.audioDuration))
                        row("Latency", String(format: "%.1fs", record.latency))
                        row("Words", "\(record.wordCount)")
                    }
                    .font(.callout)
                }
                .padding(16)
            }
            .toolbar {
                if record.wasPolished {
                    Toggle("Show raw", isOn: $showRaw)
                }
                Button("Copy") {
                    TextInserter.copyToClipboard(showRaw ? record.rawText : record.finalText)
                }
            }
        } else {
            ContentUnavailableView("Select a dictation", systemImage: "text.quote")
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}
