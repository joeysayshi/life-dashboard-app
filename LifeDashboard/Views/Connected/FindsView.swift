import SwiftUI
import MapKit
import Combine

/// Finds: things saved from TikTok (apps, products, places, recipes) with a link to the real
/// thing. Filled by the Claude skill from any chat and by TikTok links shared through Flick.
struct FindsView: View {
    @ObservedObject private var finds = Finds.shared
    @State private var filter: TikTokFind.Category?
    @State private var search = ""
    @State private var showDone = false
    @AppStorage(Finds.onKey) private var isOn = false
    @AppStorage(Finds.fromFlickKey) private var fromFlick = true
    @State private var copied = false
    @State private var selected: TikTokFind?
    private let pulse = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var shown: [TikTokFind] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return finds.all
            .filter { showDone || !$0.done }
            .filter { filter == nil || $0.category == filter }
            .filter { needle.isEmpty || $0.name.lowercased().contains(needle)
                || ($0.summary ?? "").lowercased().contains(needle)
                || ($0.creator ?? "").lowercased().contains(needle) }
    }

    private var subtitle: String {
        let open = finds.all.filter { !$0.done }
        if open.isEmpty { return "Apps, products, places and recipes you saved from TikTok." }
        let parts = TikTokFind.Category.allCases.compactMap { category -> String? in
            let n = open.filter { $0.category == category }.count
            return n == 0 ? nil : "\(n) \(category.title.lowercased())"
        }
        return "\(open.count) to try: " + parts.joined(separator: ", ") + "."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("Finds", subtitle: subtitle) {
                    HStack(spacing: 10) {
                        Picker("Show", selection: $filter) {
                            Text("All").tag(TikTokFind.Category?.none)
                            ForEach(TikTokFind.Category.allCases) { category in
                                Text(category.title).tag(TikTokFind.Category?.some(category))
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        TextField("Filter", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 160)
                        Button {
                            Task { await finds.refresh() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Check for new finds")
                        .disabled(!isOn || finds.isRefreshing)
                    }
                }

                if let problem = finds.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Theme.warn)
                }

                if !isOn {
                    connectPanel
                }

                ForEach(finds.lookingUp, id: \.self) { link in
                    Surface(padding: 14) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Finding what's in \(link)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                if shown.isEmpty && finds.lookingUp.isEmpty {
                    Surface {
                        EmptyHint(symbol: "sparkles.rectangle.stack",
                                  title: finds.all.isEmpty ? "No finds yet" : "Nothing matches",
                                  message: finds.all.isEmpty
                                    ? "Paste a TikTok link into Claude and say \"save this\", or share a TikTok to Life Dashboard on your iPhone."
                                    : "Try another filter, or show the ones you've done.")
                    }
                }

                // Each kind under its own subheading (Apps, Products, Places, Recipes, Other).
                ForEach(TikTokFind.Category.allCases) { category in
                    let group = shown.filter { $0.category == category }
                    if !group.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                SymbolBadge(symbol: category.symbol, color: FindFacts.color(category), size: 24)
                                Text(category.title)
                                    .font(.title3.weight(.semibold))
                                Text("\(group.count)")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.gap, alignment: .top)],
                                      alignment: .leading, spacing: Theme.gap) {
                                ForEach(group) { find in
                                    FindCard(find: find) { selected = find }
                                }
                            }
                        }
                    }
                }

                if isOn {
                    settingsPanel
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .sheet(item: $selected) { find in
            FindDetailSheet(start: find)
        }
        .task { await finds.refresh() }
        .onReceive(pulse) { _ in Task { await finds.refresh() } }
        .onChange(of: isOn) { _, on in if on { Task { await finds.refresh() } } }
    }

    private var connectPanel: some View {
        Panel("Connect") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Finds are kept in your Supabase table, so the Claude skill can save them from any chat and this Mac can show them. Turning this on lets Life Dashboard talk to Supabase, and read a TikTok's caption when one is shared from your iPhone.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Turn on Finds", isOn: $isOn)
                connectionCodeRow
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var settingsPanel: some View {
        Panel("Where these come from") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Three ways in: tell Claude \"save this\" with a TikTok link, share a TikTok to Life Dashboard on your iPhone (home Wi-Fi), or text it to Joey's number from anywhere (TikTok, Share, Messages). This Mac reads the caption and TikTok's transcript, then Joey finds the real thing: recipes come with ingredients and method, places with a map. Places are looked up in Apple Maps by name only. Your Mac's key never leaves it; Supabase only knows its connection code.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Turn on Finds", isOn: $isOn)
                Toggle("Look up TikTok links shared from my iPhone through Flick", isOn: $fromFlick)
                Toggle("Show finds I've marked done", isOn: $showDone)
                connectionCodeRow
                if let last = finds.lastRefresh {
                    Text("Checked \(last.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var connectionCodeRow: some View {
        HStack(spacing: 10) {
            Text("Connection code")
                .font(.callout)
            Text(String(finds.connectionCode.prefix(12)) + "…")
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(finds.connectionCode, forType: .string)
                copied = true
            }
            .help("Paste this into Claude with \"link my Mac to Finds\". It's a fingerprint, not a password.")
        }
    }
}

private struct FindCard: View {
    let find: TikTokFind
    var onOpen: () -> Void
    @ObservedObject private var finds = Finds.shared

    private var color: Color {
        switch find.category {
        case .app: return Theme.seriesA
        case .product: return Theme.ember
        case .place: return Theme.good
        case .recipe: return Theme.seriesB
        case .other: return .secondary
        }
    }

    var body: some View {
        Surface(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    SymbolBadge(symbol: find.category.symbol, color: color, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(find.name)
                            .font(.headline)
                            .lineLimit(2)
                            .strikethrough(find.done)
                        HStack(spacing: 5) {
                            Circle().fill(color).frame(width: 7, height: 7)
                            Text(find.price.map { "\(find.category.single) · \($0)" } ?? find.category.single)
                        }
                        .font(.caption)
                        Text(detailLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        finds.setDone(find, !find.done)
                    } label: {
                        Image(systemName: find.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(find.done ? Theme.good : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(find.done ? "Mark as not done" : "Mark as done")
                }
                if let summary = find.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if find.category == .place {
                    PlaceMap(find: find, height: 120)
                    if let line = FindFacts.placeLine(find) {
                        Label(line, systemImage: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else if find.category == .recipe, let line = FindFacts.recipeLine(find) {
                    Label(line, systemImage: "list.bullet.clipboard")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button(find.category == .recipe ? "Recipe" : "Details") { onOpen() }
                    if let url = find.linkURL {
                        Button("Open") { NSWorkspace.shared.open(url) }
                            .help(url.absoluteString)
                    }
                    if let url = find.tiktokLink {
                        Button("Watch TikTok") { NSWorkspace.shared.open(url) }
                    }
                }
                .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .contextMenu {
            Button("Show details") { onOpen() }
            if let link = find.link { Button("Copy link") { copy(link) } }
            Button("Copy TikTok link") { copy(find.tiktokURL) }
            Divider()
            Button(find.done ? "Mark as not done" : "Mark as done") { finds.setDone(find, !find.done) }
            Button("Delete") { finds.remove(find) }
        }
    }

    private var detailLine: String {
        var parts = ["Saved \(Day.relativePhrase(find.createdAt))"]
        if let creator = find.creator, !creator.isEmpty { parts.append("@\(creator)") }
        parts.append(FindFacts.sourceLabel(find))
        return parts.joined(separator: " · ")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Small facts shared by the card and the detail panel

enum FindFacts {
    static func color(_ category: TikTokFind.Category) -> Color {
        switch category {
        case .app: return Theme.seriesA
        case .product: return Theme.ember
        case .place: return Theme.good
        case .recipe: return Theme.seriesB
        case .other: return .secondary
        }
    }

    static func sourceLabel(_ find: TikTokFind) -> String {
        switch find.source {
        case "iphone": return "from iPhone"
        case "text": return "by text"
        default: return "from Claude"
        }
    }

    static func recipeLine(_ find: TikTokFind) -> String? {
        guard let details = find.details else { return nil }
        var parts: [String] = []
        if let count = details.ingredients?.count, count > 0 { parts.append("\(count) ingredients") }
        if let count = details.method?.count, count > 0 { parts.append("\(count) steps") }
        if let time = details.time, !time.isEmpty { parts.append(time) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @MainActor
    static func placeLine(_ find: TikTokFind) -> String? {
        var parts: [String] = []
        if let suburb = find.details?.suburb, !suburb.isEmpty { parts.append(suburb) }
        else if let address = find.details?.address, !address.isEmpty { parts.append(address) }
        if let distance = PlaceLocator.shared.distanceFromHome(find) { parts.append(distance) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func recipeText(_ find: TikTokFind) -> String {
        var lines = [find.name]
        let facts = [find.details?.servings.map { "Serves \($0)" }, find.details?.time].compactMap { $0 }
        if !facts.isEmpty { lines.append(facts.joined(separator: " · ")) }
        if let ingredients = find.details?.ingredients, !ingredients.isEmpty {
            lines.append("")
            lines.append("Ingredients")
            lines += ingredients.map { "• \($0)" }
        }
        if let method = find.details?.method, !method.isEmpty {
            lines.append("")
            lines.append("Method")
            lines += method.enumerated().map { "\($0.offset + 1). \($0.element)" }
        }
        lines.append("")
        lines.append("From TikTok: \(find.tiktokURL)")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Map for a place

/// A small map of a place, found by its name and address in Apple Maps.
private struct PlaceMap: View {
    let find: TikTokFind
    var height: CGFloat
    var interactive = false
    @ObservedObject private var locator = PlaceLocator.shared

    var body: some View {
        ZStack {
            if let coordinate = locator.coordinate(for: find) {
                Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800)),
                    interactionModes: interactive ? .all : []) {
                    Marker(find.name, systemImage: "mappin", coordinate: coordinate)
                        .tint(Theme.good)
                }
            } else {
                Rectangle()
                    .fill(Theme.track.opacity(0.5))
                    .overlay {
                        if locator.missing.contains(find.key) {
                            Label("Not found on the map", systemImage: "map")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.hairline))
        .task(id: find.key) { await locator.locate(find) }
    }
}

// MARK: - Detail panel

/// Everything about one find: a recipe's ingredients and method, a place's map and directions,
/// or an app's or product's tips, with its link and the TikTok.
private struct FindDetailSheet: View {
    let start: TikTokFind
    @ObservedObject private var finds = Finds.shared
    @ObservedObject private var locator = PlaceLocator.shared
    @Environment(\.dismiss) private var dismiss
    @State private var have: Set<Int> = []
    @State private var stepsDone: Set<Int> = []
    @State private var note = ""

    /// The latest copy (done can change while the panel is open).
    private var find: TikTokFind { finds.all.first { $0.key == start.key } ?? start }

    private var color: Color {
        switch find.category {
        case .app: return Theme.seriesA
        case .product: return Theme.ember
        case .place: return Theme.good
        case .recipe: return Theme.seriesB
        case .other: return .secondary
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let summary = find.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    switch find.category {
                    case .recipe: recipe
                    case .place: place
                    default: tips
                    }
                    if !note.isEmpty {
                        Label(note, systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.good)
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 640, height: 720)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            SymbolBadge(symbol: find.category.symbol, color: color, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(find.name)
                    .font(.display(24))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close")
        }
        .padding(22)
    }

    private var subtitle: String {
        var parts = [find.category.single]
        if let price = find.price, !price.isEmpty { parts.append(price) }
        if let creator = find.creator, !creator.isEmpty { parts.append("@\(creator)") }
        parts.append("Saved \(Day.relativePhrase(find.createdAt)) \(FindFacts.sourceLabel(find))")
        return parts.joined(separator: " · ")
    }

    // MARK: Recipe

    @ViewBuilder
    private var recipe: some View {
        let details = find.details
        let ingredients = details?.ingredients ?? []
        let method = details?.method ?? []
        HStack(spacing: 8) {
            if let servings = details?.servings, !servings.isEmpty { Chip(symbol: "person.2.fill", text: "Serves \(servings)") }
            if let time = details?.time, !time.isEmpty { Chip(symbol: "clock.fill", text: time) }
            if let fromVideo = details?.fromVideo {
                Chip(symbol: fromVideo ? "play.rectangle.fill" : "sparkles",
                     text: fromVideo ? "From the video" : "Completed by Joey")
                    .help(fromVideo ? "The caption or what's said in the video gave this recipe."
                                    : "The video didn't give everything, so Joey filled in the rest from the creator's recipe or a close standard one.")
            }
        }
        if ingredients.isEmpty && method.isEmpty {
            EmptyHint(symbol: "fork.knife", title: "No recipe details yet",
                      message: "Saved before recipes were read in full. Delete it and share the TikTok again to get the ingredients and method.")
        }
        if !ingredients.isEmpty {
            Panel("Ingredients", trailing: {
                Text("\(have.count) of \(ingredients.count) ticked")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ingredients.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 10) {
                            CheckCircle(isOn: have.contains(index), size: 18) { toggle(&have, index) }
                            Text(item)
                                .strikethrough(have.contains(index))
                                .foregroundStyle(have.contains(index) ? Color.secondary : Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(&have, index) }
                    }
                }
            }
        }
        if !method.isEmpty {
            Panel("Method", trailing: {
                Text(stepsDone.count == method.count ? "All done" : "Step \(min(stepsDone.count + 1, method.count)) of \(method.count)")
                    .font(.caption)
                    .foregroundStyle(stepsDone.count == method.count ? Theme.good : Color.secondary)
            }) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(method.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Button {
                                toggle(&stepsDone, index)
                            } label: {
                                ZStack {
                                    Circle().fill(stepsDone.contains(index) ? Theme.good : color.opacity(0.16))
                                    if stepsDone.contains(index) {
                                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                    } else {
                                        Text("\(index + 1)").font(.stat(12)).foregroundStyle(color)
                                    }
                                }
                                .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .help(stepsDone.contains(index) ? "Mark step as not done" : "Mark step as done")
                            Text(step)
                                .foregroundStyle(stepsDone.contains(index) ? Color.secondary : Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        if !ingredients.isEmpty || !method.isEmpty {
            HStack(spacing: 8) {
                Button {
                    Task {
                        let ok = await NotesService.shared.create(title: find.name, text: FindFacts.recipeText(find)
                            .components(separatedBy: "\n").dropFirst().joined(separator: "\n"))
                        note = ok ? "Saved to Notes." : (NotesService.shared.problem ?? "Couldn't save to Notes.")
                    }
                } label: {
                    Label("Save to Notes", systemImage: "note.text.badge.plus")
                }
                Button {
                    copy(FindFacts.recipeText(find))
                    note = "Recipe copied."
                } label: {
                    Label("Copy recipe", systemImage: "doc.on.doc")
                }
                if !ingredients.isEmpty {
                    Button {
                        let missing = ingredients.enumerated().filter { !have.contains($0.offset) }.map { "• \($0.element)" }
                        copy(missing.joined(separator: "\n"))
                        note = "Shopping list copied (\(missing.count) item\(missing.count == 1 ? "" : "s"))."
                    } label: {
                        Label("Copy shopping list", systemImage: "cart")
                    }
                    .help("The ingredients you haven't ticked")
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: Place

    @ViewBuilder
    private var place: some View {
        let details = find.details
        PlaceMap(find: find, height: 280, interactive: true)
        VStack(alignment: .leading, spacing: 8) {
            if let address = details?.address ?? details?.suburb, !address.isEmpty {
                Label(address, systemImage: "mappin.and.ellipse")
                    .textSelection(.enabled)
            }
            if let kind = details?.kind, !kind.isEmpty { Label(kind, systemImage: "tag") }
            if let hours = details?.hours, !hours.isEmpty { Label(hours, systemImage: "clock") }
            if let distance = locator.distanceFromHome(find) { Label(distance, systemImage: "house") }
        }
        .font(.callout)
        HStack(spacing: 8) {
            Button {
                locator.directions(to: find)
            } label: {
                Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
            }
            .buttonStyle(.borderedProminent)
            Button {
                locator.openInGoogleMaps(find)
            } label: {
                Label("Google Maps", systemImage: "map")
            }
            Button {
                copy(PlaceLocator.query(for: find))
                note = "Address copied."
            } label: {
                Label("Copy address", systemImage: "doc.on.doc")
            }
        }
        .controlSize(.small)
        tips
    }

    // MARK: Tips

    @ViewBuilder
    private var tips: some View {
        if let tips = find.details?.tips, !tips.isEmpty {
            Panel(find.category == .place ? "What to know" : "From the video") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(color).frame(width: 6, height: 6)
                            Text(tip).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if let url = find.linkURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(find.category == .recipe ? "Open recipe page" : "Open", systemImage: "arrow.up.right.square")
                }
                .help(url.absoluteString)
            }
            if let url = find.tiktokLink {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Watch TikTok", systemImage: "play.rectangle")
                }
            }
            Spacer()
            Button {
                finds.setDone(find, !find.done)
            } label: {
                Label(find.done ? "Done" : "Mark done", systemImage: find.done ? "checkmark.circle.fill" : "circle")
            }
            Button(role: .destructive) {
                finds.remove(find)
                dismiss()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func toggle(_ set: inout Set<Int>, _ index: Int) {
        if set.contains(index) { set.remove(index) } else { set.insert(index) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct Chip: View {
    var symbol: String
    var text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.track.opacity(0.6)))
    }
}
