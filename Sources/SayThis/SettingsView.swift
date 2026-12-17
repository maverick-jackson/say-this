import SayCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SayModel
    @State private var keyInput = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("System voice (free, offline)").font(.headline)
                Picker("Voice", selection: $model.localVoiceID) {
                    Text("Automatic (best installed)").tag("")
                    ForEach(model.voices, id: \.id) { v in
                        Text(v.label).tag(v.id)
                    }
                }
                .accessibilityIdentifier("local-voice-picker")
                HStack {
                    Button("Play sample") { model.playLocalSample() }
                        .accessibilityIdentifier("local-sample-button")
                    Button("Refresh list") { model.reloadVoices() }
                }
                Text("Better voices: open System Settings > Accessibility > Spoken Content > System Voice > Manage Voices, download an Enhanced or Premium voice yourself (large download, nothing is downloaded by this app), then press Refresh list.")
                    .font(.caption).foregroundColor(.secondary)

                Divider()

                Text("Cloud voice (optional, off by default)").font(.headline)
                Text("When on, each phrase you choose to speak is sent to OpenAI over HTTPS and billed to your own OpenAI account. The voice you hear is AI-generated, not a human. Nothing is sent otherwise. Your key stays in your macOS Keychain, never in files or logs. If the cloud fails, the system voice speaks instead.")
                    .font(.caption).foregroundColor(.secondary)
                Toggle("Send spoken text to OpenAI", isOn: Binding(
                    get: { model.cloudEnabled },
                    set: { model.setCloudEnabled($0) }))
                    .accessibilityIdentifier("cloud-toggle")
                Picker("Cloud voice", selection: $model.cloudVoice) {
                    ForEach(OpenAISource.voices, id: \.id) { v in
                        Text(v.label).tag(v.id)
                    }
                }
                .accessibilityIdentifier("cloud-voice-picker")
                SecureField("OpenAI API key (paste, then Save)", text: $keyInput)
                    .accessibilityIdentifier("api-key-field")
                HStack {
                    Button("Save key to Keychain") {
                        model.saveKey(keyInput)
                        keyInput = ""
                    }
                    .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Remove key") { model.removeKey() }
                        .disabled(!model.hasKey)
                    Button("Play cloud sample") { model.playCloudSample() }
                        .disabled(!model.cloudEnabled)
                }
                Text(model.keyMessage).font(.caption).foregroundColor(.secondary)
                Text("Say This is unofficial and not affiliated with OpenAI, Skydive or Apple. Create your own key in your OpenAI dashboard, ideally a project key made only for this app.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding(16)
        }
        .frame(width: 500, height: 560)
        .onAppear { model.refreshKeyState() }
    }
}
