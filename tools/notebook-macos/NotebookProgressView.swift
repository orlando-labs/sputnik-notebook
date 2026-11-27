import SwiftUI

enum NotebookProgressDuration {
    static func eta(current: Double, total: Double, elapsed: UInt64, done: Bool, running: Bool) -> UInt64? {
        guard running, !done, current.isFinite, total.isFinite,
              current > 0, total > current, elapsed > 0 else { return nil }
        let remaining = (Double(elapsed) * ((total - current) / current)).rounded(.up)
        guard remaining.isFinite, remaining >= 0, remaining < Double(UInt64.max) else { return nil }
        return UInt64(remaining)
    }

    static func text(_ milliseconds: UInt64) -> String {
        if milliseconds < 60_000 {
            return "\((Double(milliseconds) / 1000).formatted(.number.precision(.fractionLength(0...1)))) s"
        }
        let seconds = milliseconds / 1000
        let clock = String(format: "%02llu:%02llu:%02llu", seconds / 3600 % 24, seconds / 60 % 60, seconds % 60)
        return seconds >= 86_400 ? "\(seconds / 86_400)d \(clock)" : clock
    }
}

/// Progress is presentation, not a committed notebook variable. Stopping never
/// paints an unfinished bar as 100%; its last count stays inspectable.
struct NotebookProgressView: View {
    let items: [NotebookProgress]
    let running: Bool
    var showETA = false

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(items) { item in
                let complete = item.done && (item.total == 0 || item.current >= item.total)
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Label(item.description.isEmpty ? "Progress" : item.description,
                              systemImage: complete ? "checkmark.circle.fill" : "waveform.path")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(complete ? "Finished" : item.done || !running ? "Stopped" : "Running")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(NotebookPalette.muted)
                    }
                    if item.total > 0 {
                        ProgressView(value: min(item.current, item.total), total: item.total)
                            .tint(complete ? NotebookPalette.success : NotebookPalette.sputnik)
                    } else if running && !item.done {
                        ProgressView().controlSize(.small)
                    }
                    HStack {
                        Text(item.total > 0 ? "\(number(item.current)) / \(number(item.total))" : number(item.current))
                        if item.total > 0 {
                            Text("· \(number(min(100, item.current / item.total * 100)))%")
                        }
                        Spacer()
                        if item.elapsed_ms > 0 {
                            let seconds = Double(item.elapsed_ms) / 1000
                            let remaining = showETA ? NotebookProgressDuration.eta(current: item.current, total: item.total,
                                elapsed: item.elapsed_ms, done: item.done, running: running) : nil
                            Text("\(NotebookProgressDuration.text(item.elapsed_ms)) · \(number(item.current / seconds))/s\(remaining.map { " · ETA \(NotebookProgressDuration.text($0))" } ?? "")")
                        }
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NotebookPalette.muted)
                    .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.description): \(number(item.current)) of \(number(item.total))")
            }
        }
        .padding(13)
        .background(NotebookPalette.sputnik.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }
}
