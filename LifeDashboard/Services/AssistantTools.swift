import SwiftUI

/// A plain-text picture of the dashboard for Joey's prompt, so he starts every reply
/// already knowing how the day stands.
enum DashboardContext {
    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    @MainActor
    static func snapshot() -> String {
        let store = AppStore.shared
        let now = Date()
        var lines: [String] = []

        lines.append("It is \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year())), \(time(now)) (\(TimeZone.current.identifier)).")
        let name = store.data.settings.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { lines.append("The user's name is \(name).") }

        if let weather = WeatherService.shared.snapshot {
            var text = "Weather in \(store.data.settings.city): \(Int(weather.temperature.rounded()))°, \(WeatherCode.text(weather.code).lowercased())"
            if let today = weather.today {
                text += ", high \(Int(today.high.rounded()))° low \(Int(today.low.rounded()))°"
            }
            lines.append(text + ".")
        }

        let habits = store.habits(scheduledOn: now)
        if !habits.isEmpty {
            let status = habits.map { "\($0.name) [\($0.isDone(on: now) ? "done" : "not yet")]" }.joined(separator: "; ")
            lines.append("Habits today: \(status).")
        }

        let tasks = store.todayTasks.filter { !$0.isDone }
        if tasks.isEmpty {
            lines.append("Nothing open on today's task list.")
        } else {
            let titles = tasks.prefix(8).map { $0.isOverdue ? "\($0.title) (overdue)" : $0.title }.joined(separator: "; ")
            lines.append("Open on today's list (\(tasks.count)): \(titles).")
        }

        let events = CalendarService.shared.events
        if !events.isEmpty {
            let text = events.prefix(8).map { event in
                event.isAllDay ? "\(event.title) (all day)" : "\(time(event.start)) \(event.title)"
            }.joined(separator: "; ")
            lines.append("Calendar today: \(text).")
        }

        let log = store.log(now)
        var checkIn: [String] = []
        if let mood = log.mood { checkIn.append("mood \(mood)/5") }
        if let energy = log.energy { checkIn.append("energy \(energy)/5") }
        if let sleep = log.sleepHours { checkIn.append("slept \(sleep.trimmed) h") }
        if !checkIn.isEmpty { lines.append("Check-in today: \(checkIn.joined(separator: ", ")).") }

        let focus = store.focusMinutes(on: now)
        if focus > 0 { lines.append("Focused \(focus) minutes today.") }
        let timer = FocusTimer.shared
        if timer.isActive { lines.append("The focus timer is \(timer.status == .paused ? "paused" : "running") with \(timer.timeText) left.") }
        // Ask Joey about the block's music (Services/FocusMusicJoey.swift).
        if let music = FocusMusicJoey.contextLine() { lines.append(music) }
        // "Use your saved Mind songs?" is on offer for the running block (Services/FocusMusicBlockOfferJoey.swift).
        if let offer = FocusMusicBlockOfferJoey.contextLine() { lines.append(offer) }
        // What played in the last focus block (Services/FocusMusicPlayed.swift).
        if let played = FocusMusicPlayed.shared.contextLine() { lines.append(played) }

        let goals = store.activeGoals
        if !goals.isEmpty {
            let text = goals.prefix(6).map { "\($0.title) (\(Int(($0.progress * 100).rounded()))%)" }.joined(separator: "; ")
            lines.append("Goals in progress: \(text).")
        }

        if SpotifyService.shared.isConnected { lines.append(SpotifyService.shared.summary) }
        if let unread = GmailService.shared.unreadCount { lines.append("Unread in the Gmail inbox: \(unread).") }

        return lines.joined(separator: "\n") + "\n"
    }
}

extension Assistant {
    /// Short labels for the chips under a reply, and for the "what he's doing" line.
    static func label(for tool: String) -> String {
        let labels: [String: String] = [
            "get_overview": "Dashboard", "list_tasks": "Tasks", "add_task": "Tasks", "complete_task": "Tasks",
            "use_iphone": "iPhone", "list_habits": "Habits", "set_habit_done": "Habits", "list_goals": "Goals",
            "log_metric": "Metrics", "log_day": "Check-in", "get_journal": "Journal", "get_review": "Review", "get_week": "Your week", "get_month": "Your month", "get_year": "Your year", "get_area_goals": "Area goals", "get_runs_ending_tonight": "Ends tonight", "focus_again": "Focus again", "focus_music": "Focus music", "set_area_music": "Area music",
            "focus_timer": "Focus", "get_calendar": "Calendar", "add_calendar_event": "Calendar", "gym_quest": "Gym Quest", "reminders": "Reminders", "contacts": "Contacts",
            "check_unread_emails": "Gmail", "search_emails": "Gmail", "read_email": "Gmail",
            "spotify": "Spotify", "open_app": "Open app", "quit_app": "Quit app",
            "set_volume": "Volume", "set_muted": "Volume", "lock_screen": "Lock screen",
            "run_mode": "Mode", "system_status": "System", "mac_command": "Mac",
            "remember_fact": "Memory", "recall_memory": "Memory", "forget_fact": "Memory",
            "show_screen": "Navigate", "ask_user_confirmation": "Confirm",
            "web_search": "Web search", "computer": "Mac control", "arrange_window": "Windows", "quick_input": "Mouse and keys", "press_button": "Mac control", "read_window": "Reading the screen", "text_me": "Text", "printer": "3D printer", "whatsapp_chats": "WhatsApp", "whatsapp_send": "WhatsApp", "chrome": "Chrome", "photos_to_check": "Photos to check", "look_through_camera": "Looking through the camera", "show_map": "Map", "show_3d_model": "3D model", "draw_screen": "Drawing the screen", "watch_mode": "Watch mode", "find_files": "Searching files", "read_file": "Reading a file", "send_email": "Email", "switch_persona": "Switching",
            "search_my_files": "Files", "read_my_file": "Files", "run_diagnostics": "Diagnostics",
            "propose_feature": "Idea", "call_me": "Call"
        ]
        return labels[tool] ?? tool.replacingOccurrences(of: "_", with: " ").capitalized
    }

    @MainActor
    func toolDefinitions() -> [[String: Any]] {
        typealias C = ClaudeAPI
        let areas = LifeArea.allCases.map { $0.rawValue }
        var tools: [[String: Any]] = [
            C.tool("get_overview", "A fuller picture of the dashboard than the summary in your instructions: every open task, every habit with its streak, goals with their next step, recent metrics."),
            C.tool("list_tasks", "List tasks.", [
                "filter": C.choice("Which tasks", ["open", "today", "overdue", "done"])
            ]),
            C.tool("add_task", "Add a task to the dashboard.", [
                "title": C.string("What needs doing"),
                "due_in_days": C.integer("0 for today, 1 for tomorrow and so on. Leave out for no date."),
                "area": C.choice("Life area", areas),
                "starred": C.boolean("Star it so it stays on today's list")
            ], required: ["title"]),
            C.tool("complete_task", "Mark a task done (or not done). Matches on part of the title.", [
                "title": C.string("The task's title or part of it"),
                "done": C.boolean("Defaults to true")
            ], required: ["title"]),
            C.tool("list_habits", "Habits with today's status, current streak and 30-day rate."),
            C.tool("set_habit_done", "Tick a habit off for today, or untick it.", [
                "name": C.string("The habit's name or part of it"),
                "done": C.boolean("Defaults to true")
            ], required: ["name"]),
            C.tool("list_goals", "Goals with progress, steps and target dates."),
            C.tool("log_metric", "Log today's value for a tracked metric such as weight or steps.", [
                "name": C.string("The metric's name"),
                "value": C.number("The value")
            ], required: ["name", "value"]),
            C.tool("log_day", "Record today's check-in. Only pass what the user actually told you.", [
                "mood": C.integer("1 (rough) to 5 (great)"),
                "energy": C.integer("1 to 5"),
                "sleep_hours": C.number("Hours slept last night"),
                "water": C.integer("Glasses of water so far"),
                "coffee": C.integer("Coffees so far"),
                "note": C.string("Text to add to today's journal note"),
                "gratitude": C.string("Today's one good thing")
            ]),
            C.tool("get_journal", "Recent journal entries and check-ins.", [
                "days": C.integer("How many days back, default 7")
            ]),
            C.tool("get_review", "Stats for the last N days: habits kept, tasks finished, focus time, average mood and sleep.", [
                "days": C.integer("Default 7")
            ]),
            // Joey knows your week (Views/WeeklyAsk.swift): the Review screen's "Your week" card in words.
            C.tool("get_week", "The weekly review (Monday to Sunday), the same numbers as the Review screen's \"Your week\" card: focus, focus by life area (where the focus time went: Work, Health, Mind…), the weekly area goals, habits (each one), tasks, every day of the week, mood, highlights and a comparison with the same days of the week before. Use it whenever the user asks how their week went, where their focus went this week, about this week or last week, or for a weekly recap.", [
                "weeks_back": C.integer("0 for this week, 1 for last week and so on. Leave out for the usual week (this week, or last week on a Monday).")
            ]),
            // Joey compares months (Views/MonthlyReview.swift): the Review screen's "Your month" card in words.
            C.tool("get_month", "The monthly review, the same numbers as the Review screen's \"Your month\" card: focus, habits (each one, with last month's), tasks, mood, sleep, week by week, highlights, a comparison with the same days of the month before, where the focus time went by life area (Work, Health, Mind…, also week by week), how many weeks each weekly area goal was reached, and the month side by side with the five months before it (per day). Use it whenever the user asks how their month went, about this month or last month, or to compare months.", [
                "months_back": C.integer("0 for this month, 1 for last month and so on. Leave out for the usual month (this month, or last month on the 1st).")
            ]),
            // Area goals for Joey (Views/WeeklyAreaGoals.swift): the Focus screen's weekly targets per life area.
            C.tool("get_area_goals", "The user's weekly area goals (focus targets per life area set on the Focus screen, like 5 h of Mind) and how this week is going: minutes so far against each target, reached, on pace or behind, how much a day is still needed, how the week before ended, and areas without a goal. Use it whenever the user asks about their area goals, whether they're on track with an area (Work, Health, Mind…), or what to focus on to hit their goals this week.", [
                "weeks_back": C.integer("0 for this week (the default), 1 for last week and so on.")
            ]),
            // Ask Joey "what ends tonight?" (Views/Today/FocusAreaGoalTonightAsk.swift): runs of weeks in a row that end at midnight on Sunday.
            C.tool("get_runs_ending_tonight", "Which weekly area goal runs (weeks in a row a focus target per life area was reached) end tonight at midnight on Sunday if not reached, how much is left for each, the time until midnight, which goals are already safe, and the focus block that would save the longest run. Use it whenever the user asks what ends tonight, which runs or streaks they're about to lose, or whether they can still save an area goal this week. If it suggests a block, offer it and only call focus_timer to start it once the user says yes."),
            // Joey knows your year (Views/YearlyAsk.swift): the Review screen's "Your year" card in words.
            C.tool("get_year", "The yearly review, the same numbers as the Review screen's \"Your year\" card: focus, habits (each one, with last year's), tasks, mood, sleep, month by month (per day), where focus time went by life area (Work, Health, Mind…) and how that moved month by month, how many weeks each weekly area goal was reached (month by month, with the longest run), highlights, a comparison with the same days of the year before, and the two years before that. Use it whenever the user asks how their year went, about this year or last year, for a yearly recap, to compare years, or where their focus went this year.", [
                "years_back": C.integer("0 for this year, 1 for last year and so on (up to 5). Leave out for the usual year (this year, or last year in January).")
            ]),
            // Focus with Joey's words (Services/Launcher/FocusQuickStart.swift): "focus on the essay for an hour"
            // starts the same block as ⌘K's "focus essay 1h", with the same area guess.
            C.tool("focus_timer", "Control the focus timer. To start a block, pass what it's for as label (\"essay\" for \"focus on the essay for an hour\") and minutes when the user says how long (60 for an hour, 30 for half an hour, 90 for an hour and a half). The life area is guessed from the label like the ⌘K box does; pass area only if the user names one. Start also resumes a paused block (resume does too). \"Stop focusing\", \"I'm done\" or \"end the block\" is stop_and_keep (keeps the minutes done); discard only if they say not to keep it. \"Add 15 minutes\", \"give me another half an hour\" or \"extend it by 10\" is add_time with minutes (15 if they don't say). To start a block they did before again (\"start my essay block again\", \"do that again\", \"same as last time\"), use focus_again instead, so it keeps its name, area and usual length.", [
                "action": C.choice("What to do", ["start", "pause", "resume", "add_time", "stop_and_keep", "discard", "status"]),
                "label": C.string("What the block is for"),
                "minutes": C.integer("For start: how long the block is, 1 to 180 minutes. Leave out for the user's usual length. For add_time: how many minutes to add, 1 to 120."),
                "area": C.choice("For start: the life area to file the block under, only if the user names one (none for no area). Leave out to guess it from the label.", LifeArea.allCases.map { $0.rawValue } + ["none"])
            ], required: ["action"]),
            // Recent names for Joey (Services/Launcher/FocusAgainJoey.swift): "start my essay block again" or
            // "do that again" starts a recent block with the same name, area and usual length.
            C.tool("focus_again", "Start a focus block the user did lately again, with the same name, the life area it had last time and its usual length (the longest of its last three blocks). Use it for \"start my essay block again\", \"do that again\" or \"same block as last time\" about focus, \"go again on the emails\", or \"what have I been focusing on lately?\" (action list). Leave name out for the newest block. Only pass minutes or area when the user says them. It won't start a second block while one is running.", [
                "action": C.choice("start (default) or list the recent blocks", ["start", "list"]),
                "name": C.string("The block's name or part of it (\"essay\"). Leave out for the last block."),
                "minutes": C.integer("Only if the user says how long: 1 to 180 minutes."),
                "area": C.choice("Only if the user names a different life area (none for no area).", LifeArea.allCases.map { $0.rawValue } + ["none"])
            ]),
            // Ask Joey about the block's music (Services/FocusMusicJoey.swift): "what's playing for this block?",
            // "skip this song", "pause the focus music", leaving the block running.
            C.tool("focus_music", "The music playing for the running focus block (Music while focusing: a Spotify playlist that starts with a focus block, maybe chosen for its life area). Use it for \"what's playing for this block?\", \"what's this song?\" during a block, \"skip this song\", \"pause the focus music\", \"stop the music but keep focusing\" or \"carry on with the music\". Pausing or skipping here never pauses or ends the block. If no block has its own music it says so; then use the spotify tool. Also save (\"remember this song\", \"this song kept me going\": saves the song Spotify is playing to the list for the block's area) and saved (\"what songs kept me going in Mind blocks?\": the saved songs, by area). And mix (\"play my Mind songs\", \"play my focus mix\": plays an area's saved songs one after another in Spotify) and stop_mix (\"stop the mix\"); while a mix plays, status, pause, resume and skip work on it too. And played (\"what played in that block?\", \"what songs were in my last focus block?\": the songs a block's music played, numbered) and save_played (\"save the second one\", \"save them all\": saves songs from that list by number to the block's area). And weekly (\"what's been on repeat this week?\", \"what songs have I played most while focusing?\", \"what was on repeat last week?\": the songs that played most across a week's focus blocks, numbered, the same list as the Most replayed this week card) and save_weekly (\"save the top one\" right after that list: saves songs from it by number, each for the area it played in most). And yearly (\"what was my song of the year?\", \"what was my most played focus song this year?\", \"my song of 2025?\": the year's most replayed focus song and the runner-up, numbered, the same song as the On repeat tile on the Your year card), play_yearly (\"play it\", \"play the runner-up\" right after that: plays a song from it by number) and save_yearly (\"save it\", \"save them both\": saves songs from it by number, each for the area it played in most). And monthly_weeks (\"what were my top songs each week this month?\", \"what was on repeat each week last month?\": each week's most replayed focus song, numbered, first week first, the same list as Copy weeks as list on the Your month card), copy_monthly_weeks (\"copy that\", \"copy it for me\" right after that list, or \"copy my top songs each week\": puts the list on the clipboard), play_monthly_weeks (\"play the second one\": plays a week's song by number) and save_monthly_weeks (\"save the first one\", \"save them all\"). And year_months (\"what were my top songs each month this year?\", \"what was on repeat each month last year?\": each month's most replayed focus song, numbered, January first, the same list as Copy as list on the Your year card), copy_year_months (\"copy that\" right after that list, or \"copy my top songs each month\": puts the list on the clipboard), play_year_months (\"play the March one\", \"play the second one\": plays a month's song by its number in the list) and save_year_months (\"save the first one\", \"save them all\").", [
                "action": C.choice("status (default: what's playing), pause, resume, skip, save, saved, mix, stop_mix, played, save_played, weekly, save_weekly, yearly, play_yearly, save_yearly, monthly_weeks, copy_monthly_weeks, play_monthly_weeks, save_monthly_weeks, year_months, copy_year_months, play_year_months or save_year_months", ["status", "pause", "resume", "skip", "save", "saved", "mix", "stop_mix", "played", "save_played", "weekly", "save_weekly", "yearly", "play_yearly", "save_yearly", "monthly_weeks", "copy_monthly_weeks", "play_monthly_weeks", "save_monthly_weeks", "year_months", "copy_year_months", "play_year_months", "save_year_months"]),
                "area": C.choice("For save, saved, mix and save_played: a life area, if the user names one (otherwise save uses the block's area and saved lists every area). For weekly, save_weekly and the yearly actions: only that area's blocks, if the user names one", LifeArea.allCases.map { $0.rawValue }),
                "number": C.integer("For save_played, save_weekly, play_yearly, save_yearly, play_monthly_weeks, save_monthly_weeks, play_year_months and save_year_months: the song's number in that list (1 = first or top, 2 = the runner-up or second week). 0 saves all of them."),
                "month": C.integer("For the monthly_weeks actions: 0 = this month, 1 = last month (up to 11). Leave out for the usual month (last month on the 1st)"),
                "with_links": C.boolean("For copy_monthly_weeks and copy_year_months: true adds each song's Spotify link"),
                "week": C.integer("For weekly and save_weekly: 0 = this week (default), 1 = last week, up to 4"),
                "year": C.integer("For yearly, play_yearly, save_yearly and the year_months actions: 0 = this year, 1 = last year (up to 5), or a year like 2025. Leave out for the usual year (last year in January)"),
                "block": C.integer("For played and save_played: 1 = the last block with its own music (default), 2 = the one before, and so on")
            ]),
            // Ask Joey to set an area's music (Services/FocusMusicAreasJoey.swift): "play my saved songs for
            // Mind blocks", "use lo-fi for Work".
            C.tool("set_area_music", "Choose what a life area's focus blocks play (\"Different music for each area\" in Music while focusing on the Focus screen). Use it for \"play my saved songs for Mind blocks\", \"use lo-fi for Work\", \"put my Arrival music on Health\", \"Mind can go back to the normal music\" (action clear), \"what music have my areas got?\" (action list) or \"undo that\" after a change (action undo). For \"use my saved songs for this block\" or \"use them\" while a block runs, use action this_block: it sets the running block's area to its saved songs and switches the block's music to them now. It doesn't start a block or play anything unless play_now is true.", [
                "action": C.choice("set (default), clear (back to the main music), list, undo, or this_block (the running block's area plays its saved songs, from now)", ["set", "clear", "list", "undo", "this_block"]),
                "area": C.choice("The life area. Leave out to use the running block's area.", LifeArea.allCases.map { $0.rawValue }),
                "music": C.string("For set, the user's words for the music: a playlist name (\"lo-fi\"), \"saved songs\", \"arrival music\" or a Spotify link"),
                "play_now": C.boolean("Only if the user asks to hear it right away")
            ]),
            C.tool("gym_quest", "Gym Quest, the user's workout game in Life Dashboard. Log a workout they tell you they did (it earns XP and counts for quests), or get their level, streak, quests and recent training.", [
                "action": C.choice("What to do", ["log", "status"]),
                "kind": C.choice("Kind of workout, for log", WorkoutKind.allCases.map { $0.rawValue }),
                "minutes": C.integer("How long it took, for log"),
                "effort": C.integer("1 easy, 2 steady, 3 hard, 4 very hard, 5 all out. Default 2"),
                "km": C.number("Distance in km, if any"),
                "note": C.string("A few words on what they did")
            ], required: ["action"]),
            C.tool("get_calendar", "Upcoming calendar events from the Mac's Calendar.", [
                "days": C.integer("How many days ahead, default 2")
            ]),
            C.tool("add_calendar_event", "Put an event in the user's Apple Calendar (syncs to their iPhone). Use this for meetings, appointments and plans at a time; use reminders for things to do. Only works if the user has allowed it on the Calendar screen.", [
                "title": C.string("What the event is"),
                "in_days": C.integer("0 for today, 1 for tomorrow and so on. Default 0"),
                "time": C.string("Start time as HH:mm, 24-hour. Leave out only for an all-day event"),
                "minutes": C.integer("How long it lasts in minutes. Default 60"),
                "all_day": C.boolean("true for an all-day event"),
                "location": C.string("Where it is, if known"),
                "calendar": C.string("A calendar name; leave out for their default calendar")
            ], required: ["title"]),
            C.tool("reminders", "The user's Apple Reminders: list what's open (due today and overdue, everything, everything with a date, or one list), add a reminder (with a day and optional time, which also sets an alert on their phone), or tick one off. Use this when the user says \"remind me\".", [
                "action": C.choice("What to do", ["list", "add", "complete"]),
                "filter": C.choice("For list: which reminders. Default today (due today or overdue)", ["today", "scheduled", "all"]),
                "list": C.string("A Reminders list name. For list, show only that list; for add, the list to put it in (leave out for their default list)"),
                "title": C.string("For add: what to remember. For complete: the reminder's title or part of it"),
                "due_in_days": C.integer("For add: 0 for today, 1 for tomorrow and so on. Leave out for no date"),
                "time": C.string("For add: a time on that day as HH:mm, 24-hour, for an alert. Leave out for none")
            ], required: ["action"]),
            C.tool("contacts", "The user's Apple Contacts: find a person's phone numbers, emails, work and birthday, or list birthdays coming up. Only works if the user has allowed it on the Contacts screen.", [
                "action": C.choice("What to do", ["find", "birthdays"]),
                "query": C.string("For find: part of a name, nickname, company, email or number"),
                "days": C.integer("For birthdays: how many days ahead. Default 30")
            ], required: ["action"]),
            C.tool("check_unread_emails", "Unread Gmail messages: sender, subject, snippet and id.", [
                "max_results": C.integer("Default 5")
            ]),
            C.tool("search_emails", "Search Gmail using Gmail's own search syntax.", [
                "query": C.string("For example: from:qantas newer_than:7d"),
                "max_results": C.integer("Default 5")
            ], required: ["query"]),
            C.tool("read_email", "The full text of one email.", [
                "id": C.string("The message id from check_unread_emails or search_emails")
            ], required: ["id"]),
            C.tool("spotify", "Control Spotify on this Mac or ask what's playing. While a focus block plays its own music, prefer focus_music.", [
                "action": C.choice("What to do", ["now_playing", "play", "pause", "next", "previous", "set_volume", "search"]),
                "volume": C.integer("0 to 100, for set_volume"),
                "query": C.string("What to look for, for search (opens Spotify's search)")
            ], required: ["action"]),
            C.tool("open_app", "Open a macOS app by name.", ["app_name": C.string("Exact app name")], required: ["app_name"]),
            C.tool("quit_app", "Quit a macOS app by name.", ["app_name": C.string("Exact app name")], required: ["app_name"]),
            C.tool("set_volume", "Set the Mac's output volume.", ["level": C.integer("0 to 100")], required: ["level"]),
            C.tool("set_muted", "Mute or unmute the Mac.", ["muted": C.boolean("true to mute")], required: ["muted"]),
            C.tool("lock_screen", "Lock the Mac's screen."),
            C.tool("google_home", "Control or ask about the user's Google Home devices (lights, plugs, thermostats, speakers, routines) by sending a plain command to Google Assistant, e.g. 'turn off the bedroom lights', 'set the lounge to 21 degrees', 'are the kitchen lights on'. Only works once Google Home is connected in JARVIS mode. Never use it to unlock doors, open garages or disarm alarms.", [
                "command": C.string("What to say to Google Assistant")
            ], required: ["command"]),
            C.tool("find_person", "Where a family member or friend is right now, read from the Find My app on this Mac (people who share their location with the user). Use it for 'where is <person>', 'is <person> home yet'.", [
                "name": C.string("The person's name as it appears in Find My, e.g. Mum")
            ], required: ["name"]),
            C.tool("translate", "Translate text on this Mac, offline (Apple's on-device translation). Use it for every translation request.", [
                "text": C.string("What to translate"),
                "to": C.string("Language code to translate into, e.g. ja, es, fr, de, it, ko, zh-Hans, zh-Hant, pt, ru, ar, hi"),
                "from": C.string("Language code it's in. Leave out to detect it.")
            ], required: ["text", "to"]),
            C.tool("mac_command", "Other one-shot Mac commands.", [
                "command": C.choice("Which command", ["toggle_dark_mode", "dark_mode_on", "dark_mode_off", "screenshot_to_desktop", "screenshot_area", "screenshot_window", "sleep_display", "sleep_mac", "ip_address", "open_downloads", "open_desktop", "open_documents", "mission_control", "show_desktop", "launchpad", "next_desktop", "previous_desktop", "hide_other_apps", "hide_all_apps", "brightness_up", "brightness_down"])
            ], required: ["command"]),
            C.tool("run_mode", "Run one of the user's saved modes (for example Work, Study, Gaming): it opens and closes a set of apps and sets the volume.", [
                "name": C.string("The mode's name")
            ], required: ["name"]),
            C.tool("system_status", "CPU, memory, disk and uptime of this Mac."),
            C.tool("remember_fact", "Store a fact about the user for future conversations: preferences, people, ongoing projects. Use a short descriptive key.", [
                "key": C.string("Short key such as favourite_coffee or sister_name"),
                "value": C.string("The fact itself")
            ], required: ["key", "value"]),
            C.tool("recall_memory", "Search everything you have been told to remember about the user.", [
                "query": C.string("What to look for")
            ], required: ["query"]),
            C.tool("forget_fact", "Remove a remembered fact when the user asks you to forget it.", [
                "key": C.string("The fact's key")
            ], required: ["key"]),
            C.tool("show_screen", "Switch the Life Dashboard window to one of its screens.", [
                "screen": C.choice("Which screen", Pane.allCases.map { $0.rawValue })
            ], required: ["screen"]),
            C.tool("text_me", "Send the user a text message (SMS) to their own phone, for when they ask to be texted something. Only works once texting is set up in Settings.", [
                "message": C.string("What the text should say, plain text")
            ], required: ["message"]),
            C.tool("printer", "The user's Bambu Lab 3D printer: what it's printing, progress, time left, temperatures and the print queue, or control it. Pause, stop and starting a print ask the user first. The speed actions change how fast a running print goes (Silent 50%, Standard, Sport about 124%, Ludicrous about 166%), which changes its time left.", [
                "action": C.choice("What to do", ["status", "pause", "resume", "stop", "light_on", "light_off", "start_next", "plate_cleared", "speed_silent", "speed_standard", "speed_sport", "speed_ludicrous"])
            ], required: ["action"]),
            C.tool("whatsapp_chats", "The user's recent WhatsApp chats: who, unread counts and the last message. Only works if the user has allowed Joey to use WhatsApp on the WhatsApp screen."),
            C.tool("whatsapp_send", "Send a WhatsApp message for the user, to someone in their chats or favourites by name, or to a phone number. The user is always asked to approve the exact message first.", [
                "to": C.string("A name from their chats or favourites, or a phone number"),
                "message": C.string("Exactly what to send")
            ], required: ["to", "message"]),
            C.tool("chrome", "Google Chrome on this Mac: list the open tabs, or open a website or a search in Chrome.", [
                "action": C.choice("What to do", ["tabs", "open"]),
                "query": C.string("For open: an address or what to search for")
            ], required: ["action"]),
            C.tool("ask_user_confirmation", "Ask the user to approve something consequential before you do it. Returns approved or declined.", [
                "message": C.string("Exactly what you are about to do, in one sentence")
            ], required: ["message"]),
            ["type": "web_search_20250305", "name": "web_search", "max_uses": 5]
        ]
        let ownNames = Set(tools.compactMap { $0["name"] as? String })
        for tool in serverTools {
            if let name = tool["name"] as? String, !ownNames.contains(name) { tools.append(tool) }
        }
        // "Any photos to check?": only while it's switched on (TapIn/JoeyPhotosToCheck.swift).
        if JoeyPhotosToCheck.isOn { tools.append(JoeyPhotosToCheck.toolDefinition()) }
        // "What's this?": one camera picture for Joey, only while switched on (Services/JoeyVision.swift).
        // Joey's notes on how each app works (Services/JoeyNow.swift).
        if JoeyNow.isOn { tools.append(JoeyAppKnowHow.toolDefinition()) }
        if JoeyVision.isOn {
            tools.append(JoeyVision.toolDefinition())
            // Name tags on the live desk view (Views/Joey/JarvisDesk.swift).
            tools.append(JarvisDesk.labelsToolDefinition())
        }
        // "Joey, watch this": looks every 10 seconds while you work (Services/JoeyWatch.swift).
        if JoeyWatch.isAllowed || JoeyWatch.shared.isOn { tools.append(JoeyWatch.toolDefinition()) }
        // "Find it in my files": Spotlight search and reading on the Mac (Services/JoeyFiles.swift).
        if JoeyFiles.isOn { tools.append(contentsOf: JoeyFiles.toolDefinitions()) }
        // Joey writes emails and sends them after you approve (Services/JoeyEmail.swift).
        if JoeyEmail.isOn { tools.append(JoeyEmail.toolDefinition()) }
        // A second assistant, the Focus coach (Services/JoeyPersona.swift).
        tools.append(JoeyPersona.toolDefinition())
        // Kitchen-style timers ("pasta timer for 12 minutes") (Services/JoeyTimers.swift).
        if JoeyTimers.isOn { tools.append(JoeyTimers.toolDefinition()) }
        // "Joey, let's breathe": the guided Breathe window (Services/JoeyBreathe.swift).
        if JoeyBreathe.isOn { tools.append(JoeyBreathe.toolDefinition()) }
        // Scratchpad, copy to clipboard, gentle reminders, Today panels, exact answers (Services/JoeyExtraTools.swift).
        tools.append(contentsOf: JoeyExtraTools.toolDefinitions())
        // Interval timer, metronome, noise, alarms, countdowns, sticky notes (Services/JoeyToolbox.swift).
        tools.append(contentsOf: JoeyToolbox.toolDefinitions())
        // "Show me a map of London" on full-screen Joey (Views/Joey/JarvisStage.swift).
        if JarvisStageSettings.on(JarvisStageSettings.mapsKey) { tools.append(JarvisMap.toolDefinition()) }
        // "Show me a 3D model of Big Ben" (Services/JoeyModel3D.swift).
        tools.append(JoeyModel3D.toolDefinition())
        // Joey lays out his answers on his own screen (Views/Joey/JarvisCards.swift).
        if JarvisCardsSettings.isOn { tools.append(JarvisCards.toolDefinition()) }
        // Moving windows needs no screen access, so it's there even with screen control off (like open_app).
        tools.append(C.tool("arrange_window", "Put an app's front window in a spot on screen, opening the app first if it isn't open. Instant; no screenshot needed. For split screen call it once per app: the first app leftHalf, the second rightHalf (three apps: leftThird, centerThird, rightThird; four: the quarters).", [
            "app_name": C.string("The app, e.g. Google Chrome. Leave out for the app in front."),
            "spot": C.choice("Where", WindowSpot.allCases.map(\.rawValue))
        ], required: ["spot"]))
        // Joey uses the real iPhone through iPhone-use (Services/IPhoneUse.swift): needs its switch and screen control.
        if settings.computerUse && IPhoneUse.isOn { tools.append(IPhoneUse.toolDefinition()) }
        if settings.computerUse {
            // Fast, screenshot-free control through Accessibility (MacAX.swift, QuickControl.swift).
            tools.append(C.tool("quick_input", "Use the mouse and keyboard without a screenshot: click, double/triple/right click where the pointer is, hold and let go (to drag), move the pointer (a direction and amount in points, or a spot), scroll, press a key or shortcut, or type text. Keys, typing and clicks go to the app behind Life Dashboard. Use it when you know what to do without looking; take a screenshot only when you need to see.", [
                "action": C.choice("What to do", ["click", "double_click", "triple_click", "right_click", "mouse_down", "mouse_up", "move_pointer", "scroll", "press_keys", "type_text"]),
                "direction": C.choice("For move_pointer and scroll", ["up", "down", "left", "right"]),
                "amount": C.integer("Points to move or scroll (default 150 for the pointer, 450 for scrolling)"),
                "spot": C.choice("For move_pointer: a place instead of a direction", ["center", "topLeft", "topRight", "bottomLeft", "bottomRight", "top", "bottom", "left", "right"]),
                "keys": C.string("For press_keys: a key or shortcut like return, escape, tab, cmd+t, cmd+shift+t, ctrl+tab, down"),
                "times": C.integer("For press_keys: how many times (default 1)"),
                "text": C.string("For type_text: exactly what to type")
            ], required: ["action"]))
            tools.append(C.tool("press_button", "Press a button, link, tab or menu item by its name in an app's front window or menu bar, without looking at the screen. Fastest way to click something with a name.", [
                "name": C.string("The button's text, e.g. Send, Save, New Tab"),
                "app_name": C.string("The app. Leave out for the app in front.")
            ], required: ["name"]))
            tools.append(C.tool("read_window", "Read the text, buttons and fields in an app's front window as an outline. Much faster than a screenshot when you need to read, not see.", [
                "app_name": C.string("The app. Leave out for the app in front.")
            ]))
            tools.append(["type": "computer_toolset_20260801"])
        }
        return tools
    }

    private func find<T>(_ items: [T], named query: String, name: (T) -> String) -> T? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        if let exact = items.first(where: { name($0).lowercased() == needle }) { return exact }
        return items.first { name($0).lowercased().contains(needle) }
    }

    private func mailLines(_ messages: [MailMessage]) -> String {
        if messages.isEmpty { return "No messages." }
        return messages.map { message in
            let when = message.date.map { Day.relativeLabel($0) + " " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
            return "- id \(message.id) | \(when) | from \(message.from) | \(message.subject) | \(message.snippet)"
        }.joined(separator: "\n")
    }

    /// Runs one of Joey's own tools and returns what to tell him.
    @MainActor
    func runTool(_ name: String, _ input: [String: Any]) async throws -> String {
        let now = Date()
        func text(_ key: String) -> String { (input[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func int(_ key: String) -> Int? { (input[key] as? NSNumber)?.intValue }
        func double(_ key: String) -> Double? { (input[key] as? NSNumber)?.doubleValue }
        func bool(_ key: String) -> Bool? { input[key] as? Bool }

        // Scratchpad, copy to clipboard, gentle reminders, Today panels, exact answers (Services/JoeyExtraTools.swift).
        if let answer = JoeyExtraTools.handle(name, input) { return answer }
        if let answer = JoeyToolbox.handle(name, input) { return answer }

        switch name {
        case "get_overview":
            var out = DashboardContext.snapshot()
            let open = store.data.tasks.filter { !$0.isDone }
            out += "\nAll open tasks (\(open.count)):\n"
            for task in open.prefix(40) {
                let due = task.due.map { " | due " + Day.relativeLabel($0) } ?? ""
                let star = task.isPriority ? " | starred" : ""
                out += "- \(task.title)\(due)\(star)\n"
            }
            out += "\nHabits:\n"
            for habit in store.activeHabits {
                let rate = Int((habit.rate(days: 30) * 100).rounded())
                out += "- \(habit.name) (\(habit.scheduleText)): streak \(habit.streak(asOf: now)), \(rate)% over 30 days\n"
            }
            out += "\nGoals:\n"
            for goal in store.activeGoals {
                let next = goal.nextMilestone.map { ", next step: " + $0.title } ?? ""
                let percent = Int((goal.progress * 100).rounded())
                out += "- \(goal.title): \(percent)%\(next)\n"
            }
            out += "\nMetrics:\n"
            for metric in store.data.metrics {
                if let latest = metric.latest {
                    out += "- \(metric.name): \(latest.value.compact) \(metric.unit) on \(Day.relativeLabel(latest.date))\n"
                }
            }
            return out

        case "list_tasks":
            let filter = text("filter").isEmpty ? "open" : text("filter")
            let all = store.data.tasks
            let picked: [TaskItem]
            switch filter {
            case "today": picked = store.todayTasks.filter { !$0.isDone }
            case "overdue": picked = all.filter { $0.isOverdue }
            case "done": picked = Array(all.filter { $0.isDone }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.prefix(20))
            default: picked = all.filter { !$0.isDone }
            }
            if picked.isEmpty { return "No \(filter) tasks." }
            return picked.prefix(40).map { task -> String in
                let due = task.due.map { " | due " + Day.relativeLabel($0) } ?? ""
                let area = task.area.map { " | " + $0.title } ?? ""
                let star = task.isPriority ? " | starred" : ""
                return "- \(task.title)\(due)\(area)\(star)"
            }.joined(separator: "\n")

        case "add_task":
            let due = int("due_in_days").map { Day.adding($0, to: now) }
            let area = LifeArea(rawValue: text("area"))
            guard let task = store.addTask(text("title"), due: due, area: area, priority: bool("starred") ?? false) else {
                return "A task needs a title."
            }
            let when = due.map { ", due " + Day.relativeLabel($0) } ?? ""
            return "Added \"\(task.title)\"\(when)."

        case "complete_task":
            let done = bool("done") ?? true
            let candidates = store.data.tasks.filter { $0.isDone != done }
            guard let task = find(candidates, named: text("title"), name: { $0.title }) else {
                return "No matching task found."
            }
            store.toggleTask(task.id)
            return done ? "Marked \"\(task.title)\" done." : "Reopened \"\(task.title)\"."

        case "list_habits":
            let habits = store.activeHabits
            if habits.isEmpty { return "No habits set up." }
            return habits.map { habit -> String in
                var today = "not scheduled today"
                if habit.isScheduled(on: now) {
                    today = habit.isDone(on: now) ? "done today" : "not done today"
                }
                let rate = Int((habit.rate(days: 30) * 100).rounded())
                return "- \(habit.name): \(today), streak \(habit.streak(asOf: now)), \(rate)% over 30 days"
            }.joined(separator: "\n")

        case "set_habit_done":
            let done = bool("done") ?? true
            guard let habit = find(store.activeHabits, named: text("name"), name: { $0.name }) else {
                return "No habit by that name."
            }
            if habit.isDone(on: now) != done { store.toggleHabit(habit.id, on: now) }
            let updated = store.data.habits.first { $0.id == habit.id } ?? habit
            return done ? "Ticked off \(habit.name). Streak is now \(updated.streak(asOf: now))." : "Unticked \(habit.name)."

        case "list_goals":
            let goals = store.data.goals
            if goals.isEmpty { return "No goals set." }
            return goals.map { goal in
                let progress = goal.isComplete ? "achieved" : "\(Int((goal.progress * 100).rounded()))%"
                var line = "- \(goal.title) [\(goal.area.title)]: \(progress)"
                if let days = goal.daysLeft, !goal.isComplete { line += ", \(days) days left" }
                let steps = goal.milestones.map { "\($0.done ? "[x]" : "[ ]") \($0.title)" }.joined(separator: ", ")
                if !steps.isEmpty { line += ". Steps: \(steps)" }
                return line
            }.joined(separator: "\n")

        case "log_metric":
            guard let value = double("value") else { return "A value is needed." }
            guard let metric = find(store.data.metrics, named: text("name"), name: { $0.name }) else {
                let known = store.data.metrics.map { $0.name }.joined(separator: ", ")
                return "No metric by that name. Tracked metrics: \(known.isEmpty ? "none yet" : known)."
            }
            store.logMetric(metric.id, value: value)
            return "Logged \(value.compact) \(metric.unit) for \(metric.name)."

        case "log_day":
            var changed: [String] = []
            store.updateLog(now) { log in
                if let mood = int("mood") { log.mood = min(5, max(1, mood)); changed.append("mood") }
                if let energy = int("energy") { log.energy = min(5, max(1, energy)); changed.append("energy") }
                if let sleep = double("sleep_hours") { log.sleepHours = min(16, max(0, sleep)); changed.append("sleep") }
                if let water = int("water") { log.water = max(0, water); changed.append("water") }
                if let coffee = int("coffee") { log.coffee = max(0, coffee); changed.append("coffee") }
                let note = text("note")
                if !note.isEmpty {
                    log.note = log.note.isEmpty ? note : log.note + "\n" + note
                    changed.append("journal note")
                }
                let gratitude = text("gratitude")
                if !gratitude.isEmpty { log.gratitude = gratitude; changed.append("one good thing") }
            }
            return changed.isEmpty ? "Nothing to record." : "Recorded: \(changed.joined(separator: ", "))."

        case "get_journal":
            let days = min(60, max(1, int("days") ?? 7))
            let entries = Day.last(days).reversed().compactMap { date -> String? in
                let log = store.log(date)
                guard !log.isEmpty else { return nil }
                var parts: [String] = []
                if let mood = log.mood { parts.append("mood \(mood)/5") }
                if let energy = log.energy { parts.append("energy \(energy)/5") }
                if let sleep = log.sleepHours { parts.append("sleep \(sleep.trimmed) h") }
                if !log.note.isEmpty { parts.append("note: \(log.note)") }
                if !log.gratitude.isEmpty { parts.append("good thing: \(log.gratitude)") }
                return parts.isEmpty ? nil : "- \(Day.relativeLabel(date)): \(parts.joined(separator: "; "))"
            }
            return entries.isEmpty ? "Nothing written in the last \(days) days." : entries.joined(separator: "\n")

        case "get_review":
            let days = min(120, max(1, int("days") ?? 7))
            let dates = Day.last(days)
            var scheduled = 0
            var kept = 0
            for date in dates {
                let habits = store.habits(scheduledOn: date)
                scheduled += habits.count
                kept += habits.filter { $0.isDone(on: date) }.count
            }
            let tasksDone = dates.reduce(0) { $0 + store.tasksCompleted(on: $1) }
            let focus = dates.reduce(0) { $0 + store.focusMinutes(on: $1) }
            let moods = dates.compactMap { store.log($0).mood }
            let sleeps = dates.compactMap { store.log($0).sleepHours }
            var out = "Last \(days) days: "
            out += scheduled == 0 ? "no habits scheduled" : "habits kept \(Int((Double(kept) / Double(scheduled) * 100).rounded()))%"
            out += ", \(tasksDone) tasks finished, \(focus) minutes of focus"
            if !moods.isEmpty { out += ", average mood \(String(format: "%.1f", Double(moods.reduce(0, +)) / Double(moods.count)))/5" }
            if !sleeps.isEmpty { out += ", average sleep \(String(format: "%.1f", sleeps.reduce(0, +) / Double(sleeps.count))) h" }
            return out + "."

        case "get_week":
            return WeeklyAsk.shared.report(weeksBack: int("weeks_back"))

        case "get_month":
            return MonthlyReview.shared.report(monthsBack: int("months_back"))

        case "get_area_goals":
            return WeeklyAreaGoals.report(weeksBack: int("weeks_back"))

        case "get_runs_ending_tonight":
            return FocusAreaGoalTonightAsk.report()

        case "focus_again":
            return FocusAgainJoey.report(action: text("action"), name: text("name"), minutes: int("minutes"), areaName: text("area"))

        case "get_year":
            return YearlyAsk.shared.report(yearsBack: int("years_back"))

        case "focus_timer":
            let timer = FocusTimer.shared
            switch text("action") {
            case "start":
                // Idle with a label, length or area: the same start as ⌘K's focus row (switch in Settings, Search).
                if FocusQuickStart.joeyOn, !timer.isActive,
                   !text("label").isEmpty || int("minutes") != nil || !text("area").isEmpty {
                    return FocusQuickStart.startForJoey(label: text("label"), minutes: int("minutes"), areaName: text("area"))
                }
                if !text("label").isEmpty { timer.label = text("label") }
                timer.start()
                return "Focus timer running, \(timer.timeText) left."
            case "pause":
                timer.pause()
                return "Paused with \(timer.timeText) left."
            case "resume":
                guard timer.status == .paused else {
                    return timer.isActive ? "Already running, \(timer.timeText) left." : "Nothing is paused. Offer to start a block."
                }
                timer.start()
                return "Resumed, \(timer.timeText) left."
            case "add_time":
                // Stretch the running block (Services/Launcher/FocusControl.swift; switch in Settings, Search).
                guard FocusControl.joeyOn else {
                    return "Adding time is switched off (Settings, Search, \"Joey can add time to a block\")."
                }
                return FocusControl.addForJoey(minutes: int("minutes"))
            case "stop_and_keep":
                let minutes = timer.elapsedMinutes
                timer.finishEarly()
                return "Stopped. \(minutes) minutes logged."
            case "discard":
                timer.discard()
                return "Discarded."
            default:
                if timer.isActive {
                    let state = timer.status == .paused ? "paused" : "running"
                    return "\(timer.phaseTitle) timer \(state), \(timer.timeText) left."
                }
                return "The timer isn't running. \(store.focusMinutes(on: now)) minutes focused today."
            }

        case "get_calendar":
            let calendar = CalendarService.shared
            guard calendar.eventAccess == .granted else {
                return "Calendar isn't connected in Life Dashboard yet. The user can connect it on the Today screen."
            }
            let events = calendar.upcoming(days: min(30, max(1, int("days") ?? 2)))
            if events.isEmpty { return "Nothing on the calendar in that period." }
            return events.prefix(40).map { event -> String in
                let day = Day.relativeLabel(event.start)
                let time = event.isAllDay ? "all day" : event.start.formatted(date: .omitted, time: .shortened)
                let place = event.location.isEmpty ? "" : " @ " + event.location
                return "- \(day) \(time): \(event.title)\(place)"
            }.joined(separator: "\n")

        case "gym_quest":
            return GymQuest.shared.runForJoey(action: text("action"), kind: text("kind"), minutes: int("minutes"),
                                              effort: int("effort"), kilometres: double("km"), note: text("note"))

        case "add_calendar_event":
            return CalendarStore.shared.addForJoey(title: text("title"), inDays: int("in_days"), time: text("time"),
                                                   minutes: int("minutes"), allDay: bool("all_day") ?? false,
                                                   location: text("location"), calendarName: text("calendar"))

        case "reminders":
            return await RemindersStore.shared.runForJoey(action: text("action"), filter: text("filter"), list: text("list"),
                                                          title: text("title"), dueInDays: int("due_in_days"), time: text("time"))

        case "contacts":
            return await ContactsStore.shared.runForJoey(action: text("action"), query: text("query"), days: int("days"))

        case "check_unread_emails":
            let found = try await GmailService.shared.fetch(query: "is:unread in:inbox", limit: min(20, max(1, int("max_results") ?? 5)))
            return mailLines(found)

        case "search_emails":
            let found = try await GmailService.shared.fetch(query: text("query"), limit: min(20, max(1, int("max_results") ?? 5)))
            return mailLines(found)

        case "read_email":
            let body = try await GmailService.shared.body(of: text("id"))
            return String(body.prefix(6000))

        case "focus_music":
            // "What were my top songs each month this year?" and "copy that" (Services/FocusMusicYearMonthsJoey.swift).
            if let answer = await FocusMusicYearMonthsJoey.joey(action: text("action"), number: int("number"),
                                                                year: int("year"), withLinks: bool("with_links") ?? false) { return answer }
            // "What were my top songs each week this month?" and "copy that" (Services/FocusMusicMonthlyJoey.swift).
            if let answer = await FocusMusicMonthlyJoey.joey(action: text("action"), number: int("number"),
                                                             month: int("month"), withLinks: bool("with_links") ?? false) { return answer }
            // "What was my song of the year?", "play it" and "save it" (Services/FocusMusicYearlyJoey.swift).
            if let answer = await FocusMusicYearlyJoey.joey(action: text("action"), number: int("number"),
                                                            year: int("year"), area: text("area")) { return answer }
            // "What's been on repeat this week?" and "save the top one" (Services/FocusMusicWeeklyJoey.swift).
            if let answer = FocusMusicWeeklyJoey.joey(action: text("action"), number: int("number"),
                                                      week: int("week"), area: text("area")) { return answer }
            // "What played in that block?" and "save the second one" (Services/FocusMusicPlayed.swift).
            if let answer = FocusMusicPlayed.shared.joey(action: text("action"), number: int("number"),
                                                         which: int("block"), area: text("area")) { return answer }
            // "Remember this song" and "what songs kept me going?" (Services/FocusMusicSaved.swift).
            if let answer = await FocusMusicSaved.shared.joey(action: text("action"), area: text("area")) { return answer }
            // "Play my Mind songs" and the mix's own controls (Services/FocusMusicMix.swift).
            if let answer = await FocusMusicMix.shared.joey(action: text("action"), area: text("area")) { return answer }
            return await FocusMusicJoey.report(action: text("action"))

        case "set_area_music":
            // "Use my saved songs for this block" (Services/FocusMusicBlockOfferJoey.swift).
            if text("action") == "this_block" { return FocusMusicBlockOfferJoey.run(area: text("area")) }
            return await FocusMusicAreasJoey.run(action: text("action"), area: text("area"), music: text("music"),
                                                 playNow: bool("play_now") ?? false)

        case "spotify":
            // While a focus block plays its own music, pause / play / next keep it in step (FocusMusicJoey).
            if let routed = await FocusMusicJoey.routeSpotify(text("action")) { return routed }
            let spotify = SpotifyService.shared
            switch text("action") {
            case "play": await spotify.play()
            case "pause": await spotify.pause()
            case "next": await spotify.next()
            case "previous": await spotify.previous()
            case "set_volume": await spotify.setVolume(int("volume") ?? 50)
            case "search":
                spotify.search(text("query"))
                return "Opened Spotify's search for \(text("query")). Choosing a result needs the user (or screen control)."
            default:
                spotify.connect()
                await spotify.refresh()
            }
            return spotify.summary

        case "arrange_window":
            return try await MacAX.arrange(app: text("app_name"), spot: text("spot"))

        case "quick_input":
            guard settings.computerUse else { return QuickControl.offMessage }
            if settings.approveEveryAction, ["click", "double_click", "triple_click", "right_click", "press_keys", "type_text"].contains(text("action")) {
                let what = text("action") == "type_text" ? "Type \"\(text("text"))\"" : text("action") == "press_keys" ? "Press \(text("keys"))" : "Click"
                guard await requestApproval(what) else { return "The user declined." }
            }
            return try await QuickControl.tool(input)

        case "press_button":
            guard settings.computerUse else { return "Mac control is switched off in Settings, under Joey." }
            if settings.approveEveryAction {
                let who = text("app_name").isEmpty ? "the front app" : text("app_name")
                guard await requestApproval("Press \"\(text("name"))\" in \(who)") else { return "The user declined." }
            }
            return try MacAX.press(text("name"), in: text("app_name"))

        case "read_window":
            guard settings.computerUse else { return "Mac control is switched off in Settings, under Joey." }
            return try MacAX.read(app: text("app_name"))

        case "open_app":
            return await MacActions.openApp(text("app_name"))

        case "quit_app":
            return await MacActions.quitApp(text("app_name"))

        case "set_volume":
            return await MacActions.setVolume(int("level") ?? 50)

        case "set_muted":
            return await MacActions.setMuted(bool("muted") ?? true)

        case "translate":
            guard #available(macOS 15, *) else { return "Offline translation needs macOS 15 or later." }
            let from = text("from").isEmpty ? nil : text("from")
            let result = try await Translator.shared.translate(text("text"), from: from, to: text("to"))
            Translator.shared.record(text("text"), result, from: from ?? (TranslateLanguages.detect(text("text")) ?? "auto"), to: text("to"))
            return result

        case "google_home":
            return await GoogleHome.shared.ask(text("command"))

        case "find_person":
            return await FindPeople.whereIs([text("name")])

        case "lock_screen":
            return await MacActions.lockScreen()

        case "mac_command":
            switch text("command") {
            case "toggle_dark_mode": return await MacActions.toggleDarkMode()
            case "screenshot_to_desktop": return await MacActions.saveScreenshot()
            case "sleep_display": return await MacActions.sleepDisplay()
            case "ip_address":
                let address = await MacActions.ipAddress()
                return "Local IP address: \(address)"
            case "open_downloads": MacActions.openFolder("Downloads"); return "Opened Downloads."
            case "open_desktop": MacActions.openFolder("Desktop"); return "Opened the Desktop folder."
            case "open_documents": MacActions.openFolder("Documents"); return "Opened Documents."
            default:
                let names = ["dark_mode_on": "darkOn", "dark_mode_off": "darkOff", "screenshot_area": "screenshotArea",
                             "screenshot_window": "screenshotWindow", "sleep_mac": "sleep", "mission_control": "missionControl",
                             "show_desktop": "showDesktop", "launchpad": "launchpad", "next_desktop": "nextDesktop",
                             "previous_desktop": "previousDesktop", "hide_other_apps": "hideOthers", "hide_all_apps": "hideAll",
                             "brightness_up": "brightnessUp", "brightness_down": "brightnessDown"]
                guard let command = names[text("command")] else { return "Unknown command." }
                return await QuickControl.system(command)
            }

        case "run_mode":
            guard let mode = find(store.data.modes, named: text("name"), name: { $0.name }) else {
                return "No mode by that name. Modes: \(store.data.modes.map { $0.name }.joined(separator: ", "))."
            }
            return await MacActions.run(mode)

        case "system_status":
            let stats = SystemStats.shared
            stats.attach()
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            let summary = stats.summary
            stats.detach()
            return summary

        case "remember_fact":
            let key = text("key")
            let value = text("value")
            guard !key.isEmpty, !value.isEmpty else { return "A key and a value are both needed." }
            if let index = store.data.memory.firstIndex(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                store.data.memory[index].value = value
                store.data.memory[index].updatedAt = now
            } else {
                store.data.memory.append(MemoryFact(key: key, value: value, updatedAt: now))
            }
            JoeyServer.remember(key: key, value: value)
            return "Remembered: \(key) = \(value)"

        case "recall_memory":
            let query = text("query").lowercased()
            let words = query.split(separator: " ").map(String.init).filter { $0.count > 2 }
            var pool = store.data.memory
            for fact in serverMemory.facts where !pool.contains(where: { $0.key.caseInsensitiveCompare(fact.key) == .orderedSame }) {
                pool.append(fact)
            }
            let hits = pool.filter { fact in
                let haystack = (fact.key + " " + fact.value).lowercased().replacingOccurrences(of: "_", with: " ")
                return haystack.contains(query) || words.contains { haystack.contains($0) }
            }
            if hits.isEmpty { return "Nothing remembered about that." }
            return hits.prefix(12).map { "- \($0.key): \($0.value)" }.joined(separator: "\n")

        case "forget_fact":
            let key = text("key")
            let before = store.data.memory.count
            store.data.memory.removeAll { $0.key.caseInsensitiveCompare(key) == .orderedSame }
            return store.data.memory.count < before ? "Forgotten." : "There was nothing stored under that key."

        case "show_screen":
            guard let pane = Pane(rawValue: text("screen")) else { return "No such screen." }
            Router.shared.pane = pane
            return "Showing \(pane.title)."

        case "text_me":
            let link = TextLink.shared
            guard AppStore.shared.data.settings.texts.isOn, link.isReady else {
                return "Texting isn't set up. The user can set it up in Settings, under Texts."
            }
            // A request that came by text gets its answer by text anyway; this is for anything extra.
            return await link.send(text("message"), kind: .reply) ? "Sent." : "The text didn't send: \(link.problem ?? "unknown error")."

        case "printer":
            let printer = BambuPrinter.shared
            guard printer.isSetUp else { return "No printer is set up. The user can add it on the Printer screen." }
            let action = text("action")
            if action != "status" && printer.link != .online { return printer.summary }
            switch action {
            case "pause":
                guard await requestApproval("Pause the print on \(printer.name)?") else { return "declined" }
                printer.pause()
                return "Asked the printer to pause."
            case "resume":
                printer.resume()
                return "Asked the printer to carry on."
            case "stop":
                guard await requestApproval("Stop the print on \(printer.name)? It can't be resumed.") else { return "declined" }
                printer.stop()
                return "Asked the printer to stop."
            case "speed_silent", "speed_standard", "speed_sport", "speed_ludicrous":
                // Faster or slower for a print that's already running (14 Dec, Services/JoeyNow.swift).
                let speeds: [String: PrinterStatus.Speed] = ["speed_silent": .silent, "speed_standard": .standard, "speed_sport": .sport, "speed_ludicrous": .ludicrous]
                guard let speed = speeds[action] else { return printer.summary }
                printer.setSpeed(speed)
                return "Asked the printer to switch to \(speed.label) speed (\(speed.percent)%). The time left will update in a minute or so."
            case "light_on", "light_off":
                printer.setLight(action == "light_on")
                return action == "light_on" ? "Light on." : "Light off."
            case "plate_cleared":
                printer.confirmPlateClear()
                return "Noted the plate is clear." + (printer.autoStart && printer.nextJob != nil ? " The next print will start." : "")
            case "start_next":
                guard let next = printer.nextJob else { return "The queue is empty." }
                if let reason = printer.whyNotReady { return "Can't start \(next.name) yet: \(reason)" }
                guard await requestApproval("Start printing \(next.name) on \(printer.name)?") else { return "declined" }
                printer.startNext()
                return "Sending \(next.name) to the printer and starting it."
            default:
                return printer.summary
            }

        case "whatsapp_chats":
            let whatsApp = WhatsAppStore.shared
            guard whatsApp.joeyMayUse else { return "The user hasn't let Joey use WhatsApp. They can allow it at the bottom of the WhatsApp screen." }
            return whatsApp.summaryForJoey()

        case "whatsapp_send":
            let whatsApp = WhatsAppStore.shared
            guard whatsApp.joeyMayUse else { return "The user hasn't let Joey use WhatsApp. They can allow it at the bottom of the WhatsApp screen." }
            if whatsApp.isOn { whatsApp.refresh() }
            let body = text("message")
            guard !body.isEmpty else { return "No message to send." }
            guard let who = whatsApp.findRecipient(text("to")) else {
                return "Couldn't find \(text("to")) in WhatsApp chats or favourites. Ask the user for their number."
            }
            guard await requestApproval("Send a WhatsApp to \(who.name): \u{201C}\(body)\u{201D}?") else { return "declined" }
            switch await whatsApp.send(body, toPhone: who.phone) {
            case .sent: return "Sent to \(who.name)."
            case .unsure(let note): return note
            case .failed(let why): return "It didn't send: \(why)"
            default: return "Handed to WhatsApp."
            }

        case "chrome":
            let shelf = AppShelf.shared
            if text("action") == "open" {
                guard !text("query").isEmpty else { return "Nothing to open." }
                shelf.openInChrome(text("query"))
                return "Opened in Chrome."
            }
            await shelf.loadChromeTabs()
            if let problem = shelf.chromeProblem { return problem }
            guard !shelf.chromeTabs.isEmpty else { return "Chrome isn't open, or has no tabs." }
            return "Open Chrome tabs:\n" + shelf.chromeTabs.prefix(40).map { "- \($0.title) (\($0.host))" }.joined(separator: "\n")

        case JoeyPersona.toolName:
            return JoeyPersona.joey(text("persona"))
        case JoeyTimers.toolName:
            // Kitchen-style timers, shown on Today (Services/JoeyTimers.swift).
            return JoeyTimers.shared.joey(action: text("action"), label: text("label"), hours: double("hours"), minutes: double("minutes"), seconds: double("seconds"))
        case JoeyBreathe.toolName:
            // A guided breathing break on screen (Services/JoeyBreathe.swift).
            return JoeyBreathe.joey(action: text("action"), pattern: text("pattern"), minutes: int("minutes"))
        case JoeyEmail.toolName:
            // Sent only after the user approves the exact email (Services/JoeyEmail.swift).
            return await JoeyEmail.joey(to: text("to"), subject: text("subject"), body: text("body"), replyTo: text("reply_to_id"))
        case JoeyFiles.findTool:
            // Find in my files (Services/JoeyFiles.swift).
            return await JoeyFiles.find(query: text("query"), kind: text("kind"))
        case JoeyFiles.readTool:
            return await JoeyFiles.read(path: text("path"), page: input["page"] as? Int ?? 1)
        case JoeyWatch.toolName:
            // Watch while I work (Services/JoeyWatch.swift).
            return JoeyWatch.shared.joey(action: text("action"), task: text("task"))
        case JarvisCards.toolName:
            // Joey's own screen for an answer (Views/Joey/JarvisCards.swift).
            return JarvisCards.shared.joey(input)
        case JoeyModel3D.toolName:
            return await JoeyModel3D.shared.joey(input)
        case JoeyAppKnowHow.toolName:
            // Joey's notes on how each app works (Services/JoeyNow.swift).
            return JoeyAppKnowHow.shared.joey(input)
        case JarvisDesk.labelsTool:
            // Name tags on the live desk view (Views/Joey/JarvisDesk.swift).
            return JarvisDesk.shared.joey(input)
        case JarvisMap.toolName:
            // A big map on full-screen Joey (Views/Joey/JarvisStage.swift).
            return await JarvisMap.shared.joey(action: text("action"), place: text("place"))
        case "photos_to_check":
            // "Any photos to check?" and "open them" (TapIn/JoeyPhotosToCheck.swift).
            return JoeyPhotosToCheck.joey(action: text("action"))

        case "ask_user_confirmation":
            let allowed = await requestApproval(text("message"))
            return allowed ? "approved" : "declined: do not do it, and ask what they would like instead"

        default:
            if serverTools.contains(where: { ($0["name"] as? String) == name }) {
                return try await JoeyServer.runSharedTool(name, input)
            }
            return "Unknown tool: \(name)."
        }
    }
}
