import SwiftUI
import ThermalGuardCore

/// The battery in one view: the charge as a bar with the percent and the energy left, the state on the right, and the
/// charge limit as a marker on the bar with its percent next to it. Dragging on the bar sets the limit to the nearest of
/// `limitChoices`, for example whole percents from 50% to 100% (no limit, no marker). The limit is set when the drag
/// ends.
struct BatteryBar: View {
    let percent: Int
    let wattHours: Double
    /// For example "Held at 80%" or "Charging, 11 W". Empty on battery power.
    let state: String
    let stateInfo: String?
    /// The charge limit, or nil on a Mac without one. 100 means no limit.
    let limit: Int?
    /// The limits that the user can choose. 100 means no limit.
    let limitChoices: [Int]
    /// False when the limit cannot be changed, for example without the helper.
    let canSetLimit: Bool
    let setLimit: (Int) -> Void

    @State private var dragLimit: Int?

    private static let barHeight: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(percent)%").font(.title3.monospacedDigit().weight(.semibold))
                Text("\(Int(wattHours.rounded())) Wh").foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 8)
                Text(state).lineLimit(1)
                if let stateInfo { InfoButton(text: stateInfo) }
            }
            GeometryReader { geo in
                let w = geo.size.width
                let shown = dragLimit ?? limit
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 4).fill(fillColor)
                        .frame(width: max(0, w * CGFloat(percent) / 100))
                    if let shown, shown < 100 {
                        let x = w * CGFloat(shown) / 100
                        // Stripes right of the limit: the part of the battery that does not charge.
                        // Dark over the green fill and light over the empty part, so both can be seen.
                        let fillX = min(w, max(x, w * CGFloat(percent) / 100))
                        stripes(from: x, to: fillX, width: w, color: Color.black.opacity(0.3))
                        stripes(from: fillX, to: w, width: w, color: Color.primary.opacity(0.25))
                        Rectangle().fill(Color.primary).frame(width: 2, height: Self.barHeight + 6)
                            .offset(x: x - 1)
                        limitLabel(shown, markerX: x, width: w)
                    }
                }
                .frame(height: Self.barHeight)
                .contentShape(Rectangle())
                .gesture(canSetLimit && limit != nil ? drag(width: w) : nil)
            }
            .frame(height: Self.barHeight)
        }
    }

    /// Diagonal stripes on the bar from `start` to `end`.
    private func stripes(from start: CGFloat, to end: CGFloat, width w: CGFloat, color: Color) -> some View {
        Stripes().stroke(color, lineWidth: 1.5)
            .frame(width: w)
            .mask(alignment: .leading) { Rectangle().frame(width: max(0, end - start)).offset(x: start) }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .allowsHitTesting(false)
    }

    private static let labelWidth: CGFloat = 30

    /// The limit's percent inside the bar, left of the marker. The limit is at least 50%, so there is room.
    private func limitLabel(_ value: Int, markerX x: CGFloat, width w: CGFloat) -> some View {
        let start = x - 4 - Self.labelWidth
        // Over the green fill the text is dark, so it can be read.
        let overFill = w * CGFloat(percent) / 100 > start + 4
        return Text("\(value)%")
            .font(.caption2.weight(.semibold)).monospacedDigit()
            .foregroundStyle(overFill ? Color.black.opacity(0.75) : Color.secondary)
            .frame(width: Self.labelWidth, alignment: .trailing)
            .offset(x: start)
            .allowsHitTesting(false)
    }

    private var fillColor: Color { percent <= 20 ? .orange : .green }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in dragLimit = limit(at: v.location.x, width: width) }
            .onEnded { v in
                let value = limit(at: v.location.x, width: width)
                dragLimit = nil
                if value != limit { setLimit(value) }
            }
    }

    /// The limit at a point on the bar: the nearest of `limitChoices`.
    private func limit(at x: CGFloat, width: CGFloat) -> Int {
        width > 0 ? ChargeLimit.atFraction(Double(x / width), choices: limitChoices) : 100
    }
}

/// Diagonal lines, 6 points apart, that fill their frame. The lines go past the top and bottom edges so that their
/// cut ends do not leave gaps there. The clip on the bar cuts them off. The charts use them for the time the Mac slept.
struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let pad: CGFloat = 4
        var x = rect.minX - rect.height - 2 * pad
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY + pad))
            p.addLine(to: CGPoint(x: x + rect.height + 2 * pad, y: rect.minY - pad))
            x += 6
        }
        return p
    }
}
