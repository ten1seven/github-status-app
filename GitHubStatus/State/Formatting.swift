import Foundation

enum Formatting {
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static let isoNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// GitHub bills by UTC calendar month.
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func parseISO(_ string: String?) -> Date? {
        guard let string else { return nil }
        return isoNoFraction.date(from: string) ?? iso.date(from: string)
    }

    static func relativeString(_ date: Date) -> String {
        if abs(date.timeIntervalSinceNow) < 60 { return "just now" }
        return relative.localizedString(for: date, relativeTo: Date())
    }

    /// "3m" style age for dense rows.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        if seconds < 86_400 { return "\(seconds / 3_600)h" }
        if seconds < 30 * 86_400 { return "\(seconds / 86_400)d" }
        return shortDate(date)
    }

    static func currency(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// Compact count: 1,234 → "1.2K".
    static func count(_ value: Double) -> String {
        value < 1_000 ? String(Int(value.rounded())) : value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    static func percent(_ fraction: Double) -> String {
        let value = fraction * 100
        if value > 0 && value < 1 { return "<1%" }
        return "\(Int(value.rounded()))%"
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "1m 32s", "45s", "1h 3m".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3_600, m = (total % 3_600) / 60, s = total % 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s)s" }
        return "\(s)s"
    }

    /// UTC calendar month containing `date`, which GitHub's metered billing follows.
    static func billingMonth(containing date: Date = Date()) -> (start: Date, end: Date) {
        let start = utc.date(from: utc.dateComponents([.year, .month], from: date))!
        let end = utc.date(byAdding: .month, value: 1, to: start)!
        return (start, end)
    }

    static func monthName(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide)
        style.timeZone = utc.timeZone
        return date.formatted(style)
    }

    /// "4 days", "5 hr", "40 min".
    static func countdown(to date: Date, from now: Date = Date()) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        let days = seconds / 86_400, hours = (seconds % 86_400) / 3_600, minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days) day\(days == 1 ? "" : "s")" }
        if hours > 0 { return "\(hours) hr" }
        return "\(max(1, minutes)) min"
    }
}
