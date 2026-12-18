import Foundation

// Joey's Mac: /Applications plus the apps macOS ships with.
let installed = """
Affinity|AirCard|Amphetamine|AppCleaner|Backdrop|BambuStudio|Canopy|Canva|ChatGPT|Claude|ClaudeBar|CleanMyKeyboard|Codex|Dropover|Elgato Stream Deck|Figma|FineTune|Floating|GarageBand|Glaze|Google Chrome|Jarvis Orb|Joey|Keynote Creator Studio|LocalGPT|Motion Creator Studio|Numbers Creator Studio|One Thing|Pages Creator Studio|Portal|Purge|Raspberry Pi Imager|Razer|Safari|Sapphire|Snowhush|Spotify|Stash|Surfshark|Tailscale|Telegram|Thaw|Tracepad-OSX|Visual Studio Code|WhatsApp|Widgetik|Xcode|choclift|iMovie|minecraft-edu|Life Dashboard|\
App Store|Automator|Books|Calculator|Calendar|Chess|Clock|Contacts|Dictionary|FaceTime|Find My|Font Book|Freeform|Games|Home|Image Playground|iPhone Mirroring|Journal|Launchpad|Mail|Maps|Messages|Mission Control|Music|News|Notes|Passwords|Phone|Photo Booth|Photos|Podcasts|Preview|QuickTime Player|Reminders|Shortcuts|Siri|Stickies|Stocks|System Settings|TextEdit|Time Machine|Tips|TV|Voice Memos|Weather|\
Activity Monitor|AirPort Utility|Audio MIDI Setup|Bluetooth File Exchange|Boot Camp Assistant|ColorSync Utility|Console|Digital Color Meter|Disk Utility|Grapher|Keychain Access|Migration Assistant|Screen Sharing|Screenshot|Script Editor|System Information|Terminal|VoiceOver Utility
""".split(separator: "|").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

typealias Step = JoeyIntent.Step
var passed = 0
var failures: [String] = []
var seen = Set<String>()

func key(_ steps: [Step]?) -> String {
    guard let steps else { return "nil" }
    // Window placements can come in any order; everything else keeps its order.
    let places = steps.filter { if case .place = $0 { return true }; return false }.map(\.description).sorted()
    let rest = steps.filter { if case .place = $0 { return false }; return true }.map(\.description)
    return (places + rest).joined(separator: " ")
}

func expect(_ text: String, _ want: [Step]?) {
    guard seen.insert(text).inserted else { return }
    let got = JoeyIntent.parse(text, apps: installed)
    if key(got) == key(want) { passed += 1 } else { failures.append("\"\(text)\"\n    want \(key(want))\n    got  \(key(got))") }
}

func place(_ pairs: (String, String)...) -> [Step] { pairs.map { .place(app: $0.0, spot: $0.1) } }

// Spoken names, and the app they should land on.
let names: [(String, String)] = [
    ("google chrome", "Google Chrome"), ("chrome", "Google Chrome"), ("terminal", "Terminal"), ("the terminal", "Terminal"),
    ("spotify", "Spotify"), ("xcode", "Xcode"), ("x code", "Xcode"), ("vs code", "Visual Studio Code"), ("visual studio code", "Visual Studio Code"),
    ("safari", "Safari"), ("notes", "Notes"), ("messages", "Messages"), ("whatsapp", "WhatsApp"), ("figma", "Figma"),
    ("chatgpt", "ChatGPT"), ("claude", "Claude"), ("bambu studio", "BambuStudio"), ("stream deck", "Elgato Stream Deck"),
    ("calendar", "Calendar"), ("mail", "Mail"), ("music", "Music"), ("system settings", "System Settings"), ("settings", "System Settings"),
    ("activity monitor", "Activity Monitor"), ("telegram", "Telegram"), ("canva", "Canva"), ("keynote", "Keynote Creator Studio"),
    ("photos", "Photos"), ("preview", "Preview"), ("reminders", "Reminders"), ("textedit", "TextEdit"), ("garageband", "GarageBand"),
    ("imovie", "iMovie"), ("app store", "App Store"), ("facetime", "FaceTime"), ("find my", "Find My"), ("life dashboard", "Life Dashboard"),
    ("Google Chrome", "Google Chrome"), ("Terminal", "Terminal"), ("Chrome", "Google Chrome"), ("calculator", "Calculator"),
]
let main = Array(names.prefix(14))

// MARK: 1. Two apps, split screen, in many words.

let splitWords = ["split screen", "split-screen", "splitscreen", "split view", "side by side", "side-by-side", "next to each other",
                  "beside each other", "half and half", "50/50", "split", "split screen mode", "on either side", "on each side",
                  "tiled", "together", "next to one another", "in halves", "evenly", "opposite sides"]
let verbs = ["", "open ", "put ", "can you open ", "please open ", "open up ", "launch ", "show me ", "set up ", "i want ",
             "hey joey open ", "joey, put ", "could you please put ", "get ", "arrange ", "place ", "pull up ", "have ", "make "]
let joins = [" and ", " & ", ", ", " and also ", " with ", " + "]
let preps = ["in ", "in the ", "", "on ", "into ", "in a ", "with "]

for (a, ra) in main {
    for (b, rb) in main where rb != ra {
        let want = place((ra, "leftHalf"), (rb, "rightHalf"))
        for (i, verb) in verbs.enumerated() {
            let word = splitWords[(i + a.count) % splitWords.count]
            let join = joins[(i + b.count) % joins.count]
            let prep = preps[(i * 3 + a.count) % preps.count]
            expect("\(verb)\(a)\(join)\(b) \(prep)\(word)", want)
        }
        for word in splitWords {
            expect("\(word) \(a) and \(b)", want)
            expect("\(a) and \(b) \(word)", want)
            expect("\(word) with \(a) and \(b)", want)
        }
        expect("open \(a) and \(b) in the split screen", want)
        expect("Open \(a) and \(b) in split screen.", want)
        expect("\(a) \(b) split screen", want)
        expect("split \(a) and \(b)", want)
        expect("split the screen between \(a) and \(b)", want)
        expect("put \(a) and \(b) next to each other please", want)
        expect("\(a) next to \(b)", want)
        expect("put \(a) beside \(b)", want)
    }
}

// MARK: 2. Saying which side.

for (a, ra) in main {
    for (b, rb) in main where rb != ra {
        let want = place((ra, "leftHalf"), (rb, "rightHalf"))
        for text in [
            "\(a) on the left and \(b) on the right", "\(a) left \(b) right", "left \(a) right \(b)", "\(a) on the left, \(b) on the right",
            "put \(a) on the left side and \(b) on the right side", "\(a) to the left of \(b)", "\(b) to the right of \(a)",
            "\(a) on one side and \(b) on the other", "\(a) on the left half and \(b) on the right half of the screen",
            "open \(a) and \(b), \(a) on the left", "\(a) and \(b) side by side with \(a) on the left",
            "\(b) on the right and \(a) on the left", "\(a) and \(b) on the left and right", "\(a) on the left and \(b)",
            "move \(a) to the left and \(b) to the right", "snap \(a) left and \(b) right", "\(a) left, \(b) right",
            "split screen with \(a) on the left and \(b) on the right", "\(a) on the left of the screen and \(b) on the right of the screen",
            "put \(a) on the left hand side and \(b) on the right hand side", "\(a) and \(b) side by side, \(b) on the right",
            "open \(a) on the left and \(b) on the right", "\(a) on the lhs and \(b) on the rhs", "\(a) left half \(b) right half",
            "Put \(a) on the left, then \(b) on the right.", "\(a) goes on the left and \(b) goes on the right",
        ] { expect(text, want) }
        let stacked = place((ra, "topHalf"), (rb, "bottomHalf"))
        for text in ["\(a) on top and \(b) on the bottom", "\(a) above \(b)", "\(b) below \(a)", "stack \(a) and \(b)",
                     "\(a) and \(b) stacked", "\(a) and \(b) on top of each other", "\(a) top \(b) bottom", "\(a) on the top half and \(b) on the bottom half",
                     "\(a) and \(b) split horizontally", "\(b) underneath \(a)"] { expect(text, stacked) }
        let thirds = place((ra, "leftTwoThirds"), (rb, "rightThird"))
        for text in ["\(a) on the left two thirds and \(b) on the right third", "\(a) left two thirds \(b) right third", "\(a) and \(b) in thirds"] { expect(text, thirds) }
    }
}

// MARK: 3. Three and four apps.

for (i, (a, ra)) in main.enumerated() {
    let (b, rb) = main[(i + 3) % main.count], (c, rc) = main[(i + 5) % main.count], (d, rd) = main[(i + 8) % main.count]
    guard Set([ra, rb, rc, rd]).count == 4 else { continue }
    let three = place((ra, "leftThird"), (rb, "centerThird"), (rc, "rightThird"))
    for text in ["\(a), \(b) and \(c) side by side", "open \(a), \(b) and \(c) in split screen", "\(a) \(b) and \(c) in thirds",
                 "put \(a), \(b) and \(c) next to each other", "\(a) and \(b) and \(c) side by side", "\(a), \(b), \(c) three way split",
                 "\(a) on the left third, \(b) in the middle third and \(c) on the right third"] { expect(text, three) }
    let four = place((ra, "topLeft"), (rb, "topRight"), (rc, "bottomLeft"), (rd, "bottomRight"))
    for text in ["\(a), \(b), \(c) and \(d) in a grid", "open \(a), \(b), \(c) and \(d) in quarters", "\(a) \(b) \(c) and \(d) split screen",
                 "\(a) top left, \(b) top right, \(c) bottom left and \(d) bottom right",
                 "put \(a) in the top left corner, \(b) in the top right corner, \(c) in the bottom left corner and \(d) in the bottom right corner"] { expect(text, four) }
    expect("\(a), \(b) and \(c) in a grid", place((ra, "leftHalf"), (rb, "topRight"), (rc, "bottomRight")))
}

// MARK: 4. One window.

for (a, ra) in names {
    for (text, spot) in [
        ("full screen \(a)", "maximize"), ("make \(a) full screen", "maximize"), ("maximize \(a)", "maximize"), ("maximise \(a)", "maximize"),
        ("\(a) full screen", "maximize"), ("open \(a) full screen", "maximize"), ("open \(a) in full screen", "maximize"),
        ("make \(a) fill the screen", "maximize"), ("make \(a) bigger", "maximize"), ("\(a) fullscreen", "maximize"),
        ("put \(a) on the left", "leftHalf"), ("\(a) to the left", "leftHalf"), ("snap \(a) left", "leftHalf"), ("\(a) on the left", "leftHalf"),
        ("move \(a) to the right half", "rightHalf"), ("\(a) right", "rightHalf"), ("move \(a) over to the right", "rightHalf"),
        ("center \(a)", "center"), ("\(a) in the middle", "center"), ("centre \(a)", "center"),
        ("\(a) top left", "topLeft"), ("put \(a) in the top right corner", "topRight"), ("\(a) bottom left corner", "bottomLeft"),
        ("move \(a) to the bottom right", "bottomRight"), ("\(a) on top", "topHalf"), ("\(a) on the bottom half", "bottomHalf"),
        ("move \(a) to the other screen", "nextDisplay"), ("send \(a) to my second monitor", "nextDisplay"),
        ("\(a) left two thirds", "leftTwoThirds"), ("\(a) on the right third", "rightThird"), ("\(a) in the middle third", "centerThird"),
        ("restore \(a)", "restore"), ("put \(a) back to normal", "restore"), ("make \(a) almost full screen", "almostMaximize"),
        ("make \(a) normal size", "reasonableSize"), ("open \(a) on the left", "leftHalf"), ("launch \(a) on the right side", "rightHalf"),
    ] { expect(text, place((ra, spot))) }
}

// MARK: 5. Opening, closing, hiding.

for (i, (a, ra)) in names.enumerated() {
    let (b, rb) = names[(i + 7) % names.count]
    let (c, rc) = names[(i + 13) % names.count]
    for verb in ["open", "launch", "start", "open up", "pull up", "bring up", "fire up", "switch to", "can you open", "please open", "Open"] {
        expect("\(verb) \(a)", [.open(app: ra)])
    }
    if ra != rb {
        expect("open \(a) and \(b)", [.open(app: ra), .open(app: rb)])
        expect("launch \(a), \(b)", [.open(app: ra), .open(app: rb)])
        expect("close \(a) and \(b)", [.quit(app: ra), .quit(app: rb)])
        expect("close \(a) and open \(b)", [.quit(app: ra), .open(app: rb)])
        expect("quit \(a) then open \(b)", [.quit(app: ra), .open(app: rb)])
        if rc != ra && rc != rb {
            expect("open \(a), \(b) and \(c)", [.open(app: ra), .open(app: rb), .open(app: rc)])
            expect("quit \(a), \(b) and \(c)", [.quit(app: ra), .quit(app: rb), .quit(app: rc)])
        }
    }
    for verb in ["close", "quit", "exit", "kill", "shut down", "force quit", "close out of", "get rid of"] {
        expect("\(verb) \(a)", [.quit(app: ra)])
    }
    expect("hide \(a)", [.hide(app: ra)])
    expect("open \(a) please", [.open(app: ra)])
    expect("open \(a) thanks", [.open(app: ra)])
    expect("open the \(a) app", [.open(app: ra)])
}

// Small slips in speech.
for (said, real) in [("crome", "Google Chrome"), ("spotfy", "Spotify"), ("termnal", "Terminal"), ("terminel", "Terminal"),
                     ("safary", "Safari"), ("whatsap", "WhatsApp"), ("telegramm", "Telegram"), ("calender", "Calendar"),
                     ("figmaa", "Figma"), ("spotifys", "Spotify"), ("terminals", "Terminal"), ("garage band", "GarageBand"),
                     ("face time", "FaceTime"), ("i movie", "iMovie"), ("whats app", "WhatsApp"), ("what's app", "WhatsApp"),
                     ("text edit", "TextEdit"), ("visual studio", "Visual Studio Code"), ("vscode", "Visual Studio Code")] {
    expect("open \(said)", [.open(app: real)])
}
expect("open crome and terminal in split screen", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))
expect("spotfy on the left and termnal on the right", place(("Spotify", "leftHalf"), ("Terminal", "rightHalf")))
expect("I asked it to open Google Chrome and Terminal in the split screen", nil)
expect("Open Google Chrome and Terminal in the split screen.", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))
expect("open google chrome and terminal in split screen", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))
expect("Hey Joey, can you put Chrome and Terminal side by side?", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))
expect("split screen chrome and terminal please", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))
expect("open chrome and terminal in a split screen view", place(("Google Chrome", "leftHalf"), ("Terminal", "rightHalf")))

// MARK: 6. Websites and search.

for (said, url) in [("youtube.com", "https://youtube.com"), ("youtube dot com", "https://youtube.com"), ("youtube", "https://www.youtube.com"),
                    ("github", "https://github.com"), ("gmail", "https://mail.google.com"), ("netflix", "https://www.netflix.com"),
                    ("google docs", "https://docs.google.com"), ("makerworld", "https://makerworld.com"), ("apple.com", "https://apple.com"),
                    ("bom.gov.au", "https://bom.gov.au"), ("https://example.com/page", "https://example.com/page")] {
    for verb in ["go to", "open", "visit", "pull up", "take me to", "navigate to"] { expect("\(verb) \(said)", [.site(url)]) }
}
expect("open youtube and spotify", [.site("https://www.youtube.com"), .open(app: "Spotify")])
for query in ["flights to tokyo", "how to tie a tie", "best 3d printer filament", "weather in sydney", "pla vs petg", "cheap headphones"] {
    for verb in ["search for", "search", "google", "look up", "search up", "search the web for", "search google for", "Search for"] {
        expect("\(verb) \(query)", [.search(query)])
    }
    expect("open chrome and search for \(query)", [.open(app: "Google Chrome"), .search(query)])
    expect("search for \(query) on google", [.search(query)])
    let yt = "https://www.youtube.com/results?search_query=" + (query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
    expect("search youtube for \(query)", [.site(yt)])
    expect("look up \(query) on youtube", [.site(yt)])
    expect("play \(query) on youtube", [.site(yt)])
}

// MARK: 7. Music and volume.

for (text, step) in [("pause", Step.media("pause")), ("pause the music", .media("pause")), ("stop the music", .media("pause")),
                     ("play", .media("play")), ("resume", .media("play")), ("resume the music", .media("play")), ("keep playing", .media("play")),
                     ("next song", .media("next")), ("skip", .media("next")), ("skip this song", .media("next")), ("play the next song", .media("next")),
                     ("next track", .media("next")), ("previous song", .media("previous")), ("go back a song", .media("previous")),
                     ("play the last song", .media("previous")), ("mute", .mute(true)), ("unmute", .mute(false)), ("mute the mac", .mute(true)),
                     ("volume 30", .setVolume(30)), ("set the volume to 30%", .setVolume(30)), ("volume to 45 percent", .setVolume(45)),
                     ("turn the volume to 70", .setVolume(70)), ("set volume 100", .setVolume(100)), ("max volume", .setVolume(100)),
                     ("turn it up", .changeVolume(10)), ("louder", .changeVolume(10)), ("a bit louder", .changeVolume(6)),
                     ("turn it down a bit", .changeVolume(-6)), ("quieter please", .changeVolume(-10)), ("volume down", .changeVolume(-10)),
                     ("turn it up a lot", .changeVolume(25)), ("Hey Joey, pause.", .media("pause")), ("skip it", .media("next")),
                     ("50% volume", .setVolume(50)), ("sound to 20", .setVolume(20)), ("turn up the volume", .changeVolume(10))] {
    expect(text, [step])
}

// MARK: 7b. The window in front, mouse, keyboard and Mac commands.

for (text, spot) in [("put it on the left", "leftHalf"), ("move this window to the right", "rightHalf"), ("make it full screen", "maximize"),
                     ("snap this left", "leftHalf"), ("maximize this window", "maximize"), ("put this on the other screen", "nextDisplay"),
                     ("make it bigger", "maximize"), ("center this window", "center"), ("move the window to the top right corner", "topRight"),
                     ("put this app on the right half", "rightHalf"), ("make this window smaller", "reasonableSize")] {
    expect(text, place(("", spot)))
}
expect("put this on the left and chrome on the right", place(("", "leftHalf"), ("Google Chrome", "rightHalf")))
expect("put it on the left and terminal on the right", place(("", "leftHalf"), ("Terminal", "rightHalf")))

let inputCases: [(String, Step)] = [
    ("move the mouse left", .pointer(dx: -150, dy: 0)), ("move the mouse right a bit", .pointer(dx: 50, dy: 0)),
    ("move the cursor up a lot", .pointer(dx: 0, dy: -450)), ("mouse down", .hold(true)), ("cursor down 200 pixels", .pointer(dx: 0, dy: 200)),
    ("move the pointer a little to the left", .pointer(dx: -50, dy: 0)), ("move the mouse to the middle", .pointerTo("center")),
    ("put the cursor in the top left corner", .pointerTo("topLeft")), ("move the mouse to the centre of the screen", .pointerTo("center")),
    ("move my mouse to the bottom right", .pointerTo("bottomRight")), ("nudge the mouse down", .pointer(dx: 0, dy: 150)),
    ("click", .click(button: "left", count: 1)), ("click it", .click(button: "left", count: 1)), ("double click", .click(button: "left", count: 2)),
    ("double-click", .click(button: "left", count: 2)), ("right click", .click(button: "right", count: 1)), ("right-click here", .click(button: "right", count: 1)),
    ("triple click", .click(button: "left", count: 3)), ("click and hold", .hold(true)), ("let go", .hold(false)),
    ("scroll down", .scroll(dx: 0, dy: 450)), ("scroll up", .scroll(dx: 0, dy: -450)), ("scroll down a bit", .scroll(dx: 0, dy: 150)),
    ("scroll down a lot", .scroll(dx: 0, dy: 1400)), ("scroll right", .scroll(dx: 450, dy: 0)), ("scroll down 3 times", .scroll(dx: 0, dy: 1350)),
    ("keep scrolling", .scroll(dx: 0, dy: 450)), ("Hey Joey, scroll down please", .scroll(dx: 0, dy: 450)),
    ("press enter", .keys("return")), ("hit return", .keys("return")), ("press escape", .keys("escape")), ("press command c", .keys("cmd+c")),
    ("press cmd+shift+t", .keys("shift+cmd+t")), ("press command shift 4", .keys("shift+cmd+4")), ("press the down arrow", .keys("down")),
    ("press tab", .keys("tab")), ("press f5", .keys("f5")), ("press control option space", .keys("ctrl+alt+space")),
    ("copy", .keys("cmd+c")), ("paste", .keys("cmd+v")), ("undo that", .keys("cmd+z")), ("select all", .keys("cmd+a")), ("save it", .keys("cmd+s")),
    ("new tab", .keys("cmd+t")), ("close this tab", .keys("cmd+w")), ("close the window", .keys("cmd+w")), ("reopen closed tab", .keys("cmd+shift+t")),
    ("next tab", .keys("ctrl+tab")), ("previous tab", .keys("ctrl+shift+tab")), ("refresh the page", .keys("cmd+r")), ("zoom in", .keys("cmd+=")),
    ("zoom out", .keys("cmd+-")), ("make the text bigger", .keys("cmd+=")), ("go back a page", .keys("cmd+[")), ("scroll to the top", .keys("cmd+up")),
    ("scroll to the bottom", .keys("cmd+down")), ("page down", .keys("pagedown")), ("open spotlight", .keys("cmd+space")), ("switch apps", .keys("cmd+tab")),
    ("quit this app", .keys("cmd+q")), ("minimise this window", .keys("cmd+m")), ("open incognito", .keys("cmd+shift+n")), ("enter", .keys("return")),
    ("lock my mac", .system("lock")), ("lock the screen", .system("lock")), ("turn off the screen", .system("sleepDisplay")),
    ("put my mac to sleep", .system("sleep")), ("take a screenshot", .system("screenshot")), ("screenshot this window", .system("screenshotWindow")),
    ("screenshot part of the screen", .system("screenshotArea")), ("turn on dark mode", .system("darkOn")), ("light mode", .system("darkOff")),
    ("toggle dark mode", .system("darkToggle")), ("mission control", .system("missionControl")), ("show me the desktop", .system("showDesktop")),
    ("show all my apps", .system("launchpad")), ("next desktop", .system("nextDesktop")), ("previous desktop", .system("previousDesktop")),
    ("hide everything else", .system("hideOthers")), ("hide everything", .system("hideAll")), ("brightness up", .system("brightnessUp")),
    ("dim the screen", .system("brightnessDown")), ("what's my ip address", .system("ipAddress")), ("open my downloads", .system("folder:Downloads")),
    ("open the documents folder", .system("folder:Documents")), ("open the trash", .system("folder:.Trash")),
]
for (text, step) in inputCases { expect(text, [step]) }
expect("type hello", [.type("hello")])
expect("Type Hello World", [.type("Hello World")])
expect("type \"See you at 5!\" and press enter", [.type("See you at 5!"), .keys("return")])
expect("Hey Joey, type I'm on my way", [.type("I'm on my way")])
expect("can you type joey@example.com", [.type("joey@example.com")])
expect("press the down arrow 3 times", [.keys("down"), .keys("down"), .keys("down")])
expect("press tab twice", [.keys("tab"), .keys("tab")])
for text in ["type my email address", "type the answer", "type it", "type something nice", "press the play button", "press the blue button",
             "click the blue button", "click on the first link", "move the mouse to the chrome icon", "scroll down to the comments",
             "press control alt banana", "type", "drag the file to the trash", "click the button on the left", "close this", "hide that"] {
    expect(text, nil)
}

// MARK: 7c. New windows and tabs, and doing things in an app just opened.

for (text, want) in [
    ("Open Chrome, make it do a new window", [Step.open(app: "Google Chrome"), .keys("cmd+n")]),
    ("open chrome and make it do a new window", [.open(app: "Google Chrome"), .keys("cmd+n")]),
    ("open chrome and make a new window", [.open(app: "Google Chrome"), .keys("cmd+n")]),
    ("open a new chrome window", [.open(app: "Google Chrome"), .keys("cmd+n")]),
    ("new terminal window", [.open(app: "Terminal"), .keys("cmd+n")]),
    ("open another terminal window", [.open(app: "Terminal"), .keys("cmd+n")]),
    ("open two chrome windows", [.open(app: "Google Chrome"), .keys("cmd+n"), .keys("cmd+n")]),
    ("open a new tab in chrome", [.open(app: "Google Chrome"), .keys("cmd+t")]),
    ("new tab in safari", [.open(app: "Safari"), .keys("cmd+t")]),
    ("open chrome in a new window", [.open(app: "Google Chrome"), .keys("cmd+n")]),
    ("open a new incognito window in chrome", [.open(app: "Google Chrome"), .keys("cmd+shift+n")]),
    ("open chrome and open a new tab", [.open(app: "Google Chrome"), .keys("cmd+t")]),
    ("open chrome then press cmd+t", [.open(app: "Google Chrome"), .keys("shift+cmd+t".replacingOccurrences(of: "shift+", with: ""))]),
    ("open terminal, type ls -la and press enter", [.open(app: "Terminal"), .type("ls -la"), .keys("return")]),
    ("open Terminal and type echo Hello World", [.open(app: "Terminal"), .type("echo Hello World")]),
    ("open notes and make a new note", [.open(app: "Notes"), .keys("cmd+n")]),
    ("make it do a new window", [.keys("cmd+n")]),
    ("do a new tab", [.keys("cmd+t")]),
    ("open spotify and scroll down", [.open(app: "Spotify"), .scroll(dx: 0, dy: 450)]),
    ("open chrome and search for cats", [.open(app: "Google Chrome"), .search("cats")]),
] { expect(text, want) }
for text in ["open chrome and tell me the weather", "open chrome and lock my mac", "open chrome windows and tabs"] { expect(text, nil) }

// MARK: 8. Things Joey must leave to Claude (nil).

for text in ["what's on the left", "close this", "open the file on my desktop",
             "open chrome and tell me the weather", "split the bill", "why is chrome slow", "don't open chrome",
             "chrome", "left", "split screen", "split screen chrome", "open the left one", "search for this", "what's the volume",
             "play taylor swift", "turn on the lights", "close all windows", "put chrome, terminal, spotify, xcode and notes side by side",
             "chrome on the left and chrome on the right", "chrome and terminal both on the left", "open my email and summarise it",
             "tell me a joke", "remind me to call mum", "set a timer for 5 minutes", "turn left",
             "what apps are open", "close the left window", "how do i split screen", "is chrome open",
             "open chrome tabs side by side", "put that on the right", "open youtube on the left and spotify on the right",
             "close chrome on the left", "open my homework", "search", "search for", "google", "open", "close", "volume 300",
             "how loud is it", "split them", "put them side by side", "put these side by side", "open the last thing i had",
             "open chrome in incognito", "open terminal and run npm start", "close chrome and put terminal on the left",
             "what's 2 and 2", "left and right", "on the left", "full screen", "next to each other", "open everything",
             "chrome and terminal", "spotify and xcode", "who is on the left", "show me my calendar for tomorrow",
             "open the second tab", "click the button on the left", 
             "open chrome and go to youtube and play music", "message mum on whatsapp", "call dad", 
             "open chrome and terminal and then tell me what's on screen", "put chrome on the left of my other window",
             "the left one", "can you see my screen", "what's this", "read this"] {
    expect(text, nil)
}

print("Passed \(passed) of \(passed + failures.count)")
for f in failures.prefix(80) { print(f) }
if failures.count > 80 { print("... and \(failures.count - 80) more") }
