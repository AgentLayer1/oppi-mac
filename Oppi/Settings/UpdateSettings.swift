import SwiftUI

/// Oppi's version, whether there is a newer one, and whether to look for one every day.
struct UpdateSettings: View {
    @Bindable var updates: Updates

    var body: some View {
        Section {
            LabeledContent {
                control
            } label: {
                Text("Oppi \(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                Text(line).foregroundStyle(isFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Toggle("Update automatically", isOn: $updates.isAutomatic)
        } footer: {
            Text("Looks on GitHub once a day and downloads a new version. It installs when you click Update, or quit Oppi.")
        }
    }

    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }

    @ViewBuilder
    private var control: some View {
        switch updates.state {
        case .idle, .current, .failed:
            Button("Check for Updates", action: updates.check)
        case .checking, .installing:
            ProgressView().controlSize(.small)
        case let .downloading(_, done):
            ProgressView(value: done).frame(width: 120)
        case .ready:
            Button("Update and Reopen", action: updates.install).buttonStyle(.borderedProminent)
        }
    }

    private var isFailed: Bool {
        if case .failed = updates.state { true } else { false }
    }

    private var line: String {
        switch updates.state {
        case .idle: updates.lastCheck.map { "Last checked \($0.formatted(.relative(presentation: .named)))" } ?? "Not checked yet"
        case .checking: "Checking…"
        case .current: "You have the newest version"
        case let .downloading(version, _): "Downloading \(version)"
        case let .ready(version): "\(version) is ready"
        case .installing: "Installing…"
        case let .failed(why): why
        }
    }
}
