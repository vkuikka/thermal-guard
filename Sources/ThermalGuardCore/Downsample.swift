import Foundation

/// Reduces a long series of readings to at most `buckets` points for a chart.
/// Each bucket keeps its highest or lowest value. Short peaks and drops then stay visible.
public enum Downsample {
    public enum Keep { case max, min }

    public static func series(_ points: [(date: Date, value: Double)], buckets: Int, keep: Keep) -> [(date: Date, value: Double)] {
        guard points.count > buckets, buckets > 0 else { return points }
        let size = Int((Double(points.count) / Double(buckets)).rounded(.up))
        return stride(from: 0, to: points.count, by: size).map { start in
            let chunk = points[start..<min(start + size, points.count)]
            let pick = keep == .max ? chunk.max { $0.value < $1.value }! : chunk.min { $0.value < $1.value }!
            return (chunk.first!.date, pick.value)
        }
    }
}
