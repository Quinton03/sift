import SwiftUI
import SiftCore

/// Settings: Sign in with ChatGPT (first choice), the OpenAI API key (Keychain), the summary model, and the
/// iCloud sync state. No other text.
struct SettingsView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var draft = ""
    @State private var savedKey: String?
    @State private var model = AISettings.model
    @State private var chatModel = AISettings.chatGPTModel
    @State private var loaded = false
    @FocusState private var keyFocused: Bool
    private var account: ChatGPTAccount { ChatGPTAccount.shared }

    var body: some View {
        ScreenScroll {
            NavRow {
                // iPad split layout: Settings fills the detail column; there is nothing to go back to.
                if !app.isSplit {
                    IconButton(.back, label: "Back") { app.goBack() }
                }
            } trailing: {
                EmptyView()
            }
            Headline("Settings")

            SectionLabel("ChatGPT")
            chatGPTSection

            LibGap()

            SectionLabel("OpenAI API key")
            keySection

            LibGap()

            SectionLabel("Model")
            VStack(spacing: 0) {
                if usesChatGPT {
                    ForEach(chatModels) { m in
                        modelRow(name: m.name, on: m.slug == account.summaryModel) {
                            chatModel = m.slug
                            AISettings.chatGPTModel = m.slug
                        }
                    }
                } else {
                    ForEach(AISettings.models) { m in
                        modelRow(name: m.name, on: m.id == model) {
                            model = m.id
                            AISettings.model = m.id
                        }
                    }
                }
            }

            LibGap()

            SectionLabel("Sync")
            syncRow
        }
        .onAppear {
            if account.status == .signedIn { Task { await account.loadModels() } }
            guard !loaded else { return }
            loaded = true
            savedKey = Self.nonEmpty(Keychain.read())
        }
    }

    // MARK: - ChatGPT

    private var usesChatGPT: Bool {
        account.status == .signedIn || account.status == .expired
    }

    @ViewBuilder private var chatGPTSection: some View {
        let status = account.status
        VStack(alignment: .leading, spacing: 0) {
            if status == .none {
                Cta("Continue with ChatGPT") { signIn(account.lastRegistration) }
                if account.lastRegistration != nil {
                    Color.clear.frame(height: 10)
                    Cta("Use another account", kind: .secondary) { signIn(nil) }
                }
            } else {
                FieldBox {
                    Text(account.email ?? "ChatGPT")
                        .typo(.field)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, minHeight: TextStyle.field.size * 1.5, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chatgpt-email")
                .padding(.bottom, 26)
                switch status {
                case .planOff:
                    Cta("Turn on ChatGPT plan") { signIn(account.activeRegistration, consent: true) }
                    Color.clear.frame(height: 10)
                case .expired:
                    Cta("Sign in again") { signIn(account.activeRegistration) }
                    Color.clear.frame(height: 10)
                case .signedIn:
                    Cta("Manage usage", kind: .secondary) { openURL(ChatGPTAuth.usageURL) }
                    Color.clear.frame(height: 10)
                case .none:
                    EmptyView()
                }
                Cta("Sign out", kind: .secondary) { Task { await account.signOut() } }
            }
            if let notice = account.notice, !notice.isEmpty {
                EmptyLine(notice).padding(.top, 10).accessibilityIdentifier("chatgpt-notice")
            }
        }
        .disabled(account.working)
        .opacity(account.working ? 0.5 : 1)
    }

    private func signIn(_ registration: ChatGPTAccount.Registration?, consent: Bool = false) {
        Task { await account.signIn(to: registration, consent: consent) }
    }

    /// The account's list; before it loads, the current pick alone.
    private var chatModels: [ModelCatalog.Entry] {
        _ = chatModel
        if !account.models.isEmpty { return account.models }
        let slug = account.summaryModel
        return [ModelCatalog.Entry(slug: slug, name: AISettings.models.first { $0.id == slug }?.name ?? slug)]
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

    // MARK: - Sync

    /// "iCloud" and Off / On / Syncing / Error (SyncStatus). Read only.
    private var syncRow: some View {
        HStack(spacing: 14) {
            Text("iCloud")
                .typo(.rowName)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(SyncStatus.shared.state.rawValue)
                .typo(.rowName)
                .foregroundStyle(Theme.ink2)
        }
        .frame(height: 46)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("icloud-status")
    }

    // MARK: - Model

    private func modelRow(name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(name)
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
