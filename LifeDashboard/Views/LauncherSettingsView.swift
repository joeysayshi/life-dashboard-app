import SwiftUI

/// Settings, Search: the Raycast-style search box. Its shortcut, window shortcuts, clipboard
/// history, your quicklinks and snippets, and the app list.
struct LauncherSettingsView: View {
    @ObservedObject private var clipboard = ClipboardHistory.shared
    @ObservedObject private var windows = WindowShortcuts.shared
    @ObservedObject private var library = LauncherLibrary.shared
    @ObservedObject private var apps = AppIndex.shared
    @ObservedObject private var launcher = Launcher.shared

    @State private var confirmClear = false
    @State private var newLinkName = ""
    @State private var newLinkKeyword = ""
    @State private var newLinkURL = ""
    @State private var newLinkInBrowser = false
    @State private var newSnippetName = ""
    @State private var newSnippetKeyword = ""
    @State private var newSnippetText = ""
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Search from anywhere") {
                GlobalSearchSettings()
            }

            Section("Window shortcuts") {
                Toggle("Move the front window with ⌃⌥ and a key", isOn: $windows.isOn)
                Text("⌃⌥← → ↑ ↓ halves, ⌃⌥↩ maximize, ⌃⌥C centre, ⌃⌥U I J K quarters, ⌃⌥D F G thirds, ⌃⌥E T two thirds, ⌃⌥N next display, ⌃⌥⌫ restore. Every one is also in the search box: type \"left half\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !windows.taken.isEmpty {
                    Label("Already used by macOS or another app: \(windows.taken.joined(separator: ", "))", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warn)
                }
                accessibilityRow
            }

            Section("Clipboard history") {
                Toggle("Keep a history of what you copy", isOn: $clipboard.isOn)
                Picker("Keep things for", selection: $clipboard.keepDays) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .disabled(!clipboard.isOn)
                HStack {
                    Text("\(clipboard.items.count) things kept, \(clipboard.items.filter { $0.pinned }.count) pinned")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear History…") { confirmClear = true }
                        .disabled(clipboard.items.isEmpty)
                }
                Text("Text, links and files you copy, kept only on this Mac in a file only you can read. Anything a password manager marks as secret is never kept, nor anything copied while Tap In is Away. Pinned things stay until you unpin them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Quicklinks") {
                Text("Type a keyword, a space and your words: \"yt lofi\" searches YouTube. Built in: \(Quicklink.standard.map { "\($0.keyword) \($0.name)" }.joined(separator: ", ")). Yours can replace a built-in keyword.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(library.quicklinks) { link in
                    HStack {
                        Image(systemName: link.symbol)
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(link.name)  ·  \(link.keyword)")
                            Text(link.url)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if link.inBrowser {
                            Text("Life Dashboard browser")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            library.quicklinks.removeAll { $0.id == link.id }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.warn)
                        .help("Remove")
                    }
                }
                TextField("Name", text: $newLinkName, prompt: Text("Bunnings"))
                TextField("Keyword", text: $newLinkKeyword, prompt: Text("bun"))
                TextField("Address", text: $newLinkURL, prompt: Text("https://www.bunnings.com.au/search/products?q={query}"))
                Toggle("Open in Life Dashboard's browser", isOn: $newLinkInBrowser)
                HStack {
                    Text("Put {query} where your words go, or leave it out to just open the address.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Add Quicklink", action: addLink)
                        .disabled(!canAddLink)
                }
            }

            Section("Snippets") {
                Text("Text you paste often. Find one in the search box by name or keyword and press Return to paste it into the app you're in. {date}, {time} and {clipboard} are filled in when it's pasted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(library.snippets) { snippet in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(snippet.keyword.isEmpty ? snippet.name : "\(snippet.name)  ·  \(snippet.keyword)")
                            Text(snippet.text)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Button {
                            library.snippets.removeAll { $0.id == snippet.id }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.warn)
                        .help("Remove")
                    }
                }
                TextField("Name", text: $newSnippetName, prompt: Text("My address"))
                TextField("Keyword", text: $newSnippetKeyword, prompt: Text("addr (optional)"))
                TextField("Text", text: $newSnippetText, prompt: Text("What gets pasted"), axis: .vertical)
                    .lineLimit(2...6)
                HStack {
                    Spacer()
                    Button("Add Snippet", action: addSnippet)
                        .disabled(newSnippetName.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newSnippetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Handy tools") {
                // "uuid", "roll 2d6", "#ff8800", clipboard tools, colour picker… (Services/Launcher/LauncherTools.swift).
                LauncherToolsSettings()
                // "todo …", "journal …", "jot …" and ⌘K on tasks and habits (Services/Launcher/LauncherLife.swift).
                LauncherLifeSettings()
                // System Settings panes and Finder helpers (Services/Launcher/LauncherMacRows.swift).
                LauncherMacRowsSettings()
                // Check-in from the box, stopwatch and Breathe (Services/Launcher/LauncherLog.swift).
                LauncherLogSettings()
                // Toolbox rows (Views/ToolboxMore.swift).
                ToolboxPaletteSettings()
                // Box, 4-7-8 and Calm breathing, longer breaks and a soft sound (Services/Launcher/BreatheMore.swift).
                BreatheMoreSettings()
                // Strong passwords, passphrases and PINs (Services/Launcher/LauncherPasswords.swift).
                LauncherPasswordsSettings()
            }

            Section("Focus from the search box") {
                FocusQuickStartSettings()
                FocusControlSettings()
                FocusRecentPaletteSettings()
                FocusAgainJoeySettings()
                FocusTonightPaletteSettings()
                FocusSongsPaletteSettings()
                SongOfYearPaletteSettings()
            }

            Section("Tap In from the search box") {
                GoodnightPaletteSettings()
                PhotosToCheckPaletteSettings()
                GreetingAgainPaletteSettings()
            }

            Section("Keys cards from the search box") {
                // "Show the Keys Card" and "Keys Cards Everywhere" rows (Services/Launcher/KeysCardsPalette.swift).
                KeysCardsPaletteSettings()
                // ⌘↩ "Show Its Keys Card" on the Today and welcome rows (Services/Launcher/KeysCardsScreenAction.swift).
                KeysCardsScreenActionSettings()
                // “Try it”: opens the box with “Today” typed (Services/Launcher/KeysCardsTryIt.swift).
                KeysCardsTryItSettings()
                // The second “Try it”: opens the box over the welcome with “welcome” typed (Services/Launcher/KeysCardsWelcomeTryIt.swift).
                KeysCardsWelcomeTryItSettings()
                // “Try them both” links on the ⌘↩ checkbox's note (Services/Launcher/KeysCardsTryBoth.swift).
                KeysCardsTryBothSettings()
            }

            Section("Updates from the search box") {
                // "Build Now" when new code is waiting to build (Services/Launcher/BuildNowPalette.swift).
                BuildNowPaletteSettings()
                // "What's New": features added since you last tapped out (Services/Launcher/WhatsNewPalette.swift).
                WhatsNewPaletteSettings()
            }

            Section("Apps and history") {
                HStack {
                    Text(apps.isScanning ? "Looking for apps…" : "\(apps.apps.count) apps found in Applications")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Look Again") { apps.refresh() }
                        .disabled(apps.isScanning)
                }
                HStack {
                    Text("\(launcher.favourites.count) favourites. What you pick often moves up the results.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Forget What I Pick") { launcher.clearHistory() }
                        .disabled(launcher.usage.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear clipboard history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { clipboard.clear() }
        } message: {
            Text("Everything you copied is forgotten, apart from pinned things.")
        }
        .onAppear { trusted = AXIsProcessTrusted() }
    }

    @ViewBuilder
    private var accessibilityRow: some View {
        HStack {
            if trusted {
                Label("Accessibility is on: windows can be moved and pasting goes straight into apps", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
            } else {
                Label("Moving windows and pasting into other apps need Accessibility", systemImage: "hand.raised.fill")
                    .foregroundStyle(Theme.ember)
                Spacer()
                Button("Allow…") {
                    MacControl.askToControl()
                    MacControl.openPrivacySettings("Privacy_Accessibility")
                }
                Button("Check Again") { trusted = AXIsProcessTrusted() }
            }
        }
    }

    private var canAddLink: Bool {
        let name = newLinkName.trimmingCharacters(in: .whitespaces)
        let keyword = newLinkKeyword.trimmingCharacters(in: .whitespaces)
        let address = newLinkURL.trimmingCharacters(in: .whitespaces)
        return !name.isEmpty && !keyword.isEmpty && !keyword.contains(" ") && address.contains(":")
    }

    private func addLink() {
        let link = Quicklink(name: newLinkName.trimmingCharacters(in: .whitespaces),
                             keyword: newLinkKeyword.trimmingCharacters(in: .whitespaces).lowercased(),
                             url: newLinkURL.trimmingCharacters(in: .whitespaces),
                             inBrowser: newLinkInBrowser)
        library.quicklinks.removeAll { $0.keyword.lowercased() == link.keyword }
        library.quicklinks.append(link)
        newLinkName = ""
        newLinkKeyword = ""
        newLinkURL = ""
        newLinkInBrowser = false
    }

    private func addSnippet() {
        library.snippets.append(Snippet(name: newSnippetName.trimmingCharacters(in: .whitespaces),
                                        keyword: newSnippetKeyword.trimmingCharacters(in: .whitespaces).lowercased(),
                                        text: newSnippetText))
        newSnippetName = ""
        newSnippetKeyword = ""
        newSnippetText = ""
    }
}
