import Observation
import SwiftUI
import UIKit
import HeelerCore
import HeelerDomain

@MainActor
struct GlassesStores {
    let console: ConsoleStore
    let hosts: HostStore
    let terminal: TerminalSettings
    let detailSurface: AgentDetailSurfaceSettings
    let activity: AppActivityCoordinator
    let sceneDirectory: AgentSceneDirectory
    let start: () -> Void
}

@MainActor
@Observable
final class GlassesDisplay {
    static let shared = GlassesDisplay()

    private(set) var isConnected = false
    private(set) var phoneShowsApp = false
    private(set) var session: GlassesSession?
    @ObservationIgnored private var stores: GlassesStores?
    @ObservationIgnored private var scenes: Set<ObjectIdentifier> = []

    func attach(_ stores: GlassesStores) {
        self.stores = stores
        reconcile()
    }

    func sceneDidConnect(_ scene: AnyObject) {
        scenes.insert(ObjectIdentifier(scene))
        connectionDidChange()
    }

    func sceneDidDisconnect(_ scene: AnyObject) {
        scenes.remove(ObjectIdentifier(scene))
        connectionDidChange()
    }

    func setPhoneShowsApp(_ showsApp: Bool) {
        guard isConnected, phoneShowsApp != showsApp else { return }
        withoutAnimation {
            phoneShowsApp = showsApp
            reconcile()
        }
    }

    private func connectionDidChange() {
        let connected = !scenes.isEmpty
        UIApplication.shared.isIdleTimerDisabled = connected
        guard connected != isConnected else { return }
        withoutAnimation {
            isConnected = connected
            phoneShowsApp = false
            reconcile()
        }
    }

    private func reconcile() {
        if isConnected, !phoneShowsApp, let stores {
            guard session == nil else { return }
            session = GlassesSession(stores: stores, settings: .shared)
        } else if let session {
            self.session = nil
            session.end()
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }
}

final class GlassesSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    static func configuration() -> UISceneConfiguration {
        let configuration = UISceneConfiguration(
            name: nil, sessionRole: .windowExternalDisplayNonInteractive)
        configuration.delegateClass = GlassesSceneDelegate.self
        return configuration
    }

    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions
    ) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: GlassesRootView(display: .shared, settings: .shared))
        host.safeAreaRegions = []
        host.view.backgroundColor = .black
        window.backgroundColor = .black
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        GlassesDisplay.shared.sceneDidConnect(self)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window?.isHidden = true
        window = nil
        GlassesDisplay.shared.sceneDidDisconnect(self)
    }
}

struct GlassesOffer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private var registration: AnyObject?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            guard #available(iOS 27.0, *) else { return }
            registration = registerSceneAccessory(
                .externalNonInteractive(sceneConfiguration: GlassesSceneDelegate.configuration())) as AnyObject
        }
    }
}

extension UIApplication {
    var phoneWindowScenes: [UIWindowScene] {
        connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
    }
}

extension HeelerAppModel {
    var glassesStores: GlassesStores {
        GlassesStores(
            console: console, hosts: hostStore, terminal: terminal, detailSurface: detailSurface,
            activity: activity, sceneDirectory: sceneDirectory, start: { [weak self] in self?.start() })
    }
}
