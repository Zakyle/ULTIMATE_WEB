import SwiftUI
import UIKit

@main
struct UltimateApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = ServerStore()

    var body: some Scene {
        WindowGroup {
            if let server = store.current {
                MainScreen(server: server, store: store).id(server)
            } else {
                ConnectScreen(store: store)
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad, Orientation.mask == .allButUpsideDown { return .all }
        return Orientation.mask
    }
}
