import SwiftUI
import CoreServices

/// Everything Raycast-like the search box offers on top of Life Dashboard's own screens and
/// commands: apps, window moves, system commands, quicklinks, snippets, the calculator, and
/// lists for clipboard history, files, emoji and running apps.
@MainActor
enum LauncherSources {

    // MARK: Always there

    static func commands() -> [PaletteCommand] {
        var list: [PaletteCommand] = []
        list += utilities()
        list += apps()
        list += windows()
        list += system()
        list += AppTheme.paletteCommands()
        list += BrightnessSchedule.paletteCommands()
        list += GoodnightPalette.paletteCommands()
        list += PhotosToCheckPalette.paletteCommands()
        list += GreetingAgain.paletteCommands()
        list += KeysCardsPalette.paletteCommands()
        // "Build Now" when new code is waiting to build (Services/Launcher/BuildNowPalette.swift; off at first).
        list += BuildNowPalette.paletteCommands()
        // "What's New": features added since you last tapped out (Services/Launcher/WhatsNewPalette.swift; off at first).
        list += WhatsNewPalette.paletteCommands()
        // Joey's running timers with +1 min and cancel (Services/JoeyTimersMore.swift; off at first).
        list += JoeyTimersMore.paletteCommands()
        // Clipboard tools, the colour picker and Copy Text from Screen (Services/Launcher/LauncherTools.swift).
        list += LauncherTools.commands()
        // System Settings panes, Finder helpers, Clear the Clipboard (Services/Launcher/LauncherMacRows.swift).
        list += LauncherMacRows.commands()
        // Water, coffee, stopwatch and Breathe (Services/Launcher/LauncherLog.swift).
        list += LauncherLog.commands()
        // Toolbox tools (Views/ToolboxView.swift) and its quick rows (Views/ToolboxMore.swift).
        list += ToolboxStore.paletteCommands()
        list += ToolboxMore.commands()
        // "Generate a Password" (Services/Launcher/LauncherPasswords.swift).
        list += LauncherPasswords.commands()
        list += quicklinks()
        list += snippets()
        return list
    }

    /// The Raycast-style commands that open a list.
    static func utilities() -> [PaletteCommand] {
        let history = ClipboardHistory.shared
        return [
            PaletteCommand(id: "launcher.clipboard", title: "Clipboard History",
                           subtitle: history.isOn ? "\(history.items.count) things you copied" : "Switched off",
                           symbol: "doc.on.clipboard.fill", group: "Commands", keywords: "paste copied copy history clip",
                           accessory: "Command", opens: clipboardList()) {},
            PaletteCommand(id: "launcher.files", title: "Search Files", subtitle: "Anything in your home folder, by name",
                           symbol: "doc.text.magnifyingglass", group: "Commands", keywords: "find file folder document finder spotlight",
                           accessory: "Command", opens: filesList()) {},
            PaletteCommand(id: "launcher.emoji", title: "Search Emoji", subtitle: "Find one and paste it",
                           symbol: "face.smiling.inverse", group: "Commands", keywords: "emoji smiley symbols characters",
                           accessory: "Command", opens: emojiList()) {},
            PaletteCommand(id: "launcher.quit", title: "Quit Applications", subtitle: "Every app that's open, to quit or force quit",
                           symbol: "xmark.app.fill", group: "Commands", keywords: "kill close force quit running process",
                           accessory: "Command", opens: quitList()) {},
            PaletteCommand(id: "launcher.snippets", title: "Search Snippets", subtitle: "Text you paste often",
                           symbol: "text.quote", group: "Commands", keywords: "snippet text expand template paste",
                           accessory: "Command", opens: snippetsList()) {},
            PaletteCommand(id: "launcher.windows", title: "Window Management", subtitle: "Halves, thirds, quarters, maximize, next display",
                           symbol: "rectangle.split.2x1.fill", group: "Commands", keywords: "window move resize snap tile",
                           accessory: "Command", opens: windowList()) {}
        ]
    }

    // MARK: Applications

    static func apps() -> [PaletteCommand] {
        let index = AppIndex.shared
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let ownID = Bundle.main.bundleIdentifier
        return index.apps.filter { $0.bundleID != ownID }.map { app in
            let isRunning = app.bundleID.map { running.contains($0) } ?? false
            var actions: [PaletteAction] = [
                PaletteAction(title: "Show in Finder", symbol: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([app.url])
                },
                PaletteAction(title: "Copy Path", symbol: "doc.on.doc") {
                    Paste.copy(app.url.path)
                }
            ]
            if isRunning {
                actions.insert(PaletteAction(title: "Quit \(app.name)", symbol: "xmark.circle") {
                    AppIndex.shared.isRunning(app)?.terminate()
                }, at: 0)
                actions.append(PaletteAction(title: "Hide \(app.name)", symbol: "eye.slash") {
                    AppIndex.shared.isRunning(app)?.hide()
                })
                actions.append(PaletteAction(title: "Force Quit \(app.name)", symbol: "exclamationmark.octagon") {
                    AppIndex.shared.isRunning(app)?.forceTerminate()
                })
            }
            return PaletteCommand(id: "app.\(app.url.path)", title: app.name, subtitle: "",
                                  symbol: "app.fill", group: "Applications",
                                  keywords: "app application " + (app.bundleID ?? ""),
                                  icon: index.icon(for: app), accessory: isRunning ? "Running" : "Application",
                                  verb: "Open Application", actions: actions, boost: 12) {
                AppIndex.shared.open(app)
            }
        }
    }

    // MARK: Windows

    static func windows() -> [PaletteCommand] {
        WindowSpot.allCases.map { spot in
            PaletteCommand(id: "window.\(spot.rawValue)", title: spot.title, subtitle: "Move the front window",
                           symbol: spot.symbol, group: "Window Management", keywords: "window move resize snap tile",
                           accessory: spot.shortcutLabel.isEmpty ? "Window" : spot.shortcutLabel, verb: "Move Window") {
                WindowManager.apply(spot)
            }
        }
    }

    static func windowList() -> PaletteList {
        PaletteList(id: "windows", title: "Window Management", symbol: "rectangle.split.2x1.fill",
                    placeholder: "Move the front window…") { query in
            let words = PaletteView.words(query)
            return windows().filter { words.isEmpty || $0.matches(words) }
        }
    }

    // MARK: System

    static func system() -> [PaletteCommand] {
        let launcher = Launcher.shared
        var list: [PaletteCommand] = [
            PaletteCommand(id: "system.lock", title: "Lock Screen", subtitle: "", symbol: "lock.fill",
                           group: "System", keywords: "lock away", accessory: "System", verb: "Lock") {
                Task { await MacActions.lockScreen() }
            },
            PaletteCommand(id: "system.sleep", title: "Sleep", subtitle: "", symbol: "moon.zzz.fill",
                           group: "System", keywords: "sleep mac", accessory: "System", verb: "Sleep") {
                Task { await MacActions.power("sleep") }
            },
            PaletteCommand(id: "system.displays", title: "Sleep Displays", subtitle: "", symbol: "display",
                           group: "System", keywords: "screen off monitor", accessory: "System", verb: "Sleep Displays") {
                Task { await MacActions.sleepDisplay() }
            },
            PaletteCommand(id: "system.restart", title: "Restart", subtitle: "Asks first", symbol: "arrow.clockwise.circle.fill",
                           group: "System", keywords: "reboot", accessory: "System", verb: "Restart") {
                if confirm("Restart this Mac?", "Apps will be asked to quit first.", button: "Restart") {
                    Task { await MacActions.power("restart") }
                }
            },
            PaletteCommand(id: "system.shutdown", title: "Shut Down", subtitle: "Asks first", symbol: "power",
                           group: "System", keywords: "turn off power", accessory: "System", verb: "Shut Down") {
                if confirm("Shut down this Mac?", "Apps will be asked to quit first.", button: "Shut Down") {
                    Task { await MacActions.power("shut down") }
                }
            },
            PaletteCommand(id: "system.trash", title: "Empty Trash", subtitle: "Asks first", symbol: "trash.fill",
                           group: "System", keywords: "bin delete", accessory: "System", verb: "Empty Trash") {
                if confirm("Empty the Trash?", "Everything in it is deleted for good.", button: "Empty Trash") {
                    Task { await MacActions.emptyTrash() }
                }
            },
            PaletteCommand(id: "system.eject", title: "Eject All Disks", subtitle: "", symbol: "eject.fill",
                           group: "System", keywords: "usb drive unmount", accessory: "System", verb: "Eject") {
                Task {
                    let result = await Shell.appleScript("tell application \"Finder\" to eject (every disk whose ejectable is true)")
                    LauncherHUD.show(result.ok ? "Ejected" : "Couldn't eject", symbol: "eject.fill")
                }
            },
            PaletteCommand(id: "system.hideOthers", title: "Hide Other Apps", subtitle: "Everything but the app you're in",
                           symbol: "eye.slash.fill", group: "System", keywords: "hide all clean desktop focus",
                           accessory: "System", verb: "Hide") {
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                for app in NSWorkspace.shared.runningApplications
                where app.activationPolicy == .regular && app.processIdentifier != front {
                    app.hide()
                }
            },
            PaletteCommand(id: "system.awake", title: launcher.isKeepingAwake ? "Let the Mac Sleep Again" : "Keep Mac Awake",
                           subtitle: launcher.isKeepingAwake ? "It's being kept awake" : "Stops the Mac and screen sleeping until you turn it off",
                           symbol: launcher.isKeepingAwake ? "cup.and.saucer" : "cup.and.saucer.fill",
                           group: "System", keywords: "caffeinate amphetamine awake sleep prevent coffee",
                           accessory: "System", verb: launcher.isKeepingAwake ? "Turn Off" : "Turn On") {
                Launcher.shared.toggleKeepAwake()
            }
        ]
        list.append(PaletteCommand(id: "system.searchSettings", title: "Search Settings",
                                   subtitle: "Clipboard history, quicklinks, snippets and window shortcuts",
                                   symbol: "slider.horizontal.3", group: "System", keywords: "launcher raycast preferences",
                                   accessory: "Life Dashboard") {
            openSearchSettings()
        })
        return list
    }

    static func openSearchSettings() {
        UserDefaults.standard.set("search", forKey: "settingsPane.section")
        Router.shared.pane = .settings
        TapIn.openMainWindow()
    }

    /// A plain "are you sure?" for anything that can't be undone.
    static func confirm(_ title: String, _ message: String, button: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Quicklinks and snippets

    static func quicklinks() -> [PaletteCommand] {
        LauncherLibrary.shared.allQuicklinks.map { link in
            PaletteCommand(id: "quicklink.\(link.keyword.lowercased())",
                           title: link.needsQuery ? "Search \(link.name)" : link.name,
                           subtitle: link.needsQuery ? "Type \"\(link.keyword) \" then what to look for" : link.url,
                           symbol: link.symbol, group: "Quicklinks", keywords: "quicklink web search \(link.keyword)",
                           accessory: link.keyword, verb: link.needsQuery ? "Type a Search" : "Open Link",
                           fillsQuery: link.needsQuery ? "\(link.keyword) " : nil) {
                link.open("")
            }
        }
    }

    static func snippets() -> [PaletteCommand] {
        LauncherLibrary.shared.snippets.map(snippetRow)
    }

    private static func snippetRow(_ snippet: Snippet) -> PaletteCommand {
        let preview = snippet.text.replacingOccurrences(of: "\n", with: " ")
        return PaletteCommand(id: "snippet.\(snippet.id)", title: snippet.name,
                              subtitle: preview.count > 80 ? String(preview.prefix(80)) + "…" : preview,
                              symbol: "text.quote", group: "Snippets", keywords: "snippet \(snippet.keyword)",
                              accessory: snippet.keyword.isEmpty ? "Snippet" : snippet.keyword, verb: "Paste Snippet",
                              actions: [PaletteAction(title: "Copy Snippet", symbol: "doc.on.doc") { Paste.copy(snippet.expanded) }]) {
            Paste.text(snippet.expanded)
        }
    }

    static func snippetsList() -> PaletteList {
        PaletteList(id: "snippets", title: "Snippets", symbol: "text.quote", placeholder: "Search snippets…") { query in
            let words = PaletteView.words(query)
            var rows = snippets().filter { words.isEmpty || $0.matches(words) }
            rows.append(PaletteCommand(id: "snippets.add", title: "Add a Snippet…", subtitle: "In Settings, Search",
                                       symbol: "plus.circle.fill", group: "Manage", verb: "Open Settings", remember: false) {
                openSearchSettings()
            })
            return rows
        }
    }

    // MARK: Things that depend on what's typed

    /// Rows worked out from the words themselves: the calculator, a quicklink with words,
    /// a definition, a volume level. They go above everything else.
    static func instant(_ query: String) -> [PaletteCommand] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var rows: [PaletteCommand] = []

        if let answer = Calculator.answer(text) {
            rows.append(PaletteCommand(id: "calculator", title: answer.answer, subtitle: answer.question,
                                       symbol: "plus.forwardslash.minus", group: "Calculator",
                                       accessory: "Calculator", verb: "Copy Answer",
                                       actions: [
                                        PaletteAction(title: "Paste Answer", symbol: "doc.on.clipboard") { Paste.text(answer.copyText) },
                                        PaletteAction(title: "Copy Sum and Answer", symbol: "doc.on.doc") {
                                            Paste.copy("\(answer.question) = \(answer.answer)")
                                        }
                                       ],
                                       card: .calculation(question: answer.question, answer: answer.answer, note: answer.note),
                                       remember: false) {
                Paste.copy(answer.copyText, message: "Copied \(answer.answer)")
            })
        }

        // "yt lofi" → search YouTube for lofi.
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2, let link = LauncherLibrary.shared.allQuicklinks.first(where: { $0.keyword.lowercased() == parts[0].lowercased() }),
           link.needsQuery {
            let words = parts[1]
            rows.append(PaletteCommand(id: "quicklink.\(link.keyword.lowercased()).run", title: "Search \(link.name) for \u{201C}\(words)\u{201D}",
                                       subtitle: link.inBrowser ? "Opens in Life Dashboard's browser" : "Opens in your browser",
                                       symbol: link.symbol, group: "Quicklink", accessory: link.keyword, verb: "Open",
                                       remember: false) {
                link.open(words)
            })
        }

        // "define serendipity", from the Mac's own dictionary.
        let lower = text.lowercased()
        if lower.hasPrefix("define ") || lower.hasPrefix("def ") {
            let word = String(text.drop(while: { $0 != " " })).trimmingCharacters(in: .whitespaces)
            if !word.isEmpty {
                let meaning = definition(of: word)
                rows.append(PaletteCommand(id: "define", title: word,
                                           subtitle: meaning.map { $0.count > 140 ? String($0.prefix(140)) + "…" : $0 } ?? "Not in the dictionary. Open Dictionary to look further",
                                           symbol: "character.book.closed.fill", group: "Dictionary", accessory: "Dictionary",
                                           verb: "Open in Dictionary",
                                           actions: meaning.map { text in [PaletteAction(title: "Copy Definition", symbol: "doc.on.doc") { Paste.copy(text) }] } ?? [],
                                           remember: false) {
                    let escaped = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
                    if let url = URL(string: "dict://\(escaped)") { NSWorkspace.shared.open(url) }
                })
            }
        }

        // "volume 30" or "vol 30".
        if parts.count == 2, ["volume", "vol"].contains(parts[0].lowercased()), let level = Int(parts[1]), (0...100).contains(level) {
            rows.append(PaletteCommand(id: "volume.set", title: "Set Volume to \(level)%", subtitle: "The Mac's output volume",
                                       symbol: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", group: "System",
                                       accessory: "System", verb: "Set Volume", remember: false) {
                Task { await MacActions.setVolume(level) }
                LauncherHUD.show("Volume \(level)%", symbol: "speaker.wave.2.fill")
            })
        }

        // "summarise …" hands the words to Joey's Summarise app.
        rows.append(contentsOf: OwnApps.shared.instantRows(text))

        // "focus essay 45" starts a 45 min focus block, area guessed from "essay".
        rows.append(contentsOf: FocusQuickStart.instantRows(text))

        // "stop focusing", "pause focus", "add 15 minutes" while a block runs.
        rows.append(contentsOf: FocusControl.instantRows(text))

        // "timer 10" or "pasta timer 12" starts one of Joey's timers (Services/JoeyTimersMore.swift; off at first).
        rows.append(contentsOf: JoeyTimersMore.instantRows(text))

        // "uuid", "roll 2d6", "#ff8800", "days until christmas", "ip" and the other handy tools
        // (Services/Launcher/LauncherTools.swift; switch launcher.tools, on).
        rows.append(contentsOf: LauncherTools.instantRows(text))

        // "todo …", "journal …", "jot …" (Services/Launcher/LauncherLife.swift; switch launcher.life, on).
        rows.append(contentsOf: LauncherLife.instantRows(text))
        // "now": today's date in several forms (Services/Launcher/LauncherMacRows.swift).
        rows.append(contentsOf: LauncherMacRows.instantRows(text))
        // "mood 4", "energy 3", "sleep 7.5" (Services/Launcher/LauncherLog.swift).
        rows.append(contentsOf: LauncherLog.instantRows(text))
        // "metronome 120", "tabata", "white noise", "alarm 7:30", "sticky …" (Views/ToolboxMore.swift; switch toolbox.quick, on).
        rows.append(contentsOf: ToolboxMore.instantRows(text))
        // "breathe 3", "breathe 478", "breathe calm 5" (Services/Launcher/BreatheMore.swift; switch launcher.breathe.more, on).
        rows.append(contentsOf: BreatheMore.instantRows(text))
        // "password", "pw 24", "passphrase", "pin 6" (Services/Launcher/LauncherPasswords.swift; switch launcher.passwords, on).
        rows.append(contentsOf: LauncherPasswords.instantRows(text))
        return rows
    }

    /// Rows at the very bottom, for when nothing above is right.
    static func fallbacks(_ query: String) -> [PaletteCommand] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var rows: [PaletteCommand] = []
        // "focus essay" with no length: offered here, below the screens and commands.
        rows.append(contentsOf: FocusQuickStart.fallbackRows(text))
        if let google = Quicklink.standard.first {
            rows.append(PaletteCommand(id: "fallback.google", title: "Search Google for \u{201C}\(text)\u{201D}", subtitle: "",
                                       symbol: "magnifyingglass", group: "Use \u{201C}\(text)\u{201D} with…", accessory: "Web",
                                       verb: "Search", remember: false) {
                google.open(text)
            })
        }
        if text.count >= 2 {
            rows.append(PaletteCommand(id: "fallback.files", title: "Search Files for \u{201C}\(text)\u{201D}", subtitle: "",
                                       symbol: "doc.text.magnifyingglass", group: "Use \u{201C}\(text)\u{201D} with…", accessory: "Files",
                                       verb: "Search", opens: filesList(), fillsQuery: text, remember: false) {})
        }
        return rows
    }

    static func definition(of word: String) -> String? {
        let range = CFRange(location: 0, length: (word as NSString).length)
        guard let found = DCSCopyTextDefinition(nil, word as CFString, range)?.takeRetainedValue() else { return nil }
        let text = (found as String).replacingOccurrences(of: "\n", with: " ")
        return text.isEmpty ? nil : text
    }

    // MARK: Clipboard history

    static func clipboardList() -> PaletteList {
        PaletteList(id: "clipboard", title: "Clipboard History", symbol: "doc.on.clipboard.fill",
                    placeholder: "Search what you copied…") { query in
            let history = ClipboardHistory.shared
            guard history.isOn else {
                return [PaletteCommand(id: "clipboard.turnOn", title: "Turn On Clipboard History",
                                       subtitle: "Kept only on this Mac. Passwords from password managers are skipped",
                                       symbol: "power", group: "Clipboard History is off", verb: "Turn On",
                                       keepsOpen: true, remember: false) {
                    ClipboardHistory.shared.isOn = true
                }]
            }
            let words = PaletteView.words(query)
            let matching = history.items.filter { item in
                words.isEmpty || words.allSatisfy { word in
                    item.text.lowercased().contains(word) || (item.app ?? "").lowercased().contains(word)
                }
            }
            if matching.isEmpty {
                return [PaletteCommand(id: "clipboard.empty", title: words.isEmpty ? "Nothing copied yet" : "Nothing matches",
                                       subtitle: words.isEmpty ? "Copy something and it shows up here" : "Try other words",
                                       symbol: "doc.on.clipboard", group: "Clipboard History", verb: "",
                                       keepsOpen: true, remember: false) {}]
            }
            return matching.prefix(200).map(clipRow)
        }
    }

    private static func clipRow(_ item: ClipItem) -> PaletteCommand {
        var details: [String] = []
        if let app = item.app { details.append(app) }
        details.append(item.date.formatted(.relative(presentation: .named)))
        if item.kind == .text { details.append("\(item.text.count) characters") }
        let group = item.pinned ? "Pinned" : Day.relativeLabel(item.date)
        var actions: [PaletteAction] = [
            PaletteAction(title: "Copy to Clipboard", symbol: "doc.on.doc") { ClipboardHistory.shared.copy(item) }
        ]
        if item.kind == .link, let url = URL(string: item.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            actions.append(PaletteAction(title: "Open Link", symbol: "safari") { NSWorkspace.shared.open(url) })
        }
        if item.kind == .files {
            let urls = item.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            actions.append(PaletteAction(title: "Show in Finder", symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            })
        }
        actions.append(PaletteAction(title: item.pinned ? "Unpin" : "Pin", symbol: item.pinned ? "pin.slash" : "pin", closes: false) {
            ClipboardHistory.shared.togglePin(item)
        })
        actions.append(PaletteAction(title: "Delete", symbol: "trash", closes: false) {
            ClipboardHistory.shared.delete(item)
        })
        return PaletteCommand(id: "clip.\(item.id)", title: item.title, subtitle: details.joined(separator: " · "),
                              symbol: item.pinned ? "pin.fill" : item.symbol, group: group,
                              accessory: item.kind == .link ? "Link" : (item.kind == .files ? "Files" : "Text"),
                              verb: "Paste", actions: actions, remember: false) {
            ClipboardHistory.shared.paste(item)
        }
    }

    // MARK: Files

    static func filesList() -> PaletteList {
        PaletteList(id: "files", title: "Search Files", symbol: "doc.text.magnifyingglass",
                    placeholder: "Search files by name…", debounce: true) { query in
            let text = query.trimmingCharacters(in: .whitespaces)
            let home = FileManager.default.homeDirectoryForCurrentUser
            if text.count < 2 {
                // Before you type: the newest things in Downloads.
                let downloads = home.appendingPathComponent("Downloads")
                let items = (try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: [.contentModificationDateKey],
                                                                          options: [.skipsHiddenFiles])) ?? []
                let newest = items
                    .map { url -> (URL, Date) in
                        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return (url, date)
                    }
                    .sorted { $0.1 > $1.1 }
                    .prefix(12)
                return newest.map { fileRow($0.0, group: "Recent Downloads") }
            }
            let result = await Shell.run("/usr/bin/mdfind", ["-onlyin", home.path, "-name", text], timeout: 5)
            let paths = result.text.split(separator: "\n").map(String.init).filter { path in
                !path.contains("/Library/") && !path.contains("/.") && !path.contains(".app/") && !path.contains("/node_modules/")
            }
            if paths.isEmpty {
                return [PaletteCommand(id: "files.none", title: "No files called \u{201C}\(text)\u{201D}", subtitle: "Searched your home folder",
                                       symbol: "doc.questionmark", group: "Files", verb: "", keepsOpen: true, remember: false) {}]
            }
            // Names that start with what you typed first.
            let lower = text.lowercased()
            let sorted = paths.prefix(300).sorted { a, b in
                let aName = (a as NSString).lastPathComponent.lowercased(), bName = (b as NSString).lastPathComponent.lowercased()
                let aStarts = aName.hasPrefix(lower), bStarts = bName.hasPrefix(lower)
                if aStarts != bStarts { return aStarts }
                return a.count < b.count
            }
            return sorted.prefix(50).map { fileRow(URL(fileURLWithPath: $0), group: "Files") }
        }
    }

    private static func fileRow(_ url: URL, group: String) -> PaletteCommand {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folder = url.deletingLastPathComponent().path.replacingOccurrences(of: home, with: "~")
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        return PaletteCommand(id: "file.\(url.path)", title: url.lastPathComponent, subtitle: folder,
                              symbol: "doc", group: group, icon: icon, accessory: url.hasDirectoryPath ? "Folder" : "File",
                              verb: "Open",
                              actions: [
                                PaletteAction(title: "Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) },
                                PaletteAction(title: "Paste File", symbol: "doc.on.clipboard") { Paste.files([url]) },
                                PaletteAction(title: "Copy Path", symbol: "doc.on.doc") { Paste.copy(url.path) },
                                PaletteAction(title: "Open with Life Dashboard's Browser", symbol: "globe") {
                                    BrowserStore.shared.newTab(url)
                                    Router.shared.pane = .browser
                                    TapIn.openMainWindow()
                                }
                              ],
                              remember: false) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Emoji

    /// Every emoji macOS draws as a picture, with its Unicode name for searching.
    static let emoji: [(glyph: String, name: String)] = {
        var list: [(glyph: String, name: String)] = []
        let ranges: [ClosedRange<UInt32>] = [
            0x1F600...0x1F64F, 0x1F910...0x1F9FF, 0x1F300...0x1F5FF, 0x1F680...0x1F6FF,
            0x1FA70...0x1FAFF, 0x2600...0x26FF, 0x2700...0x27BF, 0x2B00...0x2BFF
        ]
        for range in ranges {
            for value in range {
                guard let scalar = Unicode.Scalar(value), let name = scalar.properties.name else { continue }
                if scalar.properties.isEmojiPresentation {
                    list.append((String(Character(scalar)), name.lowercased()))
                } else if scalar.properties.isEmoji {
                    // Symbols like ❤ need asking to be drawn as an emoji.
                    list.append((String(Character(scalar)) + "\u{FE0F}", name.lowercased()))
                }
            }
        }
        return list
    }()

    static func emojiList() -> PaletteList {
        PaletteList(id: "emoji", title: "Search Emoji", symbol: "face.smiling.inverse", placeholder: "Search emoji…") { query in
            let words = PaletteView.words(query)
            let launcher = Launcher.shared
            let picked: [(glyph: String, name: String)]
            if words.isEmpty {
                let used = emoji.filter { launcher.boost(for: "emoji.\($0.glyph)") > 0 }
                    .sorted { launcher.boost(for: "emoji.\($0.glyph)") > launcher.boost(for: "emoji.\($1.glyph)") }
                    .prefix(16)
                let usedGlyphs = Set(used.map { $0.glyph })
                picked = Array(used) + emoji.filter { !usedGlyphs.contains($0.glyph) }.prefix(250)
            } else {
                picked = emoji.filter { item in words.allSatisfy { item.name.contains($0) } }
                    .sorted { launcher.boost(for: "emoji.\($0.glyph)") > launcher.boost(for: "emoji.\($1.glyph)") }
            }
            return picked.prefix(250).map { item in
                PaletteCommand(id: "emoji.\(item.glyph)", title: item.name.capitalized, subtitle: "",
                               symbol: "face.smiling", group: words.isEmpty && launcher.boost(for: "emoji.\(item.glyph)") > 0 ? "Frequently Used" : "Emoji",
                               glyph: item.glyph, accessory: "", verb: "Paste Emoji",
                               actions: [PaletteAction(title: "Copy Emoji", symbol: "doc.on.doc") { Paste.copy(item.glyph) }]) {
                    Paste.text(item.glyph)
                }
            }
        }
    }

    // MARK: Running apps

    static func quitList() -> PaletteList {
        PaletteList(id: "quit", title: "Quit Applications", symbol: "xmark.app.fill", placeholder: "Search open apps…") { query in
            let words = PaletteView.words(query)
            let ownID = Bundle.main.bundleIdentifier
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != ownID }
                .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
            return apps.compactMap { app -> PaletteCommand? in
                let name = app.localizedName ?? "App"
                guard words.isEmpty || words.allSatisfy({ name.lowercased().contains($0) }) else { return nil }
                return PaletteCommand(id: "quit.\(app.processIdentifier)", title: name,
                                      subtitle: app.isHidden ? "Hidden" : (app.isActive ? "In front" : "Open"),
                                      symbol: "app", group: "Open Apps", icon: app.icon, accessory: "Running", verb: "Quit",
                                      actions: [
                                        PaletteAction(title: "Force Quit \(name)", symbol: "exclamationmark.octagon") { app.forceTerminate() },
                                        PaletteAction(title: app.isHidden ? "Show \(name)" : "Hide \(name)", symbol: "eye.slash") {
                                            if app.isHidden { app.unhide() } else { app.hide() }
                                        }
                                      ],
                                      remember: false) {
                    app.terminate()
                    LauncherHUD.show("Quit \(name)", symbol: "xmark.circle.fill")
                }
            }
        }
    }
}
