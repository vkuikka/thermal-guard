import Charts
import SwiftUI
import ThermalGuardCore

/// Shows the fan curve as a chart. Drag a point to move it. The orange dot shows the CPU
/// temperature and the fan speed now.
struct FanCurveEditor: View {
    @Binding var curve: FanCurve
    let cpu: Double?
    let percent: Double?
    let unit: TemperatureUnit
    /// The curve while a point is dragged. It is saved when the drag ends. The rest of the page then
    /// does not redraw on each move.
    @State private var draft: FanCurve?
    @State private var dragged: Int?

    var body: some View {
        let c = draft ?? curve
        let range = FanCurve.celsiusRange
        Chart {
            // The default curve is a faint dashed line behind the curve of the user.
            ForEach(Array(Self.line(FanCurve.standard).enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Temperature", unit.convert(p.celsius)), y: .value("Speed", p.percent),
                         series: .value("Curve", "Default"))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            ForEach(Array(Self.line(c).enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Temperature", unit.convert(p.celsius)), y: .value("Speed", p.percent),
                         series: .value("Curve", "Yours"))
                    .foregroundStyle(Color.accentColor)
            }
            ForEach(Array(c.points.enumerated()), id: \.offset) { i, p in
                PointMark(x: .value("Temperature", unit.convert(p.celsius)), y: .value("Speed", p.percent))
                    .foregroundStyle(Color.accentColor)
                    .symbolSize(i == dragged ? 160 : 90)
            }
            if let cpu, let percent {
                PointMark(x: .value("Temperature", unit.convert(min(max(cpu, range.lowerBound), range.upperBound))),
                          y: .value("Speed", percent))
                    .foregroundStyle(.orange)
                    .symbolSize(60)
            }
        }
        .chartXScale(domain: unit.convert(range.lowerBound)...unit.convert(range.upperBound))
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: .stride(by: unit == .celsius ? 10 : 20)) { v in
                AxisGridLine()
                AxisValueLabel(anchor: .top) { Text("\(Int(v.as(Double.self) ?? 0))°") }
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { v in
                AxisGridLine()
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag($0, proxy: proxy, geo: geo) }
                        .onEnded { _ in
                            if let draft { curve = draft }
                            draft = nil
                            dragged = nil
                        })
            }
        }
        .frame(height: 140)
    }

    /// The points of the curve, and a flat line from the edge of the chart to the first point and
    /// from the last point.
    private static func line(_ c: FanCurve) -> [FanCurve.Point] {
        let range = FanCurve.celsiusRange
        return [FanCurve.Point(celsius: range.lowerBound, percent: c.points.first?.percent ?? 0)] + c.points
            + [FanCurve.Point(celsius: range.upperBound, percent: c.points.last?.percent ?? 0)]
    }

    private func drag(_ value: DragGesture.Value, proxy: ChartProxy, geo: GeometryProxy) {
        guard let plot = proxy.plotFrame else { return }
        let origin = geo[plot].origin
        var c = draft ?? curve
        if dragged == nil {
            // Picks the point nearest to where the drag started, if it is close enough.
            let start = CGPoint(x: value.startLocation.x - origin.x, y: value.startLocation.y - origin.y)
            let distances = c.points.map { p -> CGFloat in
                guard let x = proxy.position(forX: unit.convert(p.celsius)),
                      let y = proxy.position(forY: p.percent) else { return .infinity }
                return hypot(x - start.x, y - start.y)
            }
            guard let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }),
                  distances[nearest] < 24 else { return }
            dragged = nearest
        }
        guard let i = dragged,
              let x = proxy.value(atX: value.location.x - origin.x, as: Double.self),
              let y = proxy.value(atY: value.location.y - origin.y, as: Double.self) else { return }
        c.move(i, celsius: unit.toCelsius(x), percent: y)
        draft = c
    }
}
