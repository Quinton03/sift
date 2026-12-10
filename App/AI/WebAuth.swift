import AuthenticationServices
import SiftCore
import UIKit

/// The system browser sheet for ChatGPT sign-in. It shares Safari's cookies (not ephemeral), so a user who is
/// already signed in to ChatGPT in Safari does not type a password. The loopback listener answers the OAuth
/// callback with a redirect to com.quinton.sift://auth-done, and that ends the sheet.
@MainActor
final class WebAuth: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var anchor: UIWindow?

    /// `onEnd` runs once when the sheet closes (done redirect, cancel, or error).
    /// Returns false when there is no window to show the sheet on.
    func start(url: URL, onEnd: @escaping @MainActor () -> Void) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let window = scene?.keyWindow ?? scene?.windows.first else { return false }
        anchor = window
        let s = ASWebAuthenticationSession(url: url, callback: .customScheme(ChatGPTAuth.appScheme)) { _, _ in
            Task { @MainActor in onEnd() }
        }
        s.presentationContextProvider = self
        s.prefersEphemeralWebBrowserSession = false
        session = s
        return s.start()
    }

    func cancel() {
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // start() sets the anchor before the session starts, so it is never nil here.
        MainActor.assumeIsolated { anchor! }
    }
}
