import UIKit

/// Minimal client app for LDQPHostUITest. It is compiled by scripts/ldqp_gate.py, is not part
/// of any Xcode target, and never ships.
@main final class Host: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = HostScene.self
        return configuration
    }
}

final class HostScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let field = UITextField()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        field.frame = CGRect(x: 20, y: 140, width: window.bounds.width - 40, height: 60)
        field.borderStyle = .roundedRect
        field.font = .systemFont(ofSize: 26)
        field.autocorrectionType = .no
        field.accessibilityIdentifier = "ldqp_field"
        let done = UIButton(type: .system)
        done.frame = CGRect(x: 20, y: 80, width: 160, height: 44)
        done.setTitle("End input", for: .normal)
        done.accessibilityIdentifier = "ldqp_end"
        done.addTarget(self, action: #selector(endInput), for: .touchUpInside)
        controller.view.addSubview(field)
        controller.view.addSubview(done)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        field.becomeFirstResponder()
    }

    @objc private func endInput() { field.resignFirstResponder() }
}
