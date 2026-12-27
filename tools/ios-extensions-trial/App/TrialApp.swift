// The trial's app: starts the helper, talks to it in JSON lines and prints
// what it saw as "RESULT {json}" lines.
import SwiftUI

@main
struct TrialApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Extension trial")
                .task { await Trial().run() }
        }
    }
}
