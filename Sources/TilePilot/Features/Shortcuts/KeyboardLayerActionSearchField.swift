import AppKit
import SwiftUI

/// Keep typing in the native field while Up, Down, and Return operate on its results.
struct KeyboardLayerActionSearchField: NSViewRepresentable {
    @Binding var query: String
    var focusOnOpen: Bool
    var move: (Int) -> Bool
    var choose: () -> Bool

    final class Field: NSSearchField {
        var focusOnOpen = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            if focusOnOpen { window.makeFirstResponder(self) }
        }
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.focusOnOpen = focusOnOpen
        field.placeholderString = "Search all actions, apps, and shortcuts"
        field.setAccessibilityLabel("Search all actions")
        field.delegate = context.coordinator
        field.controlSize = .large
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != query { field.stringValue = query }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: KeyboardLayerActionSearchField

        init(_ parent: KeyboardLayerActionSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.query = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): return parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): return parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): return parent.choose()
            default: return false
            }
        }
    }
}
