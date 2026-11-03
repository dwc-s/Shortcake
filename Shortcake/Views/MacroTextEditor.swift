// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import SwiftUI

/// Lets the detail view insert fill-ins at the text cursor.
@Observable
final class TextEditorProxy {
    @ObservationIgnored weak var textView: NSTextView?

    func insert(_ snippet: String) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        // insertText goes through the normal editing path, so ⌘Z can undo it.
        textView.insertText(snippet, replacementRange: textView.selectedRange())
    }
}

/// A plain-text editor with smart quotes, smart dashes and autocorrect turned off,
/// so what you type is exactly what the macro inserts.
struct MacroTextEditor: NSViewRepresentable {
    @Binding var text: String
    var proxy: TextEditorProxy

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.drawsBackground = false
        textView.string = text
        proxy.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? NSTextView else { return }
        proxy.textView = textView
        if textView.string != text {
            textView.string = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Normalize Windows line endings so cursor math counts one character per line break.
            text.wrappedValue = textView.string.replacingOccurrences(of: "\r\n", with: "\n")
        }
    }
}
