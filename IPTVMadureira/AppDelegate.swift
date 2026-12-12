import SwiftUI
import AVFoundation

@main
struct IPTVMadureiraApp: App {
    @StateObject private var library = LibraryModel()
    @StateObject private var subtitles = OpenSubtitleAccount()
    @AppStorage("darkAppearance") private var dark = true
    var body: some Scene {
        WindowGroup {
            HomeScreen(library: library)
                .environmentObject(subtitles)
                .preferredColorScheme(dark ? .dark : .light)
                .task { await library.restore() }
        }
    }
}
