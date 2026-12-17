import Foundation

/// Splits the readings of a chart into parts of one line. A part ends where a reading has no value. It also ends where
/// the readings stop for longer than `maxGap`, for example while the Mac sleeps, and where `kind` changes. The chart
/// draws each part as its own line. It then draws no made-up line over a time without readings.
public enum ChartLine {
    public struct Reading {
        public let date: Date
        public let value: Double?
        /// For the speed chart: true while only the efficiency cores were busy. The line then has another color.
        public let kind: Bool

        public init(date: Date, value: Double?, kind: Bool = false) {
            self.date = date
            self.value = value
            self.kind = kind
        }
    }

    public struct Part {
        public let id: Int
        public let kind: Bool
        public var points: [(date: Date, value: Double)]
    }

    /// The app reads every 2 s. A gap of 30 s means that it missed many readings.
    public static let maxGap: TimeInterval = 30

    /// `buckets` is the number of points for all parts together. Each part keeps its share of them.
    /// At a change of `kind` both parts have the point. The line then has no hole there.
    /// With `gapValue`, a gap does not end the line. The line is at `gapValue` for the time of the gap. The speed chart
    /// uses 0, because the CPU is stopped while the Mac sleeps.
    public static func parts(_ readings: [Reading], maxGap: TimeInterval = maxGap, gapValue: Double? = nil,
                             buckets: Int = 300, keep: Downsample.Keep) -> [Part] {
        // This makes the parts between gaps first. The parts are reduced before the gap points are added. A reduced
        // point then never mixes a reading with the gap value.
        var parts: [(part: Part, afterGap: Bool, first: Date, last: Date)] = []
        var open = false
        var last: Date?
        for r in readings {
            defer { last = r.date }
            guard let v = r.value else { open = false; continue }
            var afterGap = false
            if let last, r.date.timeIntervalSince(last) > maxGap {
                afterGap = open
                open = false
            }
            let point = (date: r.date, value: v)
            if open, parts[parts.count - 1].part.kind == r.kind {
                parts[parts.count - 1].part.points.append(point)
                parts[parts.count - 1].last = r.date
            } else {
                if open { parts[parts.count - 1].part.points.append(point) }
                parts.append((Part(id: 0, kind: r.kind, points: [point]), afterGap, r.date, r.date))
                open = true
            }
        }
        let total = max(1, parts.map(\.part.points.count).reduce(0, +))
        for i in parts.indices {
            let p = parts[i].part.points
            parts[i].part.points = Downsample.series(p, buckets: max(2, buckets * p.count / total), keep: keep)
        }
        var result: [Part] = []
        var lastDate: Date?
        for p in parts {
            if p.afterGap, let gapValue, let gapStart = lastDate, !result.isEmpty {
                // The line drops right after the last reading and rises right before the next one.
                result[result.count - 1].points += [(gapStart.addingTimeInterval(2), gapValue),
                                                     (p.first.addingTimeInterval(-2), gapValue)]
                if result[result.count - 1].kind == p.part.kind {
                    result[result.count - 1].points += p.part.points
                    lastDate = p.last
                    continue
                }
                result[result.count - 1].points.append(p.part.points[0])
            }
            result.append(Part(id: result.count, kind: p.part.kind, points: p.part.points))
            lastDate = p.last
        }
        return result
    }

    /// Times without readings for longer than `maxGap`, from the last reading before to the first reading after.
    /// These are mostly times while the Mac slept.
    public static func gaps(_ dates: [Date], maxGap: TimeInterval = maxGap) -> [ClosedRange<Date>] {
        zip(dates, dates.dropFirst()).compactMap { a, b in b.timeIntervalSince(a) > maxGap ? a...b : nil }
    }
}
