import Foundation

/// Server dates become lowercase words using the caller's clock and local calendar.
enum LastRead {
    static func words(from date: Date?, now: Date, calendar: Calendar) -> String? {
        guard let date else { return nil }
        let elapsed = max(0, now.timeIntervalSince(date))
        guard elapsed >= 60 else { return "last read just now" }
        if calendar.isDate(date, inSameDayAs: now) {
            if elapsed < 3600 {
                return "last read \(Int(elapsed / 60)) min ago"
            }
            return "last read \(Int(elapsed / 3600)) h ago"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "last read yesterday"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE d MMM"
        return "last read " + formatter.string(from: date).lowercased()
    }
}
