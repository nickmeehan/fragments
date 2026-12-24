import SwiftUI

struct SettingsView: View {
    @AppStorage(Prefs.fragmentsDir) private var fragmentsDir = Prefs.Default.fragmentsDir
    @AppStorage(Prefs.dictateStartHotKey) private var dictateStartHotKey = Prefs.Default.dictateStartHotKey
    @AppStorage(Prefs.listHotKey) private var listHotKey = Prefs.Default.listHotKey
    @AppStorage(Prefs.quietStartHotKey) private var quietStartHotKey = Prefs.Default.quietStartHotKey
    @AppStorage(Prefs.shareUsage) private var shareUsage = true

    private static let whatUsageShares: LocalizedStringKey = """
        Share how often you use Fragments and report any crashes. All events are listed in our \
        [privacy policy](https://nickmeehan.github.io/fragments/privacy/) and you can confirm with the \
        [source code](https://github.com/nickmeehan/fragments/blob/main/FragmentsCore/Sources/FragmentsCore/Usage.swift).
        """

    var body: some View {
        Form {
            Section("Fragments") {
                TextField("Folder", text: $fragmentsDir)
            }
            Section("Hotkeys") {
                TextField("New fragment with dictation", text: $dictateStartHotKey)
                TextField("New fragment without dictation", text: $quietStartHotKey)
                TextField("Fragments list", text: $listHotKey)
                Text("Modifiers: cmd, shift, option, control. Keys: letters, digits, space, f1–f12.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Dictation") {
                Text("Pick the tool that starts as a fragment opens, or none, with ⌘, in the fragments list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Usage") {
                Toggle("Share anonymous usage", isOn: $shareUsage)
                Text(SettingsView.whatUsageShares).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { NSApp.activate() }
    }
}
