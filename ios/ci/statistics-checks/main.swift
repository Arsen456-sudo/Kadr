import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Kyiv")!
func day(_ value: String) -> Date {
    let parts = value.split(separator: "-").compactMap { Int($0) }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
}
let now = day("2026-11-29")
let empty = StatisticsSnapshot.make(days: 7, now: now, calendar: calendar, watchedPostsByDay: [:], lastWatches: [:], publicationDates: [])
precondition(empty.points.count == 7 && empty.watched == 0 && empty.previousWatched == 0)
precondition(empty.activityLevel == 0 && empty.activeDays == 0)
precondition(empty.points.map(\.date) == empty.points.map(\.date).sorted())

let current = StatisticsSnapshot.make(days: 7, now: now, calendar: calendar,
    watchedPostsByDay: ["2026-11-29": ["one", "two"], "2026-11-23": ["one"], "2026-11-22": ["previous"], "2026-11-30": ["future"]],
    lastWatches: ["one": now, "older": day("2026-11-25"), "future": day("2026-11-30")],
    publicationDates: [day("2026-11-23"), day("2026-11-29"), day("2026-11-30")])
precondition(current.watched == 4, "Merge legacy IDs without duplicating a post on the same day")
precondition(current.previousWatched == 1 && current.published == 2, "Period boundaries and future events")
precondition(current.activeDays == 3 && current.hasLegacyHistory)
precondition(current.comparison.hasPrefix("+300%"))
precondition(current.points[1].watched == 0, "Missing days must remain zero")
precondition(current.activityLevel > 0 && current.activityLevel <= 1)

let more = StatisticsSnapshot.make(days: 7, now: now, calendar: calendar,
    watchedPostsByDay: ["2026-11-29": Set((0..<1000).map(String.init))], lastWatches: [:], publicationDates: [])
precondition(more.activityLevel >= current.activityLevel && more.activityLevel == 1)

for maximum in [0, 1, 2, 7, 30, 105, 1000, 12345] {
    let ticks = StatisticsSnapshot.axisTicks(maximum: maximum)
    precondition(ticks.first == 0 && ticks.last! >= max(1, maximum))
    precondition(ticks.count <= 6 && ticks == Array(Set(ticks)).sorted(), "Readable whole-number axes")
}
let dst = StatisticsSnapshot.make(days: 7, now: day("2026-10-27"), calendar: calendar, watchedPostsByDay: [:], lastWatches: [:], publicationDates: [])
precondition(Set(dst.points.map { StatisticsCalendar.key($0.date, calendar: calendar) }).count == 7)
precondition(dst.points.dropFirst().allSatisfy { calendar.component(.hour, from: $0.date) == 0 }, "DST-safe calendar days")
print("Statistics checks passed: zeros, deduplication, history, boundaries, comparisons, axes and daylight saving time")
