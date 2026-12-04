import Foundation

/// Settings-driven pieces of the "email the report" feature.
public enum ReportEmail {
    /// No recipient by default: set one in Settings › Email.
    public static let defaultRecipients = ""
    /// Empty means Mail's default account.
    public static let defaultSender = ""
    public static let defaultSubjectTemplate = "Monthly report ({year}/{month})"

    /// Placeholder examples shown in the empty Settings fields.
    public static let exampleRecipients = "reports@example.com"
    public static let exampleSender = "you@example.com"

    /// Placeholders: `{year}` (2026), `{month}` (10), `{from}` / `{to}` (2026-10-01 / 2026-10-31,
    /// the last day inclusive). Year and month come from the first day of the report.
    public static func subject(template: String, from: Date, to: Date, calendar: Calendar = .current) -> String {
        let lastDay = calendar.date(byAdding: .day, value: -1, to: to).map { max($0, from) } ?? from
        func format(_ pattern: String, _ date: Date) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        return template
            .replacingOccurrences(of: "{year}", with: format("yyyy", from))
            .replacingOccurrences(of: "{month}", with: format("MM", from))
            .replacingOccurrences(of: "{from}", with: format("yyyy-MM-dd", from))
            .replacingOccurrences(of: "{to}", with: format("yyyy-MM-dd", lastDay))
    }

    /// Splits "a@example.com, b@example.org; c@example.net" into addresses.
    public static func addresses(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
