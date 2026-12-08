import SwiftData
import SwiftUI

@main
struct StreamlyApp: App {
    private let modelContainer = PersistenceController.makeContainer()
    private let environment = AppEnvironment.live

    var body: some Scene {
        WindowGroup {
            RootView(environment: environment)
                .frame(minWidth: 900, minHeight: 560)
        }
        .modelContainer(modelContainer)
    }
}
