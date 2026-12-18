import SwiftUI
import AppKit

/// Toolbox: a screen of small handy tools (timers, alarms, a metronome, dice, converters,
/// text and colour tools, background noise and more). Everything works on this Mac only;
/// nothing goes online. The tools live in the Toolbox*.swift files beside this one.
enum ToolboxTool: String, CaseIterable, Identifiable, Hashable {
    // Timers and clocks
    case interval, alarms, countdowns, kitchen, stopwatch, chessClock, metronome, bigClock, pomodoroTally
    // Random and games
    case dice, coin, wheel, teams, number, tally, scoreboard, reaction, typing, memory
    // Calculators
    case units, tip, percent, dates, zones, sleep, pace, bmi, recipe, age
    // Text
    case textStats, textTools, morse, password, lorem
    // Colour
    case colours, contrast, gradient
    // Calm and making
    case noise, breathe, sketch, sticky, checklists, lifeWeeks, gratitude
    // Added later (Views/ToolboxDev.swift, ToolboxFun.swift, ToolboxExtras.swift, ToolboxReference.swift, ToolboxGames.swift, ToolboxLife.swift, ToolboxPlay.swift)
    case daysSince, timeUntil, plants, whoOwes, palette, emoji, nato, braille, fancyText, pixelArt, cards, bingo, secretSanta, atoz, numberMemory
    case savings, unitPrice, hours, numberStats, bases, dpi, subnet, uuid, ovenTemps, paper, http, macKeys, ascii, guessWord, higherLower, scramble, stretch, kindWord
    case talkTimer, workday, rps, ticTacToe, fortune, mathQuiz, flashcards, calculator, trip, power, aspect, characters, speak, json, regex, encode, diff, timestamp, markdown, qr, soundboard, tone, water

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case timers = "Timers & clocks"
        case random = "Random & games"
        case calculators = "Calculators"
        case text = "Text"
        case colour = "Colour"
        case code = "Code & data"
        case reference = "Look it up"
        case calm = "Calm & make"
    }

    var group: Group {
        switch self {
        case .interval, .alarms, .countdowns, .kitchen, .stopwatch, .chessClock, .metronome, .bigClock, .pomodoroTally: return .timers
        case .dice, .coin, .wheel, .teams, .number, .tally, .scoreboard, .reaction, .typing, .memory: return .random
        case .units, .tip, .percent, .dates, .zones, .sleep, .pace, .bmi, .recipe, .age: return .calculators
        case .textStats, .textTools, .morse, .password, .lorem: return .text
        case .colours, .contrast, .gradient: return .colour
        case .noise, .breathe, .sketch, .sticky, .checklists, .lifeWeeks, .gratitude: return .calm
        case .talkTimer: return .timers
        case .workday: return .timers
        case .rps: return .random
        case .ticTacToe: return .random
        case .fortune: return .random
        case .mathQuiz: return .random
        case .flashcards: return .random
        case .calculator: return .calculators
        case .trip: return .calculators
        case .power: return .calculators
        case .aspect: return .calculators
        case .characters: return .text
        case .speak: return .text
        case .json: return .code
        case .regex: return .code
        case .encode: return .code
        case .diff: return .code
        case .timestamp: return .code
        case .markdown: return .code
        case .qr: return .code
        case .soundboard: return .calm
        case .tone: return .calm
        case .water: return .calm
        case .savings: return .calculators
        case .unitPrice: return .calculators
        case .hours: return .calculators
        case .numberStats: return .calculators
        case .bases: return .code
        case .dpi: return .calculators
        case .subnet: return .code
        case .uuid: return .code
        case .ovenTemps: return .reference
        case .paper: return .reference
        case .http: return .reference
        case .macKeys: return .reference
        case .ascii: return .reference
        case .guessWord: return .random
        case .higherLower: return .random
        case .scramble: return .random
        case .stretch: return .calm
        case .kindWord: return .calm
        case .daysSince: return .timers
        case .timeUntil: return .timers
        case .plants: return .calm
        case .whoOwes: return .calculators
        case .palette: return .colour
        case .emoji: return .text
        case .nato: return .text
        case .braille: return .text
        case .fancyText: return .text
        case .pixelArt: return .calm
        case .cards: return .random
        case .bingo: return .random
        case .secretSanta: return .random
        case .atoz: return .random
        case .numberMemory: return .random
        }
    }

    var title: String {
        switch self {
        case .interval: return "Interval Timer"
        case .alarms: return "Alarms"
        case .countdowns: return "Countdowns"
        case .kitchen: return "Kitchen Timers"
        case .stopwatch: return "Stopwatch"
        case .chessClock: return "Chess Clock"
        case .metronome: return "Metronome"
        case .bigClock: return "Big Clock"
        case .pomodoroTally: return "Sessions Today"
        case .dice: return "Dice"
        case .coin: return "Coin Flip"
        case .wheel: return "Decision Wheel"
        case .teams: return "Team Picker"
        case .number: return "Random Number"
        case .tally: return "Tally Counters"
        case .scoreboard: return "Scoreboard"
        case .reaction: return "Reaction Test"
        case .typing: return "Typing Speed"
        case .memory: return "Memory Match"
        case .units: return "Unit Converter"
        case .tip: return "Tip & Split"
        case .percent: return "Percentages & GST"
        case .dates: return "Date Calculator"
        case .zones: return "Time Zones"
        case .sleep: return "Sleep Calculator"
        case .pace: return "Running Pace"
        case .bmi: return "BMI"
        case .recipe: return "Recipe Scaler"
        case .age: return "Age & Birthdays"
        case .textStats: return "Word Count"
        case .textTools: return "Text Tools"
        case .morse: return "Morse Code"
        case .password: return "Password Maker"
        case .lorem: return "Placeholder Text"
        case .colours: return "Colour Tools"
        case .contrast: return "Contrast Checker"
        case .gradient: return "Gradient Maker"
        case .noise: return "Background Noise"
        case .breathe: return "Breathe"
        case .sketch: return "Sketchpad"
        case .sticky: return "Sticky Notes"
        case .checklists: return "Checklists"
        case .lifeWeeks: return "Life in Weeks"
        case .gratitude: return "Three Good Things"
        case .talkTimer: return "Talk Timer"
        case .workday: return "Workday Progress"
        case .rps: return "Rock Paper Scissors"
        case .ticTacToe: return "Noughts & Crosses"
        case .fortune: return "Fortune Ball"
        case .mathQuiz: return "Maths Quiz"
        case .flashcards: return "Flashcards"
        case .calculator: return "Calculator"
        case .trip: return "Trip Fuel Cost"
        case .power: return "Power Cost"
        case .aspect: return "Aspect Ratio"
        case .characters: return "Special Characters"
        case .speak: return "Speak Text"
        case .json: return "JSON"
        case .regex: return "Regex Tester"
        case .encode: return "Encode & Decode"
        case .diff: return "Compare Text"
        case .timestamp: return "Timestamps"
        case .markdown: return "Markdown Preview"
        case .qr: return "QR Codes"
        case .soundboard: return "Soundboard"
        case .tone: return "Tone Generator"
        case .water: return "Water Glass"
        case .savings: return "Savings Goal"
        case .unitPrice: return "Which Is Cheaper"
        case .hours: return "Add Up Hours"
        case .numberStats: return "Number Stats"
        case .bases: return "Number Bases"
        case .dpi: return "Screen Density"
        case .subnet: return "IP Subnets"
        case .uuid: return "UUIDs"
        case .ovenTemps: return "Oven Temperatures"
        case .paper: return "Paper Sizes"
        case .http: return "Web Status Codes"
        case .macKeys: return "Mac Shortcuts"
        case .ascii: return "ASCII Table"
        case .guessWord: return "Guess the Word"
        case .higherLower: return "Higher or Lower"
        case .scramble: return "Word Scramble"
        case .stretch: return "Guided Stretch"
        case .kindWord: return "A Kind Word"
        case .daysSince: return "Days Since"
        case .timeUntil: return "Time Until"
        case .plants: return "Plant Care"
        case .whoOwes: return "Who Owes Who"
        case .palette: return "Palette Maker"
        case .emoji: return "Emoji"
        case .nato: return "Spelling Alphabet"
        case .braille: return "Braille"
        case .fancyText: return "Fancy Text"
        case .pixelArt: return "Pixel Art"
        case .cards: return "Draw a Card"
        case .bingo: return "Bingo Caller"
        case .secretSanta: return "Secret Santa"
        case .atoz: return "A to Z Speed"
        case .numberMemory: return "Number Memory"
        }
    }

    var symbol: String {
        switch self {
        case .interval: return "figure.highintensity.intervaltraining"
        case .alarms: return "alarm.fill"
        case .countdowns: return "calendar.badge.clock"
        case .kitchen: return "frying.pan.fill"
        case .stopwatch: return "stopwatch.fill"
        case .chessClock: return "checkerboard.rectangle"
        case .metronome: return "metronome.fill"
        case .bigClock: return "clock.fill"
        case .pomodoroTally: return "circle.grid.3x3.fill"
        case .dice: return "dice.fill"
        case .coin: return "circle.lefthalf.filled"
        case .wheel: return "chart.pie.fill"
        case .teams: return "person.3.fill"
        case .number: return "number.circle.fill"
        case .tally: return "plusminus.circle.fill"
        case .scoreboard: return "trophy.fill"
        case .reaction: return "bolt.fill"
        case .typing: return "keyboard.fill"
        case .memory: return "square.grid.3x3.square"
        case .units: return "ruler.fill"
        case .tip: return "dollarsign.circle.fill"
        case .percent: return "percent"
        case .dates: return "calendar"
        case .zones: return "globe.asia.australia.fill"
        case .sleep: return "bed.double.fill"
        case .pace: return "figure.run"
        case .bmi: return "scalemass.fill"
        case .recipe: return "fork.knife"
        case .age: return "birthday.cake.fill"
        case .textStats: return "textformat.123"
        case .textTools: return "textformat"
        case .morse: return "dot.radiowaves.left.and.right"
        case .password: return "key.fill"
        case .lorem: return "text.alignleft"
        case .colours: return "paintpalette.fill"
        case .contrast: return "circle.righthalf.filled"
        case .gradient: return "square.fill.on.square.fill"
        case .noise: return "waveform"
        case .breathe: return "wind"
        case .sketch: return "pencil.tip.crop.circle"
        case .sticky: return "note.text"
        case .checklists: return "checklist"
        case .lifeWeeks: return "square.grid.4x3.fill"
        case .gratitude: return "heart.text.square.fill"
        case .talkTimer: return "person.wave.2.fill"
        case .workday: return "briefcase.fill"
        case .rps: return "hand.raised.fill"
        case .ticTacToe: return "number.square.fill"
        case .fortune: return "circle.circle.fill"
        case .mathQuiz: return "function"
        case .flashcards: return "rectangle.on.rectangle.angled"
        case .calculator: return "plusminus"
        case .trip: return "fuelpump.fill"
        case .power: return "bolt.circle.fill"
        case .aspect: return "aspectratio.fill"
        case .characters: return "character"
        case .speak: return "speaker.wave.2.bubble.fill"
        case .json: return "curlybraces"
        case .regex: return "text.magnifyingglass"
        case .encode: return "lock.doc.fill"
        case .diff: return "arrow.left.arrow.right.square.fill"
        case .timestamp: return "clock.badge.questionmark.fill"
        case .markdown: return "doc.richtext.fill"
        case .qr: return "qrcode"
        case .soundboard: return "speaker.wave.3.fill"
        case .tone: return "waveform.path"
        case .water: return "drop.fill"
        case .savings: return "banknote.fill"
        case .unitPrice: return "cart.fill"
        case .hours: return "clock.arrow.2.circlepath"
        case .numberStats: return "chart.bar.xaxis"
        case .bases: return "number"
        case .dpi: return "display"
        case .subnet: return "network"
        case .uuid: return "barcode"
        case .ovenTemps: return "oven.fill"
        case .paper: return "doc.fill"
        case .http: return "network.badge.shield.half.filled"
        case .macKeys: return "command"
        case .ascii: return "tablecells"
        case .guessWord: return "textformat.abc"
        case .higherLower: return "arrow.up.arrow.down"
        case .scramble: return "shuffle"
        case .stretch: return "figure.flexibility"
        case .kindWord: return "quote.bubble.fill"
        case .daysSince: return "calendar.badge.checkmark"
        case .timeUntil: return "hourglass"
        case .plants: return "leaf.fill"
        case .whoOwes: return "person.2.badge.gearshape.fill"
        case .palette: return "swatchpalette.fill"
        case .emoji: return "face.smiling.fill"
        case .nato: return "textformat.alt"
        case .braille: return "circle.grid.2x1.fill"
        case .fancyText: return "textformat.size"
        case .pixelArt: return "square.grid.4x3.fill"
        case .cards: return "suit.spade.fill"
        case .bingo: return "circle.hexagongrid.fill"
        case .secretSanta: return "gift.fill"
        case .atoz: return "character.cursor.ibeam"
        case .numberMemory: return "brain.head.profile"
        }
    }

    var blurb: String {
        switch self {
        case .interval: return "Work and rest rounds with beeps, for workouts, stretches or study sprints."
        case .alarms: return "Wake-up and reminder alarms by time of day, with snooze."
        case .countdowns: return "Days until the things you're looking forward to."
        case .kitchen: return "One-click timers for eggs, tea, pasta and more. They're Joey's timers, so they show everywhere."
        case .stopwatch: return "Start, stop and laps, with the best and slowest lap marked."
        case .chessClock: return "Two clocks for turn-based games, with an increment per move."
        case .metronome: return "Steady beats from 30 to 250 a minute, with tap tempo and an accent."
        case .bigClock: return "The time, large enough to read across the room."
        case .pomodoroTally: return "A dot for every focus block today, from the Focus timer."
        case .dice: return "Roll up to six dice of any common size."
        case .coin: return "Heads or tails, with a running count."
        case .wheel: return "Type the choices, spin the wheel, let it decide."
        case .teams: return "Split a list of names into fair random teams."
        case .number: return "A random whole number between any two numbers."
        case .tally: return "Counters you can name, for anything you're counting."
        case .scoreboard: return "Scores for up to six players, with the leader shown."
        case .reaction: return "Click as soon as it turns green. How quick are you?"
        case .typing: return "Type the sentence to see your words per minute and accuracy."
        case .memory: return "Turn over two cards at a time and find the pairs."
        case .units: return "Length, weight, temperature, volume, speed, area, data and time."
        case .tip: return "Split a bill between people, with or without a tip."
        case .percent: return "Percent of, percent change, and adding or taking off GST."
        case .dates: return "Days between two dates, and what date is a number of days away."
        case .zones: return "What time it is elsewhere, and what a time here is there."
        case .sleep: return "When to go to bed, or get up, in whole sleep cycles."
        case .pace: return "Pace and speed from a distance and time, with race predictions."
        case .bmi: return "Body mass index from height and weight."
        case .recipe: return "Scale a recipe's amounts up or down for more or fewer people."
        case .age: return "Exact age, days alive and the next birthday for anyone."
        case .textStats: return "Words, characters, sentences and reading time."
        case .textTools: return "Change case, sort, de-duplicate and tidy lines of text."
        case .morse: return "Text to Morse code and back, and hear it."
        case .password: return "Strong passwords and passphrases, made here and never saved."
        case .lorem: return "Placeholder paragraphs for designs and mock-ups."
        case .colours: return "Pick a colour and get its codes, shades and matching colours."
        case .contrast: return "Check text and background colours are readable."
        case .gradient: return "Blend two colours and copy the steps between them."
        case .noise: return "White, pink or brown noise to mask sound, with a sleep timer."
        case .breathe: return "Slow breathing patterns with a circle to follow."
        case .sketch: return "A quick place to draw, then save or copy the picture."
        case .sticky: return "Notes that float above your other windows."
        case .checklists: return "Lists you use again and again, like packing or leaving the house."
        case .lifeWeeks: return "Every week of a 90-year life as a dot."
        case .gratitude: return "Write three good things about today."
        case .talkTimer: return "A big timer for talks and meetings that turns yellow, orange then red."
        case .workday: return "How far through the working day you are, and how long to go."
        case .rps: return "Best of as many as you like against the Mac."
        case .ticTacToe: return "Three in a row against the Mac, with a hard mode."
        case .fortune: return "Ask a yes-or-no question and get a random answer."
        case .mathQuiz: return "How many sums can you get in 60 seconds?"
        case .flashcards: return "Make decks of cards and test yourself."
        case .calculator: return "A simple calculator you can type into, with a history."
        case .trip: return "What a drive costs in fuel, and each person's share."
        case .power: return "What a device costs to run a day, month and year."
        case .aspect: return "Ratios and resizing for images and screens."
        case .characters: return "Dashes, arrows, ticks, currency and accents to copy."
        case .speak: return "The Mac reads out whatever you type or paste."
        case .json: return "Tidy, squash and check JSON."
        case .regex: return "Try a regular expression and see what it matches."
        case .encode: return "Base64, URL, hex and HTML, plus SHA and MD5 fingerprints."
        case .diff: return "See which lines changed between two versions."
        case .timestamp: return "Unix times to dates and back."
        case .markdown: return "Write Markdown and see it laid out."
        case .qr: return "Make a QR code for a link, text or Wi-Fi, then save or copy it."
        case .soundboard: return "Play the Mac's own sounds."
        case .tone: return "A steady tone at any pitch, with notes for tuning."
        case .water: return "Fill the glass as you drink through the day."
        case .savings: return "How long until you've saved enough, at so much a week."
        case .unitPrice: return "Compare pack sizes by price per 100 g, 100 mL or item."
        case .hours: return "Add up times, and hours worked between two times."
        case .numberStats: return "Total, average, median and spread of a list of numbers."
        case .bases: return "Binary, hex, octal, Roman numerals and words."
        case .dpi: return "Pixels per inch and size for any screen."
        case .subnet: return "Network, mask and address range from a /size."
        case .uuid: return "Fresh unique IDs to copy."
        case .ovenTemps: return "°C, fan-forced, °F and gas marks side by side."
        case .paper: return "A4, A5, Letter and more in mm, inches and pixels."
        case .http: return "What 404, 500 and the rest mean."
        case .macKeys: return "Handy Mac keyboard shortcuts to look up."
        case .ascii: return "Every printable character with its number."
        case .guessWord: return "Find the hidden word a letter at a time."
        case .higherLower: return "Guess the number from 1 to 100."
        case .scramble: return "Unscramble the letters."
        case .stretch: return "Short stretch routines with a timer for each move."
        case .kindWord: return "A gentle thought for the day."
        case .daysSince: return "Count the days since something, with your best run."
        case .timeUntil: return "Hours and minutes until a time, midnight and the weekend."
        case .plants: return "Which plants need water today."
        case .whoOwes: return "Share costs between friends and see who pays whom."
        case .palette: return "Random colour palettes; lock the ones you like."
        case .emoji: return "Common emoji to copy with a click."
        case .nato: return "Spell things out: Alfa, Bravo, Charlie…"
        case .braille: return "Text as Braille dots."
        case .fancyText: return "Bold, monospace, upside-down and other Unicode letters."
        case .pixelArt: return "Draw on a grid of squares and save it."
        case .cards: return "A shuffled deck: draw cards one at a time."
        case .bingo: return "Calls numbers with no repeats and keeps the board."
        case .secretSanta: return "Draw names so nobody gets themselves."
        case .atoz: return "Type the alphabet as fast as you can."
        case .numberMemory: return "Remember longer and longer numbers."
        }
    }

    var keywords: String {
        switch self {
        case .interval: return "hiit tabata workout emom rounds interval"
        case .alarms: return "alarm wake up morning snooze"
        case .countdowns: return "countdown days until event holiday christmas"
        case .kitchen: return "egg tea pasta rice cooking oven"
        case .stopwatch: return "stopwatch lap time"
        case .chessClock: return "chess clock game turns"
        case .metronome: return "metronome bpm tempo music beat"
        case .bigClock: return "clock time full screen"
        case .pomodoroTally: return "pomodoro sessions focus blocks"
        case .dice: return "dice roll d20 d6"
        case .coin: return "coin flip heads tails"
        case .wheel: return "wheel spin decide choose random"
        case .teams: return "teams groups split names"
        case .number: return "random number generator"
        case .tally: return "tally counter count clicker"
        case .scoreboard: return "score points game players"
        case .reaction: return "reaction time reflex game"
        case .typing: return "typing speed wpm test"
        case .memory: return "memory match pairs game cards"
        case .units: return "convert units km miles kg pounds celsius fahrenheit cups"
        case .tip: return "tip split bill restaurant"
        case .percent: return "percent percentage gst tax discount"
        case .dates: return "date difference add days weekday"
        case .zones: return "time zone world clock convert"
        case .sleep: return "sleep cycles bedtime wake"
        case .pace: return "running pace speed marathon 5k"
        case .bmi: return "bmi body mass index"
        case .recipe: return "recipe scale servings ingredients"
        case .age: return "age birthday born"
        case .textStats: return "word count characters reading time"
        case .textTools: return "uppercase lowercase sort lines duplicates"
        case .morse: return "morse code dots dashes"
        case .password: return "password passphrase generator"
        case .lorem: return "lorem ipsum placeholder text"
        case .colours: return "colour color hex rgb hsl palette"
        case .contrast: return "contrast accessibility wcag readable"
        case .gradient: return "gradient blend colours"
        case .noise: return "white pink brown noise sleep focus sound"
        case .breathe: return "breathe breathing calm 478 box"
        case .sketch: return "sketch draw drawing pad"
        case .sticky: return "sticky notes floating"
        case .checklists: return "checklist packing list routine"
        case .lifeWeeks: return "life weeks memento"
        case .gratitude: return "gratitude three good things"
        case .talkTimer: return "talk presentation speech meeting timer"
        case .workday: return "workday work hours progress"
        case .rps: return "rock paper scissors game"
        case .ticTacToe: return "noughts crosses tic tac toe game"
        case .fortune: return "fortune ball yes no answer"
        case .mathQuiz: return "maths math quiz sums arithmetic"
        case .flashcards: return "flashcards study learn cards"
        case .calculator: return "calculator sum add"
        case .trip: return "fuel petrol trip drive car cost"
        case .power: return "electricity power watts kwh cost"
        case .aspect: return "aspect ratio resize width height"
        case .characters: return "characters symbols special dash arrow"
        case .speak: return "speak read aloud voice"
        case .json: return "json format pretty validate"
        case .regex: return "regex regular expression match"
        case .encode: return "base64 url encode decode hash sha md5"
        case .diff: return "diff compare text changes"
        case .timestamp: return "unix timestamp epoch date"
        case .markdown: return "markdown preview"
        case .qr: return "qr code"
        case .soundboard: return "sounds soundboard alert"
        case .tone: return "tone frequency hz tuning note"
        case .water: return "water drink hydrate glass"
        case .savings: return "savings save goal money"
        case .unitPrice: return "unit price cheaper compare shopping"
        case .hours: return "hours time add worked timesheet"
        case .numberStats: return "average mean median sum statistics"
        case .bases: return "binary hex octal roman numerals"
        case .dpi: return "dpi ppi pixels screen density"
        case .subnet: return "ip subnet cidr network mask"
        case .uuid: return "uuid guid id"
        case .ovenTemps: return "oven temperature celsius fahrenheit gas"
        case .paper: return "paper size a4 a5 letter"
        case .http: return "http status code 404 500"
        case .macKeys: return "mac keyboard shortcuts keys"
        case .ascii: return "ascii characters codes"
        case .guessWord: return "word guess letters game"
        case .higherLower: return "higher lower number guess game"
        case .scramble: return "word scramble anagram game"
        case .stretch: return "stretch exercise break routine eyes"
        case .kindWord: return "quote affirmation motivation"
        case .daysSince: return "days since streak tracker"
        case .timeUntil: return "time until countdown weekend"
        case .plants: return "plants water garden"
        case .whoOwes: return "split expenses owe friends settle"
        case .palette: return "palette colours random scheme"
        case .emoji: return "emoji smiley"
        case .nato: return "nato phonetic alphabet spell"
        case .braille: return "braille"
        case .fancyText: return "fancy text unicode bold font"
        case .pixelArt: return "pixel art draw grid"
        case .cards: return "playing cards deck draw"
        case .bingo: return "bingo numbers caller"
        case .secretSanta: return "secret santa gift draw names"
        case .atoz: return "alphabet typing speed game"
        case .numberMemory: return "memory number game brain"
        }
    }

    /// Tools that can float above other windows in their own small window.
    var canFloat: Bool {
        switch self {
        case .interval, .stopwatch, .chessClock, .metronome, .bigClock, .tally, .scoreboard, .noise, .breathe, .dice, .coin, .zones, .kitchen,
             .talkTimer, .workday, .calculator, .characters, .tone, .water, .fortune, .rps, .stretch, .kindWord, .hours, .timeUntil, .emoji, .bingo, .cards:
            return true
        default: return false
        }
    }
}

/// What's picked, starred and recently used on the Toolbox screen.
@MainActor
final class ToolboxStore: ObservableObject {
    static let shared = ToolboxStore()

    static let selectedKey = "toolbox.selected"
    static let favouritesKey = "toolbox.favourites"
    static let recentKey = "toolbox.recent"
    static let paletteKey = "toolbox.palette"   // ⌘K rows for each tool (on)

    @Published var selected: ToolboxTool {
        didSet {
            UserDefaults.standard.set(selected.rawValue, forKey: Self.selectedKey)
            noteUsed(selected)
        }
    }
    @Published private(set) var favourites: [ToolboxTool]
    @Published private(set) var recent: [ToolboxTool]

    private init() {
        let d = UserDefaults.standard
        selected = ToolboxTool(rawValue: d.string(forKey: Self.selectedKey) ?? "") ?? .interval
        favourites = (d.string(forKey: Self.favouritesKey) ?? "interval,kitchen,metronome,noise")
            .split(separator: ",").compactMap { ToolboxTool(rawValue: String($0)) }
        recent = (d.string(forKey: Self.recentKey) ?? "")
            .split(separator: ",").compactMap { ToolboxTool(rawValue: String($0)) }
    }

    func isFavourite(_ tool: ToolboxTool) -> Bool { favourites.contains(tool) }

    func toggleFavourite(_ tool: ToolboxTool) {
        if let i = favourites.firstIndex(of: tool) { favourites.remove(at: i) } else { favourites.append(tool) }
        UserDefaults.standard.set(favourites.map(\.rawValue).joined(separator: ","), forKey: Self.favouritesKey)
    }

    private func noteUsed(_ tool: ToolboxTool) {
        recent.removeAll { $0 == tool }
        recent.insert(tool, at: 0)
        if recent.count > 5 { recent = Array(recent.prefix(5)) }
        UserDefaults.standard.set(recent.map(\.rawValue).joined(separator: ","), forKey: Self.recentKey)
    }

    /// Opens the Toolbox screen on a tool, from anywhere.
    static func open(_ tool: ToolboxTool) {
        shared.selected = tool
        Router.shared.pane = .toolbox
        TapIn.openMainWindow()
    }

    /// ⌘K rows: one per tool, in the "Toolbox" group.
    static func paletteCommands() -> [PaletteCommand] {
        guard UserDefaults.standard.object(forKey: paletteKey) as? Bool ?? true else { return [] }
        return ToolboxTool.allCases.map { tool in
            var actions: [PaletteAction] = []
            if tool.canFloat {
                actions.append(PaletteAction(title: "Float It Above Other Windows", symbol: "macwindow.on.rectangle") {
                    ToolboxFloat.show(tool)
                })
            }
            return PaletteCommand(id: "toolbox.\(tool.rawValue)", title: tool.title, subtitle: tool.blurb,
                                  symbol: tool.symbol, group: "Toolbox", keywords: "toolbox tool " + tool.keywords,
                                  accessory: "Toolbox", verb: "Open", actions: actions) {
                ToolboxStore.open(tool)
            }
        }
    }
}

/// The Toolbox screen: a list of tools on the left, the chosen tool on the right.
struct ToolboxView: View {
    @ObservedObject private var store = ToolboxStore.shared
    @State private var search = ""
    @AppStorage("toolbox.showAll") private var showAll = false

    private func matches(_ tool: ToolboxTool) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        if needle.isEmpty { return true }
        return tool.title.lowercased().contains(needle) || tool.keywords.contains(needle)
    }

    var body: some View {
        HStack(spacing: 0) {
            toolList
                .frame(width: 230)
            Divider()
            ScrollView {
                if showAll {
                    ToolboxGrid { tool in store.selected = tool; showAll = false }
                        .padding(Theme.pagePadding)
                } else {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader(store.selected.title, subtitle: store.selected.blurb) {
                        HStack(spacing: 8) {
                            if store.selected.canFloat {
                                Button {
                                    ToolboxFloat.show(store.selected)
                                } label: {
                                    Label("Float", systemImage: "macwindow.on.rectangle")
                                }
                                .help("Open this tool in a small window that stays above your other windows.")
                            }
                            Button {
                                store.toggleFavourite(store.selected)
                            } label: {
                                Image(systemName: store.isFavourite(store.selected) ? "star.fill" : "star")
                                    .foregroundStyle(store.isFavourite(store.selected) ? Theme.ember : .secondary)
                            }
                            .help(store.isFavourite(store.selected) ? "Remove from favourites" : "Add to favourites")
                        }
                    }
                    ToolboxDetail(tool: store.selected)
                }
                .padding(Theme.pagePadding)
                .frame(maxWidth: 900, alignment: .leading)
                }
            }
        }
        .pageBackground()
    }

    private var toolList: some View {
        VStack(spacing: 0) {
            TextField("Find a tool", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            HStack(spacing: 6) {
                Button { showAll = true } label: { Label("All \(ToolboxTool.allCases.count) Tools", systemImage: "square.grid.3x3.fill") }
                Button { if let t = ToolboxTool.allCases.randomElement() { store.selected = t; showAll = false } } label: { Image(systemName: "dice") }
                    .help("Surprise me: open a random tool")
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            List(selection: Binding(get: { store.selected }, set: { if let t = $0 { store.selected = t } })) {
                if search.isEmpty && !store.favourites.isEmpty {
                    Section("Favourites") {
                        ForEach(store.favourites) { row($0) }
                    }
                }
                if search.isEmpty && !store.recent.isEmpty {
                    Section("Recent") {
                        ForEach(store.recent.prefix(3)) { row($0) }
                    }
                }
                ForEach(ToolboxTool.Group.allCases, id: \.self) { group in
                    let tools = ToolboxTool.allCases.filter { $0.group == group && matches($0) }
                    if !tools.isEmpty {
                        Section(group.rawValue) {
                            ForEach(tools) { row($0) }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func row(_ tool: ToolboxTool) -> some View {
        Label(tool.title, systemImage: tool.symbol)
            .tag(tool)
            .contextMenu {
                Button(store.isFavourite(tool) ? "Remove from Favourites" : "Add to Favourites") {
                    store.toggleFavourite(tool)
                }
                if tool.canFloat {
                    Button("Float Above Other Windows") { ToolboxFloat.show(tool) }
                }
            }
    }
}

/// Every tool as a card, by group, for browsing.
struct ToolboxGrid: View {
    var open: (ToolboxTool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PageHeader("Toolbox", subtitle: "\(ToolboxTool.allCases.count) little tools, all working on this Mac.")
            ForEach(ToolboxTool.Group.allCases, id: \.self) { group in
                VStack(alignment: .leading, spacing: 10) {
                    Text(group.rawValue).font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                        ForEach(ToolboxTool.allCases.filter { $0.group == group }) { tool in
                            Button { open(tool) } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    SymbolBadge(symbol: tool.symbol, color: Theme.accent, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tool.title).font(.callout.weight(.semibold))
                                        Text(tool.blurb).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                                .cardBackground(cornerRadius: 10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

/// Picks the view for a tool.
struct ToolboxDetail: View {
    let tool: ToolboxTool

    var body: some View {
        switch tool {
        case .interval: IntervalTimerView()
        case .alarms: AlarmsView()
        case .countdowns: CountdownsView()
        case .kitchen: KitchenTimersView()
        case .stopwatch: StopwatchToolView()
        case .chessClock: ChessClockView()
        case .metronome: MetronomeView()
        case .bigClock: BigClockView()
        case .pomodoroTally: SessionsTodayView()
        case .dice: DiceView()
        case .coin: CoinView()
        case .wheel: WheelView()
        case .teams: TeamsView()
        case .number: RandomNumberView()
        case .tally: TallyView()
        case .scoreboard: ScoreboardView()
        case .reaction: ReactionView()
        case .typing: TypingTestView()
        case .memory: MemoryMatchView()
        case .units: UnitConverterView()
        case .tip: TipView()
        case .percent: PercentView()
        case .dates: DateCalcView()
        case .zones: ZonesView()
        case .sleep: SleepCalcView()
        case .pace: PaceView()
        case .bmi: BMIView()
        case .recipe: RecipeScalerView()
        case .age: AgeView()
        case .textStats: TextStatsView()
        case .textTools: TextToolsView()
        case .morse: MorseView()
        case .password: PasswordView()
        case .lorem: LoremView()
        case .colours: ColourToolsView()
        case .contrast: ContrastView()
        case .gradient: GradientView()
        case .noise: NoiseView()
        case .breathe: BreatheToolView()
        case .sketch: SketchView()
        case .sticky: StickiesView()
        case .checklists: ChecklistsView()
        case .lifeWeeks: LifeWeeksView()
        case .gratitude: GratitudeView()
        case .talkTimer: TalkTimerView()
        case .workday: WorkdayView()
        case .rps: RPSView()
        case .ticTacToe: TicTacToeView()
        case .fortune: FortuneView()
        case .mathQuiz: MathQuizView()
        case .flashcards: FlashcardsView()
        case .calculator: CalculatorToolView()
        case .trip: TripCostView()
        case .power: PowerCostView()
        case .aspect: AspectView()
        case .characters: CharactersView()
        case .speak: SpeakTextView()
        case .json: JSONToolView()
        case .regex: RegexToolView()
        case .encode: EncodeToolView()
        case .diff: DiffToolView()
        case .timestamp: TimestampToolView()
        case .markdown: MarkdownToolView()
        case .qr: QRToolView()
        case .soundboard: SoundboardView()
        case .tone: ToneView()
        case .water: WaterGlassView()
        case .savings: SavingsGoalView()
        case .unitPrice: UnitPriceView()
        case .hours: HoursCalcView()
        case .numberStats: NumberStatsView()
        case .bases: NumberBasesView()
        case .dpi: DPIView()
        case .subnet: SubnetView()
        case .uuid: UUIDToolView()
        case .ovenTemps: OvenTempsView()
        case .paper: PaperSizesView()
        case .http: HTTPCodesView()
        case .macKeys: MacShortcutsView()
        case .ascii: ASCIIView()
        case .guessWord: GuessWordView()
        case .higherLower: HigherLowerView()
        case .scramble: WordScrambleView()
        case .stretch: StretchRoutineView()
        case .kindWord: KindWordView()
        case .daysSince: DaysSinceView()
        case .timeUntil: TimeUntilView()
        case .plants: PlantsView()
        case .whoOwes: WhoOwesView()
        case .palette: PaletteMakerView()
        case .emoji: EmojiView()
        case .nato: NATOView()
        case .braille: BrailleView()
        case .fancyText: FancyTextView()
        case .pixelArt: PixelArtView()
        case .cards: CardDrawView()
        case .bingo: BingoView()
        case .secretSanta: SecretSantaView()
        case .atoz: AtoZView()
        case .numberMemory: NumberMemoryView()
        }
    }
}

/// A tool in its own small window that floats above the others.
@MainActor
enum ToolboxFloat {
    private static var panels: [ToolboxTool: NSPanel] = [:]

    static func show(_ tool: ToolboxTool) {
        if let open = panels[tool] {
            open.orderFrontRegardless()
            return
        }
        let size = tool == .bigClock ? NSSize(width: 520, height: 260) : NSSize(width: 380, height: 460)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.title = tool.title
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.setFrameAutosaveName("Toolbox.\(tool.rawValue)")
        p.contentView = NSHostingView(rootView:
            ScrollView { ToolboxDetail(tool: tool).padding(16) }
                .frame(minWidth: 280, minHeight: 200)
        )
        if !p.setFrameUsingName("Toolbox.\(tool.rawValue)") { p.center() }
        p.orderFrontRegardless()
        panels[tool] = p
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: p, queue: .main) { _ in
            Task { @MainActor in panels[tool] = nil }
        }
    }
}

// MARK: - Small shared pieces for the tools

/// A big number with a caption under it.
struct ToolBigReadout: View {
    var value: String
    var caption: String = ""
    var size: CGFloat = 56
    var color: Color = .primary

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            if !caption.isEmpty {
                Text(caption).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A row with a label and a copy button.
struct ToolCopyRow: View {
    var label: String
    var value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).textSelection(.enabled).monospacedDigit()
            Button {
                Paste.copy(value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
    }
}

/// Short sounds for the tools, from the Mac's built-in alert sounds.
@MainActor
enum ToolSound {
    static func play(_ name: String) {
        (NSSound(named: NSSound.Name(name))?.copy() as? NSSound)?.play()
    }
}

/// A number field that edits a Double.
struct ToolNumberField: View {
    var title: String
    @Binding var value: Double
    var width: CGFloat = 90

    var body: some View {
        TextField(title, value: $value, format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
            .multilineTextAlignment(.trailing)
    }
}

/// Saves a Codable value in UserDefaults as JSON.
enum ToolSaved {
    static func load<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}
