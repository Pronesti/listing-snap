import ListingSnapCore
import SwiftUI

struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Text(status)
        if let next = nextCheck { Text(next) }
        Button("Open ListingSnap") { model.showWindow() }
        Button("Check All Now") { model.checkNow(model.listings.map(\.listing)) }
            .disabled(model.listings.isEmpty)
        Divider()
        Button("Add Listing from Clipboard") { model.addFromClipboard() }
        Divider()
        Picker("Check Listings", selection: $model.schedule) {
            ForEach(CheckSchedule.allCases) { Text($0.name).tag($0) }
        }
        if model.notificationsAreOff {
            Button("Notifications Are Off…") { model.openNotificationSettings() }
        }
        Toggle("Start at Login", isOn: $model.startsAtLogin)
        Button("Quit ListingSnap") { NSApp.terminate(nil) }
    }

    private var status: String {
        if model.checksLeft > 0 { return "Checking, \(model.checksLeft) left" }
        guard let last = model.listings.compactMap({ $0.checks.first?.date }).max() else { return "No checks yet" }
        return "Last check: \(last.formatted(date: .abbreviated, time: .shortened))"
    }

    private var nextCheck: String? {
        guard !model.listings.isEmpty, let next = model.schedule.nextTime(after: Date()) else { return nil }
        let time = next.formatted(date: .omitted, time: .shortened)
        let day = Calendar.current.isDateInToday(next) ? "today" : "tomorrow"
        return "Next check: \(day) at \(time)"
    }
}
