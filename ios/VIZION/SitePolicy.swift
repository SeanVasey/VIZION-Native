import Foundation

struct SitePolicy {
    let site: URL
    // Next.js normalizes the callback origin to localhost. Start on that
    // origin so the simulator keeps the same PKCE cookie and navigation rules.
    static let fixture = URL(string: "http://localhost:3100")!

    init(site: URL) {
        #if DEBUG && targetEnvironment(simulator)
        precondition(site == AuthLinks.site || site == Self.fixture)
        #else
        precondition(site == AuthLinks.site)
        #endif
        self.site = site
    }

    func owns(_ url: URL?) -> Bool {
        guard let url, url.user == nil, url.password == nil else { return false }
        return url.scheme == site.scheme && url.host == site.host && url.port == site.port
    }

    var providerEndpoint: URL {
        #if DEBUG && targetEnvironment(simulator) && VIZION_FIXTURE
        if site == Self.fixture { return URL(string: "http://127.0.0.1:54321/auth/v1/authorize")! }
        #endif
        return URL(string: "https://\(AuthLinks.supabaseHost)/auth/v1/authorize")!
    }

    func isExport(_ url: URL) -> Bool {
        guard url.scheme == "blob", url.absoluteString.hasPrefix("blob:" + site.absoluteString + "/"),
              let inner = URL(string: String(url.absoluteString.dropFirst(5))) else { return false }
        return owns(inner)
    }

    func canOpenOutside(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil, let host = url.host, !owns(url) else { return false }
        // Only media originals may leave the app on the Supabase domain.
        if host == AuthLinks.supabaseHost {
            return url.path.hasPrefix("/storage/v1/object/sign/")
        }
        return !host.hasSuffix(".supabase.co")
    }
}
