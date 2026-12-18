import SwiftUI
import UIKit

/// Use the Mac from a work computer: open mac.joeysbarmitzvah.site and type the Mac password
/// (no code needed). This shows every session and wrong password the Mac has logged, can end a
/// session that's running, and can switch the whole thing off. The Mac does all the checking
/// (Services/ScreenShare.swift).
struct WorkComputerScreen: View {
    @EnvironmentObject var client: LinkClient
    @State private var site = "mac.joeysbarmitzvah.site"
    @State private var status: WorkStatusDTO?

    var body: some View {
        List {
            Section {
                LabeledContent("Address", value: site)
                LabeledContent("Status", value: status == nil ? "…" : status?.on == true ? "On" : "Off on the Mac")
                if status?.on == true {
                    Button(role: .destructive) {
                        Task { await turnOff() }
                    } label: {
                        Label("Switch it off", systemImage: "power")
                    }
                }
            } footer: {
                Text("On the work computer, open \(site) and type your Mac password. Switch it back on in the Mac's Settings, iPhone.")
            }

            if status?.connected == true {
                Section {
                    Button(role: .destructive) {
                        Task { await endSession() }
                    } label: {
                        Label("End the session now", systemImage: "xmark.octagon")
                    }
                } header: {
                    Text("Connected now")
                }
            }

            Section("Sessions") {
                let log = status?.log ?? []
                if log.isEmpty {
                    Text("None yet.").foregroundStyle(.secondary)
                }
                ForEach(log, id: \.started) { entry in
                    HStack {
                        Image(systemName: entry.ok ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(entry.ok ? Color.green : Color.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.note)
                            Text(Self.when(entry) + (entry.away ? " · while away" : ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Work computer")
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        status = try? await client.call("screenshare.status", timeout: 20)
        if let site = status?.site { self.site = site }
    }

    private func turnOff() async {
        _ = try? await client.run("screenshare.off", timeout: 20)
        await refresh()
    }

    private func endSession() async {
        _ = try? await client.run("screenshare.end", timeout: 20)
        await refresh()
    }

    private static func when(_ entry: WorkStatusDTO.Entry) -> String {
        let iso = ISO8601DateFormatter()
        guard let start = iso.date(from: entry.started) else { return entry.started }
        var text = start.formatted(date: .abbreviated, time: .shortened)
        if let ended = entry.ended, let end = iso.date(from: ended), entry.ok {
            let minutes = max(1, Int(end.timeIntervalSince(start) / 60))
            text += ", \(minutes) min"
        }
        return text
    }
}

struct WorkStatusDTO: Decodable {
    struct Entry: Decodable {
        var started: String
        var ended: String?
        var ok: Bool
        var away: Bool
        var note: String
    }
    var on: Bool
    var away: Bool
    var connected: Bool
    var site: String
    var log: [Entry]
}
