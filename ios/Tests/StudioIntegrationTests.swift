#if targetEnvironment(simulator) && VIZION_FIXTURE
import Foundation
import Testing
import UIKit
import WebKit
@testable import VIZION

/// Opt in with xcodebuild test ... 'OTHER_SWIFT_FLAGS=$(inherited) -DVIZION_FIXTURE'
/// while the two servers in playwright.config.ts are running locally.
@MainActor
@Suite(.serialized)
struct StudioIntegrationTests {
    // Stop at the fake provider's 302, the point where the system browser
    // hands a custom-scheme URL to the app. Never follow it in URLSession.
    private final class StopAtCallback: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    @Test("The Google button returns a one-time code to the same WebKit session")
    func providerSignIn() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let studio = StudioController(site: SitePolicy.fixture)
        let web = studio.webView
        let session = URLSession(configuration: .ephemeral)
        defer {
            session.invalidateAndCancel()
            web.stopLoading()
            window.isHidden = true
            prior?.makeKeyAndVisible()
        }
        var requests = 0
        var receivedCallback = false
        studio.fixtureBrowser = { url in
            requests += 1
            try #require(url.absoluteString.hasPrefix("http://127.0.0.1:54321/auth/v1/authorize?"))
            try #require(url.query()?.contains("provider=google") == true)
            let (_, response) = try await session.data(from: url, delegate: StopAtCallback())
            let redirect = try #require(response as? HTTPURLResponse)
            try #require(redirect.statusCode == 302)
            let location = try #require(redirect.value(forHTTPHeaderField: "Location"))
            try #require(location.hasSuffix("#"))
            receivedCallback = true
            return try #require(URL(string: location))
        }
        window.rootViewController = studio
        window.makeKeyAndVisible()
        try #require(!web.configuration.websiteDataStore.isPersistent)
        try await wait(web, """
            location.pathname === '/sign-in' && document.readyState === 'complete' &&
            document.querySelector('#email') && getComputedStyle(document.querySelector('footer')).opacity === '1'
            """)
        try await wait(web, """
            (() => {
                if (document.querySelector('#password')) return true;
                [...document.querySelectorAll('button')]
                    .find(b => b.textContent.includes('Have a password'))?.click();
                return false;
            })()
            """)
        _ = try await web.evaluateJavaScript("""
            [...document.querySelectorAll('button')].find(b => b.textContent.includes('Continue with Google')).click()
            """)
        do {
            try await wait(web, "location.pathname === '/enhance' && document.querySelector('#prompt-input')")
        } catch {
            let notice = (studio.presentedViewController as? UIAlertController)?.message ?? "No native alert"
            let hasError = try await web.evaluateJavaScript("new URLSearchParams(location.search).has('error')") as? Bool
            Issue.record("Browser starts \(requests), callback received \(receivedCallback), server error \(hasError == true). \(notice)")
            throw error
        }
        #expect(requests == 1)
        #expect(studio.presentedViewController == nil)
    }

    @Test("Sign in and navigate the actual studio against the local Supabase fixture")
    func studio() async throws {
        let site = SitePolicy.fixture
        let stub = URL(string: "http://127.0.0.1:54321")!
        let session = URLSession(configuration: .ephemeral)
        let (_, response) = try await session.data(from: site.appending(path: "sign-in"))
        let http = try #require(response as? HTTPURLResponse)
        let policy = try #require(http.value(forHTTPHeaderField: "Content-Security-Policy"))
        try #require(policy.contains("connect-src 'self' http://127.0.0.1:54321 "),
                     "Start the local test build with NEXT_PUBLIC_SUPABASE_URL pointing at the stub.")

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let prior = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let studio = StudioController(site: site)
        window.rootViewController = studio
        window.makeKeyAndVisible()
        let web = studio.webView
        defer {
            web.stopLoading()
            window.isHidden = true
            prior?.makeKeyAndVisible()
        }
        try #require(!web.configuration.websiteDataStore.isPersistent)

        try await wait(web, """
            location.pathname === '/sign-in' && document.readyState === 'complete' &&
            document.querySelector('#email') && document.fonts.status === 'loaded' &&
            getComputedStyle(document.querySelector('footer')).opacity === '1'
            """)
        try await snapshot(web, "Sign in")
        // The password toggle is inert until React hydrates. Retry only that
        // toggle, never the form submission or a request for an email.
        try await wait(web, """
            (() => {
                if (document.querySelector('#password')) return true;
                [...document.querySelectorAll('button')]
                    .find(b => b.textContent.includes('Have a password'))?.click();
                return false;
            })()
            """)
        // Only the public dummy values from tests/e2e/support/auth.ts.
        _ = try await web.evaluateJavaScript("""
            (() => {
                const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
                for (const [id, value] of [['email', 'e2e@vasey.test'], ['password', 'e2e-password-1234']]) {
                    const input = document.getElementById(id);
                    set.call(input, value);
                    input.dispatchEvent(new Event('input', {bubbles: true}));
                }
                document.querySelector('#password').form.requestSubmit();
            })()
            """)
        try await wait(web, """
            location.pathname === '/enhance' && document.querySelector('#prompt-input') &&
            document.querySelector('nav[aria-label="Primary"] a[aria-current="page"][href="/enhance"]') &&
            document.querySelector('header.laser-bar .laser-panel') && document.fonts.status === 'loaded'
            """)
        let color = try await web.evaluateJavaScript("""
            getComputedStyle(document.querySelector('header.laser-bar .laser-panel')).backgroundColor
            """) as? String
        #expect(color == "rgb(199, 253, 38)")
        #expect(studio.preferredStatusBarStyle == .lightContent)
        #expect(web.safeAreaInsets.top > 0)
        #expect(web.scrollView.contentInsetAdjustmentBehavior == .never)
        try await wait(web, """
            document.querySelector('.laser-bar .laser-panel').getBoundingClientRect().top > 0 &&
            document.documentElement.scrollWidth === window.innerWidth &&
            document.querySelector('[data-composer-rail] button').getBoundingClientRect().bottom <=
              document.querySelector('nav[aria-label=Primary]').getBoundingClientRect().top + 1
            """)
        try await snapshot(web, "Enhance")
        for mode in ["Expand", "Condense", "Reformat", "Adapt", "Clarify", "Polish"] {
            let selector = "[aria-label=\"Enhancement mode\"] button[aria-label=\"\(mode)\"]"
            _ = try await web.evaluateJavaScript("document.querySelector('\(selector)').click()")
            try await wait(web, """
                document.querySelector('\(selector)').getAttribute('aria-checked') === 'true' &&
                document.querySelector('[data-mode-name]').textContent === '\(mode)'
                """)
        }

        // The roster comes from the web build, so check it in the app's own view.
        let trigger = """
            [...document.querySelectorAll('button[aria-haspopup="dialog"]')]
                .find(b => b.textContent.startsWith('Target model'))
            """
        let mistral = """
            [...document.querySelectorAll('[role="dialog"] [role="radiogroup"] section')]
                .find(s => s.querySelector('p')?.textContent === 'Mistral')
            """
        for model in ["Mistral 5 Flash", "Mistral 5 Nano"] {
            _ = try await web.evaluateJavaScript("\(trigger).click()")
            try await wait(web, """
                JSON.stringify([...(\(mistral)?.querySelectorAll('[role="radio"]') ?? [])].map(r => r.textContent)) ===
                  '["Mistral Large 4","Mistral 5 Flash","Mistral 5 Nano"]'
                """)
            _ = try await web.evaluateJavaScript("\(mistral).scrollIntoView({block: 'center'})")
            try await snapshot(web, "Model picker before \(model)")
            _ = try await web.evaluateJavaScript("""
                [...\(mistral).querySelectorAll('[role="radio"]')].find(r => r.textContent === '\(model)').click()
                """)
            try await wait(web, "!document.querySelector('[role=\"dialog\"]') && \(trigger)?.textContent.includes('\(model)')")
        }

        let inserted = await studio.insertDraft("Write a launch email. Keep it short.")
        #expect(inserted == nil)
        try await wait(web, "!document.querySelector('[data-composer-rail] button').disabled")
        let rejected = await studio.insertDraft("Never replace the active prompt.")
        #expect(rejected != nil)
        // Run the scene callbacks with real prompt text in the editor. The
        // switcher should snapshot that screen without a second logo layer.
        let delegate = SceneDelegate()
        delegate.window = window
        let lifecycle: any UISceneDelegate = delegate
        let layers = window.subviews
        lifecycle.sceneWillResignActive?(scene)
        lifecycle.sceneDidEnterBackground?(scene)
        #expect(window.subviews == layers)
        lifecycle.sceneWillEnterForeground?(scene)
        lifecycle.sceneDidBecomeActive?(scene)
        try await wait(web, "document.querySelector('#prompt-input')?.value === 'Write a launch email. Keep it short.'")
        // Same SSE shape as tests/e2e/authed.spec.ts. This hook only exists
        // in this isolated localhost web view. No provider is contacted.
        _ = try await web.evaluateJavaScript(#"""
            (() => {
                const send = window.fetch.bind(window);
                window.fetch = (input, init) => {
                    if (new URL(input.url ?? input, location.href).pathname !== '/api/enhance')
                        return send(input, init);
                    const result = {
                        output: 'Write a launch email. Keep it under 120 words.',
                        rationale: 'Set a word limit.',
                        diff: [{op:'equal', text:'Write a launch email. Keep it '},
                               {op:'removed', text:'short.'}, {op:'added', text:'under 120 words.'}],
                        modelUsed:'stub-model', tokenIn:12, tokenOut:34,
                        costUsd:0.001, usage:{todayCost:0.001,capUsd:5}
                    };
                    return Promise.resolve(new Response('data: ' + JSON.stringify({type:'done', result}) + '\n\n',
                        {headers:{'Content-Type':'text/event-stream'}}));
                };
                document.querySelector('[data-composer-rail] button').click();
            })()
            """#)
        try await wait(web, "document.querySelector('[data-result-side] .mark-added')?.textContent === 'under 120 words.'")
        try await snapshot(web, "Result")
        _ = try await web.evaluateJavaScript("""
            [...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'Original').click()
            """)
        try await wait(web, "document.querySelector('[data-result-side=original]')?.textContent === 'Write a launch email. Keep it short.'")
        _ = try await web.evaluateJavaScript("""
            [...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'Edit prompt').click()
            """)
        try await wait(web, "document.querySelector('#prompt-input')?.value === 'Write a launch email. Keep it short.'")
        try await visit("/library", in: web)
        try await wait(web, """
            document.querySelectorAll('li.scroll-row').length === 3 &&
            document.querySelector('li.scroll-row').textContent.includes('E2E prompt 1')
            """)
        try await snapshot(web, "Library")
        try await visit("/profile", in: web)
        try await wait(web, "document.querySelector('#settings-display-name')?.value === 'E2E Tester'")
        try await snapshot(web, "Settings")

        struct Routes: Decodable { let unhandled: [String] }
        let (data, _) = try await session.data(from: stub.appending(path: "__stub/unhandled"))
        let routes = try JSONDecoder().decode(Routes.self, from: data)
        #expect(routes.unhandled.isEmpty)

        // VIZION clicks a detached anchor and revokes the Blob immediately.
        // Check the actual handoff to UIKit, without choosing a recipient.
        _ = try await web.evaluateJavaScript("""
            (() => {
                const a = document.createElement('a');
                a.download = 'vizion-polish.md';
                a.href = URL.createObjectURL(new Blob(['Example'], { type:'text/markdown' }));
                a.click();
                URL.revokeObjectURL(a.href);
            })()
            """)
        let end = ContinuousClock.now + .seconds(5)
        while studio.presentedViewController == nil && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(studio.presentedViewController is UIActivityViewController)
        studio.dismiss(animated: false)
    }

    private func visit(_ path: String, in web: WKWebView) async throws {
        _ = try await web.evaluateJavaScript("document.querySelector('nav a[href=\"\(path)\"]').click()")
        try await wait(web, """
            location.pathname === '\(path)' && document.querySelector('nav a[aria-current="page"][href="\(path)"]')
            """)
    }

    private func wait(_ web: WKWebView, _ expression: String) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            if !web.isLoading, let result = try await web.evaluateJavaScript("Boolean(\(expression))") as? Bool,
                result { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw FixtureTimeout(condition: expression, path: web.url?.path)
    }

    private struct FixtureTimeout: Error {
        let condition: String
        let path: String?
    }

    private func snapshot(_ web: WKWebView, _ name: String) async throws {
        // A new DOM may still show the previous compositor frame. Let finite
        // panel transitions finish before recording visual evidence.
        _ = try await web.callAsyncJavaScript("""
            const animations = document.getAnimations().filter(a =>
                a.playState === 'running' && a.effect?.getTiming().iterations === 1);
            await Promise.allSettled(animations.map(a => a.finished));
            await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve())));
            return true;
            """, arguments: [:], in: nil, contentWorld: .page)
        let image = try await web.takeSnapshot(configuration: nil)
        let png = try #require(image.pngData())
        Attachment.record(png, named: "\(name).png")
    }
}
#endif
