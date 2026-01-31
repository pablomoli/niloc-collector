import SwiftUI

@main
struct NilocCollectorApp: App {
    @StateObject private var store = ProjectStore()
    @StateObject private var arManager = ARSessionManager()
    @StateObject private var imuRecorder = IMURecorder()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store, arManager: arManager, imuRecorder: imuRecorder)
                .onAppear { store.loadAll() }
        }
    }
}
