import Foundation
import os

/// Thread-safe cache of `DateFormatter` and `ISO8601DateFormatter` instances so
/// hot paths (JSON decoding, list row rendering, week strips) never re-allocate
/// expensive ICU formatters on every call.
public enum CookieDateFormatters {
    private struct Key: Hashable, Sendable {
        let format: String
        let localeID: String
        let timeZoneID: String
        let calendarID: Calendar.Identifier
    }

    private final class Storage: @unchecked Sendable {
        var dateFormatters: [Key: DateFormatter] = [:]
        let isoFractional: ISO8601DateFormatter
        let isoPlain: ISO8601DateFormatter
        let isoOutput: ISO8601DateFormatter

        init() {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.isoFractional = fractional

            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            self.isoPlain = plain

            let output = ISO8601DateFormatter()
            output.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            output.timeZone = TimeZone(secondsFromGMT: 0)
            self.isoOutput = output
        }
    }

    private static let lock = OSAllocatedUnfairLock(initialState: Storage())

    public static func parseISO8601(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock { storage in
            if let date = storage.isoFractional.date(from: trimmed) {
                return date
            }
            return storage.isoPlain.date(from: trimmed)
        }
    }

    public static func formatISO8601(_ date: Date) -> String {
        lock.withLock { storage in
            storage.isoOutput.string(from: date)
        }
    }

    public static func format(
        _ date: Date,
        dateFormat: String,
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_GB")
    ) -> String {
        let key = Key(
            format: dateFormat,
            localeID: locale.identifier,
            timeZoneID: calendar.timeZone.identifier,
            calendarID: calendar.identifier
        )
        return lock.withLock { storage in
            if let existing = storage.dateFormatters[key] {
                return existing.string(from: date)
            }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = dateFormat
            if storage.dateFormatters.count > 48 {
                storage.dateFormatters.removeAll(keepingCapacity: true)
            }
            storage.dateFormatters[key] = formatter
            return formatter.string(from: date)
        }
    }
}
