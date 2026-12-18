import SwiftUI

struct SayView: View {
    @ObservedObject var model: SayModel
    var openSettings: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Say this")
                .font(.headline)
                .accessibilityHidden(true)

            HStack {
                TextField("Type or paste, then press Return", text: $model.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit { model.submit() }
                    .accessibilityLabel("Say this")
                    .accessibilityIdentifier("say-this-input")
                Button("Speak") { model.submit() }
                    .accessibilityLabel("Speak")
                    .accessibilityHint("Speaks the text in the box, same as pressing Return")
                    .accessibilityIdentifier("speak-button")
            }

            HStack {
                Toggle("Preview mode", isOn: $model.preview)
                    .accessibilityLabel("Preview mode")
                    .accessibilityIdentifier("preview-toggle")
                Toggle("Mute", isOn: $model.muted)
                    .accessibilityLabel("Mute")
                    .accessibilityIdentifier("mute-toggle")
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Spacer()
                Button("Stop") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .tint(.red)
                    .accessibilityLabel("Stop")
                    .accessibilityHint("Stops speaking now and drops queued phrases")
                    .accessibilityIdentifier("stop-button")
            }

            HStack {
                Button("Voice settings") { openSettings() }
                    .accessibilityIdentifier("voice-settings-button")
                Spacer()
            }

            Text(statusLine)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("status")
        }
        .padding(12)
        .frame(width: 400)
        .onAppear { focused = true }
        .onReceive(model.$focusTick) { _ in focused = true }
    }

    private var statusLine: String {
        var parts: [String] = []
        if model.muted { parts.append("Muted") }
        else if model.speaking { parts.append("Speaking") }
        else { parts.append("Idle") }
        parts.append(model.cloudEnabled ? "Voice: OpenAI cloud (AI-generated)" : "Voice: built-in (offline)")
        parts.append(model.preview ? "Preview on" : "Return to speak")
        if let ms = model.lastLatencyMs { parts.append("First speech \(ms) ms") }
        if let n = model.notice { parts.append(n) }
        return parts.joined(separator: " | ")
    }
}
