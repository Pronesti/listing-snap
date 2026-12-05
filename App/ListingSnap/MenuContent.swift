import SwiftUI

struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Text(status)
        Button("Check All Now") { model.checkNow(model.listings.map(\.listing)) }
            .disabled(model.listings.isEmpty)
        Button("Open ListingSnap") { model.showWindow() }
        Divider()
        if model.notificationsAreOff {
            Button("Notifications Are Off…") { model.openNotificationSettings() }
        }
        Toggle("Start at Login", isOn: $model.startsAtLogin)
        Button("Quit ListingSnap") { NSApp.terminate(nil) }
    }

    private var status: String {
        if model.checker.current != nil || !model.checker.queue.isEmpty {
            let left = model.checker.queue.count + (model.checker.current == nil ? 0 : 1)
            return "Checking, \(left) left"
        }
        guard let last = model.listings.compactMap({ $0.checks.first?.date }).max() else { return "No checks yet" }
        return "Last check: \(last.formatted(date: .abbreviated, time: .shortened))"
    }
}
