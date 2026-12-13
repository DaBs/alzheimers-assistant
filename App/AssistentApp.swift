import SwiftUI

@main
struct AssistentApp: App {
    @StateObject private var model = TalkViewModel()

    var body: some Scene {
        WindowGroup {
            TalkView(model: model)
                .environment(\.locale, Locale(identifier: "da_DK"))
        }
    }
}
