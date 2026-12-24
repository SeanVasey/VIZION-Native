import AuthenticationServices
import SafariServices
import SwiftUI
import WebKit

@MainActor
final class StudioController: UIViewController, WKNavigationDelegate {
    let policy: SitePolicy
    let webView: WKWebView
    lazy var sharing = Sharing(presenter: self)
    private let bridge = StudioBridge()
    private var session: ASWebAuthenticationSession?
    private var anchor: AuthenticationAnchor?
    #if DEBUG && targetEnvironment(simulator) && VIZION_FIXTURE
    var fixtureBrowser: ((URL) async throws -> URL)?
    #endif
    private var verificationURL: URL?
    private var overlay: UIViewController?
    private var darkInk = false
    private var pendingEmail: URL?

    init(site: URL = AuthLinks.site) {
        policy = SitePolicy(site: site)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = site == AuthLinks.site ? .default() : .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.applicationNameForUserAgent = "VIZION-iPhone"
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "vizion")
        config.userContentController.addUserScript(StudioBridge.script(site: site))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
        bridge.host = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(named: "LaunchBackground")
        webView.frame = view.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        // The studio already uses viewport-fit=cover and owns both safe insets.
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.underPageBackgroundColor = view.backgroundColor
        view.addSubview(webView)
        start()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        overlay == nil && darkInk ? .darkContent : .lightContent
    }

    func updateStatus(darkInk: Bool) {
        self.darkInk = darkInk
        setNeedsStatusBarAppearanceUpdate()
    }

    private func start() {
        showCover(failed: false)
        webView.load(URLRequest(url: policy.site.appending(path: "enhance"), timeoutInterval: 30))
    }

    private func showCover(failed: Bool) {
        hideCover()
        let cover = UIHostingController(rootView: StudioCover(
            failed: failed,
            retry: { [weak self] in self?.start() },
            draft: { [weak self] in self?.showDraft() }
        ))
        addChild(cover)
        cover.view.backgroundColor = view.backgroundColor
        cover.view.frame = view.bounds
        cover.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(cover.view)
        cover.didMove(toParent: self)
        overlay = cover
        webView.accessibilityElementsHidden = true
        setNeedsStatusBarAppearanceUpdate()
    }

    private func hideCover() {
        overlay?.willMove(toParent: nil)
        overlay?.view.removeFromSuperview()
        overlay?.removeFromParent()
        overlay = nil
        webView.accessibilityElementsHidden = false
        setNeedsStatusBarAppearanceUpdate()
    }

    func showDraft() {
        guard presentedViewController == nil, session == nil else { return }
        let draft = QuickDraft { [weak self] text in
            guard let self else { return "Reopen VIZION to use this draft." }
            return await self.insertDraft(text)
        }
        let controller = UIHostingController(rootView: draft)
        controller.sheetPresentationController?.prefersGrabberVisible = true
        present(controller, animated: true)
    }

    // Insert only on explicit request, into an empty editor. No prompt in the
    // request URL, no automatic submission, no replacement of existing work.
    func insertDraft(_ text: String) async -> String? {
        let unavailable = "Open Enhance with an empty prompt, then reopen Quick Draft from the Home Screen."
        guard policy.owns(webView.url), webView.url?.path == "/enhance", !webView.isLoading,
              text.utf16.count <= QuickDraftStore.limit else { return unavailable }
        let script = """
        if (location.origin !== originURL || location.pathname !== '/enhance') return false;
        const field = document.getElementById('prompt-input');
        if (!field || field.disabled || field.value.length || document.querySelector('[aria-modal="true"]') ||
            !document.querySelector('[aria-label="Try a template"]'))
          return false;
        const value = draft.replace(/\\r\\n?/g, '\\n');
        Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(field, value);
        field.dispatchEvent(new Event('input', { bubbles: true }));
        // The native setter alone doesn't guarantee React handled the event.
        await new Promise(resolve => setTimeout(resolve, 80));
        return field.value === value && field.isConnected &&
          !document.querySelector('[aria-label="Try a template"]') &&
          !!document.querySelector('[data-composer-tools]');
        """
        let result = try? await webView.callAsyncJavaScript(
            script, arguments: ["draft": text, "originURL": policy.site.absoluteString],
            in: nil, contentWorld: .page
        )
        return (result as? Bool) == true ? nil : unavailable
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.shouldPerformDownload, action.sourceFrame.isMainFrame,
           policy.owns(webView.url), policy.isExport(url) { return .download }
        guard action.targetFrame?.isMainFrame != false else { return .cancel }
        if policy.owns(url) {
            if action.targetFrame == nil {
                if action.navigationType == .linkActivated { webView.load(action.request) }
                return .cancel
            }
            return .allow
        }
        if url == verificationURL {
            verificationURL = nil
            return .allow
        }
        guard action.sourceFrame.isMainFrame, policy.owns(webView.url) else { return .cancel }
        if url.host == policy.providerEndpoint.host, url.path == policy.providerEndpoint.path,
           webView.url?.path == "/sign-in" {
            if let request = AuthLinks.authorization(url, policy: policy) {
                authenticate(request)
            } else {
                resetSignIn(.request)
            }
        } else if action.navigationType == .linkActivated, policy.canOpenOutside(url),
                  presentedViewController == nil {
            present(SFSafariViewController(url: url), animated: true)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction,
                 didBecome download: WKDownload) {
        sharing.accept(download)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        guard policy.owns(response.response.url),
              let http = response.response as? HTTPURLResponse, http.statusCode < 400,
              response.canShowMIMEType else {
            showCover(failed: true)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        hideCover()
        if let url = pendingEmail {
            pendingEmail = nil
            if webView.url?.path == "/sign-in" { webView.load(URLRequest(url: url)) }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) { handleFailure(error) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: Error) { handleFailure(error) }

    private func handleFailure(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return } // policy cancellation
        showCover(failed: true)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showCover(failed: true)
    }

    // The provider runs in the system session. Only its short-lived code goes
    // back to VIZION, which performs the normal server-side PKCE exchange.
    private func authenticate(_ url: URL) {
        guard session == nil, let window = view.window else { return }
        #if DEBUG && targetEnvironment(simulator) && VIZION_FIXTURE
        if policy.site == SitePolicy.fixture, let fixtureBrowser {
            Task { finishSignIn(try? await fixtureBrowser(url)) }
            return
        }
        #endif
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme(AuthLinks.callbackScheme)) {
            [weak self] callback, error in
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            Task { @MainActor in
                guard let self else { return }
                self.session = nil
                self.anchor = nil
                if cancelled { self.resetSignIn(nil) }
                else { self.finishSignIn(callback) }
            }
        }
        anchor = AuthenticationAnchor(window: window)
        session.presentationContextProvider = anchor
        self.session = session
        if !session.start() {
            self.session = nil
            anchor = nil
            resetSignIn(.browser)
        }
    }

    private func finishSignIn(_ callback: URL?) {
        guard let callback else { return resetSignIn(.browser) }
        guard let target = AuthLinks.callback(callback, policy: policy) else {
            return resetSignIn(AuthLinks.reportedFailure(callback) ?? .reply)
        }
        webView.load(URLRequest(url: target))
    }

    private func resetSignIn(_ failure: AuthLinks.Failure?) {
        // The web form disables itself when leaving for OAuth.
        webView.load(URLRequest(url: policy.site.appending(path: "sign-in")))
        if let failure { alert("Sign-in didn’t finish", failure.rawValue) }
    }

    func openEmailCallback(_ link: URL) {
        guard session == nil, let url = AuthLinks.emailReturn(link) else { return }
        if webView.isLoading || webView.url == nil {
            pendingEmail = url
        } else if policy.owns(webView.url), webView.url?.path == "/sign-in" {
            webView.load(URLRequest(url: url))
        }
    }

    func pasteEmailLink() {
        guard presentedViewController == nil else { return }
        let prompt = UIAlertController(title: "Sign in to VIZION",
            message: "Copy the link from your VIZION email and paste it here.", preferredStyle: .alert)
        prompt.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = "Sign-in link"
            field.keyboardType = .URL
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        prompt.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        prompt.addAction(UIAlertAction(title: "Continue", style: .default) { [weak self, weak prompt] _ in
            guard let self else { return }
            guard let link = AuthLinks.magicLink(prompt?.textFields?.first?.text ?? "") else {
                self.alert("Check the link", "Paste the full sign-in link from the latest VIZION email.")
                return
            }
            if !self.policy.owns(link) { self.verificationURL = link }
            self.webView.load(URLRequest(url: link))
        })
        present(prompt, animated: true)
    }

    private func alert(_ title: String, _ text: String) {
        let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

private final class AuthenticationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: UIWindow
    init(window: UIWindow) { self.window = window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
}

private struct StudioCover: View {
    let failed: Bool
    let retry: () -> Void
    let draft: () -> Void
    var body: some View {
        ZStack {
            Color("LaunchBackground").ignoresSafeArea()
            VStack(spacing: 22) {
                Image("LaunchMark").accessibilityHidden(true)
                if failed {
                    Text("Can’t reach VIZION").font(.title2.bold())
                    Text("Check your connection or write a draft on this iPhone.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Try again", action: retry).buttonStyle(.borderedProminent)
                        .tint(Color(red: 199/255, green: 253/255, blue: 38/255)).foregroundStyle(.black)
                    Button("Quick Draft", action: draft).buttonStyle(.bordered)
                } else {
                    ProgressView().accessibilityLabel("Opening VIZION")
                }
            }
            .padding(32)
        }
        .environment(\.colorScheme, .dark)
    }
}
