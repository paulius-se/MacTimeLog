import AppKit
import ApplicationServices
import MacTimeLogCore

/// Creates a pre-filled, visible draft in Apple Mail. The user reviews and sends it.
///
/// Mail's scripting dictionary can't choose plain text, so the draft is created with the report
/// and then switched with Format › Make Plain Text via UI scripting (needs Accessibility
/// permission). Without the permission the draft is still created. The body can't be inserted
/// after the window opens: Mail would then send it as a quote ("> " on every line).
@MainActor
enum MailDraft {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    enum PlainTextResult: Equatable {
        /// The draft was switched to plain text.
        case converted
        /// Mail already composes plain text.
        case alreadyPlain
        /// MacTimeLog has no Accessibility permission, so the draft was left as it is.
        case noAccessibilityPermission
        /// UI scripting failed (menu not found, permission for System Events denied, …).
        case failed(String)
    }

    /// Values are passed as Apple event parameters, not spliced into the script source,
    /// so quotes, tabs and line breaks in the report arrive exactly as they are.
    private static let source = """
    on makeDraft(theSubject, theBody, theRecipients, theSender, tryPlainText)
        -- The body must be given when the message is created. Setting it after the window is open
        -- makes Mail treat it as shared content and send it quoted ("> " on every line).
        tell application "Mail"
            set newMessage to make new outgoing message with properties {subject:theSubject, content:theBody, visible:true}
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

    @discardableResult
    static func create(subject: String, body: String, recipients: [String], sender: String) throws -> PlainTextResult {
        guard let script = NSAppleScript(source: source) else {
            throw Failure(message: "Couldn't prepare the Mail script.")
        }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error) else { throw failure(from: error) }

        let canUseAccessibility = accessibilityTrusted()

        let recipientList = NSAppleEventDescriptor.list()
        for (index, address) in recipients.enumerated() {
            recipientList.insert(NSAppleEventDescriptor(string: address), at: index + 1)
        }
        let parameters = NSAppleEventDescriptor.list()
        parameters.insert(NSAppleEventDescriptor(string: subject), at: 1)
        parameters.insert(NSAppleEventDescriptor(string: body), at: 2)
        parameters.insert(recipientList, at: 3)
        parameters.insert(NSAppleEventDescriptor(string: sender), at: 4)
        parameters.insert(NSAppleEventDescriptor(boolean: canUseAccessibility), at: 5)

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

        switch result.stringValue ?? "" {
        case "converted": return .converted
        case "already": return .alreadyPlain
        case "skipped": return .noAccessibilityPermission
        case let other: return .failed(other)
        }
    }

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
