import Foundation

/// Restrict sign-in to this deployment and the exact flows in SignInForm.tsx.
/// Supabase and VIZION's existing route handlers still verify every credential.
enum AuthLinks {
    static let site = URL(string: "https://vizion-io.vercel.app")!
    static let supabaseHost = "mbaujnyzvdxmhkkxcqpd.supabase.co"
    static let callbackScheme = "ai.vasey.vizion"

    private static let verifyEndpoint = "https://\(supabaseHost)/auth/v1/verify"
    private static let browserCallback = "\(callbackScheme)://auth/callback"
    private static let serverCallback = site.appending(path: "auth/callback")
    private static let confirmEndpoint = site.appending(path: "auth/confirm")
    private static let emailTypes = ["magiclink", "signup", "email"]

    /// Keep the challenge created by the web client. Its corresponding verifier
    /// stays in the original WebKit data store throughout the system browser flow.
    static func authorization(_ url: URL, policy: SitePolicy = SitePolicy(site: site)) -> URL? {
        guard let query = parameters(
            url, at: policy.providerEndpoint.absoluteString,
            keys: ["provider", "redirect_to", "code_challenge", "code_challenge_method"]
        ),
            let provider = query["provider"], ["google", "github"].contains(provider),
            query["redirect_to"] == policy.site.appending(path: "auth/callback").absoluteString,
            let method = query["code_challenge_method"], method.lowercased() == "s256",
            let challenge = query["code_challenge"],
            challenge.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil
        else { return nil }

        return policy.providerEndpoint.appending(queryItems: [
            URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "redirect_to", value: browserCallback),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: method),
        ])
    }

    /// A browser redirect can retain an empty fragment. Supabase also uses
    /// an empty sb marker. Neither is a credential. Discard only these two
    /// forms, then require the exact endpoint and a single PKCE code.
    static func callback(_ url: URL, policy: SitePolicy = SitePolicy(site: site)) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              [nil, "", "sb="].contains(parts.percentEncodedFragment) else { return nil }
        parts.percentEncodedFragment = nil
        guard let clean = parts.url,
            let code = parameters(clean, at: browserCallback, keys: ["code"])?["code"],
            isCredential(code)
        else { return nil }
        return policy.site.appending(path: "auth/callback")
            .appending(queryItems: [URLQueryItem(name: "code", value: code)])
    }

    /// Failures can be repeated in both query and fragment. Never show
    /// untrusted descriptions, URLs or account data in the native alert.
    enum Failure: String {
        case request = "The sign-in request was incomplete. Reopen VIZION and try again."
        case browser = "The sign-in window couldn’t connect back to VIZION. Try again or use a magic link."
        case account = "Choose the account you already use with VIZION, or sign in with a magic link."
        case provider = "The provider declined sign-in. Try again or use a magic link."
        case reply = "VIZION couldn’t read the sign-in code. Try again or use a magic link."
    }

    static func reportedFailure(_ url: URL) -> Failure? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let fragment = parts.percentEncodedFragment.flatMap { URLComponents(string: "?" + $0) }
        let items = (parts.queryItems ?? []) + (fragment?.queryItems ?? [])
        parts.query = nil
        parts.fragment = nil
        guard parts.string == browserCallback,
              items.contains(where: { $0.name == "error" || $0.name == "error_code" }),
              items.allSatisfy({ ["error", "error_code", "error_description"].contains($0.name)
                  || ($0.name == "sb" && $0.value == "") })
        else { return nil }
        if items.contains(where: { $0.name == "error_code" && $0.value == "signup_disabled" }) {
            return .account
        }
        return .provider
    }

    static func emailReturn(_ url: URL) -> URL? {
        if let callback = callback(url) { return callback }
        guard reportedFailure(url) != nil else { return nil }
        return site.appending(path: "sign-in").appending(queryItems: [
            URLQueryItem(name: "error", value: "invalid_link")
        ])
    }

    /// Called only after the user explicitly pastes a link from a sign-in email.
    static func magicLink(_ string: String) -> URL? {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text, encodingInvalidCharacters: false) else { return nil }

        if let query = parameters(url, at: verifyEndpoint, keys: ["type", "token", "redirect_to"]),
            let kind = query["type"], emailTypes.contains(kind),
            let token = query["token"], isCredential(token),
            let target = query["redirect_to"],
            target == serverCallback.absoluteString || target == browserCallback
        {
            // When pasted in the app the HTTPS callback can complete in
            // this same web view, without a second trip to the system browser.
            guard target == browserCallback else { return url }
            return URL(string: verifyEndpoint)?.appending(queryItems: [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "type", value: kind),
                URLQueryItem(name: "redirect_to", value: serverCallback.absoluteString),
            ])
        }
        if let query = parameters(url, at: confirmEndpoint.absoluteString, keys: ["type", "token_hash"]),
            let kind = query["type"], emailTypes.contains(kind),
            let hash = query["token_hash"], isCredential(hash)
        {
            return url
        }
        if let code = parameters(url, at: serverCallback.absoluteString, keys: ["code"])?["code"],
            isCredential(code)
        {
            return url
        }
        return nil
    }

    private static func isCredential(_ value: String) -> Bool {
        value.wholeMatch(of: /[A-Za-z0-9._~-]{1,1024}/) != nil
    }

    /// Match the entire endpoint, including the absence of credentials, port
    /// and fragment. Reject duplicate or unexpected fields before forwarding.
    private static func parameters(_ url: URL, at endpoint: String, keys: Set<String>) -> [String: String]? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
            let items = parts.queryItems, items.count == keys.count
        else { return nil }
        parts.percentEncodedQuery = nil
        guard parts.string == endpoint else { return nil }

        var result = [String: String]()
        for item in items {
            guard keys.contains(item.name), let value = item.value, !value.isEmpty,
                result[item.name] == nil
            else { return nil }
            result[item.name] = value
        }
        return result
    }
}
