import SwiftUI

/// Toolbox extras outside its screen: ⌘K rows ("metronome 120", "tabata", "white noise",
/// "alarm 7:30", stop rows while something runs) and rows in the menu bar panel while a tool runs.
/// Switches: UserDefaults toolbox.palette (tool rows, on), toolbox.quick (typed rows, on),
/// toolbox.menuBar (menu bar rows, on). Nothing goes online.
@MainActor
enum ToolboxMore {
    static let quickKey = "toolbox.quick"
    static let menuBarKey = "toolbox.menuBar"

    static var quickOn: Bool { UserDefaults.standard.object(forKey: quickKey) as? Bool ?? true }

    /// Always-there rows: stop whatever's running.
    static func commands() -> [PaletteCommand] {
        var list: [PaletteCommand] = []
        if NoisePlayer.shared.isPlaying {
            list.append(PaletteCommand(id: "toolbox.noise.stop", title: "Stop Background Noise", subtitle: NoisePlayer.shared.colour.rawValue + " noise is playing",
                                       symbol: "waveform.slash", group: "Toolbox", keywords: "noise stop quiet", accessory: "Toolbox", verb: "Stop") {
                NoisePlayer.shared.stop()
            })
        }
        if Metronome.shared.isPlaying {
            list.append(PaletteCommand(id: "toolbox.metronome.stop", title: "Stop the Metronome", subtitle: "\(Metronome.shared.bpm) beats a minute",
                                       symbol: "metronome", group: "Toolbox", keywords: "metronome stop", accessory: "Toolbox", verb: "Stop") {
                Metronome.shared.stop()
            })
        }
        if IntervalTimer.shared.isRunning {
            list.append(PaletteCommand(id: "toolbox.interval.stop", title: "Stop the Interval Timer", subtitle: "Round \(IntervalTimer.shared.round) of \(IntervalTimer.shared.rounds)",
                                       symbol: "stop.circle", group: "Toolbox", keywords: "interval tabata stop", accessory: "Toolbox", verb: "Stop") {
                IntervalTimer.shared.stop()
            })
        }
        list.append(PaletteCommand(id: "toolbox.sticky.new", title: "New Sticky Note", subtitle: "A note that floats above your windows",
                                   symbol: "note.text.badge.plus", group: "Toolbox", keywords: "sticky note new float", accessory: "Toolbox", verb: "Create") {
            StickyNotes.shared.new()
        })
        list.append(PaletteCommand(id: "toolbox.bigclock.screen", title: "Big Clock on the Whole Screen", subtitle: "Esc or double-click to close",
                                   symbol: "clock.fill", group: "Toolbox", keywords: "clock fullscreen big time", accessory: "Toolbox", verb: "Show") {
            BigClockScreen.show()
        })
        return list
    }

    /// Rows for what's typed.
    static func instantRows(_ text: String) -> [PaletteCommand] {
        guard quickOn else { return [] }
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        let words = t.split(separator: " ").map(String.init)
        var rows: [PaletteCommand] = []

        // "metronome 120", "bpm 90"
        if let first = words.first, ["metronome", "bpm", "tempo"].contains(first) {
            let bpm = words.dropFirst().compactMap { Int($0) }.first ?? Metronome.shared.bpm
            if (30...250).contains(bpm) {
                rows.append(PaletteCommand(id: "toolbox.q.metronome", title: "Metronome at \(bpm)", subtitle: Metronome.name(bpm),
                                           symbol: "metronome.fill", group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Play") {
                    Metronome.shared.bpm = bpm
                    Metronome.shared.play()
                    LauncherHUD.show("Metronome \(bpm)", symbol: "metronome.fill")
                })
            }
        }

        // "white noise", "pink noise", "brown noise", "noise"
        if t == "noise" || t.hasSuffix(" noise") {
            let colour = NoiseEngine.Colour.allCases.first { t.hasPrefix($0.rawValue.lowercased()) } ?? NoisePlayer.shared.colour
            rows.append(PaletteCommand(id: "toolbox.q.noise", title: "Play \(colour.rawValue) Noise", subtitle: "Made on the Mac; ⌘K again to stop",
                                       symbol: "waveform", group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Play",
                                       actions: [30, 60, 90].map { m in PaletteAction(title: "Play for \(m) Minutes", symbol: "moon.zzz") {
                                           NoisePlayer.shared.colour = colour; NoisePlayer.shared.sleepTimer(minutes: m)
                                       } }) {
                NoisePlayer.shared.colour = colour
                NoisePlayer.shared.play()
            })
        }

        // "tabata", "interval 30 10 8"
        if let first = words.first, ["tabata", "interval", "intervals", "hiit", "emom"].contains(first) {
            let nums = words.dropFirst().compactMap { Int($0) }
            let preset: IntervalTimer.Preset = first == "tabata" ? IntervalTimer.presets[0]
                : first == "emom" ? IntervalTimer.presets[3]
                : IntervalTimer.Preset(name: "Custom", work: nums.count > 0 ? nums[0] : IntervalTimer.shared.work,
                                       rest: nums.count > 1 ? nums[1] : IntervalTimer.shared.rest,
                                       rounds: nums.count > 2 ? nums[2] : IntervalTimer.shared.rounds)
            rows.append(PaletteCommand(id: "toolbox.q.interval", title: "Start Intervals: \(preset.work)s work, \(preset.rest)s rest × \(preset.rounds)",
                                       subtitle: "Type \u{201C}interval 40 20 8\u{201D} for your own", symbol: "figure.highintensity.intervaltraining",
                                       group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Start",
                                       actions: [PaletteAction(title: "Start and Float It", symbol: "macwindow.on.rectangle") {
                                           IntervalTimer.shared.use(preset); IntervalTimer.shared.start(); ToolboxFloat.show(.interval)
                                       }]) {
                IntervalTimer.shared.use(preset)
                IntervalTimer.shared.start()
                ToolboxStore.open(.interval)
            })
        }

        // "alarm 7:30", "alarm 6am", "wake me at 7"
        if t.hasPrefix("alarm ") || t.hasPrefix("wake me at ") || t.hasPrefix("wake up at ") {
            let rest = t.replacingOccurrences(of: "wake me at ", with: "").replacingOccurrences(of: "wake up at ", with: "").replacingOccurrences(of: "alarm ", with: "")
            if let (h, m) = parseTime(rest) {
                var c = DateComponents(); c.hour = h; c.minute = m
                let label = (Calendar.current.date(from: c) ?? Date()).formatted(date: .omitted, time: .shortened)
                rows.append(PaletteCommand(id: "toolbox.q.alarm", title: "Set an Alarm for \(label)", subtitle: "Rings once; open Alarms to repeat it",
                                           symbol: "alarm.fill", group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Set",
                                           actions: [PaletteAction(title: "Every Weekday", symbol: "repeat") {
                                               AlarmClock.shared.add(hour: h, minute: m, label: "", days: [2, 3, 4, 5, 6])
                                           }, PaletteAction(title: "Every Day", symbol: "repeat") {
                                               AlarmClock.shared.add(hour: h, minute: m, label: "", days: Array(1...7))
                                           }]) {
                    AlarmClock.shared.add(hour: h, minute: m, label: "", days: [])
                    LauncherHUD.show("Alarm set for \(label)", symbol: "alarm.fill")
                })
            }
        }

        // "countdown christmas", "days until …" is already answered by the tools; this one saves it.
        if t.hasPrefix("countdown ") {
            let name = String(text.dropFirst("countdown ".count)).trimmingCharacters(in: .whitespaces)
            if let match = Countdowns.suggestions().first(where: { $0.title.lowercased().hasPrefix(name.lowercased()) }), !name.isEmpty {
                rows.append(PaletteCommand(id: "toolbox.q.countdown", title: "Count Down to \(match.title)", subtitle: "\(Countdowns.days(until: match.date)) days",
                                           symbol: match.symbol, group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Add") {
                    if !Countdowns.shared.items.contains(where: { $0.title == match.title }) { Countdowns.shared.items.append(match) }
                    ToolboxStore.open(.countdowns)
                })
            }
        }

        // "sticky buy milk"
        if t.hasPrefix("sticky ") && t.count > 7 {
            let body = String(text.dropFirst(7))
            rows.append(PaletteCommand(id: "toolbox.q.sticky", title: "Sticky Note: \(body)", subtitle: "Floats above your windows",
                                       symbol: "note.text", group: "Toolbox", keywords: t, accessory: "Toolbox", verb: "Create") {
                StickyNotes.shared.new()
                if let last = StickyNotes.shared.notes.indices.last { StickyNotes.shared.notes[last].text = body }
            })
        }

        // "convert 5 km", "5 km in miles" → opens the unit converter; "tip 85" → tip tool.
        if let first = words.first, first == "tip", words.count == 2, let bill = Double(words[1]) {
            let each = bill * 1.1
            rows.append(PaletteCommand(id: "toolbox.q.tip", title: "$\(String(format: "%.2f", bill)) + 10% tip = $\(String(format: "%.2f", each))",
                                       subtitle: "Open Tip & Split to share it", symbol: "dollarsign.circle.fill", group: "Toolbox", keywords: t,
                                       accessory: "Toolbox", verb: "Copy") {
                Paste.copy(String(format: "%.2f", each))
            })
        }
        return rows
    }

    /// "7", "7:30", "730", "7am", "7.30pm", "19:00".
    nonisolated static func parseTime(_ s: String) -> (Int, Int)? {
        var t = s.lowercased().replacingOccurrences(of: " ", with: "")
        var pm = false, am = false
        if t.hasSuffix("pm") { pm = true; t.removeLast(2) } else if t.hasSuffix("am") { am = true; t.removeLast(2) }
        t = t.replacingOccurrences(of: ".", with: ":")
        var h: Int?, m = 0
        if t.contains(":") {
            let p = t.split(separator: ":")
            guard p.count == 2 else { return nil }
            h = Int(p[0]); m = Int(p[1]) ?? -1
        } else if let n = Int(t) {
            if n < 24 { h = n } else if n >= 100 && n <= 2359 { h = n / 100; m = n % 100 }
        }
        guard var hour = h, (0...59).contains(m) else { return nil }
        if pm && hour < 12 { hour += 12 }
        if am && hour == 12 { hour = 0 }
        guard (0...23).contains(hour) else { return nil }
        return (hour, m)
    }
}

/// In the menu bar panel: a line for each toolbox thing that's running.
struct ToolboxMenuBarRows: View {
    @AppStorage(ToolboxMore.menuBarKey) private var isOn = true
    @ObservedObject private var interval = IntervalTimer.shared
    @ObservedObject private var metronome = Metronome.shared
    @ObservedObject private var noise = NoisePlayer.shared
    @ObservedObject private var alarms = AlarmClock.shared
    @ObservedObject private var countdowns = Countdowns.shared

    var body: some View {
        if isOn {
            VStack(alignment: .leading, spacing: 6) {
                if interval.isRunning {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        row(symbol: "figure.highintensity.intervaltraining", colour: interval.phaseColor,
                            text: "\(interval.phaseTitle) · round \(interval.round)/\(interval.rounds)",
                            trailing: IntervalTimer.clock(interval.left(ctx.date))) {
                            Button(interval.isPaused ? "Resume" : "Pause") { interval.pauseOrResume() }
                            Button("Stop") { interval.stop() }
                        }
                    }
                }
                if metronome.isPlaying {
                    row(symbol: "metronome.fill", colour: Theme.accent, text: "Metronome", trailing: "\(metronome.bpm) bpm") {
                        Button("Stop") { metronome.stop() }
                    }
                }
                if noise.isPlaying {
                    row(symbol: "waveform", colour: Theme.accent, text: "\(noise.colour.rawValue) noise", trailing: "") {
                        Button("Stop") { noise.stop() }
                    }
                }
                if let (a, at) = alarms.next(), at.timeIntervalSinceNow < 12 * 3600 {
                    row(symbol: "alarm.fill", colour: Theme.ember, text: "Alarm \(AlarmClock.timeText(a))", trailing: "in " + at.timeIntervalSinceNow.formattedDuration) { EmptyView() }
                }
                if let c = countdowns.pinnedItem {
                    row(symbol: c.symbol, colour: Theme.accent, text: c.title, trailing: Countdowns.phrase(c)) { EmptyView() }
                }
            }
        }
    }

    private func row<B: View>(symbol: String, colour: Color, text: String, trailing: String, @ViewBuilder buttons: () -> B) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(colour).frame(width: 16)
            Text(text).lineLimit(1)
            Spacer(minLength: 4)
            Text(trailing).monospacedDigit().foregroundStyle(.secondary)
            buttons().controlSize(.small)
        }
        .font(.callout)
    }
}

/// Settings, General, "Menu bar panel".
struct ToolboxMenuBarSettings: View {
    @AppStorage(ToolboxMore.menuBarKey) private var isOn = true
    var body: some View {
        Toggle("Toolbox lines while an interval timer, metronome or noise runs, the next alarm, and a pinned countdown", isOn: $isOn)
    }
}

/// Settings, Search, "Handy tools".
struct ToolboxPaletteSettings: View {
    @AppStorage(ToolboxStore.paletteKey) private var rows = true
    @AppStorage(ToolboxMore.quickKey) private var quick = true
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("A row for each Toolbox tool", isOn: $rows)
            Toggle("Typed Toolbox rows: \u{201C}metronome 120\u{201D}, \u{201C}tabata\u{201D}, \u{201C}white noise\u{201D}, \u{201C}alarm 7:30\u{201D}, \u{201C}sticky …\u{201D}, \u{201C}tip 85\u{201D}", isOn: $quick)
        }
    }
}
