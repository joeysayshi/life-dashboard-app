import SwiftUI

// More, laid out like "All screens" in full-screen Joey on the Mac (Views/Joey/JoeyScreens.swift,
// ScreenFolder): the same folders with the same names, icons and order, in the same cyan-on-navy
// tiles. Each folder holds the iPhone's screens for it; folders with nothing on the phone are left
// out. Tabs (Mission, Joey, Mac, Music) are in their folders too and switch to that tab.

/// One screen in a folder.
enum PhoneScreen: Hashable, Identifiable {
    case tab(Int)
    case hub(HubPage)
    case mine(UUID)
    case mail, findMy, camera, workComputer, connection, settings, journal

    var id: String {
        switch self {
        case .tab(let index): return "tab\(index)"
        case .hub(let page): return page.rawValue
        case .mine(let id): return id.uuidString
        case .mail: return "mail"
        case .findMy: return "findMy"
        case .camera: return "camera"
        case .workComputer: return "workComputer"
        case .connection: return "connection"
        case .settings: return "settings"
        case .journal: return "journal"
        }
    }

    @MainActor var title: String {
        switch self {
        case .tab(0): return "Today"
        case .tab(1): return Words.assistant
        case .tab(2): return Words.computer
        case .tab(_): return "Music"
        case .hub(let page): return page.info.title
        case .mine(let id): return MyPages.shared.pages.first { $0.id == id }?.title ?? "Page"
        case .mail: return "Mail"
        case .findMy: return "Find My"
        case .camera: return "Security Camera"
        case .workComputer: return "Work Computer"
        case .connection: return "Connection"
        case .settings: return "Settings"
        case .journal: return "Journal"
        }
    }

    @MainActor var blurb: String {
        switch self {
        case .tab(0): return "Mission Control, your list, habits and check-in"
        case .tab(1): return "Talk or type to \(Words.assistant)"
        case .tab(2): return "Control the \(Words.computer) from here"
        case .tab(_): return "What's playing on the \(Words.computer)"
        case .hub(let page): return page.info.subtitle
        case .mine(let id): return "\(MyPages.shared.pages.first { $0.id == id }?.blocks.count ?? 0) buttons"
        case .mail: return "Your inbox, read-only"
        case .findMy: return "Show this iPhone on the \(Words.computer)"
        case .camera: return "The \(Words.computer)'s camera, live"
        case .workComputer: return "Your work computer's browser"
        case .connection: return "How this iPhone reaches the \(Words.computer)"
        case .settings: return "Look, account, \(Words.assistant) and more"
        case .journal: return "Today's note and what you're grateful for"
        }
    }

    @MainActor var symbol: String {
        switch self {
        case .tab(0): return "sun.horizon.fill"
        case .tab(1): return "circle.hexagongrid.circle.fill"
        case .tab(2): return Words.isPC ? "pc" : "desktopcomputer"
        case .tab(_): return "music.note"
        case .hub(let page): return page.info.symbol
        case .mine(let id): return MyPages.shared.pages.first { $0.id == id }?.symbol ?? "square.grid.2x2"
        case .mail: return "envelope.fill"
        case .findMy: return "location.fill"
        case .camera: return "video.fill"
        case .workComputer: return "building.2.fill"
        case .connection: return "antenna.radiowaves.left.and.right"
        case .settings: return "gearshape.fill"
        case .journal: return "book.closed.fill"
        }
    }

    @MainActor @ViewBuilder var screen: some View {
        switch self {
        case .tab: EmptyView()
        case .hub(let page): page.screen
        case .mine(let id): MyPageScreen(pageID: id)
        case .mail: MailScreen()
        case .findMy: List { FindMySection() }.scrollContentBackground(.hidden).pageWash().navigationTitle("Find My")
        case .camera: CameraScreen()
        case .workComputer: WorkComputerScreen()
        case .connection: ConnectionSettings().scrollContentBackground(.hidden).pageWash().navigationTitle("Connection")
        case .settings: SettingsScreen()
        case .journal: JournalScreen()
        }
    }
}

/// A folder, as on the Mac.
struct PhoneFolder: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let screens: [PhoneScreen]

    /// The Mac's folders in the Mac's order, each with what the iPhone has for it.
    @MainActor static func all(hidden: Set<HubPage>, mine: [UUID], paired: Bool) -> [PhoneFolder] {
        func hub(_ pages: [HubPage]) -> [PhoneScreen] { pages.filter { !hidden.contains($0) }.map { .hub($0) } }
        let folders = [
            PhoneFolder(id: "day", title: "My Day", symbol: "sun.max.fill", screens: [.tab(0), .journal]),
            PhoneFolder(id: "people", title: "People & Messages", symbol: "bubble.left.and.bubble.right.fill",
                        screens: [.tab(1), .mail] + hub([.wingman, .translate])),
            PhoneFolder(id: "home", title: "Home & Devices", symbol: "homekit",
                        screens: hub([.googleHome, .tapIn]) + [.findMy] + hub([.printer, .sound, .trackpad]) + [.camera]),
            PhoneFolder(id: "create", title: "Create", symbol: "paintpalette.fill",
                        screens: hub([.flick]) + mine.map { .mine($0) }),
            PhoneFolder(id: "out", title: "Out & About", symbol: "map.fill", screens: hub([.weather, .parcels])),
            PhoneFolder(id: "mac", title: "This \(Words.computer)", symbol: Words.isPC ? "pc" : "desktopcomputer",
                        screens: [.tab(2), .tab(3)] + hub([.deck, .shortcuts]) + [.workComputer, .connection, .settings]),
        ]
        return folders.filter { !$0.screens.isEmpty }
    }
}

/// More: the folders.
struct MoreScreen: View {
    @EnvironmentObject var client: LinkClient
    @ObservedObject private var layout = HubLayout.shared
    @ObservedObject private var pages = MyPages.shared
    @ObservedObject private var look = AppLook.shared
    @State private var query = ""
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let folders = PhoneFolder.all(hidden: layout.hidden, mine: pages.pages.map(\.id), paired: client.isPaired)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("ALL SCREENS")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(HUD.cyan)
                        .padding(.top, 8)
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        results(folders)
                    } else {
                    if !client.isPaired {
                        NavigationLink {
                            PairingScreen()
                        } label: {
                            Label("Pair with your Mac", systemImage: "qrcode.viewfinder")
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 10).fill(HUD.navy.opacity(0.8)))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(HUD.cyan.opacity(0.35)))
                        }
                        .buttonStyle(PressScale())
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(folders) { folder in
                            NavigationLink {
                                FolderScreen(folder: folder)
                            } label: {
                                FolderTile(folder: folder)
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .pageWash()
            .searchable(text: $query, prompt: "Find a screen")
            .navigationTitle("More")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsScreen() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
        }
    }
}

extension MoreScreen {
    /// Every screen whose name or description matches, from all folders, one row each.
    @ViewBuilder
    fileprivate func results(_ folders: [PhoneFolder]) -> some View {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        var seen = Set<String>()
        let matches = folders.flatMap(\.screens).filter { screen in
            guard seen.insert(screen.id).inserted else { return false }
            return screen.title.lowercased().contains(words) || screen.blurb.lowercased().contains(words)
        }
        if matches.isEmpty {
            Hint(symbol: "magnifyingglass", title: "No screen called that", message: "Try another word, or ask Joey.")
                .padding(.top, 30)
        }
        ForEach(matches) { screen in
            if case .tab(let index) = screen {
                Button {
                    Haptics.tap()
                    query = ""
                    JoeyNav.shared.tab = index
                } label: { ScreenRow(screen: screen) }
                .buttonStyle(PressScale())
            } else {
                NavigationLink { screen.screen } label: { ScreenRow(screen: screen) }
                    .buttonStyle(PressScale())
            }
        }
    }
}

/// One search result: icon, name and what it's for.
private struct ScreenRow: View {
    let screen: PhoneScreen

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: screen.symbol)
                .font(.system(size: 18))
                .foregroundStyle(HUD.cyan)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(screen.title).font(.headline).foregroundStyle(.white)
                Text(screen.blurb).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(HUD.navy.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(HUD.cyan.opacity(0.3)))
        .contentShape(Rectangle())
    }
}

/// A folder tile, like the Mac's: icon and count, the name in capitals, a peek at what's inside.
private struct FolderTile: View {
    let folder: PhoneFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: folder.symbol).font(.system(size: 20))
                Spacer()
                Text("\(folder.screens.count)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .foregroundStyle(HUD.cyan)
            Text(folder.title.uppercased())
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(folder.screens.prefix(4)) { screen in
                    Image(systemName: screen.symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(HUD.cyan.opacity(0.8))
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 5).fill(HUD.cyan.opacity(0.08)))
                }
            }
            Text(folder.screens.map(\.title).joined(separator: " · "))
                .font(.system(size: 10, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(minHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(HUD.navy.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(HUD.cyan.opacity(0.3)))
        .contentShape(Rectangle())
    }
}

/// Inside a folder: a tile per screen (name and a line on what it's for), like the Mac's.
private struct FolderScreen: View {
    let folder: PhoneFolder
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: folder.symbol).foregroundStyle(HUD.cyan)
                    Text(folder.title.uppercased())
                        .font(.system(size: 13, weight: .semibold, design: .monospaced)).tracking(3)
                    Text("\(folder.screens.count) SCREENS")
                        .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(folder.screens) { screen in
                        if case .tab(let index) = screen {
                            Button {
                                Haptics.tap()
                                JoeyNav.shared.tab = index
                            } label: { tile(screen) }
                            .buttonStyle(PressScale())
                        } else {
                            NavigationLink { screen.screen } label: { tile(screen) }
                                .buttonStyle(PressScale())
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .pageWash()
        .navigationTitle(folder.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile(_ screen: PhoneScreen) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: screen.symbol).font(.system(size: 18))
                Spacer()
                Rectangle().fill(HUD.cyan.opacity(0.5)).frame(width: 14, height: 1)
            }
            .foregroundStyle(HUD.cyan)
            Text(screen.title.uppercased())
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(screen.blurb)
                .font(.system(size: 10, weight: .light))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(minHeight: 96, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(HUD.navy.opacity(0.8)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(HUD.cyan.opacity(0.25)))
        .contentShape(Rectangle())
    }
}
