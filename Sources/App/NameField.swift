// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

/// The name of something in the document, typed. It is given when Return is
/// pressed or the field is left, and not while it is typed: a name that is
/// taken is given a number, which half of one must not be. The field then
/// says the name it was given.
struct NameField: View {
    /// What it is called, or nothing where it goes by what it is.
    var name: String
    /// What it goes by where it has no name.
    var prompt: String?
    var rename: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Name", text: $text, prompt: prompt.map { Text($0) })
            .focused($isFocused)
            .onSubmit(commit)
            .onAppear { text = name }
            .onChange(of: name) { _, name in text = name }
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            .onDisappear(perform: commit)
    }

    private func commit() {
        guard text != name else { return }
        rename(text)
        // Where it was given another, the change of name says so; where it
        // kept the one it had, nothing does.
        text = name
    }
}

/// What a note says, typed over as many lines as it takes, and kept when
/// the field is left.
struct NoteField: View {
    var said: String
    var write: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Text", text: $text, prompt: Text("What to say"), axis: .vertical)
            .labelsHidden()
            .lineLimit(3...)
            .focused($isFocused)
            .onAppear { text = said }
            .onChange(of: said) { _, said in text = said }
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            .onDisappear(perform: commit)
            .accessibilityIdentifier("Note Text")
    }

    private func commit() {
        if text != said { write(text) }
    }
}
