import SwiftUI
import UIKit

struct GlassesPhoneKeyboard: UIViewRepresentable {
    let control: TerminalKeyboardControl
    @Binding var isUp: Bool

    func makeUIView(context: Context) -> KeyboardView { KeyboardView() }

    func updateUIView(_ view: KeyboardView, context: Context) {
        view.control = control
        view.onChange = { isUp = $0 }
        guard isUp != view.isFirstResponder else { return }
        Task { @MainActor [isUp] in
            if isUp {
                view.becomeFirstResponder()
            } else {
                view.resignFirstResponder()
            }
        }
    }

    final class KeyboardView: UIView, UIKeyInput {
        weak var control: TerminalKeyboardControl?
        var onChange: (Bool) -> Void = { _ in }

        private var terminal: HeelerTerminalView? { control?.terminal }

        override var canBecomeFirstResponder: Bool { true }

        @discardableResult
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            onChange(became)
            return became
        }

        @discardableResult
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            if resigned { onChange(false) }
            return resigned
        }

        var hasText: Bool { true }

        func insertText(_ text: String) { terminal?.insertText(text) }

        func deleteBackward() { terminal?.deleteBackward() }

        override func paste(_ sender: Any?) { terminal?.requestPaste(UIPasteboard.general.string) }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            action == #selector(paste(_:)) && UIPasteboard.general.hasStrings
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let terminal else { return super.pressesBegan(presses, with: event) }
            terminal.pressesBegan(presses, with: event)
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let terminal else { return super.pressesEnded(presses, with: event) }
            terminal.pressesEnded(presses, with: event)
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let terminal else { return super.pressesCancelled(presses, with: event) }
            terminal.pressesCancelled(presses, with: event)
        }

        var autocorrectionType: UITextAutocorrectionType { get { .no } set {} }
        var autocapitalizationType: UITextAutocapitalizationType { get { .none } set {} }
        var spellCheckingType: UITextSpellCheckingType { get { .no } set {} }
        var smartQuotesType: UITextSmartQuotesType { get { .no } set {} }
        var smartDashesType: UITextSmartDashesType { get { .no } set {} }
    }
}
