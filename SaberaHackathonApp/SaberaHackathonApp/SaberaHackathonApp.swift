import SwiftUI
import UIKit
import SaberaAppSDK
import SaberaIOSBridge

@main
struct SaberaHackathonApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var sabera: SaberaService
    @State private var store: AcousticHudStore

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

        let service = SaberaService()
        service.autoStartImuOnConnect = false
        _sabera = State(initialValue: service)
        _store = State(initialValue: AcousticHudStore(sabera: service))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(sabera: sabera, store: store)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                SaberaIOS.onAppActivated()
            }
        }
    }
}
