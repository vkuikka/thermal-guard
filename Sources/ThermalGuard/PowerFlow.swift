import SwiftUI

/// A laptop and three chevrons that show which way the power goes on a port: toward the laptop when the Mac takes
/// power, away from it when the Mac gives power. While power moves, the chevrons light up one after the other in that
/// direction. The view redraws about 3 times a second, and only while it is on screen and power moves.
struct PowerFlow: View {
    let intoMac: Bool
    /// False when no power moves. The chevrons are then still and dim.
    let moving: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 40
    private static let step: TimeInterval = 0.3

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: "laptopcomputer")
            if moving && !reduceMotion {
                TimelineView(.periodic(from: .now, by: Self.step)) { context in
                    chevrons(lit: Int(context.date.timeIntervalSinceReferenceDate / Self.step) % 3)
                }
            } else {
                chevrons(lit: nil)
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel(intoMac ? "The Mac takes power" : "The Mac gives power")
    }

    /// `lit` counts in the direction of the power: 0 is the chevron where the power starts.
    private func chevrons(lit: Int?) -> some View {
        HStack(spacing: -2) {
            ForEach(0..<3) { i in
                let order = intoMac ? 2 - i : i
                Image(systemName: intoMac ? "chevron.left" : "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(lit.map { $0 == order ? 1 : 0.3 } ?? (moving ? 0.7 : 0.25))
            }
        }
    }
}
