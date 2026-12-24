import UIKit
import WebKit

/// Main-frame only. A message can request presentation, never read device data.
@MainActor
final class StudioBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var host: StudioController?
    private var lastTick = ContinuousClock.now - .seconds(1)

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
        let origin = message.frameInfo.securityOrigin
        guard let host, message.frameInfo.isMainFrame,
              message.webView === host.webView, host.policy.owns(host.webView.url),
              origin.host == host.policy.site.host, origin.protocol == host.policy.site.scheme,
              origin.port == (host.policy.site.port ?? 0),
              let body = message.body as? [String: Any], let action = body["action"] as? String
        else { replyHandler(nil, "Unavailable"); return }

        switch action {
        case "appearance":
            host.updateStatus(darkInk: body["darkInk"] as? Bool == true)
        case "tick":
            if ContinuousClock.now - lastTick > .milliseconds(55) {
                lastTick = .now
                if body["success"] as? Bool == true {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
        case "share":
            guard let text = body["text"] as? String, text.utf8.count <= 2_000_000 else {
                replyHandler(false, nil)
                return
            }
            host.sharing.share(text) { replyHandler($0, nil) }
            return
        case "magic":
            if host.webView.url?.path == "/sign-in" { host.pasteEmailLink() }
        default:
            replyHandler(nil, "Unsupported request")
            return
        }
        replyHandler(true, nil)
    }

    static func script(site: URL) -> WKUserScript {
        // site is one of two compile-time constants. No credentials or prompt
        // contents are interpolated into this script.
        let source = """
        (() => {
          if (location.origin !== '\(site.absoluteString)') return;
          const post = (action, data = {}) =>
            window.webkit.messageHandlers.vizion.postMessage({action, ...data});
          // Keep Supabase's PKCE body and cookies untouched. Change only the
          // return address of VIZION's own magic-link request so tapping the
          // email opens this installation, even after a cold start.
          if (location.origin === '\(AuthLinks.site.absoluteString)' && location.pathname === '/sign-in') {
            const send = window.fetch.bind(window);
            window.fetch = (resource, options) => {
              if (typeof resource === 'string' && options?.method === 'POST') {
                const url = new URL(resource, location.href);
                if (url.origin === 'https://\(AuthLinks.supabaseHost)' && url.pathname === '/auth/v1/otp' &&
                    url.searchParams.get('redirect_to') === location.origin + '/auth/callback') {
                  url.searchParams.set('redirect_to', '\(AuthLinks.callbackScheme)://auth/callback');
                  resource = url.href;
                }
              }
              return send(resource, options);
            };
          }
          if (!navigator.vibrate) {
            navigator.vibrate = ms => {
              if (ms !== 8 && ms !== 10) return false;
              post('tick', {success: ms === 10}).catch(() => {});
              return true;
            };
          }
          if (!navigator.share) {
            navigator.share = async ({text}) => {
              if (!navigator.userActivation.isActive || !await post('share', {text}))
                throw new DOMException('Share dismissed', 'AbortError');
            };
          }
          let previous;
          const refresh = () => {
            const darkInk = !document.querySelector('.laser-bar') &&
              getComputedStyle(document.documentElement).colorScheme === 'light';
            if (previous !== darkInk) {
              previous = darkInk;
              post('appearance', {darkInk}).catch(() => {});
            }
            if (location.pathname !== '/sign-in') return;
            const sent = document.querySelector('main [role="status"]');
            if (!sent || !sent.textContent.includes('Check your email') ||
                sent.querySelector('[data-native-paste]')) return;
            const button = document.createElement('button');
            button.type = 'button';
            button.dataset.nativePaste = '';
            button.className = 'btn-laser font-body mt-3 min-h-[44px] w-full text-sm';
            button.textContent = 'Paste sign-in link';
            button.onclick = () => post('magic');
            sent.append(button);
          };
          addEventListener('DOMContentLoaded', () => {
            refresh();
            const observer = new MutationObserver(refresh);
            observer.observe(document.documentElement,
              {subtree:true, childList:true, attributes:true, attributeFilter:['data-theme']});
            matchMedia('(prefers-color-scheme: light)').addEventListener('change', refresh);
          }, {once:true});
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
