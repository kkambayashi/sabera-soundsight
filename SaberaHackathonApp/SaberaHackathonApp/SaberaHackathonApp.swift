import SwiftUI
import UIKit
import SaberaAppSDK
import SaberaIOSBridge

@main
struct SaberaHackathonApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        GlassesSDK.shared.setLogger { tag, msg in
            print("[SABERA:\(tag)] \(msg)")
        }
        GlassesSDK.shared.setProd(isProd: false)
        #else
        GlassesSDK.shared.setProd(isProd: true)
        #endif

        GlassesSDK.shared.setDevicePersistence(persistence: UserDefaultsDevicePersistence())
        SaberaIOS.initialize(productImage: UIImage(systemName: "eyeglasses")!)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                SaberaIOS.onAppActivated()
            }
        }
    }
}
