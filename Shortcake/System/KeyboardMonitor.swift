// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 dwc-s

import AppKit
import Carbon.HIToolbox

/// What the user pressed to finish a word: a typed character (space, punctuation)
/// or a key like Return or Tab that we have to replay as a real key press.
enum WordEnd {
    case character(Character)
    case key(CGEvent)
    /// Nothing: the macro was picked from the suggestion list.
    case none
}

/// Lets the user take back an expansion by pressing Delete right after it.
struct UndoRecord {
    /// How many characters the expansion put in the document.
    var insertedCount: Int
    /// What the user originally typed (abbreviation + word-ending character).
    var original: String
}

/// Watches typing in every app through an event tap (a system hook that sees each
/// key press before the app in front does), spots abbreviations, and drives the
/// suggestion list.
final class KeyboardMonitor {
    private unowned let controller: AppController
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    /// Recently typed characters, reset whenever the cursor may have moved.
    private var buffer = ""
    private let maxBufferLength = 64

    /// Counts real key presses, so an expansion that finishes late can tell
    /// whether the user typed anything in the meantime.
    private var keyPressCount = 0
    private var pendingUndo: UndoRecord?
    /// Esc hides the suggestion list until the next word.
    private var suggestionsDismissed = false

    /// Key presses made while an expansion was still being typed out. They're held
    /// back and sent on afterwards, so they can't land before its deletions.
    private var heldKeys: [CGEvent] = []
    private var isExpanding = false
    /// Numbers expansions, so a late "finished" from an earlier one is ignored.
    private var expansionNumber = 0
    /// The expansion log's entry for the expansion under way.
    private var expansionLogID: UUID?
    private var log: ExpansionLog { controller.expansionLog }

    init(controller: AppController) {
        self.controller = controller
    }

    var isRunning: Bool { tap != nil }

    /// Fails (returns false) until Accessibility permission is granted.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let events: [CGEventType] = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = events.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: keyboardTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
        reset()
    }

    func reset() {
        buffer = ""
        pendingUndo = nil
        endWord()
    }

    /// Returns false to swallow the event (the app in front never sees it).
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS paused the tap, so we may have missed key presses: forget what was typed.
            reset()
            log.add("macOS paused Shortcake's keyboard watcher for a moment, so it forgot what had just been typed. It's back on.", isProblem: true)
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        case .keyDown:
            break
        case .flagsChanged:
            // Only watched to spot our fence; a modifier going up or down changes nothing here.
            let userData = event.getIntegerValueField(.eventSourceUserData)
            guard userData >> 32 == fenceMarker >> 32 else { return true }
            finishExpansion(Int(userData & 0xFFFF_FFFF))
            return false
        default:
            reset() // a click may have moved the text cursor
            return true
        }

        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker { return true }
        // Keys meant for our own {input:…} prompt still go straight through.
        if isExpanding, !FloatingPanel.isOwnPanelKey {
            if let copy = event.copy() { heldKeys.append(copy) }
            return false
        }
        keyPressCount += 1
        guard controller.abbreviationsActive else {
            reset()
            return true
        }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let isCommandLike = flags.contains(.maskCommand) || flags.contains(.maskControl)
        let hasModifiers = isCommandLike || flags.contains(.maskAlternate) || flags.contains(.maskShift)
        // A key pressed with ⌥ is often a shortcut (⌥Space for quick search or a launcher),
        // and we see it before the shortcut fires, so it never sets off an abbreviation.
        // What it types (–, …, @ on some layouts) is still remembered.
        let canExpand = !flags.contains(.maskAlternate)

        if controller.suggestions.isVisible, !hasModifiers, handleSuggestionKey(keyCode) {
            return false
        }

        if keyCode == kVK_Delete, !isCommandLike, !flags.contains(.maskAlternate), let undo = pendingUndo {
            reset()
            let logID = log.add("Delete right after an expansion: undoing it")
            let number = beginExpansion(logID: logID)
            controller.runner.undo(undo, logID: logID) { [weak self] in self?.postFence(number) }
            return false
        }
        pendingUndo = nil

        if isCommandLike {
            reset() // ⌘Z, ⌘V, ⌃A etc. change the text in ways we can't follow
            return true
        }

        switch keyCode {
        case kVK_Delete:
            if flags.contains(.maskAlternate) || buffer.isEmpty {
                reset()
            } else {
                buffer.removeLast()
                refreshSuggestions()
            }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab:
            let expanded = canExpand && (event.copy().map { expandIfMatched(ending: .key($0)) } ?? false)
            if !expanded, let copy = event.copy() { logNearMiss(ending: .key(copy), optionHeld: !canExpand) }
            buffer = ""
            endWord()
            return !expanded
        case kVK_Escape, kVK_ForwardDelete, kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_Help:
            reset()
            return true
        default:
            break
        }

        let typed = event.typedCharacters
        if typed.isEmpty { return true } // e.g. the first half of a dead-key accent
        let isNonText = typed.unicodeScalars.contains {
            (0xF700...0xF8FF).contains($0.value) || $0.properties.generalCategory == .control
        }
        if isNonText { // function keys and the like
            reset()
            return true
        }

        for (index, character) in typed.enumerated() {
            if AbbreviationMatcher.isWordEnd(character) {
                // Only the last character of a key press can set one off. Some key presses
                // type two (an accent key followed by a letter it can't go on), and the
                // expansion replays just one character.
                let isLast = index == typed.count - 1
                if canExpand, isLast, expandIfMatched(ending: .character(character)) {
                    buffer = String(character)
                    endWord()
                    return false
                }
                logNearMiss(ending: .character(character), optionHeld: !canExpand, notLast: !isLast)
                if character.isWhitespace { endWord() }
            }
            buffer.append(character)
        }
        if buffer.count > maxBufferLength { buffer = String(buffer.suffix(maxBufferLength)) }
        refreshSuggestions()
        return true
    }

    // MARK: Suggestions

    /// ↑↓ move, Tab inserts, Esc hides. Returns true if the key was used.
    private func handleSuggestionKey(_ keyCode: Int) -> Bool {
        let suggestions = controller.suggestions
        switch keyCode {
        case kVK_DownArrow:
            suggestions.moveSelection(by: 1)
        case kVK_UpArrow:
            suggestions.moveSelection(by: -1)
        case kVK_Escape:
            suggestions.hide()
            suggestionsDismissed = true
        case kVK_Tab:
            guard let list = suggestions.list, let item = suggestions.selectedItem else { return false }
            suggestions.hide()
            let match = AbbreviationMatch(macro: item.macro, typed: list.typed, abbreviation: item.abbreviation)
            buffer = ""
            endWord()
            startExpansion(match, ending: .none, title: "\(list.typed) + Tab in the suggestion list: expanding \(item.abbreviation)")
        default:
            return false
        }
        return true
    }

    private func refreshSuggestions() {
        let settings = controller.store.settings
        guard settings.showSuggestions, !suggestionsDismissed,
              let list = AbbreviationMatcher.suggestions(for: buffer, entries: controller.store.abbreviationEntries),
              list.items.count >= 2
        else {
            controller.suggestions.hide()
            return
        }
        controller.suggestions.show(list)
    }

    /// The current word is finished (or abandoned): hide suggestions, allow them again next word.
    private func endWord() {
        suggestionsDismissed = false
        controller.suggestions.hide()
    }

    // MARK: Expansion

    /// Expands (or, after a backslash, un-escapes) the abbreviation the buffer ends with.
    /// Returns true if it did, in which case the runner replays the word-ending key.
    private func expandIfMatched(ending: WordEnd) -> Bool {
        guard let match = AbbreviationMatcher.match(in: buffer, entries: controller.store.abbreviationEntries)
        else { return false }
        if match.isEscaped {
            let logID = log.add("\\\(match.typed) + \(ExpansionLog.describe(ending)): leaving it as typed (backslash)")
            let number = beginExpansion(logID: logID)
            controller.runner.removeEscape(match, ending: ending, logID: logID) { [weak self] in self?.postFence(number) }
        } else {
            startExpansion(match, ending: ending, title: "\(match.typed) + \(ExpansionLog.describe(ending)): expanding")
        }
        return true
    }

    /// Notes in the log why one of the abbreviations, just typed and ended, didn't expand.
    /// Other words are never noted.
    private func logNearMiss(ending: WordEnd, optionHeld: Bool, notLast: Bool = false) {
        let entries = controller.store.abbreviationEntries
        let ended = ExpansionLog.describe(ending)
        if optionHeld || notLast, let match = AbbreviationMatcher.match(in: buffer, entries: entries), !match.isEscaped {
            let reason = optionHeld
                ? "⌥ was held, and keys typed with ⌥ never set off an abbreviation."
                : "That key typed two characters at once (an accent key?), and only a key's last character can set one off."
            log.add("\(match.typed) + \(ended): not expanded. \(reason)", isProblem: true)
        } else if let miss = AbbreviationMatcher.nearMiss(in: buffer, entries: entries) {
            log.add("\(miss.typed) + \(ended): not expanded. \(miss.reason)", isProblem: true)
        }
    }

    private func startExpansion(_ match: AbbreviationMatch, ending: WordEnd, title: String) {
        let pressesAtStart = keyPressCount
        let logID = log.add(title)
        let number = beginExpansion(logID: logID)
        controller.runner.expand(match, ending: ending, logID: logID) { [weak self] undo in
            guard let self else { return }
            // Only offer undo if Delete would be the very next key press. (Keys held
            // back meanwhile don't count yet: if the first is Delete, it undoes.)
            if let undo, keyPressCount == pressesAtStart { pendingUndo = undo }
            postFence(number)
        }
    }

    /// From now until the expansion's own key presses have all gone by, the user's are held back.
    private func beginExpansion(logID: UUID?) -> Int {
        expansionNumber += 1
        let number = expansionNumber
        isExpanding = true
        expansionLogID = logID
        // A safety net, so the keyboard is never held for long even if the fence never
        // comes back. Time spent in our {input:…} prompt doesn't count.
        Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(3))
            } while FloatingPanel.isOwnPanelKey
            guard let self, finishExpansion(number) else { return }
            log.note(logID, "Let held-back keys go after 3 seconds: the end-of-expansion marker never came back.", isProblem: true)
        }
        return number
    }

    /// Sends a "fence" after the runner's key presses. It's not enough to stop holding
    /// keys once the runner is done: while it was busy, the user's key presses queued up
    /// in front of the runner's at the tap. The fence comes back through the tap behind
    /// all of them, so everything the user typed before it has been held back.
    private func postFence(_ number: Int) {
        // A modifier event that leaves the modifiers as they are, so it changes nothing
        // even if it ever got past us. (macOS drops key presses of unused keys.)
        guard isRunning, let event = CGEvent(source: nil) else {
            finishExpansion(number)
            return
        }
        event.type = .flagsChanged
        event.flags = CGEventSource.flagsState(.combinedSessionState)
        event.setIntegerValueField(.eventSourceUserData, value: fenceMarker | Int64(number))
        event.post(tap: .cghidEventTap)
    }

    /// Sends on the held-back key presses, in order, after the expansion's own. They come
    /// back through the tap like any other typing, so they can set off abbreviations too.
    @discardableResult
    private func finishExpansion(_ number: Int) -> Bool {
        guard isExpanding, number == expansionNumber else { return false }
        isExpanding = false
        let keys = heldKeys
        heldKeys = []
        if !keys.isEmpty {
            log.note(expansionLogID, "Held back \(keys.count) key \(keys.count == 1 ? "press" : "presses") typed meanwhile, and sent \(keys.count == 1 ? "it" : "them") on after.")
        }
        for key in keys {
            key.post(tap: .cghidEventTap)
            if let up = key.copy() {
                up.type = .keyUp
                up.post(tap: .cghidEventTap)
            }
        }
        return true
    }
}

/// Marks the fence event that follows an expansion ("Fenc", then the expansion's number).
nonisolated private let fenceMarker: Int64 = 0x4665_6E63 << 32

// The tap is attached to the main run loop, so this always runs on the main thread.
nonisolated private func keyboardTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    // Safe: we're already on the main thread (see above).
    nonisolated(unsafe) let event = event
    nonisolated(unsafe) let monitorPointer = userInfo
    let pass = MainActor.assumeIsolated {
        Unmanaged<KeyboardMonitor>.fromOpaque(monitorPointer).takeUnretainedValue().handle(type, event)
    }
    return pass ? Unmanaged.passUnretained(event) : nil
}

extension CGEvent {
    /// The text this key press types, honoring the keyboard layout and ⇧/⌥.
    var typedCharacters: String {
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
        return String(utf16CodeUnits: chars, count: length)
    }
}
