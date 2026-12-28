import SwiftUI
import UIKit

@main
struct UltimateApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = ServerStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.picking {
                    ProgressView("正在连接…")
                } else if let server = store.current {
                    MainScreen(server: server, store: store).id(server)
                } else {
                    ConnectScreen(store: store)
                }
            }
            // 刚打开时锁屏的窗口还没建好，先盖住第一帧
            .overlay {
                if AppLock.shared.locked { Color(.systemGroupedBackground).ignoresSafeArea() }
            }
            // 回到 App：主地址、备用地址哪个该用
            .onChange(of: phase) { _, phase in
                if phase == .active { store.recheck(returnToPrimary: true) }
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // 封面、漫画图片存在手机上，下次打开不用再从电脑取（电脑那边给了缓存时间）
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 1 << 30)
        AppLock.shared.start()
        return true
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad, Orientation.mask == .allButUpsideDown { return .all }
        return Orientation.mask
    }
}
