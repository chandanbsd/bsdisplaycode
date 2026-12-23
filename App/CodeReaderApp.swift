import SwiftUI

@main
struct CodeReaderApp: App {
    @State private var services = ReaderServices()

    var body: some Scene {
        WindowGroup {
            ReaderScreen(services: services)
        }
    }
}
