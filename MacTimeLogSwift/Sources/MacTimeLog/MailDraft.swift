import AppKit
import ApplicationServices

/// Creates a pre-filled, visible plain-text draft in Apple Mail. The user reviews and sends it.
///
/// Why it works this way (verified against Mail 16):
/// - Mail's scripting can't choose plain text, so the draft is switched with
///   Format › Make Plain Text via UI scripting (needs Accessibility permission).
/// - Text given through Mail's `content` property is treated as "shared content": it is shown
///   indented, gets a leading blank line, loses tabs, and is sent quoted ("> ") if set after the
///   window opened. So the body is *pasted* into the plain-text draft instead, like typed text.
/// - Without Accessibility, the empty draft is created and the report is left on the clipboard
///   for the user to paste.
@MainActor
enum MailDraft {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    enum Outcome: Equatable {
        /// Plain-text draft with the report pasted in; the clipboard was restored.
        case done
        /// The draft exists but the report still has to be pasted: it is on the clipboard.
        case needsManualPaste(reason: String, alreadyPlainText: Bool)
    }

    /// Values are passed as Apple event parameters, not spliced into the script source.
    private static let source = """
    on makeDraft(theSubject, theRecipients, theSender, tryPlainText)
        tell application "Mail"
            set newMessage to make new outgoing message with properties {subject:theSubject, visible:true}
            tell newMessage
                repeat with anAddress in theRecipients
                    make new to recipient at end of to recipients with properties {address:(anAddress as text)}
                end repeat
                if theSender is not "" then set sender to theSender
            end tell
            activate
        end tell

        set plainResult to "skipped"
        if tryPlainText then
            try
                tell application "System Events"
                    tell process "Mail"
                        set frontmost to true
                        set formatMenu to menu 1 of menu bar item "Format" of menu bar 1
                        -- Wait until the new draft window is key and the Format menu applies to it.
                        set plainResult to "menu item not found"
                        repeat 30 times
                            if exists menu item "Make Plain Text" of formatMenu then
                                if enabled of menu item "Make Plain Text" of formatMenu then
                                    click menu item "Make Plain Text" of formatMenu
                                    delay 0.2
                                    set plainResult to "converted"
                                    exit repeat
                                end if
                            else if exists menu item "Make Rich Text" of formatMenu then
                                set plainResult to "already"
                                exit repeat
                            end if
                            delay 0.1
                        end repeat
                    end tell
                end tell
            on error errorMessage number errorNumber
                set plainResult to "error " & errorNumber & ": " & errorMessage
            end try
        end if
        return plainResult
    end makeDraft
    """

    static func create(subject: String, body: String, recipients: [String], sender: String) throws -> Outcome {
        guard let script = NSAppleScript(source: source) else {
            throw Failure(message: "Couldn't prepare the Mail script.")
        }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error) else { throw failure(from: error) }

        let trusted = accessibilityTrusted()

        let recipientList = NSAppleEventDescriptor.list()
        for (index, address) in recipients.enumerated() {
            recipientList.insert(NSAppleEventDescriptor(string: address), at: index + 1)
        }
        let parameters = NSAppleEventDescriptor.list()
        parameters.insert(NSAppleEventDescriptor(string: subject), at: 1)
        parameters.insert(recipientList, at: 2)
        parameters.insert(NSAppleEventDescriptor(string: sender), at: 3)
        parameters.insert(NSAppleEventDescriptor(boolean: trusted), at: 4)

        let event = NSAppleEventDescriptor(
            eventClass: fourCharCode("ascr"),   // kASAppleScriptSuite
            eventID: fourCharCode("psbr"),      // kASSubroutineEvent
            targetDescriptor: .currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setDescriptor(NSAppleEventDescriptor(string: "makedraft"), forKeyword: fourCharCode("snam"))  // keyASSubroutineName
        event.setDescriptor(parameters, forKeyword: keyDirectObject)

        let result = script.executeAppleEvent(event, error: &error)
        if let error { throw failure(from: error) }

        let plainResult = result.stringValue ?? ""
        let isPlain = plainResult == "converted" || plainResult == "already"

        guard trusted else {
            leaveOnClipboard(body)
            return .needsManualPaste(
                reason: "MacTimeLog doesn't have Accessibility permission, which it needs to switch the draft to plain text and paste the report.",
                alreadyPlainText: false)
        }
        guard isPlain else {
            leaveOnClipboard(body)
            return .needsManualPaste(reason: "Switching the draft to plain text failed (\(plainResult)).",
                                     alreadyPlainText: false)
        }
        if let problem = paste(body, intoDraftTitled: subject) {
            leaveOnClipboard(body)
            return .needsManualPaste(reason: problem, alreadyPlainText: true)
        }
        return .done
    }

    // MARK: - Pasting into the draft

    /// Focuses the body of Mail's draft window and pastes `text` with ⌘V, then restores the
    /// clipboard. Returns a problem description, or nil on success.
    private static func paste(_ text: String, intoDraftTitled title: String) -> String? {
        guard let mail = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").first else {
            return "Mail isn't running."
        }
        let app = AXUIElementCreateApplication(mail.processIdentifier)

        // Windows are listed front to back, so the first match is the new draft.
        var body: AXUIElement?
        var window: AXUIElement?
        for _ in 0..<20 {
            let windows = (copy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            if let w = windows.first(where: { (copy($0, kAXTitleAttribute) as? String) == title }),
               let web = firstDescendant(of: w, role: "AXWebArea") {
                window = w
                body = web
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard let window, let body else { return "Couldn't find the message body of the new draft." }

        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        guard AXUIElementSetAttributeValue(body, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
            return "Couldn't place the cursor in the message body."
        }
        Thread.sleep(forTimeInterval: 0.2)

        let pasteboard = NSPasteboard.general
        let saved = snapshot(of: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        let source = CGEventSource(stateID: .hidSystemState)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: keyDown) else {  // "v"
                return "Couldn't send the paste command to Mail."
            }
            event.flags = .maskCommand
            event.postToPid(mail.processIdentifier)
        }
        // Give Mail time to read the clipboard before restoring it.
        Thread.sleep(forTimeInterval: 0.6)
        restore(saved, to: pasteboard)
        return nil
    }

    private static func leaveOnClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func snapshot(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type, $0) } })
        }
    }

    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        pasteboard.writeObjects(items.map { data in
            let item = NSPasteboardItem()
            for (type, value) in data { item.setData(value, forType: type) }
            return item
        })
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func firstDescendant(of element: AXUIElement, role: String) -> AXUIElement? {
        if (copy(element, kAXRoleAttribute) as? String) == role { return element }
        for child in (copy(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            if let found = firstDescendant(of: child, role: role) { return found }
        }
        return nil
    }

    // MARK: - Permissions & errors

    /// Whether MacTimeLog may use UI scripting. Asks macOS to show its permission prompt
    /// once per launch when it may not.
    private static var didPromptForAccessibility = false
    private static func accessibilityTrusted() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !didPromptForAccessibility {
            didPromptForAccessibility = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return false
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func failure(from error: NSDictionary?) -> Failure {
        let number = error?[NSAppleScript.errorNumber] as? Int
        if number == -1743 {
            return Failure(message: """
            MacTimeLog isn't allowed to control Mail. Allow it in System Settings › Privacy & Security › \
            Automation › MacTimeLog › Mail, then try again.
            """)
        }
        let text = error?[NSAppleScript.errorMessage] as? String ?? "Unknown error"
        return Failure(message: "Mail couldn't create the draft: \(text)" + (number.map { " (\($0))" } ?? ""))
    }

    private static func fourCharCode(_ string: String) -> FourCharCode {
        string.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }
}
