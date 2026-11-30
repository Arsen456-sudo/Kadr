import Foundation

// Calendar days are stored independently of the display locale and compared as dates.
enum StatisticsCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .autoupdatingCurrent; return calendar
    }
    static func key(_ date: Date, calendar: Calendar = current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

struct StatisticsDay: Identifiable, Equatable {
    var id: Date { date }
    let date: Date
    let watched: Int
    let published: Int
}

struct StatisticsSnapshot {
    let points: [StatisticsDay]
    let previousWatched: Int
    let previousPublished: Int
    let hasLegacyHistory: Bool
    var watched: Int { points.reduce(0) { $0 + $1.watched } }
    var published: Int { points.reduce(0) { $0 + $1.published } }
    var activeDays: Int { points.filter { $0.watched > 0 || $0.published > 0 }.count }
    var activityLevel: Double {
        let activity = Double(watched) + Double(published) * 5
        guard activity > 0, !points.isEmpty else { return 0 }
        return min(1, max(0, log1p(activity) / log1p(Double(points.count) * 12)))
    }
    var comparison: String { changeDescription(publications: false) }
    func changeDescription(publications: Bool) -> String {
        let current = publications ? published : watched
        let previous = publications ? previousPublished : previousWatched
        guard previous > 0 else { return current == 0 ? L("Поки без активності") : L("Є активність після тихого періоду") }
        let percent = Int(((Double(current) - Double(previous)) / Double(previous) * 100).rounded())
        let formatted = ((Double(current) - Double(previous)) / Double(previous)).formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
        return percent == 0 ? L("На рівні попереднього періоду") : L("%1$@ до попереднього періоду", formatted)
    }
    var rhythm: String {
        switch activityLevel {
        case 0: return L("Спокійний початок")
        case ..<0.35: return L("Поступово набираєш ритм")
        case ..<0.7: return L("Активний період")
        default: return L("Наповнено енергією")
        }
    }
    static func make(days: Int, now: Date = Date(), calendar: Calendar = StatisticsCalendar.current,
                     watchedPostsByDay: [String: Set<String>], lastWatches: [String: Date], publicationDates: [Date]) -> StatisticsSnapshot {
        let length = max(1, min(days, 366))
        let today = calendar.startOfDay(for: now)
        var watches = watchedPostsByDay
        // Historical records contain only the last watch for a post. Merge by ID; never invent older events.
        for (id, date) in lastWatches where date <= now {
            watches[StatisticsCalendar.key(date, calendar: calendar), default: []].insert(id)
        }
        var posts: [String: Int] = [:]
        for date in publicationDates where date <= now { posts[StatisticsCalendar.key(date, calendar: calendar), default: 0] += 1 }
        func point(_ offset: Int) -> StatisticsDay {
            let date = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let key = StatisticsCalendar.key(date, calendar: calendar)
            return StatisticsDay(date: date, watched: watches[key]?.count ?? 0, published: posts[key] ?? 0)
        }
        let points = (-(length - 1)...0).map(point)
        let previous = (-2 * length + 1 ... -length).map(point)
        let legacy = lastWatches.contains { id, date in
            !(watchedPostsByDay[StatisticsCalendar.key(date, calendar: calendar)]?.contains(id) ?? false)
        }
        return StatisticsSnapshot(points: points, previousWatched: previous.reduce(0) { $0 + $1.watched }, previousPublished: previous.reduce(0) { $0 + $1.published }, hasLegacyHistory: legacy)
    }
    // Whole-number, zero-based axes: no fractional counts and no clipped maximum bars.
    static func axisTicks(maximum: Int) -> [Int] {
        let maximum = max(1, maximum)
        let rawStep = max(1, Double(maximum) / 4)
        let magnitude = pow(10, floor(log10(rawStep)))
        let normalized = rawStep / magnitude
        let factor: Double = normalized <= 1 ? 1 : normalized <= 2 ? 2 : normalized <= 5 ? 5 : 10
        let step = max(1, Int(factor * magnitude))
        let ceiling = Int(ceil(Double(maximum) / Double(step))) * step
        return Array(stride(from: 0, through: ceiling, by: step))
    }
}

