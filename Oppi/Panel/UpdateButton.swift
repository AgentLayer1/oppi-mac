import SwiftUI

/// The new version, beside the gear: a ring while it downloads, then the button that installs it.
struct UpdateButton: View {
    private static let glow = LinearGradient(
        colors: [Color(red: 0.71, green: 0.34, blue: 0.66), Color(red: 0.47, green: 0.25, blue: 0.94)],
        startPoint: .leading, endPoint: .trailing
    )

    let updates: Updates

    var body: some View {
        Group {
            switch updates.state {
            case let .downloading(version, done):
                ring(done ?? 0)
                    .help("Downloading Oppi \(version)")
                    .accessibilityLabel("Downloading Oppi \(version)")
            case let .ready(version):
                Button(action: updates.install) {
                    Label("Update", systemImage: "sparkles")
                        .labelStyle(.titleAndIcon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Self.glow, in: .capsule)
                        .contentShape(.capsule)
                }
                .fixedSize()
                .help("Oppi \(version) is ready. Click to install it and reopen.")
                .accessibilityLabel("Install Oppi \(version) and reopen")
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            case .installing:
                ProgressView().controlSize(.small).help("Installing")
            case .idle, .checking, .current, .failed:
                EmptyView()
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.35), value: updates.state)
    }

    private func ring(_ done: Double) -> some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(done, 0.04))
                .stroke(Self.glow, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "arrow.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
        }
        .frame(width: 16, height: 16)
        .padding(.horizontal, 4)
    }
}
