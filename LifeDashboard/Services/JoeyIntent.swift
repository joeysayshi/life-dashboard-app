import Foundation

/// Joey's instant understanding. Turns a short request into steps with no AI call:
/// "open Chrome and Terminal in split screen", "Spotify on the left, Xcode on the right",
/// "Chrome, Terminal and Notes side by side", "full screen Xcode", "close Slack and Discord",
/// "go to youtube.com", "search for flights to Tokyo", "next song", "volume 30".
///
/// Every word has to be understood, or it returns nil and the request goes to Claude as usual,
/// so an unusual request is never half done. Foundation only (no AppKit), so it's tested on its
/// own against thousands of phrasings; JoeyFast carries the steps out.
enum JoeyIntent {
    enum Step: Equatable, CustomStringConvertible {
        /// Open the app if needed and put its window in a spot (a WindowSpot raw value).
        case place(app: String, spot: String)
        case open(app: String)
        /// A web page, in a particular browser when one was said ("youtube in chrome").
        case site(String, browser: String? = nil)
        case quit(app: String)
        case minimize(app: String)
        case hide(app: String)
        case search(String)
        /// "play", "pause", "next" or "previous".
        case media(String)
        case setVolume(Int)
        case changeVolume(Int)
        case mute(Bool)
        /// Move the pointer by this much (screen points; +x right, +y down).
        case pointer(dx: Int, dy: Int)
        /// Move the pointer to a place on the screen it's on: "center", "topLeft", "top", "left"...
        case pointerTo(String)
        /// "left" or "right", clicked this many times where the pointer is.
        case click(button: String, count: Int)
        /// Hold (true) or let go of (false) the left button, for dragging.
        case hold(Bool)
        /// Scroll by this much (+y down, +x right).
        case scroll(dx: Int, dy: Int)
        /// A key or shortcut, like "return" or "cmd+shift+t".
        case keys(String)
        /// Text typed into the front app.
        case type(String)
        /// A Mac command: lock, sleepDisplay, sleep, screenshot, screenshotArea, screenshotWindow, darkOn, darkOff,
        /// darkToggle, missionControl, showDesktop, launchpad, nextDesktop, previousDesktop, hideOthers, hideAll,
        /// brightnessUp, brightnessDown, ipAddress, or "folder:<name under home, or a full path>".
        case system(String)

        /// Steps that use the mouse or keyboard, which need "Let Joey see and control the screen".
        var usesInput: Bool {
            switch self {
            case .pointer, .pointerTo, .click, .hold, .scroll, .keys, .type: return true
            default: return false
            }
        }

        var description: String {
            switch self {
            case .place(let app, let spot): return "place(\(app), \(spot))"
            case .open(let app): return "open(\(app))"
            case .site(let url, let browser): return browser.map { "site(\(url) in \($0))" } ?? "site(\(url))"
            case .minimize(let app): return "minimize(\(app))"
            case .quit(let app): return "quit(\(app))"
            case .hide(let app): return "hide(\(app))"
            case .search(let query): return "search(\(query))"
            case .media(let action): return "media(\(action))"
            case .setVolume(let level): return "setVolume(\(level))"
            case .changeVolume(let by): return "changeVolume(\(by))"
            case .mute(let on): return "mute(\(on))"
            case .pointer(let dx, let dy): return "pointer(\(dx), \(dy))"
            case .pointerTo(let spot): return "pointerTo(\(spot))"
            case .click(let button, let count): return "click(\(button), \(count))"
            case .hold(let down): return "hold(\(down))"
            case .scroll(let dx, let dy): return "scroll(\(dx), \(dy))"
            case .keys(let chord): return "keys(\(chord))"
            case .type(let text): return "type(\(text))"
            case .system(let command): return "system(\(command))"
            }
        }
    }

    /// The steps for what was said, or nil to let Claude handle it.
    /// `installed` is the names of the apps on this Mac ("Google Chrome", "Terminal"...).
    static func parse(_ raw: String, apps installed: [String]) -> [Step]? {
        if let typed = typing(raw) { return typed }
        let text = clean(raw)
        guard !text.isEmpty, text.count <= 240 else { return nil }
        if let step = sound(text) { return [step] }
        if let steps = control(text) { return steps }
        if let chord = pronounThings[text] { return [.keys(chord)] }
        let catalog = Catalog(installed)
        if let steps = newThing(text, catalog) { return steps }
        if let steps = actions(text, catalog) { return steps }
        if let steps = chained(text, raw: raw, catalog) { return steps }
        return search(text, catalog)
    }

    // MARK: Tidying what was said

    private static let leads = [
        "hey joey", "hi joey", "ok joey", "okay joey", "yo joey", "joey", "hey", "ok", "okay", "yo", "um", "uh",
        "please", "pls", "can you please", "could you please", "would you please", "can you", "could you",
        "would you", "will you", "would you mind", "i want you to", "i need you to", "i'd like you to",
        "id like you to", "go ahead and", "just", "quickly", "quick", "now", "and", "so",
    ]
    private static let tails = [
        "please", "pls", "thanks", "thank you", "thanks joey", "thank you joey", "for me", "now",
        "right now", "quickly", "real quick", "asap", "thx", "ty", "cheers",
    ]

    static func clean(_ raw: String) -> String {
        var t = " " + raw.lowercased() + " "
        for (from, to) in [("’", "'"), ("‘", "'"), ("“", " "), ("”", " "), ("\"", " "), ("—", " "), ("–", " "),
                           ("\n", " "), ("\t", " "), ("&", " and "), ("+", " and "), (",", " , "), (";", " , ")] {
            t = t.replacingOccurrences(of: from, with: to)
        }
        // Hyphens join words ("split-screen", "side-by-side", "top-left"), except inside a web address.
        t = t.replacingOccurrences(of: #"(?<=[a-z0-9])-(?=[a-z])(?![a-z0-9-]*\.[a-z]{2,})"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: " - ", with: " ")
        // "chrome/terminal", "chrome | terminal" -> "chrome and terminal" (not "50/50" or a web address).
        t = t.replacingOccurrences(of: "|", with: " and ")
        t = t.split(separator: " ").map { word -> String in
            guard word.contains("/"), !word.contains("."), word.range(of: #"\d"#, options: .regularExpression) == nil else { return String(word) }
            return word.replacingOccurrences(of: "/", with: " and ")
        }.joined(separator: " ")
        // "youtube dot com" -> "youtube.com".
        t = t.replacingOccurrences(of: #"\s+dot\s+(com|org|net|io|co|au|uk|dev|app|ai|edu|gov|tv|me|gg)\b"#, with: ".$1", options: .regularExpression)
        // Full stops, question and exclamation marks, except inside a web address or number.
        t = t.replacingOccurrences(of: #"[!?]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\.(?=\s|$)"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        var changed = true
        while changed {
            changed = false
            for lead in leads where t == lead || t.hasPrefix(lead + " ") {
                t = String(t.dropFirst(lead.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
                changed = true
                break
            }
            for tail in tails where t.hasSuffix(" " + tail) {
                t = String(t.dropLast(tail.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
                changed = true
                break
            }
        }
        return t
    }

    private static func capture(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: "^" + pattern + "$"),
              let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<found.numberOfRanges).map { i in
            Range(found.range(at: i), in: text).map { String(text[$0]) } ?? ""
        }
    }

    // MARK: Music and volume

    private static func phrases(_ verbs: [String], _ objects: [String]) -> [String] {
        verbs.flatMap { verb in objects.map { $0.isEmpty ? verb : verb + " " + $0 } }
    }

    private static let mediaWords: [String: String] = {
        var map: [String: String] = [:]
        let music = ["", "music", "the music", "spotify", "the song", "song", "this song", "the track", "playback", "it"]
        for p in phrases(["pause", "stop", "stop playing", "hold"], music) where p != "stop" && p != "hold" && p != "stop it" && p != "hold it" { map[p] = "pause" }
        for p in phrases(["play", "resume", "unpause", "continue", "keep playing", "start playing", "carry on"], music) { map[p] = "play" }
        for p in phrases(["skip", "next", "skip to the next", "go to the next", "play the next", "play next", "next one", "skip this"], ["", "song", "track", "one", "this song", "the song", "this one", "it"]) { map[p] = "next" }
        for p in phrases(["previous", "last", "go back a", "back a", "play the previous", "play the last", "go back to the last", "go back to the previous", "the previous", "back one"], ["", "song", "track", "one"]) { map[p] = "previous" }
        for p in ["skip it", "skip this", "next please", "go back", "back", "rewind", "previous one", "last one"] { map[p] = p == "skip it" || p == "skip this" || p == "next please" ? "next" : "previous" }
        map["next song please"] = "next"
        map["last"] = nil
        map["back one"] = "previous"
        return map
    }()

    private static let volumeSteps: [String: Int] = {
        var map: [String: Int] = [:]
        let up = ["louder", "volume up", "turn it up", "turn up", "turn the volume up", "turn up the volume", "raise the volume",
                  "increase the volume", "increase volume", "raise volume", "make it louder", "crank it up", "crank the volume",
                  "turn the sound up", "turn up the sound", "pump it up", "up the volume", "more volume", "sound up"]
        let down = ["quieter", "softer", "volume down", "turn it down", "turn down", "turn the volume down", "turn down the volume",
                    "lower the volume", "decrease the volume", "decrease volume", "lower volume", "make it quieter", "make it softer",
                    "turn the sound down", "turn down the sound", "less volume", "sound down", "not so loud", "too loud", "it's too loud", "its too loud", "that's too loud", "way too loud"]
        for word in up {
            map[word] = 10
            for size in ["a bit", "a little", "a little bit", "a touch", "slightly"] { map[word + " " + size] = 6; map[size + " " + word] = 6 }
            for size in ["a lot", "way up", "loads"] { map[word + " " + size] = 25 }
        }
        for word in down {
            map[word] = -10
            for size in ["a bit", "a little", "a little bit", "a touch", "slightly"] { map[word + " " + size] = -6; map[size + " " + word] = -6 }
            for size in ["a lot", "way down", "loads"] { map[word + " " + size] = -25 }
        }
        map["much louder"] = 25
        map["much quieter"] = -25
        return map
    }()

    private static let units = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                                "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                                "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    /// "fifty five" -> "55", "a hundred" -> "100", so "volume fifty" works like "volume 50".
    static func digits(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        var out: [String] = []
        var i = 0
        while i < words.count {
            let w = words[i]
            if (w == "a" || w == "one"), i + 1 < words.count, words[i + 1] == "hundred" { out.append("100"); i += 2; continue }
            if w == "hundred" { out.append("100"); i += 1; continue }
            if let ten = tens[w] {
                if i + 1 < words.count, let unit = units[words[i + 1]], unit > 0, unit < 10 { out.append(String(ten + unit)); i += 2; continue }
                out.append(String(ten)); i += 1; continue
            }
            if let unit = units[w], i > 0, ["volume", "to", "at", "sound"].contains(words[i - 1]) || (i + 1 < words.count && ["percent", "%"].contains(words[i + 1])) {
                out.append(String(unit)); i += 1; continue
            }
            out.append(w)
            i += 1
        }
        words = out
        return words.joined(separator: " ")
    }

    private static func sound(_ raw: String) -> Step? {
        let t = digits(raw.replacingOccurrences(of: " , ", with: " ").replacingOccurrences(of: ",", with: ""))
        if let action = mediaWords[t] { return .media(action) }
        if let change = volumeSteps[t] { return .changeVolume(change) }
        switch t {
        case "mute", "mute it", "mute the mac", "mute my mac", "mute the sound", "mute sound", "mute the volume", "mute volume",
             "mute everything", "mute the computer", "silence", "silence it", "sound off", "turn the sound off", "turn off the sound":
            return .mute(true)
        case "unmute", "unmute it", "unmute the mac", "unmute my mac", "unmute the sound", "unmute sound", "sound on",
             "turn the sound on", "turn on the sound", "turn the sound back on", "sound back on", "unmute everything":
            return .mute(false)
        case "max volume", "full volume", "volume max", "volume full", "volume all the way up", "turn it all the way up",
             "maximum volume", "volume to max", "volume to the max", "set volume to max", "turn the volume all the way up":
            return .setVolume(100)
        default:
            break
        }
        let number = #"(\d{1,3})(?: ?%| percent)?"#
        for pattern in [
            #"(?:(?:set|turn|change|put|make|bring) )?(?:the |my )?(?:volume|sound)(?: level)?(?: to| at| up to| down to)? "# + number,
            #"(?:set|turn|change|put|make|bring) (?:it|the volume|the sound|volume|sound)(?: up| down)? to "# + number,
            number + #" volume"#,
        ] {
            if let m = capture(pattern, t), let level = Int(m[1]), level <= 100 { return .setVolume(level) }
        }
        return nil
    }

    // MARK: Apps

    /// What people call apps, to the app's real name.
    private static let nicknames: [String: String] = [
        "chrome": "Google Chrome", "chrome browser": "Google Chrome", "google browser": "Google Chrome",
        "the internet": "Google Chrome", "internet": "Google Chrome", "browser": "Google Chrome", "web browser": "Google Chrome",
        "vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "code": "Visual Studio Code", "visual studio": "Visual Studio Code",
        "settings": "System Settings", "system preferences": "System Settings", "preferences": "System Settings", "mac settings": "System Settings",
        "word": "Microsoft Word", "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint", "power point": "Microsoft PowerPoint",
        "teams": "Microsoft Teams", "outlook": "Microsoft Outlook", "onenote": "Microsoft OneNote",
        "terminal": "Terminal", "the terminal": "Terminal", "term": "Terminal", "terminal window": "Terminal", "command line": "Terminal", "shell": "Terminal", "iterm": "iTerm",
        "bambu": "BambuStudio", "bambu studio": "BambuStudio", "bamboo": "BambuStudio", "bamboo studio": "BambuStudio", "slicer": "BambuStudio",
        "stream deck": "Elgato Stream Deck", "streamdeck": "Elgato Stream Deck",
        "app store": "App Store", "appstore": "App Store", "facetime": "FaceTime", "face time": "FaceTime",
        "messages": "Messages", "imessage": "Messages", "imessages": "Messages", "texts": "Messages", "text messages": "Messages",
        "mail": "Mail", "email": "Mail", "apple mail": "Mail", "calendar": "Calendar", "apple music": "Music", "itunes": "Music",
        "photos": "Photos", "pictures": "Photos", "camera": "Photo Booth", "files": "Finder", "finder": "Finder", "file explorer": "Finder",
        "activity monitor": "Activity Monitor", "task manager": "Activity Monitor", "calculator": "Calculator", "calc": "Calculator",
        "notes": "Notes", "apple notes": "Notes", "reminders": "Reminders", "maps": "Maps", "apple maps": "Maps",
        "chat gpt": "ChatGPT", "chatgpt": "ChatGPT", "gpt": "ChatGPT", "claude": "Claude", "claude app": "Claude",
        "whatsapp": "WhatsApp", "whats app": "WhatsApp", "what's app": "WhatsApp", "telegram": "Telegram",
        "spotify": "Spotify", "music": "Music", "garageband": "GarageBand", "garage band": "GarageBand",
        "imovie": "iMovie", "i movie": "iMovie", "xcode": "Xcode", "x code": "Xcode", "figma": "Figma", "canva": "Canva",
        "life dashboard": "Life Dashboard", "dashboard": "Life Dashboard", "the dashboard": "Life Dashboard",
        "keynote": "Keynote", "pages": "Pages", "numbers": "Numbers", "textedit": "TextEdit", "text edit": "TextEdit",
        "preview": "Preview", "quicktime": "QuickTime Player", "quick time": "QuickTime Player", "screenshot": "Screenshot",
        "disk utility": "Disk Utility", "console": "Console", "script editor": "Script Editor", "keychain": "Keychain Access",
        "iphone mirroring": "iPhone Mirroring", "phone mirroring": "iPhone Mirroring", "find my": "Find My", "findmy": "Find My",
        "minecraft": "minecraft-edu", "minecraft education": "minecraft-edu", "surfshark": "Surfshark", "vpn": "Surfshark",
        "raspberry pi imager": "Raspberry Pi Imager", "pi imager": "Raspberry Pi Imager",
    ]

    /// Single words that never name an app on their own here, even if one is close.
    private static let neverApps: Set<String> = ["one", "two", "three", "four", "both", "it", "this", "that", "them", "these", "those", "new", "my"]

    struct Catalog {
        let names: [String]
        private var byLower: [String: String] = [:]
        private var byNormal: [String: String] = [:]
        /// Normalised keys (names and nicknames) for fuzzy matching, to the app they mean.
        private var fuzzyKeys: [(key: String, app: String)] = []

        init(_ installed: [String]) {
            names = installed
            for name in installed {
                byLower[name.lowercased()] = byLower[name.lowercased()] ?? name
                byNormal[JoeyIntent.normal(name)] = byNormal[JoeyIntent.normal(name)] ?? name
            }
            for name in installed { fuzzyKeys.append((JoeyIntent.normal(name), name)) }
            for (nick, real) in JoeyIntent.nicknames {
                if let name = byLower[real.lowercased()] { fuzzyKeys.append((JoeyIntent.normal(nick), name)) }
            }
        }

        /// The installed app a few spoken words mean, or nil.
        func app(_ spoken: String, oneWord: Bool) -> String? {
            guard spoken.count >= 2, !JoeyIntent.neverApps.contains(spoken) else { return nil }
            if let found = direct(spoken) { return found }
            // "terminals", "chrome's".
            for ending in ["'s", "s"] where spoken.hasSuffix(ending) && spoken.count > ending.count + 2 {
                if let found = direct(String(spoken.dropLast(ending.count))) { return found }
            }
            // "stream deck" -> "Elgato Stream Deck", "keynote" -> "Keynote Creator Studio": only if there's just one.
            if spoken.count >= 3 {
                let close = Set(names.filter {
                    let n = $0.lowercased()
                    return n.hasPrefix(spoken + " ") || (spoken.contains(" ") && n.hasSuffix(" " + spoken))
                })
                if close.count == 1 { return close.first }
            }
            // A small slip from speech to text: "crome", "spotfy", "termnal". One word only, same first letter.
            if oneWord {
                let n = JoeyIntent.normal(spoken)
                guard n.count >= 5, let first = n.first else { return nil }
                let allowed = n.count >= 8 ? 2 : 1
                let hits = Set(fuzzyKeys.filter { $0.key.first == first && abs($0.key.count - n.count) <= allowed
                    && JoeyIntent.distance($0.key, n) <= allowed }.map(\.app))
                if hits.count == 1 { return hits.first }
            }
            return nil
        }

        private func direct(_ spoken: String) -> String? {
            if let real = JoeyIntent.nicknames[spoken], let name = byLower[real.lowercased()] { return name }
            if let name = byLower[spoken] { return name }
            let n = JoeyIntent.normal(spoken)
            if n.count >= 2, let name = byNormal[n] { return name }
            return nil
        }
    }

    static func normal(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let saved = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : 1 + min(previous, row[j], row[j - 1])
                previous = saved
            }
        }
        return row[b.count]
    }

    // MARK: Websites

    private static let sites: [String: String] = [
        "google": "https://www.google.com", "youtube": "https://www.youtube.com", "you tube": "https://www.youtube.com", "yt": "https://www.youtube.com",
        "youtube music": "https://music.youtube.com", "gmail": "https://mail.google.com", "google mail": "https://mail.google.com",
        "netflix": "https://www.netflix.com", "github": "https://github.com", "git hub": "https://github.com",
        "reddit": "https://www.reddit.com", "instagram": "https://www.instagram.com", "insta": "https://www.instagram.com",
        "facebook": "https://www.facebook.com", "amazon": "https://www.amazon.com.au", "wikipedia": "https://www.wikipedia.org",
        "twitter": "https://x.com", "linkedin": "https://www.linkedin.com", "twitch": "https://www.twitch.tv",
        "tiktok": "https://www.tiktok.com", "tik tok": "https://www.tiktok.com", "pinterest": "https://www.pinterest.com",
        "google docs": "https://docs.google.com", "google drive": "https://drive.google.com", "drive": "https://drive.google.com",
        "google sheets": "https://sheets.google.com", "google slides": "https://slides.google.com",
        "google calendar": "https://calendar.google.com", "google maps": "https://maps.google.com",
        "google classroom": "https://classroom.google.com", "classroom": "https://classroom.google.com",
        "google translate": "https://translate.google.com", "ebay": "https://www.ebay.com.au", "hulu": "https://www.hulu.com",
        "disney plus": "https://www.disneyplus.com", "disney+": "https://www.disneyplus.com", "icloud": "https://www.icloud.com",
        "makerworld": "https://makerworld.com", "maker world": "https://makerworld.com", "printables": "https://www.printables.com",
        "thingiverse": "https://www.thingiverse.com", "stan": "https://www.stan.com.au", "binge": "https://binge.com.au",
    ]

    private static func site(_ span: String) -> String? {
        if let known = sites[span] { return known }
        guard !span.contains(" "),
              span.range(of: #"^(https?://)?([a-z0-9-]+\.)+[a-z]{2,6}(/\S*)?$"#, options: .regularExpression) != nil,
              span.range(of: #"\.(pdf|docx?|xlsx?|pptx?|txt|csv|png|jpe?g|gif|zip|mp[34]|mov|md|swift|py|js|json|html?|app|dmg|pkg)$"#, options: .regularExpression) == nil
        else { return nil }
        return span.hasPrefix("http") ? span : "https://" + span
    }

    // MARK: Words

    enum Verb { case open, quit, hide, minimize, place }
    enum Group { case split, stack, grid, thirds }

    enum Token: Equatable {
        case app(String)
        case site(String)
        case spot(String)
        case group(Group)
        case verb(Verb)
        case both
        /// "it": the app just mentioned ("open spotify and put it on the right"), or the window in front.
        case pronoun
        /// "this", "this window": the window in front (behind Life Dashboard).
        case front
        case filler
    }

    private static let table: [String: Token] = {
        var t: [String: Token] = [:]
        func add(_ token: Token, _ words: [String]) { for w in words { t[w] = token } }

        // Where a window goes (WindowSpot raw values).
        func sides(_ side: String) -> [String] {
            [side, "\(side) half", "\(side) side", "\(side) hand side", "\(side) hand", "\(side) part", "\(side) column",
             "\(side) of", "\(side) hand half", "\(side) bit", "\(side) panel", "\(side) pane", "\(side) portion"]
        }
        add(.spot("leftHalf"), sides("left") + ["lhs", "one side", "one half", "first half", "west"])
        add(.spot("rightHalf"), sides("right") + ["rhs", "other side", "other", "other half", "second half", "east"])
        add(.spot("topHalf"), ["top", "top half", "upper half", "upper", "above", "top side", "top part", "top bit", "upper part", "top row", "on top"])
        add(.spot("bottomHalf"), ["bottom", "bottom half", "lower half", "lower", "below", "under", "underneath", "beneath", "bottom side",
                                  "bottom part", "bottom bit", "lower part", "bottom row"])
        for (vertical, v2) in [("top", "upper"), ("bottom", "lower")] {
            for horizontal in ["left", "right"] {
                let raw = vertical + horizontal.prefix(1).uppercased() + horizontal.dropFirst()
                add(.spot(raw), ["\(vertical) \(horizontal)", "\(v2) \(horizontal)", "\(horizontal) \(vertical)",
                                 "\(vertical) \(horizontal) corner", "\(v2) \(horizontal) corner", "\(vertical) \(horizontal) quarter",
                                 "\(vertical) \(horizontal) quadrant", "\(horizontal) \(vertical) corner"])
            }
        }
        add(.spot("leftThird"), ["left third", "first third", "left 1/3", "left one third", "left 1 third", "first column"])
        add(.spot("centerThird"), ["middle third", "center third", "centre third", "middle 1/3", "middle column", "center column", "centre column"])
        add(.spot("rightThird"), ["right third", "last third", "right 1/3", "right one third", "right 1 third", "last column", "third column"])
        add(.spot("leftTwoThirds"), ["left two thirds", "first two thirds", "left 2/3", "left 2 thirds"])
        add(.spot("rightTwoThirds"), ["right two thirds", "last two thirds", "right 2/3", "right 2 thirds"])
        add(.spot("maximize"), ["full screen", "fullscreen", "full", "maximize", "maximise", "maximized", "maximised", "max", "maxed",
                                "maximum", "big", "bigger", "huge", "larger", "large", "as big as it goes", "the biggest", "whole screen", "entire screen", "fill the screen", "fill screen",
                                "fills the screen", "take up the whole screen", "takes up the whole screen", "full size", "full sized",
                                "as big as possible", "all of the screen", "the whole thing", "fill", "make full", "full window"])
        add(.spot("almostMaximize"), ["almost full screen", "almost fullscreen", "almost maximized", "almost maximised", "nearly full screen",
                                      "almost full", "nearly full", "almost the whole screen"])
        add(.spot("center"), ["center", "centre", "centered", "centred", "middle", "centre of", "center of", "dead center", "dead centre"])
        add(.spot("reasonableSize"), ["normal size", "reasonable size", "medium size", "regular size", "smaller", "small", "normal sized", "medium"])
        add(.spot("nextDisplay"), ["next display", "other display", "next screen", "other screen", "second screen", "second monitor",
                                   "other monitor", "next monitor", "external monitor", "external display", "external screen",
                                   "second display", "my other screen", "the other screen", "the other monitor", "the other display"])
        add(.spot("restore"), ["restore", "back to normal", "back to how it was", "where it was", "unsnap", "undo that"])

        // Several windows at once.
        add(.group(.split), ["split screen", "splitscreen", "split view", "splitview", "split", "side by side", "next to each other",
                             "next to one another", "beside each other", "beside one another", "next to", "beside", "alongside",
                             "half and half", "halves", "in half", "50/50", "50 50", "fifty fifty", "each side", "either side",
                             "both sides", "each half", "one on each side", "tile", "tiled", "tiling", "together", "dual", "two up",
                             "columns", "two columns", "2 columns", "vertical split", "split vertically", "vertically", "dual screen",
                             "dual view", "evenly", "share the screen", "sharing the screen", "split the screen", "split screened", "split screen view", "divide the screen", "divide screen", "divide my screen", "divided screen",
                             "split string", "spit screen", "split scene", "side bye side", "sided by side", "side my side", "split green", "split view mode",
                             "split screening", "spilt screen", "split scream", "slit screen", "splits screen",
                             "side to side", "side by side view", "opposite sides", "different sides", "separate sides",
                             "left and right of each other", "half each", "half the screen each", "half of the screen each",
                             "equal halves", "two halves", "paired", "pair", "snap together", "together with", "next to eachother", "beside eachother"])
        add(.group(.stack), ["stacked", "stack", "stack them", "on top of each other", "on top of one another", "one above the other",
                             "rows", "two rows", "horizontal split", "split horizontally", "horizontally", "on top of eachother",
                             "top and bottom of each other", "one on top of the other"])
        add(.group(.grid), ["grid", "2x2", "2 by 2", "two by two", "quarters", "quadrants", "four corners", "corners", "four way",
                            "4 way", "quad", "four ways", "in a grid", "four squares", "squares"])
        add(.group(.thirds), ["thirds", "three ways", "three way", "3 way", "three columns", "3 columns", "three way split", "in thirds",
                              "three way split screen", "triple split", "triple"])

        // Doing words.
        add(.verb(.open), ["open", "open up", "opens", "launch", "start", "start up", "run", "load", "load up", "fire up", "boot up",
                           "pull up", "bring up", "show me", "show", "get", "get me", "switch to", "go to", "take me to", "visit",
                           "navigate to", "head to", "jump to", "focus", "focus on", "bring", "activate", "use", "go on", "hop on",
                           "get on", "go onto", "reopen", "re open", "start me", "can i get", "can i have", "let me see", "show up",
                           "bring back", "go back to", "switch over to", "flip to", "change to", "swap to", "boot", "kick off", "opening"])
        add(.verb(.quit), ["close", "quit", "exit", "kill", "shut", "shut down", "force quit", "close out of", "close out", "get rid of",
                           "terminate", "end", "close down", "shutdown", "quit out of", "x out of", "close off"])
        add(.verb(.hide), ["hide", "hide away", "put away", "tuck away"])
        add(.verb(.minimize), ["minimize", "minimise", "minimized", "minimised", "send to the dock", "shrink down"])
        add(.verb(.place), ["put", "move", "snap", "throw", "place", "arrange", "set", "set up", "make", "have", "position", "drag",
                            "send", "push", "fit", "resize", "organize", "organise", "lay out", "layout", "stick", "dock", "keep",
                            "shove", "slide", "do", "i want", "give me", "line up", "line", "align", "lay", "pop", "chuck", "shift",
                            "bump", "scoot", "toss", "can i have it", "let's have", "lets have", "display", "view", "see"])

        // Small words that don't change anything.
        add(.filler, [",", "the", "a", "an", "my", "in", "on", "onto", "into", "to", "at", "of", "with", "and", "then", "and then",
                      "also", "plus", "as well", "too", "both", "both of them", "them", "for", "me", "so", "please", "pls", "now",
                      "right now", "right away", "quick", "quickly", "real quick", "screen", "screens", "window", "windows", "app",
                      "apps", "application", "applications", "program", "programs", "mode", "layout", "arrangement", "setup",
                      "corner", "side", "half", "part", "portion", "section", "area", "can", "could", "would", "will", "you", "i",
                      "i'd", "id", "like", "want", "wanna", "need", "let's", "lets", "let", "go ahead and", "just", "hey", "ok",
                      "okay", "thanks", "thank you", "is", "be", "are", "should", "goes", "go", "up", "respectively", "between",
                      "over", "over to", "across", "at once", "at the same time", "same time", "each", "of them", "one", "two",
                      "2", "three", "3", "four", "4", "monitor", "display screen", "desktop", "position", "please do", "for me please",
                      "after that", "after", "once", "both apps", "both windows", "the two", "along with",
                      "while", "please and thank you", "cheers", "thx", "ty", "alright", "right so", "um", "uh", "like so",
                      "real", "properly", "nicely", "neatly", "next", "again", "back", "it's", "its", "should be", "will be",
                      "being", "has", "have them", "having", "get them", "them both", "all", "all of them", "every", "each one",
                      "the rest", "everything", "lot", "go and", "come", "on my mac", "mac", "computer", "my mac", "here"])
        // "here" points at something on screen only with another word Joey can't place; on its own it's harmless.
        t["here"] = nil
        t["next"] = nil
        t["back"] = nil
        t["everything"] = nil
        t["all"] = nil
        t["the rest"] = nil
        t["while"] = nil
        t["see"] = nil
        t["view"] = .filler
        // "both" matters when there's only one place said: "chrome and terminal both on the left".
        t["both"] = .both
        t["it"] = .pronoun
        for w in ["this", "this window", "the window", "this app", "the front window", "the front app", "this one", "the current window",
                  "my window", "the app in front", "whatever's in front", "this program"] { t[w] = .front }
        return t
    }()

    private static func tokens(_ text: String, _ catalog: Catalog) -> [Token]? {
        let words = text.split(separator: " ").map(String.init)
        var out: [Token] = []
        var i = 0
        while i < words.count {
            var found: (Token, Int)?
            for length in stride(from: min(7, words.count - i), through: 1, by: -1) {
                let span = words[i..<(i + length)].joined(separator: " ")
                if let token = table[span] { found = (token, length); break }
                if let url = sites[span] { found = (.site(url), length); break }
                if let name = catalog.app(span, oneWord: length == 1) { found = (.app(name), length); break }
                if length <= 2, let url = site(span) { found = (.site(url), length); break }
            }
            guard let (token, length) = found else { return nil }
            if token != .filler { out.append(token) }
            i += length
        }
        return out
    }

    // MARK: Turning words into steps

    private static func actions(_ text: String, _ catalog: Catalog) -> [Step]? {
        guard let toks = tokens(text, catalog), !toks.isEmpty else { return nil }
        let arranging = toks.contains {
            switch $0 {
            case .spot, .group: return true
            default: return false
            }
        }
        return arranging ? layout(toks) : plain(toks)
    }

    /// "open chrome and terminal", "close slack and discord", "go to youtube.com".
    private static func plain(_ toks: [Token]) -> [Step]? {
        var verb: Verb?
        var steps: [Step] = []
        for token in toks {
            switch token {
            case .verb(let v):
                verb = v
            case .app(let name):
                switch verb {
                case .open: steps.append(.open(app: name))
                case .quit: steps.append(.quit(app: name))
                case .hide: steps.append(.hide(app: name))
                case .minimize: steps.append(.minimize(app: name))
                default: return nil
                }
            case .site(let url):
                guard verb == .open else { return nil }
                steps.append(.site(url))
            case .both:
                break
            case .pronoun, .front:
                return nil
            default:
                return nil
            }
        }
        var unique: [Step] = []
        for step in steps where !unique.contains(step) { unique.append(step) }
        // "open youtube in chrome", "open safari and go to github": the page opens in that browser.
        let browsersOpened = unique.compactMap { step -> String? in
            if case .open(let app) = step, browsers.contains(app) { return app }
            return nil
        }
        let hasSite = unique.contains { if case .site = $0 { return true }; return false }
        if hasSite, browsersOpened.count == 1, let browser = browsersOpened.first {
            unique = unique.compactMap { step in
                switch step {
                case .open(let app) where app == browser: return nil
                case .site(let url, nil): return .site(url, browser: browser)
                default: return step
                }
            }
        }
        return unique.isEmpty ? nil : unique
    }

    private static let browsers: Set<String> = ["Google Chrome", "Safari", "Firefox", "Arc", "Brave Browser", "Microsoft Edge", "Opera"]

    private static let complement: [String: String] = [
        "leftHalf": "rightHalf", "rightHalf": "leftHalf", "topHalf": "bottomHalf", "bottomHalf": "topHalf",
        "leftThird": "rightTwoThirds", "rightThird": "leftTwoThirds", "leftTwoThirds": "rightThird", "rightTwoThirds": "leftThird",
    ]

    /// Spots that several windows can share (they don't tile).
    private static let shareable: Set<String> = ["maximize", "almostMaximize", "center", "reasonableSize", "nextDisplay", "restore"]

    private static func arrangement(_ group: Group, _ count: Int) -> [String]? {
        switch (group, count) {
        case (.split, 2), (.grid, 2): return ["leftHalf", "rightHalf"]
        case (.split, 3), (.thirds, 3): return ["leftThird", "centerThird", "rightThird"]
        case (.split, 4), (.grid, 4): return ["topLeft", "topRight", "bottomLeft", "bottomRight"]
        case (.grid, 3): return ["leftHalf", "topRight", "bottomRight"]
        case (.stack, 2): return ["topHalf", "bottomHalf"]
        case (.thirds, 2): return ["leftTwoThirds", "rightThird"]
        default: return nil
        }
    }

    /// "chrome and terminal side by side", "chrome on the left and terminal on the right",
    /// "left chrome right terminal", "chrome left of terminal", "full screen xcode".
    private static func layout(_ toks: [Token]) -> [Step]? {
        enum Piece { case app(String), spot(String) }
        var pieces: [Piece] = []
        var groups: [Group] = []
        var saidBoth = false
        for token in toks {
            switch token {
            case .app(let name): pieces.append(.app(name))
            case .spot(let spot): pieces.append(.spot(spot))
            case .group(let group): groups.append(group)
            case .site: return nil
            case .verb(let verb): if verb == .quit || verb == .hide || verb == .minimize { return nil }
            case .both: saidBoth = true
            case .pronoun:
                // "it" is the app said just before, or with none, the window in front ("" means that).
                let last = pieces.reversed().compactMap({ piece -> String? in
                    if case .app(let name) = piece { return name }
                    return nil
                }).first
                pieces.append(.app(last ?? ""))
            case .front:
                pieces.append(.app(""))
            case .filler: break
            }
        }
        var apps: [String] = []
        var spots: [String] = []
        for piece in pieces {
            switch piece {
            case .app(let name): apps.append(name)
            case .spot(let spot): spots.append(spot)
            }
        }
        guard !apps.isEmpty else { return nil }
        var uniqueApps: [String] = []
        for name in apps where !uniqueApps.contains(name) { uniqueApps.append(name) }

        var pairs: [(app: String, spot: String)] = []
        if spots.isEmpty {
            // Two kinds said ("split ... stacked")? Go with the more particular one.
            let group = groups.first { $0 != .split } ?? .split
            guard let places = arrangement(group, uniqueApps.count) else { return nil }
            pairs = zip(uniqueApps, places).map { (app: $0.0, spot: $0.1) }
        } else if apps.count == spots.count {
            pairs = zip(apps, spots).map { (app: $0.0, spot: $0.1) }
        } else {
            guard !saidBoth else { return nil }
            // Each spot goes with the app said right before it, or else right after it.
            var used = Set<Int>()
            for (k, piece) in pieces.enumerated() {
                guard case .spot(let spot) = piece else { continue }
                if k > 0, case .app(let name) = pieces[k - 1], !used.contains(k - 1) {
                    pairs.append((name, spot)); used.insert(k - 1)
                } else if k + 1 < pieces.count, case .app(let name) = pieces[k + 1], !used.contains(k + 1) {
                    pairs.append((name, spot)); used.insert(k + 1)
                } else {
                    return nil
                }
            }
            let placed = Set(pairs.map(\.app))
            let rest = uniqueApps.filter { !placed.contains($0) }
            if rest.count == 1, pairs.count == 1, let other = complement[pairs[0].spot] {
                pairs.append((rest[0], other))
            } else if !rest.isEmpty {
                return nil
            }
        }
        // "chrome on the left, spotify on the right and terminal in the middle": three columns.
        if pairs.count == 3, Set(pairs.map(\.spot)) == ["leftHalf", "rightHalf", "center"] || Set(pairs.map(\.spot)) == ["leftHalf", "rightHalf", "centerThird"] {
            let columns = ["leftHalf": "leftThird", "rightHalf": "rightThird", "center": "centerThird", "centerThird": "centerThird"]
            pairs = pairs.map { (app: $0.app, spot: columns[$0.spot] ?? $0.spot) }
        }
        // One place per app, and no two apps in the same half.
        guard Set(pairs.map(\.app)).count == pairs.count else { return nil }
        let tiling = pairs.map(\.spot).filter { !shareable.contains($0) }
        guard Set(tiling).count == tiling.count else { return nil }
        return pairs.map { .place(app: $0.app, spot: $0.spot) }
    }

    // MARK: Searching

    /// Words that point at something on screen: a search about "this" needs Joey's eyes.
    private static let pointing = #"\b(this|that|it|these|those|here|there)\b"#

    private static func search(_ text: String, _ catalog: Catalog) -> [Step]? {
        let joiner = #"(?:(.+?) (?:, )?(?:and then|and also|and|then|,) )?"#
        // "search youtube for cats", "look up cats on youtube".
        let youtube: [(String, Int)] = [
            (joiner + #"(?:search|look up|look|find|go to|go on)(?: on)? (?:youtube|you tube)(?: and search)? for (.+)"#, 2),
            (joiner + #"(?:youtube|you tube) search(?: for)? (.+)"#, 2),
            (joiner + #"(?:search(?: up)?(?: for)?|look up|look for|find|play|watch|put on) (.+?) on (?:youtube|you tube)"#, 2),
        ]
        for (pattern, index) in youtube {
            guard let m = capture(pattern, text) else { continue }
            guard let before = lead(m[1], catalog), let query = tidy(m[index]) else { return nil }
            var components = URLComponents(string: "https://www.youtube.com/results")!
            components.queryItems = [URLQueryItem(name: "search_query", value: query)]
            return before + [.site(components.url!.absoluteString)]
        }
        let google = joiner + #"(search(?: up)?(?: the web| online| the internet| google| on google)?(?: for)?|google|look up|look online for|search google for|google search(?: for)?|do a search for|do a google search for|find me info on)\s(.+)"#
        guard let m = capture(google, text) else { return nil }
        let query = m[3]
        if m[2] == "google", query.hasPrefix("chrome") { return nil }
        guard let before = lead(m[1], catalog), let wanted = tidy(query) else { return nil }
        return before + [.search(wanted)]
    }

    /// What came before "and search for": nothing, or something Joey can do itself.
    private static func lead(_ before: String, _ catalog: Catalog) -> [Step]? {
        let trimmed = before.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        if trimmed.isEmpty { return [] }
        return actions(trimmed, catalog)
    }

    private static func tidy(_ raw: String) -> String? {
        var query = raw.replacingOccurrences(of: " , ", with: ", ").trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        for tail in [" on google", " online", " on the web", " on the internet", " in chrome", " in safari", " on chrome", " on safari", " for me"] where query.hasSuffix(tail) {
            query = String(query.dropLast(tail.count))
        }
        guard query.count >= 2, !["for", "up", "the", "a", "it", "for it", "on", "something", "google", "youtube", "the web", "online", "the internet"].contains(query), !query.hasSuffix(" for"), !query.hasPrefix("my "), !query.hasPrefix("my files"), !query.hasSuffix(" the"), !query.hasSuffix(" a"),
              query.range(of: pointing, options: .regularExpression) == nil else { return nil }
        return query
    }
}

// MARK: - Mouse, keyboard and Mac commands

extension JoeyIntent {
    /// "type hello world" (keeping its capitals), "type 'see you soon' and press enter".
    static func typing(_ raw: String) -> [Step]? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = #"^(?i)(?:(?:hey|ok|okay|hi) )?(?:joey[,.]? )?(?:please |can you |could you |can you please |could you please |now |just )*(?:type out|type in|type)[:,]? +"#
        guard let range = t.range(of: lead, options: .regularExpression) else { return nil }
        t = String(t[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        var after: [Step] = []
        let endings: [(String, Step)] = [(" and press enter", .keys("return")), (" then press enter", .keys("return")), (" and hit enter", .keys("return")),
                                         (" and press return", .keys("return")), (" and hit return", .keys("return")), (" and send it", .keys("return")),
                                         (" and enter", .keys("return")), (" and press tab", .keys("tab"))]
        for (ending, step) in endings where t.lowercased().hasSuffix(ending) {
            t = String(t.dropLast(ending.count))
            after = [step]
            break
        }
        for tail in [" please", " for me", " thanks"] where t.lowercased().hasSuffix(tail) { t = String(t.dropLast(tail.count)) }
        let quoted = t.count >= 2 && ["\"", "“", "'", "‘"].contains(String(t.prefix(1)))
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'‘’"))
        guard !t.isEmpty else { return nil }
        if !quoted {
            // "type my email address", "type the answer", "type it": Joey has to work out what to type.
            let lower = t.lowercased()
            let vague = ["my ", "the ", "a ", "an ", "it", "this", "that", "something", "what ", "in my", "out my", "your ", "his ", "her ", "our "]
            if vague.contains(where: { lower == $0.trimmingCharacters(in: .whitespaces) || lower.hasPrefix($0) }) { return nil }
            t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        }
        return [.type(t)] + after
    }

    private static func table(_ groups: [(String, [String])]) -> [String: String] {
        var map: [String: String] = [:]
        for (value, words) in groups { for w in words { map[w] = value } }
        return map
    }

    private static let systemWords: [String: String] = table([
        ("lock", ["lock", "lock the screen", "lock my screen", "lock the mac", "lock my mac", "lock the computer", "lock my computer",
                  "lock it", "lock screen", "lock up", "lock everything"]),
        ("sleepDisplay", ["sleep the display", "sleep the screen", "turn off the screen", "turn the screen off", "screen off", "display off",
                          "turn off the display", "turn off my screen", "turn off the monitor", "turn my screen off", "sleep the monitor",
                          "put the screen to sleep", "put the display to sleep"]),
        ("sleep", ["go to sleep", "put the mac to sleep", "put my mac to sleep", "put the computer to sleep", "sleep the mac", "sleep my mac",
                   "sleep the computer", "put it to sleep", "sleep mode"]),
        ("screenshot", ["screenshot", "take a screenshot", "screenshot the screen", "take a screen shot", "screen shot", "capture the screen",
                        "grab a screenshot", "take a picture of the screen", "screenshot my screen", "print screen", "take a screenshot of my screen",
                        "take a screenshot of the screen", "screenshot everything", "screen grab", "screengrab"]),
        ("screenshotArea", ["screenshot an area", "screenshot part of the screen", "take a screenshot of part of the screen", "screenshot a selection",
                            "take a partial screenshot", "snip", "snipping tool", "screenshot a part", "screenshot a bit of the screen",
                            "let me screenshot an area", "let me take a screenshot", "screenshot a region", "select an area to screenshot"]),
        ("screenshotWindow", ["screenshot the window", "screenshot this window", "take a screenshot of the window", "take a screenshot of this window",
                              "screenshot the front window", "screenshot the app", "screenshot this app", "screenshot just the window"]),
        ("darkOn", ["dark mode", "turn on dark mode", "dark mode on", "switch to dark mode", "enable dark mode", "go dark", "make it dark mode",
                    "put it in dark mode", "night mode", "change to dark mode", "use dark mode", "set dark mode"]),
        ("darkOff", ["light mode", "turn off dark mode", "dark mode off", "turn on light mode", "switch to light mode", "light mode on",
                     "disable dark mode", "change to light mode", "use light mode", "set light mode", "turn dark mode off"]),
        ("darkToggle", ["toggle dark mode", "switch appearance", "change the theme", "switch the theme", "toggle the theme", "flip dark mode"]),
        ("missionControl", ["mission control", "open mission control", "show mission control", "show all windows", "show me all windows",
                            "show me all my windows", "all windows", "expose", "show all my windows", "show every window", "show me everything open"]),
        ("showDesktop", ["show desktop", "show the desktop", "show me the desktop", "go to the desktop", "go to desktop", "clear the screen",
                         "show my desktop", "reveal the desktop", "clear my screen", "get everything out of the way", "move everything out of the way"]),
        ("launchpad", ["launchpad", "open launchpad", "show launchpad", "show all apps", "show me all my apps", "show my apps", "app library",
                       "show all my apps", "open the apps", "open apps", "all apps", "show me my apps"]),
        ("nextDesktop", ["next desktop", "switch to the next desktop", "go to the next desktop", "move to the next desktop", "next space",
                         "desktop to the right", "right desktop", "move to the right desktop", "switch desktop", "switch desktops",
                         "go to the right desktop", "swipe right a desktop", "next screen over"]),
        ("previousDesktop", ["previous desktop", "last desktop", "go to the previous desktop", "move to the left desktop", "left desktop",
                             "previous space", "desktop to the left", "go to the left desktop", "go back a desktop", "back a desktop"]),
        ("hideOthers", ["hide other apps", "hide everything else", "hide all other apps", "hide the other apps", "hide the others",
                        "hide all the other apps", "hide all other windows", "hide the other windows", "only show this app", "focus on this app"]),
        ("hideAll", ["hide everything", "hide all apps", "hide all windows", "hide all my apps", "hide all my windows", "hide all the apps",
                     "hide all the windows", "hide every app", "hide every window"]),
        ("brightnessUp", ["brighter", "brightness up", "turn the brightness up", "turn up the brightness", "make the screen brighter",
                          "screen brighter", "increase brightness", "increase the brightness", "raise the brightness", "more brightness",
                          "make it brighter", "brighten the screen", "brighten up the screen", "turn the screen up"]),
        ("brightnessDown", ["dimmer", "dim the screen", "brightness down", "turn the brightness down", "turn down the brightness",
                            "make the screen darker", "make the screen dimmer", "screen dimmer", "decrease brightness", "decrease the brightness",
                            "lower the brightness", "less brightness", "make it dimmer", "dim it", "dim the display", "turn the screen down"]),
        ("ipAddress", ["what's my ip address", "what is my ip address", "my ip address", "ip address", "what's my ip", "what is my ip",
                       "whats my ip address", "whats my ip", "tell me my ip address", "show my ip address"]),
        ("folder:Downloads", ["open downloads", "open my downloads", "open the downloads folder", "open my downloads folder", "show my downloads",
                              "open downloads folder", "go to downloads", "go to my downloads", "show me my downloads", "downloads folder"]),
        ("folder:Documents", ["open documents", "open my documents", "open the documents folder", "open my documents folder", "show my documents",
                              "open documents folder", "go to documents", "go to my documents", "documents folder"]),
        ("folder:Desktop", ["open desktop folder", "open my desktop folder", "open the desktop folder", "desktop folder", "show my desktop folder",
                            "show the desktop folder"]),
        ("folder:Pictures", ["open my pictures folder", "open the pictures folder", "open pictures folder", "pictures folder"]),
        ("folder:Movies", ["open my movies folder", "open the movies folder", "movies folder"]),
        ("folder:", ["open my home folder", "open the home folder", "open home folder", "my home folder"]),
        ("folder:/Applications", ["open the applications folder", "open my applications folder", "open applications folder", "applications folder"]),
        ("folder:.Trash", ["open the trash", "open trash", "show the trash", "show me the trash", "open the bin", "open the recycle bin", "show the bin"]),
    ])

    private static let shortcutWords: [String: String] = table([
        ("cmd+c", ["copy", "copy that", "copy it", "copy this", "copy the text", "copy the selection", "copy selection"]),
        ("cmd+v", ["paste", "paste it", "paste that", "paste here", "paste it here", "paste this", "paste the text", "paste what i copied"]),
        ("cmd+x", ["cut", "cut that", "cut it", "cut this", "cut the text"]),
        ("cmd+z", ["undo", "undo that", "undo it", "undo this", "undo the last thing", "go back one step"]),
        ("cmd+shift+z", ["redo", "redo that", "redo it"]),
        ("cmd+a", ["select all", "select everything", "highlight everything", "highlight all", "select all the text", "select all text"]),
        ("cmd+s", ["save", "save it", "save this", "save the file", "save that", "save my work", "save the document"]),
        ("cmd+shift+s", ["save as", "save it as", "save a copy"]),
        ("cmd+p", ["print", "print this", "print it", "print the page", "print that"]),
        ("cmd+f", ["find", "find on page", "find in page", "search the page", "find on the page", "search this page", "find in this page"]),
        ("cmd+g", ["find next", "next match", "next result"]),
        ("cmd+t", ["new tab", "open a new tab", "open new tab", "make a new tab", "another tab", "open another tab", "add a tab"]),
        ("cmd+w", ["close tab", "close the tab", "close this tab", "close the current tab", "close the window", "close this window",
                   "close window", "close the current window", "close current tab", "close that tab", "close the front window"]),
        ("cmd+n", ["new window", "open a new window", "open new window", "make a new window", "another window", "open another window"]),
        ("cmd+shift+t", ["reopen the tab", "reopen closed tab", "reopen the last tab", "reopen last tab", "bring back the tab",
                         "undo close tab", "reopen the closed tab", "open the last closed tab", "reopen the tab i closed", "bring that tab back",
                         "reopen tab", "restore the tab", "restore tab"]),
        ("ctrl+tab", ["next tab", "switch tab", "switch tabs", "go to the next tab", "tab to the right", "the next tab", "move to the next tab",
                      "go one tab right", "right tab"]),
        ("ctrl+shift+tab", ["previous tab", "go to the previous tab", "tab to the left", "the previous tab", "move to the previous tab",
                            "go one tab left", "left tab", "back a tab", "go back a tab"]),
        ("cmd+1", ["first tab", "go to the first tab", "the first tab"]),
        ("cmd+9", ["last tab", "go to the last tab", "the last tab"]),
        ("cmd+r", ["refresh", "reload", "refresh the page", "reload the page", "refresh it", "refresh this", "refresh page", "reload it",
                   "reload this", "reload page", "refresh this page", "reload this page"]),
        ("cmd+shift+r", ["hard refresh", "hard reload", "force refresh", "force reload"]),
        ("cmd+=", ["zoom in", "make the text bigger", "bigger text", "make text bigger", "make the words bigger", "zoom in a bit", "enlarge the text"]),
        ("cmd+-", ["zoom out", "make the text smaller", "smaller text", "make text smaller", "make the words smaller", "zoom out a bit"]),
        ("cmd+0", ["reset zoom", "actual size", "normal zoom", "reset the zoom", "zoom to normal", "zoom back to normal"]),
        ("cmd+m", ["minimize this window", "minimise this window", "minimise the window", "minimize the window", "minimize window",
                   "minimise window", "minimise this", "minimize this", "minimize it", "minimise it", "send it to the dock"]),
        ("ctrl+cmd+f", ["enter full screen", "exit full screen", "leave full screen", "toggle full screen", "get out of full screen",
                        "go full screen", "come out of full screen", "native full screen"]),
        ("cmd+[", ["go back a page", "back a page", "previous page", "page back", "go to the previous page", "back to the last page",
                   "go back to the last page", "back one page"]),
        ("cmd+]", ["go forward", "forward a page", "go forward a page", "forward", "page forward", "go forward one page"]),
        ("cmd+up", ["scroll to the top", "go to the top", "top of the page", "back to the top", "scroll all the way up",
                    "scroll right to the top", "go to the top of the page", "jump to the top", "scroll to top", "scroll up to the top"]),
        ("cmd+down", ["scroll to the bottom", "go to the bottom", "bottom of the page", "scroll all the way down", "scroll right to the bottom",
                      "go to the bottom of the page", "jump to the bottom", "scroll to bottom", "scroll down to the bottom"]),
        ("pagedown", ["page down", "down a page", "scroll down a page", "scroll a page down"]),
        ("pageup", ["page up", "up a page", "scroll up a page", "scroll a page up"]),
        ("cmd+l", ["address bar", "go to the address bar", "focus the address bar", "select the address bar", "click the address bar",
                   "url bar", "go to the url bar", "search bar"]),
        ("cmd+space", ["spotlight", "open spotlight", "spotlight search", "show spotlight"]),
        ("ctrl+cmd+space", ["emoji", "emojis", "open emojis", "emoji picker", "show emojis", "open the emoji picker", "emoji keyboard"]),
        ("cmd+tab", ["switch apps", "switch app", "previous app", "last app", "go to the last app", "switch to the last app", "alt tab",
                     "command tab", "go back to the last app", "switch back", "flip back", "the other app"]),
        ("cmd+q", ["quit this app", "quit this", "quit the app", "close this app", "close the app", "quit the front app",
                   "quit the current app", "close the current app", "quit whatever's open"]),
        ("cmd+h", ["hide this app", "hide this", "hide the app", "hide it", "hide this window", "hide the window"]),
        ("cmd+alt+escape", ["force quit", "open force quit", "force quit menu", "show force quit", "force quit window"]),
        ("cmd+b", ["bold", "make it bold", "make that bold", "bold that", "bold it"]),
        ("cmd+i", ["italic", "italics", "make it italic", "make that italic", "italicise it", "italicize it"]),
        ("cmd+u", ["underline", "underline it", "underline that", "make it underlined"]),
        ("cmd+,", ["open preferences", "open the app's settings", "this app's settings", "app settings", "open app settings"]),
        ("cmd+shift+n", ["new folder", "make a new folder", "create a new folder", "new incognito window", "open an incognito window",
                         "open incognito", "incognito", "private window", "new private window", "open a private window", "incognito mode"]),
        ("cmd+d", ["bookmark this", "bookmark this page", "bookmark the page", "add a bookmark", "bookmark it"]),
        ("cmd+y", ["show history", "open history", "browser history"]),
        ("cmd+alt+i", ["inspect", "open dev tools", "open developer tools", "dev tools", "developer tools", "inspect element"]),
        ("return", ["enter", "return", "press enter", "hit enter", "press return", "hit return", "send it", "submit", "submit it",
                    "confirm", "send"]),
        ("escape", ["escape", "esc", "press escape", "hit escape", "cancel that", "get out of this", "close the popup", "close the pop up",
                    "close the menu", "dismiss", "dismiss it", "close the dialog"]),
        ("tab", ["tab", "next field", "next box", "go to the next field", "press tab"]),
        ("shift+tab", ["previous field", "previous box", "go to the previous field", "shift tab"]),
        ("space", ["space", "spacebar", "space bar", "press space", "hit space", "press the spacebar", "press the space bar"]),
        ("backspace", ["backspace", "delete", "delete that", "delete it", "rub that out", "back space", "delete the last letter"]),
        ("alt+backspace", ["delete the last word", "delete a word", "delete that word", "delete the word"]),
        ("cmd+backspace", ["delete the line", "delete this line", "delete the whole line"]),
    ])

    private static let clickWords: [String: Step] = {
        var map: [String: Step] = [:]
        for w in ["click", "left click", "click the mouse", "mouse click", "click it", "click there", "click here", "click on it",
                  "click that", "click on that", "click on there", "tap", "tap it", "click once", "click the left button", "one click",
                  "click where the mouse is", "click where the pointer is", "click where the cursor is", "press it", "click on here"] {
            map[w] = .click(button: "left", count: 1)
        }
        for w in ["double click", "double click it", "double click here", "double click there", "double click that", "double tap",
                  "click twice", "click it twice", "double click on it", "doubleclick"] {
            map[w] = .click(button: "left", count: 2)
        }
        for w in ["triple click", "triple click it", "click three times", "triple click here", "select the whole line"] {
            map[w] = .click(button: "left", count: 3)
        }
        for w in ["right click", "right click it", "right click here", "right click there", "right click that", "secondary click",
                  "control click", "two finger click", "right click on it", "right click on that", "open the right click menu",
                  "context menu", "rightclick"] {
            map[w] = .click(button: "right", count: 1)
        }
        for w in ["click and hold", "hold down the mouse", "hold the mouse", "mouse down", "hold the mouse down", "hold click",
                  "hold the click", "press and hold", "start dragging", "grab it", "pick it up"] {
            map[w] = .hold(true)
        }
        for w in ["let go", "release", "release the mouse", "mouse up", "drop it", "let go of the mouse", "let go of it",
                  "stop dragging", "release it", "put it down", "drop"] {
            map[w] = .hold(false)
        }
        return map
    }()

    private static let directions: [String: (Int, Int)] = [
        "left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1), "upwards": (0, -1), "downwards": (0, 1),
        "leftwards": (-1, 0), "rightwards": (1, 0), "higher": (0, -1), "lower": (0, 1),
    ]

    /// "a bit", "a lot", "200 pixels", "3 times". Nil if there's a word it doesn't know.
    private static func amount(_ words: [String], normal: Int, small: Int, big: Int) -> Int? {
        var size = normal
        var times = 1
        var i = 0
        while i < words.count {
            let w = words[i]
            if ["bit", "little", "slightly", "touch", "tiny", "smidge", "nudge"].contains(w) {
                size = small
            } else if ["lot", "far", "loads", "heaps", "miles", "much", "way"].contains(w) {
                size = big
            } else if w == "more" {
                size = max(size, normal)
            } else if let n = Int(w), i + 1 < words.count, ["pixels", "pixel", "px", "points", "point"].contains(words[i + 1]) {
                size = n; i += 1
            } else if w.hasSuffix("px"), let n = Int(w.dropLast(2)) {
                size = n
            } else if let n = Int(w), i + 1 < words.count, words[i + 1] == "times" {
                times = n; i += 1
            } else if w == "twice" {
                times = 2
            } else if !["a", "an", "the", "to", "of", "by", "and", "just", "please", "some", "again", "screen", "on", "it"].contains(w) {
                return nil
            }
            i += 1
        }
        return min(size * min(times, 10), 4000)
    }

    /// Pointer moves and scrolling.
    private static func pointing(_ t: String) -> [Step]? {
        let mouse = #"(?:the |my )?(?:mouse pointer|mouse cursor|mouse|cursor|pointer|arrow)"#
        // "move the mouse to the middle", "put the cursor in the top left corner".
        if let m = capture(#"(?:move |put |take |bring |send |shift |get |go |place )?"# + mouse + #" (?:to|into|in|over to|at|onto|on) (?:the )?(.+?)(?: of the screen| of my screen)?"#, t) {
            let place = m[1].replacingOccurrences(of: " corner", with: "")
            let spots: [String: String] = [
                "middle": "center", "centre": "center", "center": "center", "top left": "topLeft", "upper left": "topLeft",
                "top right": "topRight", "upper right": "topRight", "bottom left": "bottomLeft", "lower left": "bottomLeft",
                "bottom right": "bottomRight", "lower right": "bottomRight", "top": "top", "bottom": "bottom",
                "left edge": "left", "right edge": "right", "top edge": "top", "bottom edge": "bottom",
            ]
            if let spot = spots[place] { return [.pointerTo(spot)] }
            // Otherwise "to the left a bit" is a direction, below.
        }
        // "move the mouse left a bit", "mouse up 200 pixels", "move the cursor a little to the right".
        if let m = capture(#"(?:move |nudge |push |slide |shift |drag |take |go )?"# + mouse + #" (.+)"#, t) {
            var words = m[1].split(separator: " ").map(String.init)
            var direction: (Int, Int)?
            words.removeAll { w in
                if let d = directions[w], direction == nil { direction = d; return true }
                return false
            }
            if let direction, let size = amount(words, normal: 150, small: 50, big: 450) {
                return [.pointer(dx: direction.0 * size, dy: direction.1 * size)]
            }
        }
        // "scroll down", "scroll up a bit", "scroll down 3 times", "keep scrolling".
        if t == "keep scrolling" || t == "scroll more" || t == "scroll" { return [.scroll(dx: 0, dy: 450)] }
        if let m = capture(#"(?:scroll|swipe|scroll the page|scroll page|scroll it|scroll this)(?: (.+))?"#, t) {
            var words = m[1].split(separator: " ").map(String.init)
            var direction: (Int, Int)?
            words.removeAll { w in
                if let d = directions[w], direction == nil { direction = d; return true }
                return false
            }
            if let direction, let size = amount(words, normal: 450, small: 150, big: 1400) {
                return [.scroll(dx: direction.0 * size, dy: direction.1 * size)]
            }
        }
        return nil
    }

    private static let keyNames: [String: String] = [
        "enter": "return", "return": "return", "escape": "escape", "esc": "escape", "tab": "tab", "space": "space", "spacebar": "space",
        "space bar": "space", "delete": "backspace", "backspace": "backspace", "back space": "backspace", "forward delete": "forwarddelete",
        "up": "up", "down": "down", "left": "left", "right": "right", "up arrow": "up", "down arrow": "down", "left arrow": "left",
        "right arrow": "right", "arrow up": "up", "arrow down": "down", "arrow left": "left", "arrow right": "right", "home": "home",
        "end": "end", "page up": "pageup", "page down": "pagedown", "plus": "=", "equals": "=", "minus": "-", "dash": "-",
        "comma": ",", "period": ".", "full stop": ".", "dot": ".", "slash": "/", "backslash": "\\", "semicolon": ";", "quote": "'",
        "left bracket": "[", "right bracket": "]", "backtick": "`",
    ]
    private static let modifierNames: [String: String] = [
        "command": "cmd", "cmd": "cmd", "control": "ctrl", "ctrl": "ctrl", "option": "alt", "opt": "alt", "alt": "alt",
        "shift": "shift", "fn": "fn", "function": "fn",
    ]

    /// "press command shift t", "hit enter", "press the down arrow 3 times", "press cmd+c".
    private static func pressing(_ t: String) -> [Step]? {
        guard let m = capture(#"(?:press|hit|tap|push)(?: the| a)? (.+?)(?: key| keys| button| shortcut)?(?: on the keyboard)?(?: (\d+|two|three|four|five) times| (twice))?"#, t) else { return nil }
        var times = 1
        if m[3] == "twice" { times = 2 }
        if let n = Int(m[2]) { times = n } else if let n = ["two": 2, "three": 3, "four": 4, "five": 5][m[2]] { times = n }
        let words = m[1].replacingOccurrences(of: "+", with: " ").replacingOccurrences(of: " and ", with: " ")
            .split(separator: " ").map(String.init).filter { $0 != "key" }
        var mods: [String] = []
        var key: String?
        var i = 0
        while i < words.count {
            if i + 1 < words.count, let named = keyNames[words[i] + " " + words[i + 1]] {
                guard key == nil else { return nil }
                key = named; i += 2; continue
            }
            let w = words[i]
            if let mod = modifierNames[w] {
                if !mods.contains(mod) { mods.append(mod) }
            } else if let named = keyNames[w] {
                guard key == nil else { return nil }
                key = named
            } else if w.count == 1, let c = w.first, c.isLetter || c.isNumber {
                guard key == nil else { return nil }
                key = w
            } else if w.range(of: #"^f([1-9]|1[0-2])$"#, options: .regularExpression) != nil {
                guard key == nil else { return nil }
                key = w
            } else {
                return nil
            }
            i += 1
        }
        guard let key else { return nil }
        let order = ["ctrl", "alt", "shift", "cmd", "fn"]
        let sorted = mods.sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        let chord = (sorted + [key]).joined(separator: "+")
        return Array(repeating: Step.keys(chord), count: min(max(times, 1), 20))
    }

    static func control(_ raw: String) -> [Step]? {
        let t = raw.replacingOccurrences(of: " , ", with: " ").trimmingCharacters(in: .whitespaces)
        if let command = systemWords[t] { return [.system(command)] }
        if let chord = shortcutWords[t] { return [.keys(chord)] }
        if let click = clickWords[t] { return [click] }
        if let steps = pointing(t) { return steps }
        if let steps = pressing(t) { return steps }
        return nil
    }
}

// MARK: - New windows and tabs, and doing things in an app you just opened

extension JoeyIntent {
    /// The one app a few words name ("chrome", "the terminal app"), or nil.
    private static func singleApp(_ words: String, _ catalog: Catalog) -> String? {
        guard let toks = tokens(words, catalog), toks.count == 1, case .app(let name) = toks[0] else { return nil }
        return name
    }

    private static let things: [String: String] = [
        "window": "cmd+n", "windows": "cmd+n", "tab": "cmd+t", "tabs": "cmd+t",
        "incognito window": "cmd+shift+n", "incognito windows": "cmd+shift+n", "incognito tab": "cmd+shift+n",
        "private window": "cmd+shift+n", "private windows": "cmd+shift+n", "private tab": "cmd+shift+n",
        "note": "cmd+n", "document": "cmd+n", "doc": "cmd+n", "file": "cmd+n", "project": "cmd+n", "message": "cmd+n",
        "email": "cmd+n", "chat": "cmd+n", "folder": "cmd+shift+n", "finder window": "cmd+n",
    ]
    private static let counts: [String: Int] = ["a": 1, "an": 1, "another": 1, "one more": 1, "one": 1, "two": 2, "2": 2, "three": 3, "3": 3,
                                                "a couple of": 2, "a few": 3, "four": 4, "4": 4]

    /// "new chrome window", "open another terminal window", "open two chrome windows", "new tab in safari",
    /// "open chrome in a new window": open the app (if needed), then its own shortcut for a new one.
    static func newThing(_ t: String, _ catalog: Catalog) -> [Step]? {
        let verb = #"(?:(?:open|make|create|start|get|give me|launch|do|pull up|bring up|show me|spawn|fire up|i want|i need)(?: me)? )?"#
        let count = #"(?:(a|an|another|one more|one|two|2|three|3|four|4|a couple of|a few) )?"#
        let kind = #"(window|windows|tab|tabs|incognito window|incognito windows|incognito tab|private window|private windows|private tab|note|document|doc|file|project|message|email|chat|folder)"#
        var app: String?
        var thing = ""
        var times = 1
        if let m = capture(verb + count + #"(?:new |fresh |extra |separate )?(.+?) "# + kind, t), let name = singleApp(m[2], catalog) {
            // "open a chrome window" means a new one; "open chrome" alone doesn't come here.
            app = name; thing = m[3]; times = counts[m[1]] ?? 1
        } else if let m = capture(verb + count + #"(?:new |fresh |extra |separate )?"# + kind + #" (?:in|on|of|for|with|from|using) (.+)"#, t),
                  let name = singleApp(m[3], catalog) {
            app = name; thing = m[2]; times = counts[m[1]] ?? 1
        } else if let m = capture(#"(?:open|launch|start|load|run) (.+?) (?:in|with|as) (?:a |another )?(?:new |fresh |separate )"# + kind, t),
                  let name = singleApp(m[1], catalog) {
            app = name; thing = m[2]
        }
        guard let app, let chord = things[thing] else { return nil }
        // Plurals with no number ("open chrome windows") are too vague.
        if thing.hasSuffix("s") && times == 1 { return nil }
        return [.open(app: app)] + Array(repeating: Step.keys(chord), count: min(times, 5))
    }

    /// "make it do a new window", "do a new tab": the app just opened, or the window in front.
    private static let pronounThings: [String: String] = {
        var map: [String: String] = [:]
        let leads = ["make it", "get it to", "have it", "tell it to", "and make it", "make", "do", "open", "then", "and", "now", "also", "and then"]
        let mids = ["do", "open", "make", "create", "start", "give me", "show", "pop up", "bring up", ""]
        for (thing, chord) in [("window", "cmd+n"), ("tab", "cmd+t"), ("incognito window", "cmd+shift+n"), ("private window", "cmd+shift+n"),
                               ("note", "cmd+n"), ("document", "cmd+n"), ("doc", "cmd+n"), ("file", "cmd+n"), ("folder", "cmd+shift+n"),
                               ("project", "cmd+n"), ("message", "cmd+n"), ("email", "cmd+n")] {
            for lead in leads {
                for mid in mids {
                    for article in ["a new", "another", "a", "new", "one more", "a fresh", "an extra"] {
                        let phrase = [lead, mid, article, thing].filter { !$0.isEmpty }.joined(separator: " ")
                        map[phrase] = chord
                    }
                }
            }
        }
        return map
    }()

    /// One thing to do after opening an app: a shortcut, keys, a click, typing, or a new window/tab.
    private static func followUp(_ right: String, raw: String) -> [Step]? {
        let r = right.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        if let chord = pronounThings[r] { return [.keys(chord)] }
        if r.hasPrefix("type ") || r.hasPrefix("type out ") || r.hasPrefix("type in ") {
            // Keep the capitals: take what follows the last "type" in what was actually said.
            guard let range = raw.range(of: "type ", options: [.caseInsensitive, .backwards]) else { return nil }
            return typing(String(raw[range.lowerBound...]))
        }
        if let steps = control(r), steps.allSatisfy({ step in
            if case .system = step { return false }
            return true
        }) { return steps }
        return nil
    }

    /// "open chrome and make it do a new window", "open terminal, type ls and press enter",
    /// "open chrome and press cmd+t", "launch notes then make a new note".
    static func chained(_ text: String, raw: String, _ catalog: Catalog) -> [Step]? {
        for joiner in [" and then ", " , then ", " , and ", " then ", " , ", " and "] {
            var start = text.startIndex
            while let found = text.range(of: joiner, range: start..<text.endIndex) {
                let left = String(text[..<found.lowerBound])
                let right = String(text[found.upperBound...])
                start = found.upperBound
                guard let first = newThing(left, catalog) ?? actions(left, catalog),
                      first.contains(where: { step in
                          switch step {
                          case .open, .place: return true
                          default: return false
                          }
                      }),
                      let second = newThing(right, catalog) ?? followUp(right, raw: raw) else { continue }
                return first + second
            }
        }
        return nil
    }
}
