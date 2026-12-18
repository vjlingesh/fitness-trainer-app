import Combine
import SwiftUI

/// Counts down the rest between sets. Starts itself whenever a set is logged.
@MainActor
final class RestTimer: ObservableObject {
    @Published private(set) var remaining = 0
    @Published private(set) var isRunning = false

    var length = 90
    private var ticker: AnyCancellable?

    func start(_ seconds: Int? = nil) {
        remaining = seconds ?? length
        isRunning = true
        ticker = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        isRunning = false
        remaining = 0
    }

    func add(_ seconds: Int) {
        remaining = max(0, remaining + seconds)
    }

    private func tick() {
        guard remaining > 0 else {
            stop()
            return
        }
        remaining -= 1
    }
}

/// Floating rest clock. Big enough to read from the floor between sets.
struct RestTimerBar: View {
    @ObservedObject var timer: RestTimer

    var body: some View {
        HStack(spacing: Theme.Space.lg) {
            Text(format(timer.remaining))
                .font(Theme.figure(30, weight: .semibold))
                .foregroundStyle(timer.remaining <= 10 ? Theme.ink : Theme.inkMuted)
                .contentTransition(.numericText(countsDown: true))
                .animation(.easeOut(duration: 0.15), value: timer.remaining)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.inert)
                    Capsule()
                        .fill(timer.remaining <= 10 ? Theme.done : Theme.inkMuted)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 3)

            // Both targets are 44pt from their own frame rather than from the bar's padding.
            // The glyphs are 13pt: left to their intrinsic size the tap regions were about
            // 13x13 and 30x16, and this is the one control in the app used mid-set with a
            // shaking hand. The bar's own vertical padding drops to `xs` to compensate, so
            // the bar's overall height is unchanged — the 44 moved into the buttons, it was
            // not added on top.
            Button { timer.add(30) } label: {
                Text("+30")
                    .font(Theme.figure(13, weight: .bold))
                    .foregroundStyle(Theme.inkMuted)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add 30 seconds")

            Button { timer.stop() } label: {
                Image(systemName: "xmark")
                    .font(Theme.text(.detail, weight: .bold))
                    .foregroundStyle(Theme.inkFaint)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop rest timer")
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.xs)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
        )
        .padding(.horizontal, Theme.Space.lg)
        .padding(.bottom, Theme.Space.sm)
    }

    private var fraction: Double {
        guard timer.length > 0 else { return 0 }
        return min(max(Double(timer.remaining) / Double(timer.length), 0), 1)
    }

    private func format(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
