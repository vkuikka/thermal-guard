import AppKit
import SwiftUI

// SwiftUI keeps menus and segmented controls at their natural width on macOS, also inside a wider
// frame. These views wrap the AppKit controls. The AppKit controls fill the width they get.

/// A pop-up menu that fills the width it gets.
struct StretchPopUp: NSViewRepresentable {
    let items: [String]
    @Binding var selection: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.addItems(withTitles: items)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if button.titleOfSelectedItem != selection { button.selectItem(withTitle: selection) }
    }

    final class Coordinator: NSObject {
        var parent: StretchPopUp
        init(_ parent: StretchPopUp) { self.parent = parent }
        @objc func changed(_ button: NSPopUpButton) { parent.selection = button.titleOfSelectedItem ?? "" }
    }
}

/// A segmented control with segments of equal width that fills the width it gets.
struct StretchSegments<Value: Hashable>: NSViewRepresentable {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: options.map(\.label), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // With equal segments the natural width is the widest label times the number of segments. Without this,
        // long labels make the control wider than the row, and the page wider than the popover.
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        control.selectedSegment = options.firstIndex { $0.value == selection } ?? -1
    }

    final class Coordinator: NSObject {
        var parent: StretchSegments
        init(_ parent: StretchSegments) { self.parent = parent }
        @objc func changed(_ control: NSSegmentedControl) {
            guard parent.options.indices.contains(control.selectedSegment) else { return }
            parent.selection = parent.options[control.selectedSegment].value
        }
    }
}
