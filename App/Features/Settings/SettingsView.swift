import SwiftUI

/// Settings: the OpenAI API key (Keychain) and the summary model. No other text.
struct SettingsView: View {
    @Environment(AppState.self) private var app
    @State private var draft = ""
    @State private var savedKey: String?
    @State private var model = AISettings.model
    @State private var loaded = false
    @FocusState private var keyFocused: Bool

    var body: some View {
        ScreenScroll {
            NavRow {
                IconButton(.back, label: "Back") { if !app.path.isEmpty { app.path.removeLast() } }
            } trailing: {
                EmptyView()
            }
            Headline("Settings")

            SectionLabel("OpenAI API key")
            keySection

            LibGap()

            SectionLabel("Model")
            VStack(spacing: 0) {
                ForEach(AISettings.models) { m in
                    modelRow(m)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            savedKey = Self.nonEmpty(Keychain.read())
        }
    }

    // MARK: - API key

    @ViewBuilder private var keySection: some View {
        if let savedKey {
            FieldBox {
                Text(Self.masked(savedKey))
                    .typo(.field)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: TextStyle.field.size * 1.5, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 26)
            Cta("Delete key", kind: .secondary) {
                Keychain.delete()
                self.savedKey = nil
                draft = ""
            }
        } else {
            FieldBox {
                SecureField("", text: $draft, prompt: Text("sk-...").foregroundStyle(Theme.mute))
                    .typo(.field)
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.ink)
                    .focused($keyFocused)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .onSubmit(saveKey)
                    .frame(height: TextStyle.field.size * 1.5)
            }
            .contentShape(Rectangle())
            .onTapGesture { keyFocused = true }
            .padding(.bottom, 26)
            Cta("Save", action: saveKey)
        }
    }

    private func saveKey() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        keyFocused = false
        if Keychain.write(key) {
            savedKey = key
            draft = ""
        }
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s
    }

    /// "sk-...abcd": the first 3 and the last 4 characters only.
    private static func masked(_ key: String) -> String {
        "\(key.prefix(3))...\(key.suffix(4))"
    }

    // MARK: - Model

    private func modelRow(_ m: AISettings.Model) -> some View {
        let on = m.id == model
        return Button {
            model = m.id
            AISettings.model = m.id
        } label: {
            HStack(spacing: 14) {
                Text(m.name)
                    .typo(.rowName)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if on {
                    IconView(.check, size: 18).foregroundStyle(Theme.ink)
                }
            }
            .frame(height: 46)
        }
        .buttonStyle(PressRowStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
