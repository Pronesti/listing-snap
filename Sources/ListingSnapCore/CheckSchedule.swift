import Foundation

/// When listings are checked automatically.
public enum CheckSchedule: String, CaseIterable, Identifiable {
    case dailyAt6, dailyAt9, twiceDailyAt9, manual

    public var id: Self { self }

    public var name: String {
        switch self {
        case .dailyAt6: return "Every Day at 6 AM"
        case .dailyAt9: return "Every Day at 9 AM"
        case .twiceDailyAt9: return "Twice a Day, at 9 AM and 9 PM"
        case .manual: return "Only When I Check Manually"
        }
    }

    /// Hours of the day the checks are due.
    var hours: [Int] {
        switch self {
        case .dailyAt6: return [6]
        case .dailyAt9: return [9]
        case .twiceDailyAt9: return [9, 21]
        case .manual: return []
        }
    }

    /// The latest scheduled time at or before `now`.
    func previousTime(before now: Date, calendar: Calendar) -> Date? {
        times(around: now, calendar: calendar).last { $0 <= now }
    }

    /// The first scheduled time after `now`.
    public func nextTime(after now: Date, calendar: Calendar = .current) -> Date? {
        times(around: now, calendar: calendar).first { $0 > now }
    }

    /// Scheduled times from yesterday to tomorrow, in order.
    private func times(around now: Date, calendar: Calendar) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return [-1, 0, 1].flatMap { offset -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            return hours.compactMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day) }
        }
    }
}
