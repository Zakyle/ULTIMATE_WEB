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
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 封面、漫画图片存在手机上，下次打开不用再从电脑取（电脑那边给了缓存时间）
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 1 << 30)
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad, Orientation.mask == .allButUpsideDown { return .all }
        return Orientation.mask
    }
}
