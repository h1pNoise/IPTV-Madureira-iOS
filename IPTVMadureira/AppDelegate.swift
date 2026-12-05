import SwiftUI
import AVFoundation

@main
struct IPTVMadureiraApp: App {
    @StateObject private var library = LibraryModel()
    var body: some Scene {
        WindowGroup {
            HomeScreen(library: library)
                .preferredColorScheme(.dark)
                .task { await library.restore() }
        }
    }
}
