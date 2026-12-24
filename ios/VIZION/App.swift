import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var studio: StudioController? { window?.rootViewController as? StudioController }
    private var pendingDraft = false

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        #if DEBUG
        if NSClassFromString("XCTestCase") != nil ||
           ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            window.rootViewController = UIViewController()
            window.makeKeyAndVisible()
            return
        }
        #endif
        let studio = StudioController()
        window.rootViewController = studio
        window.makeKeyAndVisible()
        pendingDraft = connectionOptions.shortcutItem?.type == "ai.vasey.vizion.draft"
        #if DEBUG && targetEnvironment(simulator)
        pendingDraft = pendingDraft || ProcessInfo.processInfo.arguments.contains("-QuickDraft")
        #endif
        if let link = connectionOptions.urlContexts.first?.url { studio.openEmailCallback(link) }
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { studio?.openEmailCallback(url) }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        guard item.type == "ai.vasey.vizion.draft", let studio else {
            completionHandler(false)
            return
        }
        studio.showDraft()
        completionHandler(true)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        if pendingDraft {
            pendingDraft = false
            studio?.showDraft()
        }
    }
}
