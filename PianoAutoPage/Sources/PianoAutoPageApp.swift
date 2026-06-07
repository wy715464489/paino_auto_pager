import SwiftUI

@main
struct PianoAutoPageApp: App {
    @StateObject private var library = ScoreLibrary()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
        }
    }
}
