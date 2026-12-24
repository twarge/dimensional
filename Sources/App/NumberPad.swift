// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI
#if os(iOS)
import UIKit
#endif

// How a number is typed on an iPhone, whose digits and letters are not up
// together. A field that takes a number comes up with the number pad and what
// was in it picked, to be typed over. Over the pad is a bar with what the pad
// has no key for: =, which begins a calculation and brings up the whole
// keyboard for the names and units in it, a minus sign, and a checkmark, which
// is Return.

extension View {
    /// For a field that takes a number and, unless told otherwise, a
    /// calculation. A Mac and an iPad keep the keyboard they have.
    @ViewBuilder func numberEntry(calculates: Bool = true) -> some View {
        #if os(iOS)
        if isPhone { modifier(NumberEntry(calculates: calculates)) } else { self }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct NumberEntry: ViewModifier {
    var calculates: Bool

    @FocusState private var isFocused: Bool
    /// Whether the whole keyboard is up, for a calculation.
    @State private var isCalculating = false

    private func keys(calculating: Bool) -> UIKeyboardType {
        calculating ? .asciiCapable : calculates ? .decimalPad : .numberPad
    }

    func body(content: Content) -> some View {
        content
            .keyboardType(keys(calculating: isCalculating))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .focused($isFocused)
            .toolbar {
                // The one bar is every field's: only the one being typed in
                // puts anything on it.
                if isFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        // As many buttons with either keyboard: the bar is
                        // laid out anew, and Done moves, if one comes or goes.
                        if calculates {
                            Button(isCalculating ? "123" : "=") {
                                if isCalculating { setCalculating(false) } else { calculate() }
                            }
                            .accessibilityLabel(isCalculating ? "Number Pad" : "Calculation")
                            Button("\u{2212}") { field?.insertText("-") }.accessibilityLabel("Minus")
                        }
                        Spacer()
                        // Not the word, which a tool's card has just above.
                        Button("Done", systemImage: "checkmark") { finish() }
                    }
                }
            }
            .onChange(of: isFocused) { _, now in
                guard now else { return isCalculating = false }
                // Once the tap that took it up has put its caret down, and
                // the field has put what it follows in place of what that
                // comes to.
                Task { @MainActor in
                    guard isFocused, let field else { return }
                    if calculates, field.text?.contains(where: { $0 == "=" || $0.isLetter }) == true { setCalculating(true) }
                    field.selectAll(nil)
                }
            }
    }

    /// The field being typed in, which is this one while it has the focus.
    private var field: UITextField? { FirstResponder.current as? UITextField }

    private func setCalculating(_ calculating: Bool) {
        isCalculating = calculating
        // Told to the field too: the keyboard that is up stays otherwise.
        field?.keyboardType = keys(calculating: calculating)
        field?.reloadInputViews()
    }

    /// Begins a calculation: in place of what is picked, or with what is
    /// there where only the caret is.
    private func calculate() {
        guard let field else { return }
        if let caret = field.selectedTextRange, caret.isEmpty, field.text?.hasPrefix("=") == false {
            field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.beginningOfDocument)
            field.insertText("=")
            if let after = field.position(from: caret.end, offset: 1) {
                field.selectedTextRange = field.textRange(from: after, to: after)
            }
        } else {
            field.insertText("=")
        }
        setCalculating(true)
    }

    /// What Return does, which the pad has no key for.
    private func finish() {
        guard let field, field.delegate?.textFieldShouldReturn?(field) != false else { return }
        field.sendActions(for: .editingDidEndOnExit)
    }
}
#endif
