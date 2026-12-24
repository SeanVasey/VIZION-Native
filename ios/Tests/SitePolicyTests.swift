import Foundation
import Testing
@testable import VIZION

struct SitePolicyTests {
    private let policy = SitePolicy(site: AuthLinks.site)

    @Test func onlyTheConfiguredOriginMayUseTheBridge() {
        #expect(policy.owns(URL(string: "https://vizion-io.vercel.app/library?id=123")))
        for other in ["http://vizion-io.vercel.app", "https://vizion-io.vercel.app:8443",
                      "https://vizion-io.vercel.app.example.com", "https://me@vizion-io.vercel.app",
                      "file:///local", "about:blank", "javascript:alert(1)"] {
            #expect(!policy.owns(URL(string: other)))
        }
    }

    @Test func exportsMustBelongToThisStudio() {
        #expect(policy.isExport(URL(string: "blob:https://vizion-io.vercel.app/123")!))
        #expect(!policy.isExport(URL(string: "blob:https://other.vercel.app/123")!))
        #expect(!policy.isExport(URL(string: "data:text/plain,test")!))
    }

    @Test func noAuthenticationURLsInExternalBrowser() {
        #expect(policy.canOpenOutside(URL(string: "https://vasey.ai")!))
        #expect(!policy.canOpenOutside(URL(string: "https://vizion-io.vercel.app/auth/confirm")!))
        #expect(!policy.canOpenOutside(URL(string: "https://\(AuthLinks.supabaseHost)/auth/v1/verify")!))
        #expect(!policy.canOpenOutside(URL(string: "https://other.supabase.co/storage/v1/object/sign/asset")!))
        #expect(policy.canOpenOutside(URL(string: "https://\(AuthLinks.supabaseHost)/storage/v1/object/sign/asset")!))
    }

    @Test func nativeEmailPasteReturnsWithoutLeavingWebKit() throws {
        let base = "https://\(AuthLinks.supabaseHost)/auth/v1/verify?type=magiclink&token=sample"
        let input = base + "&redirect_to=ai.vasey.vizion%3A%2F%2Fauth%2Fcallback"
        let verified = try #require(AuthLinks.magicLink(input))
        let items = URLComponents(url: verified, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.first(where: { $0.name == "redirect_to" })?.value == "https://vizion-io.vercel.app/auth/callback")
        #expect(AuthLinks.magicLink(input + "-spoof") == nil)
    }
}
