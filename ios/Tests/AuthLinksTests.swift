import Foundation
import Testing
@testable import VIZION

struct AuthLinksTests {
    private let project = "https://mbaujnyzvdxmhkkxcqpd.supabase.co/auth/v1"
    private let site = "https://vizion-io.vercel.app"
    private let redirect = "https%3A%2F%2Fvizion-io.vercel.app%2Fauth%2Fcallback"
    private let challenge = "abcdefghijklmnopqrstuvwxyz0123456789ABC_-XY"

    private var request: String {
        "\(project)/authorize?provider=google&redirect_to=\(redirect)"
            + "&code_challenge=\(challenge)&code_challenge_method=s256"
    }

    @Test(arguments: ["google", "github"])
    func preservesWebKitChallengeAndRewritesOnlyTheReturnAddress(provider: String) throws {
        let source = try #require(URL(string: request.replacingOccurrences(of: "google", with: provider)))
        let url = try #require(AuthLinks.authorization(source))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.scheme == "https")
        #expect(parts.host == "mbaujnyzvdxmhkkxcqpd.supabase.co")
        #expect(parts.path == "/auth/v1/authorize")
        #expect(parts.queryItems == [
            URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "redirect_to", value: "ai.vasey.vizion://auth/callback"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ])
    }

    @Test func rejectsUnexpectedAuthorizationRequests() throws {
        for invalid in [
            request.replacingOccurrences(of: project, with: "https://other.supabase.co/auth/v1"),
            request.replacingOccurrences(of: "authorize", with: "verify"),
            request.replacingOccurrences(of: "google", with: "another-provider"),
            request.replacingOccurrences(of: redirect, with: "https://example.org/auth/callback"),
            request.replacingOccurrences(of: challenge, with: "short"),
            request.replacingOccurrences(of: "s256", with: "plain"),
            request.replacingOccurrences(of: "&code_challenge_method=s256", with: ""),
            request + "&redirect_to=https://example.org",
            request + "&skip_http_redirect=true",
            request + "#fragment",
        ] {
            let url = try #require(URL(string: invalid))
            #expect(AuthLinks.authorization(url) == nil)
        }
    }

    @Test(arguments: ["", "#", "#sb="])
    func returnsOnlyTheCodeToTheWebSession(suffix: String) throws {
        let url = try #require(URL(string: "ai.vasey.vizion://auth/callback?code=sample-code_1" + suffix))
        #expect(AuthLinks.callback(url)?.absoluteString == "\(site)/auth/callback?code=sample-code_1")
    }

    @Test func rejectsSpoofedOrAmbiguousCallbacks() throws {
        let callback = "ai.vasey.vizion://auth/callback"
        for invalid in [
            "other://auth/callback?code=a",
            "ai.vasey.vizion://auth.example.org/callback?code=a",
            "ai.vasey.vizion://user@auth/callback?code=a",
            "ai.vasey.vizion://auth:443/callback?code=a",
            "\(callback)/extra?code=a",
            "\(callback)?code=",
            "\(callback)?code=a&code=b",
            "\(callback)?code=a&error=denied",
            "\(callback)?code=a%26next%3Db",
            "\(callback)?code=a#access_token=x",
            "\(callback)?code=a#sb=&access_token=x",
            "\(callback)?code=a#code=b",
            "\(callback)?code=a#error=access_denied",
            "\(callback)?code=a#other",
            "\(callback)?code=a&code=b#",
            "\(callback)#access_token=x",
        ] {
            let url = try #require(URL(string: invalid))
            #expect(AuthLinks.callback(url) == nil)
        }
    }

    @Test func providerFailuresUseOnlyFixedCopy() throws {
        let base = "ai.vasey.vizion://auth/callback"
        let denied = "?error=access_denied&error_description=private#sb=&error=access_denied"
        let url = try #require(URL(string: base + denied))
        #expect(AuthLinks.reportedFailure(url) == .provider)
        #expect(AuthLinks.callback(url) == nil)
        let signup = try #require(URL(string: base + "#error_code=signup_disabled&sb="))
        #expect(AuthLinks.reportedFailure(signup) == .account)
        for unsafe in [base + "?code=a#error=denied", base + "?error=bad#sb=other",
                       "other://auth/callback" + denied] {
            let link = try #require(URL(string: unsafe))
            #expect(AuthLinks.reportedFailure(link) == nil)
        }
    }

    @Test func expiredEmailReturnsShowOnlyTheSitesGenericError() throws {
        let base = "ai.vasey.vizion://auth/callback"
        for suffix in ["?error=access_denied", "#error_code=otp_expired&error_description=untrusted",
                       "?error=access_denied#error_code=otp_expired&sb="] {
            let url = try #require(URL(string: base + suffix))
            #expect(AuthLinks.emailReturn(url)?.absoluteString == "\(site)/sign-in?error=invalid_link")
        }
        for link in [base + "?code=a&error=bad", base + "#access_token=x",
                     "ai.vasey.vizion://wrong/callback?error=bad"] {
            let url = try #require(URL(string: link))
            #expect(AuthLinks.emailReturn(url) == nil)
        }
    }

    @Test func acceptsSignInEmailsForTheConfiguredProject() {
        for link in [
            "\(project)/verify?token=pkce_sample&type=magiclink&redirect_to=\(redirect)",
            "\(project)/verify?type=signup&token=sample&redirect_to=\(site)/auth/callback",
            "\(site)/auth/confirm?token_hash=sample&type=email",
            "\(site)/auth/callback?code=sample",
        ] {
            #expect(AuthLinks.magicLink(" \(link)\n")?.absoluteString == link)
        }
    }

    @Test func rejectsUntrustedLinksAndUnrelatedAccountActions() {
        let verify = "\(project)/verify?type=magiclink&token=sample"
        for invalid in [
            verify,
            verify + "&redirect_to=https://example.org",
            verify + "&redirect_to=\(redirect)%3Fnext%3Dother",
            verify + "&redirect_to=\(redirect)&redirect_to=\(redirect)",
            "https://other.supabase.co/auth/v1/verify?type=email&token=sample&redirect_to=\(redirect)",
            "http://vizion-io.vercel.app/auth/callback?code=sample",
            "\(site)@example.org/auth/callback?code=sample",
            "\(site)/auth/confirm?token_hash=sample&type=email_change",
            "\(site)/auth/confirm?token_hash=sample&type=recovery",
            "\(site)/auth/confirm?token_hash=sample&type=email&next=/profile",
            "\(site)/auth/callback?code=a&code=b",
            "\(site)/auth/callback?code=%0D%0A",
            "ai.vasey.vizion://auth/callback?code=sample",
        ] {
            #expect(AuthLinks.magicLink(invalid) == nil)
        }
    }
}
