import SwiftUI
import Contacts

// MARK: - Model

/// One labelled phone number, email or address ("mobile", "home", "work").
struct PersonDetail: Identifiable, Hashable {
    var id: String
    var label: String
    var value: String
}

/// One person from Apple Contacts, copied out so the screens never hold the live CNContact.
struct ContactPerson: Identifiable, Hashable {
    var id: String
    var name: String
    /// What the list is sorted and grouped by, following the Contacts app's "Sort by" setting.
    var sortName: String
    var givenName: String
    var familyName: String
    var nickname: String
    var organization: String
    var jobTitle: String
    var isCompany: Bool
    var phones: [PersonDetail]
    var emails: [PersonDetail]
    var addresses: [PersonDetail]
    var birthday: DateComponents?
    var imageData: Data?
    /// Everything search looks at, lowercased, worked out once when the contact is read.
    var searchText: String
    /// Every phone number's digits run together, so "0412" finds a number written "0412 345 678".
    var phoneDigits: String

    /// "SM" for Sam Moore, "A" for Apple.
    var initials: String {
        let first = givenName.first.map(String.init) ?? ""
        let last = familyName.first.map(String.init) ?? ""
        let both = (first + last).uppercased()
        if !both.isEmpty && !isCompany { return both }
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap { $0.first }.map(String.init).joined().uppercased()
        return letters.isEmpty ? "?" : letters
    }

    /// The letter this person is filed under in the list ("#" for numbers and symbols).
    var letter: String {
        guard let first = sortName.first else { return "#" }
        let folded = String(first).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).uppercased()
        return first.isLetter ? folded : "#"
    }

    /// The same colour every time for the same person, for their initials circle.
    var tint: Color {
        let colours: [Color] = [Theme.seriesA, Theme.seriesB, Theme.good, Theme.ember, .purple, .pink, .teal, .indigo]
        var hash: UInt = 0
        for scalar in id.unicodeScalars { hash = hash &* 31 &+ UInt(scalar.value) }
        return colours[Int(hash % UInt(colours.count))]
    }

    /// The year they were born, when Contacts knows it.
    var birthYear: Int? {
        guard let year = birthday?.year, year != NSDateComponentUndefined, year > 1700 else { return nil }
        return year
    }

    /// Their next birthday, today included.
    func nextBirthday(from now: Date = Date()) -> Date? {
        guard let month = birthday?.month, let day = birthday?.day,
              month != NSDateComponentUndefined, day != NSDateComponentUndefined else { return nil }
        let today = Day.start(now)
        let year = Calendar.current.component(.year, from: today)
        for candidate in [year, year + 1] {
            if let date = ContactPerson.date(year: candidate, month: month, day: day), date >= today {
                return date
            }
        }
        return nil
    }

    /// How old they'll be on their next birthday, when the year is known.
    func turning(from now: Date = Date()) -> Int? {
        guard let born = birthYear, let next = nextBirthday(from: now) else { return nil }
        let age = Calendar.current.component(.year, from: next) - born
        return age > 0 ? age : nil
    }

    /// "14 March 1994", or "14 March" without a year.
    var birthdayText: String {
        guard let month = birthday?.month, let day = birthday?.day,
              let date = ContactPerson.date(year: birthYear ?? 2000, month: month, day: day) else { return "" }
        let dayMonth = date.formatted(.dateTime.day().month(.wide))
        if let year = birthYear { return "\(dayMonth) \(year)" }
        return dayMonth
    }

    /// A day in a given year, with 29 February moved to the 28th in years without one.
    static func date(year: Int, month: Int, day: Int) -> Date? {
        var parts = DateComponents(year: year, month: month, day: day)
        if month == 2 && day == 29 {
            let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            if !isLeap { parts.day = 28 }
        }
        return Calendar.current.date(from: parts)
    }

    /// A short second line for lists: their company, or else their first number or email.
    var subtitle: String {
        if !isCompany, !organization.isEmpty { return organization }
        return phones.first?.value ?? emails.first?.value ?? ""
    }
}

/// Someone's birthday that's coming up.
struct UpcomingBirthday: Identifiable, Hashable {
    var person: ContactPerson
    var date: Date
    var daysAway: Int
    var turning: Int?

    var id: String { person.id }
    var isToday: Bool { daysAway == 0 }

    /// "Today", "Tomorrow", "Friday", "14 Mar".
    var whenText: String { Day.relativeLabel(date) }

    /// "Turns 33", or "Birthday" without a year.
    var whatText: String {
        if let turning { return "Turns \(turning)" }
        return "Birthday"
    }
}

// MARK: - Store

/// Everyone in Apple Contacts, read through the Contacts framework. Nothing is read until access
/// is allowed, nothing is changed, and nothing leaves this Mac (Joey can only look people up if
/// that's switched on, which it isn't to start with).
@MainActor
final class ContactsStore: ObservableObject {
    static let shared = ContactsStore()

    @Published private(set) var access: CalendarService.Access = .notAsked
    /// Everyone, in the Contacts app's sort order.
    @Published private(set) var people: [ContactPerson] = []
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String? = nil
    /// The person shown on the right of the Contacts screen.
    @Published var selectedID: String? = nil
    /// Set by ⌘K "Find a person" so the screen puts the cursor in the search box.
    @Published var wantsSearch = false

    /// People you've starred, shown at the top of the list.
    @Published var favourites: [String] {
        didSet { UserDefaults.standard.set(favourites, forKey: "contacts.favourites") }
    }

    /// Show the birthdays panel (and a birthday today in the greeting) on the Today screen.
    @Published var showBirthdaysOnToday: Bool {
        didSet { UserDefaults.standard.set(showBirthdaysOnToday, forKey: "contacts.today") }
    }

    /// Lets Joey look people up and see birthdays when you ask \(JoeyWords.him). Off to start with, because
    /// it means sending a contact's details to Joey's AI when you ask.
    @Published var joeyMayUse: Bool {
        didSet { UserDefaults.standard.set(joeyMayUse, forKey: "contacts.joey") }
    }

    private let store = CNContactStore()
    private var observer: NSObjectProtocol?
    private var loadCount = 0

    private init() {
        favourites = UserDefaults.standard.stringArray(forKey: "contacts.favourites") ?? []
        showBirthdaysOnToday = UserDefaults.standard.object(forKey: "contacts.today") as? Bool ?? true
        joeyMayUse = UserDefaults.standard.bool(forKey: "contacts.joey")
        // Someone was added or changed in Contacts, or on the iPhone through iCloud: read again.
        observer = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in ContactsStore.shared.refresh() }
        }
        updateAccess()
        if access == .granted { refresh() }
    }

    // MARK: Access

    private func updateAccess() {
        let value: CalendarService.Access
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: value = .granted
        case .notDetermined: value = .notAsked
        default: value = .denied
        }
        if access != value { access = value }
    }

    func requestAccess() async {
        do {
            _ = try await store.requestAccess(for: .contacts)
        } catch {
            problem = "Couldn't ask for Contacts access. \(error.localizedDescription)"
        }
        updateAccess()
        await load()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
            NSWorkspace.shared.open(url)
        }
    }

    func openApp() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Contacts.app"))
    }

    /// From ⌘K: show the screen with the cursor in the search box.
    func askForSearch() {
        Router.shared.pane = .contacts
        wantsSearch = true
    }

    /// Shows one person on the Contacts screen.
    func show(_ id: String) {
        selectedID = id
        Router.shared.pane = .contacts
    }

    // MARK: Reading

    func refresh() {
        Task { await load() }
    }

    /// Reads everyone. Runs away from the main thread, because a big address book takes a moment.
    func load() async {
        updateAccess()
        guard access == .granted else {
            if !people.isEmpty { people = [] }
            return
        }
        loadCount += 1
        let thisLoad = loadCount
        isLoading = true
        let result = await Task.detached(priority: .userInitiated) { ContactsStore.readAll() }.value
        // A newer read started while this one was working; let that one win.
        guard thisLoad == loadCount else { return }
        switch result {
        case .success(let found):
            if people != found { people = found }
            if problem != nil { problem = nil }
        case .failure(let error):
            problem = "Couldn't read your contacts. \(error.localizedDescription)"
        }
        if let id = selectedID, !people.contains(where: { $0.id == id }) { selectedID = nil }
        isLoading = false
    }

    nonisolated private static func readAll() -> Result<[ContactPerson], Error> {
        let reader = CNContactStore()
        var keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
        keys += [
            CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey,
            CNContactOrganizationNameKey, CNContactJobTitleKey, CNContactTypeKey, CNContactPhoneNumbersKey,
            CNContactEmailAddressesKey, CNContactPostalAddressesKey, CNContactBirthdayKey, CNContactThumbnailImageDataKey
        ] as [CNKeyDescriptor]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.unifyResults = true
        let familyFirst = CNContactsUserDefaults.shared().sortOrder == .familyName
        var found: [ContactPerson] = []
        do {
            try reader.enumerateContacts(with: request) { contact, _ in
                if let person = ContactsStore.copy(contact, familyFirst: familyFirst) {
                    found.append(person)
                }
            }
        } catch {
            return .failure(error)
        }
        found.sort { $0.sortName.localizedCaseInsensitiveCompare($1.sortName) == .orderedAscending }
        return .success(found)
    }

    nonisolated private static func copy(_ contact: CNContact, familyFirst: Bool) -> ContactPerson? {
        let isCompany = contact.contactType == .organization
        let phones = contact.phoneNumbers.enumerated().map { index, item in
            PersonDetail(id: "phone\(index)",
                         label: item.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) } ?? "phone",
                         value: item.value.stringValue)
        }
        let emails = contact.emailAddresses.enumerated().map { index, item in
            PersonDetail(id: "email\(index)",
                         label: item.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? "email",
                         value: item.value as String)
        }
        let addresses = contact.postalAddresses.enumerated().map { index, item in
            let text = CNPostalAddressFormatter.string(from: item.value, style: .mailingAddress)
                .split(separator: "\n").joined(separator: ", ")
            return PersonDetail(id: "address\(index)",
                                label: item.label.map { CNLabeledValue<CNPostalAddress>.localizedString(forLabel: $0) } ?? "address",
                                value: text)
        }

        var name = CNContactFormatter.string(from: contact, style: .fullName) ?? ""
        if name.isEmpty { name = contact.organizationName }
        if name.isEmpty { name = emails.first?.value ?? phones.first?.value ?? "" }
        // A card with nothing on it isn't worth a row.
        guard !name.isEmpty else { return nil }

        var sortName = name
        if !isCompany {
            let parts = familyFirst ? [contact.familyName, contact.givenName] : [contact.givenName, contact.familyName]
            let joined = parts.filter { !$0.isEmpty }.joined(separator: " ")
            if !joined.isEmpty { sortName = joined }
        }

        let search = ([name, contact.nickname, contact.organizationName, contact.jobTitle]
                      + emails.map { $0.value } + phones.map { $0.value })
            .joined(separator: " ").lowercased()
        let digits = phones.map { $0.value.filter { $0.isASCII && $0.isNumber } }.joined(separator: " ")

        return ContactPerson(
            id: contact.identifier,
            name: name,
            sortName: sortName,
            givenName: contact.givenName,
            familyName: contact.familyName,
            nickname: contact.nickname,
            organization: contact.organizationName,
            jobTitle: contact.jobTitle,
            isCompany: isCompany,
            phones: phones,
            emails: emails,
            addresses: addresses,
            birthday: contact.birthday,
            imageData: contact.thumbnailImageData,
            searchText: search,
            phoneDigits: digits
        )
    }

    // MARK: Looking things up

    func person(_ id: String?) -> ContactPerson? {
        guard let id else { return nil }
        return people.first { $0.id == id }
    }

    var selected: ContactPerson? { person(selectedID) }

    func isFavourite(_ person: ContactPerson) -> Bool {
        favourites.contains(person.id)
    }

    func toggleFavourite(_ person: ContactPerson) {
        if let index = favourites.firstIndex(of: person.id) {
            favourites.remove(at: index)
        } else {
            favourites.append(person.id)
        }
    }

    /// Starred people, in the order you starred them.
    var favouritePeople: [ContactPerson] {
        let byID = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return favourites.compactMap { byID[$0] }
    }

    /// Everyone whose name, nickname, company, job, email or number contains every word typed.
    func matches(_ query: String) -> [ContactPerson] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return people }
        return people.filter { person in
            words.allSatisfy { word in
                if person.searchText.contains(word) { return true }
                // Numbers match however they're spaced: "0412345" finds "0412 345 678".
                let digits = word.filter { $0.isASCII && $0.isNumber }
                return digits.count >= 3 && digits.count == word.count
                    && person.phoneDigits.split(separator: " ").contains { $0.contains(digits) }
            }
        }
    }

    /// Birthdays from today up to `days` days ahead, soonest first.
    func upcomingBirthdays(within days: Int, from now: Date = Date()) -> [UpcomingBirthday] {
        let today = Day.start(now)
        var found: [UpcomingBirthday] = []
        for person in people {
            guard let next = person.nextBirthday(from: now) else { continue }
            let away = Day.daysBetween(today, next)
            guard away >= 0, away <= days else { continue }
            found.append(UpcomingBirthday(person: person, date: next, daysAway: away, turning: person.turning(from: now)))
        }
        return found.sorted {
            if $0.daysAway != $1.daysAway { return $0.daysAway < $1.daysAway }
            return $0.person.sortName.localizedCaseInsensitiveCompare($1.person.sortName) == .orderedAscending
        }
    }

    /// People whose birthday is today.
    var birthdaysToday: [ContactPerson] {
        upcomingBirthdays(within: 0).map { $0.person }
    }

    /// The line on Home's Contacts tile.
    var homeDetail: String {
        guard access == .granted else { return "People and birthdays" }
        if let first = birthdaysToday.first { return "\(first.givenName.isEmpty ? first.name : first.givenName)'s birthday today" }
        if let next = upcomingBirthdays(within: 7).first {
            return "\(next.person.givenName.isEmpty ? next.person.name : next.person.givenName)'s birthday \(Day.relativePhrase(next.date))"
        }
        return people.isEmpty ? "People and birthdays" : "\(people.count) people"
    }

    // MARK: Getting in touch

    /// A number Messages, FaceTime and the phone understand: digits, with the + kept.
    static func dialable(_ phone: String) -> String {
        let digits = phone.filter { $0.isASCII && $0.isNumber }
        return phone.trimmingCharacters(in: .whitespaces).hasPrefix("+") ? "+" + digits : digits
    }

    /// WhatsApp wants the full international number with no +. A local Australian number
    /// ("0412 …") gets 61 in place of its 0.
    static func whatsAppNumber(_ phone: String) -> String {
        let digits = phone.filter { $0.isASCII && $0.isNumber }
        if phone.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return digits }
        if digits.hasPrefix("0"), Locale.current.region?.identifier == "AU" { return "61" + digits.dropFirst() }
        return digits
    }

    func message(_ handle: String) {
        if handle.contains("@") {
            open("imessage:\(handle)")
        } else {
            open("sms:\(Self.dialable(handle))")
        }
    }

    /// Rings through the iPhone (or FaceTime audio), the way Contacts does.
    func call(_ phone: String) {
        open("tel:\(Self.dialable(phone))")
    }

    func faceTime(_ handle: String) {
        open("facetime:\(handle.contains("@") ? handle : Self.dialable(handle))")
    }

    func email(_ address: String) {
        open("mailto:\(address)")
    }

    func whatsApp(_ phone: String) {
        open("whatsapp://send?phone=\(Self.whatsAppNumber(phone))")
    }

    func directions(_ address: String) {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let query = address.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        if let url = URL(string: "maps://?q=\(query)") { NSWorkspace.shared.open(url) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Opens this person's card in the Contacts app.
    func showInContacts(_ person: ContactPerson) {
        let encoded = person.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? person.id
        if let url = URL(string: "addressbook://\(person.id)") ?? URL(string: "addressbook://\(encoded)"),
           NSWorkspace.shared.open(url) {
            return
        }
        openApp()
    }

    private func open(_ text: String) {
        let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        if let url = URL(string: encoded) { NSWorkspace.shared.open(url) }
    }

    // MARK: Joey

    /// Joey's `contacts` tool: find a person's numbers, emails and birthday, or list birthdays coming up.
    func runForJoey(action: String, query: String, days: Int?) async -> String {
        guard joeyMayUse else {
            return "The user hasn't let Joey use Contacts. They can allow it at the bottom of the Contacts screen."
        }
        updateAccess()
        guard access == .granted else {
            return "Contacts isn't connected in Life Dashboard yet. The user can connect it on the Contacts screen."
        }
        if people.isEmpty { await load() }

        if action == "birthdays" {
            let window = min(366, max(0, days ?? 30))
            let list = upcomingBirthdays(within: window)
            guard !list.isEmpty else { return "No birthdays in Contacts in the next \(window) days." }
            return list.prefix(25).map { item in
                let age = item.turning.map { ", turning \($0)" } ?? ""
                return "- \(item.person.name): \(item.whenText) (\(item.date.formatted(.dateTime.day().month(.wide))))\(age)"
            }.joined(separator: "\n")
        }

        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return "Say who to look for." }
        let found = matches(wanted)
        guard !found.isEmpty else { return "No one in Contacts matches \u{201C}\(wanted)\u{201D}." }
        var lines: [String] = []
        for person in found.prefix(5) {
            var text = person.name
            if !person.nickname.isEmpty { text += " (\(person.nickname))" }
            let work = [person.jobTitle, person.isCompany ? "" : person.organization].filter { !$0.isEmpty }.joined(separator: ", ")
            if !work.isEmpty { text += "\n  Work: \(work)" }
            for phone in person.phones { text += "\n  \(phone.label): \(phone.value)" }
            for email in person.emails { text += "\n  \(email.label): \(email.value)" }
            if !person.birthdayText.isEmpty { text += "\n  Birthday: \(person.birthdayText)" }
            lines.append(text)
        }
        if found.count > 5 { lines.append("…and \(found.count - 5) more. Ask with more of the name to narrow it down.") }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Screen

struct ContactsView: View {
    @ObservedObject private var service = ContactsStore.shared
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Contacts", subtitle: subtitle) {
                    if service.access == .granted {
                        TextField("Search people", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .focused($searchFocused)
                            .onSubmit {
                                // Return shows the first match.
                                if let first = rows.first { service.selectedID = first.id }
                            }
                        Button {
                            service.refresh()
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .disabled(service.isLoading)
                    }
                    Button("Open Contacts") { service.openApp() }
                }

                if let problem = service.problem {
                    Surface {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warn)
                    }
                }

                switch service.access {
                case .notAsked:
                    connectCard
                case .denied:
                    deniedCard
                case .granted:
                    HStack(alignment: .top, spacing: Theme.gap) {
                        peoplePanel
                            .frame(width: 320)
                        VStack(spacing: Theme.gap) {
                            personPanel
                            birthdaysPanel
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Show birthdays coming up on the Today screen", isOn: $service.showBirthdaysOnToday)
                        Toggle("Let Joey look people up and see birthdays when you ask \(JoeyWords.him)", isOn: $service.joeyMayUse)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Text("Tip: ⌘K and someone's name, from anywhere, to see them, or ⌘K on their row to message or call. Calls go through your iPhone or FaceTime. To add or change people, use Contacts; changes show up here straight away.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .task {
            await service.load()
            if service.wantsSearch { focusSearch() }
        }
        .onChange(of: service.wantsSearch) { _, wants in
            if wants { focusSearch() }
        }
    }

    private func focusSearch() {
        service.wantsSearch = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            searchFocused = true
        }
    }

    private var subtitle: String {
        switch service.access {
        case .notAsked: return "Everyone in Apple Contacts, and whose birthday is coming up."
        case .denied: return "Contacts access is off."
        case .granted:
            if service.isLoading && service.people.isEmpty { return "Reading your contacts…" }
            let count = service.people.count
            let soon = service.upcomingBirthdays(within: 30).count
            let people = "\(count) \(count == 1 ? "person" : "people")"
            if soon == 0 { return people }
            return "\(people), \(soon) birthday\(soon == 1 ? "" : "s") in the next 30 days"
        }
    }

    // MARK: Not connected

    private var connectCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "person.crop.circle.fill", color: Theme.seriesA, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect Contacts")
                        .font(.headline)
                    Text("Search everyone in your Contacts, message, call, FaceTime or email them in one click, and see whose birthday is coming up, here and on the Today screen. Life Dashboard only reads your contacts; it never changes them, and they stay on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Connect Contacts") {
                        Task { await service.requestAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var deniedCard: some View {
        Surface(padding: 22) {
            HStack(alignment: .top, spacing: 16) {
                SymbolBadge(symbol: "lock.fill", color: Theme.warn, size: 46)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Contacts access is off")
                        .font(.headline)
                    Text("Allow Life Dashboard in System Settings, under Privacy & Security, Contacts. Then come back here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open System Settings") { service.openPrivacySettings() }
                            .buttonStyle(.borderedProminent)
                        Button("Check again") { service.refresh() }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: People

    private var rows: [ContactPerson] {
        service.matches(search)
    }

    private struct LetterGroup: Identifiable {
        var id: String
        var people: [ContactPerson]
    }

    /// Everyone by first letter, the way the Contacts app files them.
    private var groups: [LetterGroup] {
        var order: [String] = []
        var byLetter: [String: [ContactPerson]] = [:]
        for person in rows {
            let letter = person.letter
            if byLetter[letter] == nil { order.append(letter) }
            byLetter[letter, default: []].append(person)
        }
        // "#" goes last, as in Contacts.
        order.sort { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a.localizedCompare(b) == .orderedAscending
        }
        return order.map { LetterGroup(id: $0, people: byLetter[$0] ?? []) }
    }

    private var peoplePanel: some View {
        Panel(search.isEmpty ? "People" : "Matches") {
            Text("\(rows.count)")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } content: {
            if service.isLoading && service.people.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            } else if service.people.isEmpty {
                EmptyHint(symbol: "person.2", title: "No contacts yet",
                          message: "People you add in the Contacts app (or on your iPhone, through iCloud) show up here.")
            } else if rows.isEmpty {
                EmptyHint(symbol: "magnifyingglass", title: "No one matches",
                          message: "Try part of a name, a company, an email or a number.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if search.isEmpty && !service.favouritePeople.isEmpty {
                            Section {
                                ForEach(service.favouritePeople) { person in
                                    personRow(person)
                                }
                            } header: {
                                sectionHeader("Favourites", symbol: "star.fill")
                            }
                        }
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.people) { person in
                                    personRow(person)
                                }
                            } header: {
                                sectionHeader(group.id, symbol: nil)
                            }
                        }
                    }
                }
                .frame(minHeight: 260, maxHeight: 640)
            }
        }
    }

    private func sectionHeader(_ title: String, symbol: String?) -> some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption2)
                    .foregroundStyle(Theme.ember)
            }
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 3)
        .background(Theme.panel)
    }

    private func personRow(_ person: ContactPerson) -> some View {
        let isSelected = service.selectedID == person.id
        return Button {
            service.selectedID = person.id
        } label: {
            HStack(spacing: 10) {
                ContactAvatar(person: person, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name)
                        .lineLimit(1)
                    if !person.subtitle.isEmpty {
                        Text(person.subtitle)
                            .font(.caption)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.8) : .secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if service.isFavourite(person) {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white : Theme.ember)
                }
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: person) }
    }

    @ViewBuilder
    private func menu(for person: ContactPerson) -> some View {
        if let phone = person.phones.first {
            Button("Message \(phone.value)") { service.message(phone.value) }
            Button("Call \(phone.value)") { service.call(phone.value) }
            Button("WhatsApp") { service.whatsApp(phone.value) }
        } else if let email = person.emails.first {
            Button("Message \(email.value)") { service.message(email.value) }
        }
        if let email = person.emails.first {
            Button("Email \(email.value)") { service.email(email.value) }
        }
        Divider()
        if let phone = person.phones.first {
            Button("Copy number") { service.copy(phone.value) }
        }
        if let email = person.emails.first {
            Button("Copy email") { service.copy(email.value) }
        }
        Divider()
        Button(service.isFavourite(person) ? "Remove from Favourites" : "Add to Favourites") {
            service.toggleFavourite(person)
        }
        if !MessagesStore.shared.contains(contactID: person.id), !person.phones.isEmpty || !person.emails.isEmpty {
            Button("Add to the Messages screen") {
                MessagesStore.shared.add(MessagesStore.friend(from: person))
            }
        }
        Button("Show in Contacts") { service.showInContacts(person) }
    }

    // MARK: One person

    @ViewBuilder
    private var personPanel: some View {
        if let person = service.selected {
            ContactCard(person: person)
        } else {
            Surface(padding: 22) {
                EmptyHint(symbol: "person.crop.circle", title: "Pick someone",
                          message: "Search or pick a person on the left to see their numbers, emails, address and birthday, and get in touch in one click.")
                    .padding(.vertical, 30)
            }
        }
    }

    // MARK: Birthdays

    private var birthdaysPanel: some View {
        let upcoming = service.upcomingBirthdays(within: 30)
        return Panel("Birthdays coming up") {
            Text("Next 30 days")
                .font(.callout)
                .foregroundStyle(.secondary)
        } content: {
            if upcoming.isEmpty {
                EmptyHint(symbol: "gift", title: "No birthdays in the next 30 days",
                          message: "Birthdays come from the Birthday field on each card in Contacts.")
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(upcoming) { item in
                        BirthdayRow(item: item) {
                            service.selectedID = item.person.id
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Pieces

/// Someone's photo from Contacts, or their initials in their own colour.
struct ContactAvatar: View {
    var person: ContactPerson
    var size: CGFloat

    var body: some View {
        Group {
            if let data = person.imageData, let image = NSImage(data: data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [person.tint.opacity(0.75), person.tint],
                                   startPoint: .top, endPoint: .bottom)
                    if person.isCompany {
                        Image(systemName: "building.2.fill")
                            .font(.system(size: size * 0.4, weight: .semibold))
                            .foregroundStyle(Color.white)
                    } else {
                        Text(person.initials)
                            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.white)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// One birthday: who, when and how old they're turning. Today's get a gift and a Message button.
struct BirthdayRow: View {
    var item: UpcomingBirthday
    var open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    ContactAvatar(person: item.person, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.person.name)
                            .lineLimit(1)
                        Text(item.whatText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 1) {
                        HStack(spacing: 4) {
                            if item.isToday {
                                Image(systemName: "gift.fill")
                                    .foregroundStyle(Theme.ember)
                            }
                            Text(item.whenText)
                                .font(.callout.weight(item.daysAway <= 1 ? .semibold : .regular))
                                .foregroundStyle(item.isToday ? Theme.ember : .primary)
                        }
                        if item.daysAway > 1 {
                            Text("in \(item.daysAway) days")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.isToday, let handle = item.person.phones.first?.value ?? item.person.emails.first?.value {
                Button {
                    ContactsStore.shared.message(handle)
                } label: {
                    Image(systemName: "message.fill")
                }
                .buttonStyle(.borderless)
                .help("Wish \(item.person.givenName.isEmpty ? item.person.name : item.person.givenName) a happy birthday in Messages")
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(item.isToday ? Theme.ember.opacity(0.1) : .clear)
        )
    }
}

/// The right-hand card: a big photo, one-click ways to get in touch, and everything on their card.
private struct ContactCard: View {
    var person: ContactPerson
    @ObservedObject private var service = ContactsStore.shared
    @State private var copied: String? = nil

    var body: some View {
        Surface(padding: 22) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 16) {
                    ContactAvatar(person: person, size: 72)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(person.name)
                            .font(.display(26))
                            .lineLimit(2)
                        if !workLine.isEmpty {
                            Text(workLine)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if !person.nickname.isEmpty {
                            Text("\u{201C}\(person.nickname)\u{201D}")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        service.toggleFavourite(person)
                    } label: {
                        Image(systemName: service.isFavourite(person) ? "star.fill" : "star")
                            .font(.system(size: 18))
                            .foregroundStyle(service.isFavourite(person) ? Theme.ember : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(service.isFavourite(person) ? "Remove from Favourites" : "Add to Favourites")
                    .accessibilityLabel(service.isFavourite(person) ? "Remove from Favourites" : "Add to Favourites")
                }

                HStack(spacing: 10) {
                    ContactActionButton(title: "Message", symbol: "message.fill", color: Theme.good, enabled: messageHandle != nil) {
                        if let handle = messageHandle { service.message(handle) }
                    }
                    ContactActionButton(title: "Call", symbol: "phone.fill", color: Theme.good, enabled: firstPhone != nil) {
                        if let phone = firstPhone { service.call(phone) }
                    }
                    ContactActionButton(title: "FaceTime", symbol: "video.fill", color: Theme.seriesA, enabled: messageHandle != nil) {
                        if let handle = messageHandle { service.faceTime(handle) }
                    }
                    ContactActionButton(title: "Mail", symbol: "envelope.fill", color: Theme.seriesA, enabled: firstEmail != nil) {
                        if let email = firstEmail { service.email(email) }
                    }
                    ContactActionButton(title: "WhatsApp", symbol: "bubble.left.and.bubble.right.fill", color: Theme.good, enabled: firstPhone != nil) {
                        if let phone = firstPhone { service.whatsApp(phone) }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(person.phones) { phone in
                        detailRow(phone) {
                            smallButton("message", "Message") { service.message(phone.value) }
                            smallButton("phone", "Call") { service.call(phone.value) }
                        }
                    }
                    ForEach(person.emails) { email in
                        detailRow(email) {
                            smallButton("envelope", "Email") { service.email(email.value) }
                        }
                    }
                    if !person.birthdayText.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("birthday")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(birthdayLine)
                        }
                    }
                    ForEach(person.addresses) { address in
                        detailRow(address) {
                            smallButton("map", "Directions in Maps") { service.directions(address.value) }
                        }
                    }
                    if person.phones.isEmpty && person.emails.isEmpty && person.addresses.isEmpty && person.birthdayText.isEmpty {
                        Text("Nothing else on this card yet.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack {
                    Button("Show in Contacts") { service.showInContacts(person) }
                    Spacer()
                    if let copied {
                        Label("Copied \(copied)", systemImage: "checkmark")
                            .font(.callout)
                            .foregroundStyle(Theme.good)
                            .transition(.opacity)
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: copied)
        .id(person.id)
    }

    private var workLine: String {
        if person.isCompany { return person.jobTitle }
        return [person.jobTitle, person.organization].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var firstPhone: String? { person.phones.first?.value }
    private var firstEmail: String? { person.emails.first?.value }
    private var messageHandle: String? { firstPhone ?? firstEmail }

    /// "14 March 1994 · turns 33 on Friday".
    private var birthdayLine: String {
        let line = person.birthdayText
        guard let next = person.nextBirthday() else { return line }
        let away = Day.daysBetween(Date(), next)
        let when: String
        switch away {
        case 0: when = "today"
        case 1: when = "tomorrow"
        case 2...6: when = "on " + Day.relativePhrase(next)
        default: when = "in \(away) days"
        }
        if let age = person.turning() { return line + " · turns \(age) " + when }
        if away <= 30 { return line + " · " + when }
        return line
    }

    /// A label above a value; click the value to copy it, with buttons for what you can do with it.
    private func detailRow<Buttons: View>(_ detail: PersonDetail, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    service.copy(detail.value)
                    copied = detail.value.count > 30 ? detail.label : detail.value
                    let now = copied
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        if copied == now { copied = nil }
                    }
                } label: {
                    Text(detail.value)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .help("Click to copy")
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                buttons()
            }
        }
    }

    private func smallButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A round button with a word under it, like the row at the top of a card in Contacts.
private struct ContactActionButton: View {
    var title: String
    var symbol: String
    var color: Color
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(enabled ? color : Color.secondary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill((enabled ? color : Color.secondary).opacity(0.14)))
                Text(title)
                    .font(.caption)
                    .foregroundStyle(enabled ? Color.primary : Color.secondary)
            }
            .frame(minWidth: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }
}

// MARK: - Today

/// Birthdays in the next two weeks, on the Today screen. Hidden when there are none, when
/// Contacts isn't connected, or when it's switched off on the Contacts screen.
struct TodayBirthdaysPanel: View {
    @ObservedObject private var service = ContactsStore.shared
    @EnvironmentObject var router: Router

    var body: some View {
        let upcoming = service.access == .granted && service.showBirthdaysOnToday
            ? service.upcomingBirthdays(within: 14) : []
        if !upcoming.isEmpty {
            Panel("Birthdays") {
                Button("Open Contacts") { router.pane = .contacts }
                    .buttonStyle(.link)
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(upcoming.prefix(4)) { item in
                        BirthdayRow(item: item) {
                            service.show(item.person.id)
                        }
                    }
                    if upcoming.count > 4 {
                        Text("and \(upcoming.count - 4) more in the next two weeks")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
            }
        }
    }
}
