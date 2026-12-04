import AppKit
import SwiftUI
import MacTimeLogCore

/// Activity input: an `NSComboBox` with a dropdown of past activities and inline
/// completion, like the original app. Return submits.
struct TaskInputField: NSViewRepresentable {
    @Binding var text: String
    var suggestions: [String]
    var placeholder: String
    var focusRequest: Int
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSComboBox {
        let box = NSComboBox()
        box.usesDataSource = true
        box.dataSource = context.coordinator
        box.delegate = context.coordinator
        box.completes = true
        box.numberOfVisibleItems = 15
        box.font = .systemFont(ofSize: NSFont.systemFontSize + 1)
        box.placeholderString = placeholder
        box.cell?.isScrollable = true
        box.cell?.wraps = false
        box.setContentHuggingPriority(.defaultLow, for: .horizontal)
        box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.suggestions = suggestions
        context.coordinator.focusRequest = focusRequest
        DispatchQueue.main.async { box.window?.makeFirstResponder(box) }
        return box
    }

    func updateNSView(_ box: NSComboBox, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.suggestions != suggestions {
            coordinator.suggestions = suggestions
            box.reloadData()
        }
        if box.placeholderString != placeholder {
            box.placeholderString = placeholder
        }
        if box.stringValue != text {
            box.stringValue = text
        }
        if coordinator.focusRequest != focusRequest {
            coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { box.window?.makeFirstResponder(box) }
        }
    }

    final class Coordinator: NSObject, NSComboBoxDataSource, NSComboBoxDelegate {
        var parent: TaskInputField
        var suggestions: [String] = []
        var focusRequest = 0

        init(_ parent: TaskInputField) { self.parent = parent }

        func numberOfItems(in comboBox: NSComboBox) -> Int { suggestions.count }

        func comboBox(_ comboBox: NSComboBox, objectValueForItemAt index: Int) -> Any? {
            suggestions.indices.contains(index) ? suggestions[index] : nil
        }

        func comboBox(_ comboBox: NSComboBox, completedString string: String) -> String? {
            Autocomplete.completion(for: string, in: suggestions)
        }

        func comboBox(_ comboBox: NSComboBox, indexOfItemWithStringValue string: String) -> Int {
            suggestions.firstIndex(of: string) ?? NSNotFound
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let box = notification.object as? NSComboBox else { return }
            parent.text = box.stringValue
        }

        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard let box = notification.object as? NSComboBox else { return }
            let index = box.indexOfSelectedItem
            if suggestions.indices.contains(index) {
                parent.text = suggestions[index]
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.text = control.stringValue
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
