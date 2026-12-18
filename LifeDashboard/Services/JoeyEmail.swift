import SwiftUI

// MARK: - Joey writes emails, sent after you approve (12 Dec)

/// From the JARVIS caption "next up, him writing them": Joey can write an email or a reply
/// ("reply to Sam and say Thursday works", "email the landlord about the leak") and send it
/// from your Gmail, but only after you've seen the exact email (to, subject and every word) and
/// said yes, the same way his WhatsApp messages work. Joey chose "send after I approve" on
/// 12 Dec. Replies go into the original thread.
///
/// Joey's send_email tool, given to him only while UserDefaults joey.email is on (off;
/// Settings, Joey, "Controlling the Mac"). Turning it on adds Gmail's send permission to the
/// Google sign-in, so you sign in to Google once more (Mail screen); joey.email.granted records
/// that Google agreed. Plain text only, one recipient, no attachments. Nothing while Tap In is
/// Away. Nothing is sent anywhere new: it's your own Gmail account, which Life Dashboard already
/// reads.
enum JoeyEmail {
    nonisolated static let key = "joey.email"
    nonisolated static let grantedKey = "joey.email.granted"
    nonisolated static let toolName = "send_email"

    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    nonisolated static func toolDefinition() -> [String: Any] {
        ClaudeAPI.tool(toolName, "Write and send one email from the user's Gmail. The user is always shown the exact email and asked to approve it first; if they say no, nothing is sent. To reply, pass reply_to_id (an id from the mail tools) and it goes in the same thread. The recipient must be an email address: look a name up with contacts first, or ask. Write in the user's voice: short, friendly, Australian spelling, signed with just their first name if you know it.", [
            "to": ClaudeAPI.string("The recipient's email address"),
            "subject": ClaudeAPI.string("Subject (for a reply, Re: and the original subject)"),
            "body": ClaudeAPI.string("The whole email, plain text"),
            "reply_to_id": ClaudeAPI.string("Optional: the Gmail message id being replied to")
        ], required: ["to", "subject", "body"])
    }

    /// Joey's answer for send_email.
    @MainActor
    static func joey(to rawTo: String, subject: String, body: String, replyTo: String) async -> String {
        guard isOn else {
            return "Sending emails is switched off (Settings, Joey, \u{201C}Joey can send emails after I approve\u{201D}). Offer the text so they can send it themselves."
        }
        guard TapIn.shared.state == .home else {
            return "Tap In is Away, so no email is sent. Say so in one short sentence."
        }
        guard GmailService.shared.isConnected else {
            return "Gmail isn't connected. The user can sign in to Google on the Mail screen."
        }
        let to = rawTo.trimmingCharacters(in: .whitespacesAndNewlines)
        // One plain address only: no names, no lists, nothing that could add hidden headers.
        let addressPattern = #"^[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
        guard to.range(of: addressPattern, options: .regularExpression) != nil else {
            return "\u{201C}\(to)\u{201D} isn't an email address. Look the person up with contacts, or ask the user for their address."
        }
        let cleanSubject = subject.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBody.isEmpty else { return "The email has no words yet." }

        // The user sees exactly what goes.
        let preview = "Send this email?\n\nTo: \(to)\nSubject: \(cleanSubject)\n\n\(cleanBody)"
        guard await Assistant.shared.requestApproval(preview) else { return "declined: nothing was sent" }
        do {
            try await GmailService.shared.send(to: to, subject: cleanSubject, body: cleanBody,
                                               replyTo: replyTo.isEmpty ? nil : replyTo)
            return "Sent to \(to). Confirm in a few words."
        } catch {
            return "It didn't send: \(error.localizedDescription)"
        }
    }
}

/// The switch, in Settings, Joey, "Controlling the Mac".
struct JoeyEmailSettings: View {
    @AppStorage(JoeyEmail.key) private var isOn = false
    @AppStorage(JoeyEmail.grantedKey) private var granted = false
    @ObservedObject private var google = GoogleSignIn.shared

    var body: some View {
        Toggle("Joey can send emails after I approve", isOn: $isOn)
            .onChange(of: isOn) { _, on in if !on { granted = false } }
        if isOn && !granted {
            HStack {
                Text("Google needs to give permission to send. Sign in once more:")
                    .font(.callout)
                    .foregroundStyle(Theme.ember)
                Button("Sign in to Google") { google.start() }
                    .disabled(google.isBusy)
            }
        }
        Text("Ask \u{201C}reply to Sam and say Thursday works\u{201D}. Joey writes it, shows you the exact email, and sends it from your Gmail only when you say yes.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
