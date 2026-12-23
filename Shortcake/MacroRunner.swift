// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit

/// Runs macros: fills in the template, asks for any {input:…} values, then types the result.
/// Jobs run one at a time, in the order they were triggered.
final class MacroRunner {
    private unowned let controller: AppController
    private let inserter = TextInserter()
    private var tail: Task<Void, Never>?

    init(controller: AppController) {
        self.controller = controller
    }

    /// Replaces a typed abbreviation (or the start of one, picked from the suggestion
    /// list). The word-ending key was held back and is replayed here. `onFinish` is
    /// called once everything has been sent, with what Delete would undo, if anything.
    func expand(_ match: AbbreviationMatch, ending: WordEnd, logID: UUID?, onFinish: @escaping (UndoRecord?) -> Void) {
        enqueue { [self] in
            var undo: UndoRecord?
            defer { onFinish(undo) }
            guard let rendered = await render(match.macro, logID: logID) else {
                deliver(ending) // cancelled: give back the key the user pressed
                log(logID, "Cancelled the {input:} question, so nothing was inserted; gave back the key.")
                return
            }
            // For a suggestion, compare against the same-length start of the abbreviation.
            let saved = String(match.abbreviation.prefix(match.typed.count))
            let text = CaseStyle.from(typed: match.typed, saved: saved).apply(to: rendered)

            inserter.deleteBackward(match.typed.count)
            log(logID, "Deleted the \(match.typed.count) typed characters.")
            var pasted = text.full
            var endingCharacter = ""
            if case .character(let character) = ending { endingCharacter = String(character) }
            pasted += endingCharacter
            logPaste(logID, await inserter.paste(pasted), count: pasted.count)

            if text.hasCursor {
                // A Return or Tab after a {cursor} macro is dropped: you're about to type inside it.
                inserter.moveLeft(text.afterCursor.count + endingCharacter.count)
                log(logID, "Moved the cursor back \(text.afterCursor.count + endingCharacter.count) places, to {cursor}.")
            } else if case .key(let event) = ending {
                inserter.repost(event)
                log(logID, "Sent the \(ExpansionLog.describe(ending)) on to the app.")
            }
            playSound()

            let isUndoable = switch ending {
            case .character, .none: !text.hasCursor
            case .key: false
            }
            if isUndoable {
                undo = UndoRecord(insertedCount: pasted.count, original: match.typed + endingCharacter)
            }
        }
    }

    /// \btwn + Space: takes out the backslash and leaves the abbreviation as typed.
    /// The word-ending key was held back and is replayed here.
    func removeEscape(_ match: AbbreviationMatch, ending: WordEnd, logID: UUID?, onFinish: @escaping () -> Void) {
        enqueue { [self] in
            defer { onFinish() }
            inserter.deleteBackward(match.typed.count + 1)
            log(logID, "Deleted the backslash and the \(match.typed.count) typed characters.")
            // Pasted, not typed: typing "bw " again would let the app's own autocorrect
            // or a macOS text replacement for the same abbreviation change it after all.
            if case .character(let character) = ending {
                let text = match.typed + String(character)
                logPaste(logID, await inserter.paste(text), count: text.count)
            } else {
                logPaste(logID, await inserter.paste(match.typed), count: match.typed.count)
                deliver(ending)
            }
        }
    }

    /// Runs a macro from its keyboard shortcut.
    func runFromShortcut(_ macro: Macro) {
        guard checkPermission() else { return }
        enqueue { [self] in
            await inserter.waitForModifierRelease()
            await insert(macro)
        }
    }

    /// Runs a macro picked in quick search, once focus is back in the original app.
    func runFromSearch(_ macro: Macro) {
        guard checkPermission() else { return }
        enqueue { [self] in
            try? await Task.sleep(for: .milliseconds(150))
            await insert(macro)
        }
    }

    func undo(_ record: UndoRecord, logID: UUID?, onFinish: @escaping () -> Void) {
        enqueue { [self] in
            defer { onFinish() }
            inserter.deleteBackward(record.insertedCount)
            log(logID, "Deleted the \(record.insertedCount) inserted characters.")
            // Pasted for the same reason as in removeEscape: typed back in, "bw " could
            // be re-expanded by a macOS text replacement for the same abbreviation.
            logPaste(logID, await inserter.paste(record.original), count: record.original.count)
        }
    }

    // MARK: Helpers

    private func enqueue(_ job: @escaping () async -> Void) {
        let previous = tail
        tail = Task {
            await previous?.value
            await job()
        }
    }

    private func insert(_ macro: Macro) async {
        guard let text = await render(macro, logID: nil) else { return }
        await inserter.paste(text.full)
        if text.hasCursor { inserter.moveLeft(text.afterCursor.count) }
        playSound()
    }

    /// Puts back the user's clipboard right away if one of our pastes is still on it.
    func restoreClipboardNow() {
        inserter.restoreClipboard()
    }

    /// Resolves fill-ins. Returns nil if the user cancels the {input:…} prompt.
    private func render(_ macro: Macro, logID: UUID?) async -> RenderedText? {
        var inputs: [String: String] = [:]
        let labels = Template.inputLabels(in: macro.text)
        if !labels.isEmpty {
            log(logID, "Asked for \(labels.count == 1 ? "an {input:} value" : "\(labels.count) {input:} values").")
            guard let values = await InputPrompt.ask(macroName: macro.displayName, labels: labels) else { return nil }
            inputs = values
            try? await Task.sleep(for: .milliseconds(120)) // let keyboard focus return to the app
        }
        let settings = controller.store.settings
        let context = TemplateContext(
            date: .now,
            clipboard: inserter.clipboardText,
            inputs: inputs,
            dateFormat: settings.dateFormat,
            timeFormat: settings.timeFormat)
        return Template.render(macro.text, context: context)
    }

    private func log(_ id: UUID?, _ text: String, isProblem: Bool = false) {
        controller.expansionLog.note(id, text, isProblem: isProblem)
    }

    /// The step most likely to explain a failure in a slow app: whether it took the paste.
    private func logPaste(_ id: UUID?, _ result: TextInserter.PasteResult, count: Int) {
        if result.taken {
            log(id, "Pasted \(count) characters; the app took them after \(result.milliseconds) ms.")
        } else {
            log(id, "Pasted \(count) characters, but the app hadn't taken them after \(result.milliseconds) ms. It may have pasted nothing, or your previous clipboard once that came back.", isProblem: true)
        }
    }

    private func deliver(_ ending: WordEnd) {
        switch ending {
        case .character(let character): inserter.type(String(character))
        case .key(let event): inserter.repost(event)
        case .none: break
        }
    }

    private func checkPermission() -> Bool {
        if controller.permissions.isTrusted { return true }
        controller.windows.show(.editor)
        return false
    }

    func playSound() {
        let settings = controller.store.settings
        guard settings.playSound, let sound = NSSound(named: settings.soundName)?.copy() as? NSSound else { return }
        sound.volume = 0.35
        sound.play()
    }
}
