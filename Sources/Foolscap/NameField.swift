import AppKit
import SwiftUI

/// Types a new name for something, right where the old one stands. Takes the keyboard when it appears.
/// Return, Tab and a click somewhere else keep what was typed, as in Finder. Esc doesn't.
///
/// This is AppKit's own text field because it says when typing is over and why. SwiftUI only tells
/// whether a field has the keyboard, and that comes and goes while a window rearranges itself.
struct NameField: NSViewRepresentable {
    let name: String
    let font: NSFont
    let color: Color
    /// Called once, with nil if there is nothing to change.
    let onEnd: (String?) -> Void
    /// Gives the keyboard back, unless a click has given it to something else already.
    let returnKeyboard: () -> Void

    func makeNSView(context: Context) -> Field { Field(self) }
    func updateNSView(_ field: Field, context: Context) { field.textColor = NSColor(color) }
    static func dismantleNSView(_ field: Field, coordinator: ()) { field.end(keeping: true) }

    final class Field: NSTextField, NSTextFieldDelegate {
        private var actions: NameField?

        init(_ actions: NameField) {
            self.actions = actions
            super.init(frame: .zero)
            stringValue = actions.name
            font = actions.font
            isBordered = false
            drawsBackground = false
            focusRingType = .none
            usesSingleLineMode = true
            lineBreakMode = .byTruncatingTail
            // Otherwise typing would become something to undo in the drawing.
            cell?.allowsUndo = false
            cell?.isScrollable = true
            setContentHuggingPriority(.defaultLow, for: .horizontal)
            setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            setAccessibilityLabel("Name")
            delegate = self
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Once the window is done arranging itself.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.actions != nil else { return }
                _ = self.window?.makeFirstResponder(self)
            }
        }

        /// - Parameter keeping: whether what was typed counts.
        func end(keeping: Bool) {
            guard let actions else { return }
            self.actions = nil
            let typed = currentEditor()?.string ?? stringValue
            // SwiftUI may be in the middle of updating its views.
            DispatchQueue.main.async { actions.onEnd(keeping && typed != actions.name ? typed : nil) }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            let reason = (note.userInfo?["NSTextMovement"] as? Int).flatMap(NSTextMovement.init(rawValue:))
            let giveBack = actions?.returnKeyboard
            end(keeping: reason != .cancel)
            if [.return, .tab, .backtab].contains(reason) { giveBack?() }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(cancelOperation(_:)) else { return false }
            let giveBack = actions?.returnKeyboard
            end(keeping: false)
            giveBack?()
            return true
        }
    }
}
