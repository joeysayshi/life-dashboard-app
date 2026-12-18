import SwiftUI

/// Parcels (sidebar, Connected): every delivery in one place, like the Parcel app.
struct ParcelsView: View {
    @ObservedObject private var parcels = Parcels.shared
    @ObservedObject private var gmail = GmailService.shared
    @State private var number = ""
    @State private var title = ""
    @State private var carrier: ParcelCarrier? = nil
    @State private var selected: UUID?
    @State private var showArchived = false
    @State private var renaming = ""

    private var guessed: ParcelCarrier { ParcelCarrier.guess(number) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                PageHeader("Parcels", subtitle: "Every delivery in one place, with where it's up to and when it should arrive.") {
                    if parcels.online {
                        Button {
                            Task { await parcels.refreshAll() }
                        } label: { Label("Check all", systemImage: "arrow.clockwise") }
                        .disabled(!parcels.checking.isEmpty)
                    }
                }
                if !parcels.online { optIn }
                addPanel
                if !parcels.suggestions.isEmpty { suggestionsPanel }
                list(parcels.active, empty: "No deliveries yet. Add a tracking number above.")
                if !parcels.archived.isEmpty {
                    DisclosureGroup("Delivered (\(parcels.archived.count))", isExpanded: $showArchived) {
                        list(parcels.archived, empty: "")
                            .padding(.top, 8)
                    }
                    .font(.headline)
                }
                Toggle("Tell me when a parcel moves", isOn: $parcels.notify)
                    .toggleStyle(.switch)
                    .font(.callout)
                if parcels.online {
                    Toggle("Check carriers online", isOn: $parcels.online)
                        .toggleStyle(.switch)
                        .font(.callout)
                    Text("Every two hours, Life Dashboard opens each carrier's tracking page in the background and Joey's AI reads the status from it. Nothing else is sent.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 980, alignment: .topLeading)
        }
        .pageBackground()
        .onAppear { parcels.start() }
    }

    // MARK: Pieces

    private var optIn: some View {
        Panel("Check deliveries online?") {
            VStack(alignment: .leading, spacing: 10) {
                Text("To see where a parcel is, Life Dashboard opens the carrier's own tracking page in the background (like you would in a browser) and Joey's AI reads the status, the expected day and each step. That sends the tracking number to the carrier and the page's text to Joey's AI. It checks every two hours while the Mac is on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Turn on") { parcels.online = true }
                        .buttonStyle(.borderedProminent)
                    Text("Until then you can still keep a list and open each carrier's page yourself.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var addPanel: some View {
        Panel("Add a delivery") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TextField("Tracking number", text: $number)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .onSubmit(add)
                    TextField("What is it? (optional)", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .buttonStyle(.borderedProminent)
                        .disabled(number.trimmingCharacters(in: .whitespaces).count < 6)
                }
                if CarrierGuess.clean(number).count >= 6 { detected }
                HStack(spacing: 10) {
                    Button {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            number = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    if gmail.status != .notConnected {
                        Button {
                            Task { await parcels.scanMail() }
                        } label: {
                            Label(parcels.scanningMail ? "Looking through your email…" : "Find in my email", systemImage: "envelope.badge")
                        }
                        .disabled(parcels.scanningMail)
                    }
                    Spacer()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    /// The carrier, worked out as you type: big, with the other possibilities one click away.
    private var detected: some View {
        let options = ParcelCarrier.candidates(number)
        let chosen = carrier ?? guessed
        let info = CarrierGuess.carrier(chosen.rawValue)
        return HStack(alignment: .center, spacing: 16) {
            CarrierBadge(carrier: info, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(carrier == nil ? (options.isEmpty ? "Couldn't tell the carrier" : "Detected") : "You picked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(info.name)
                    .font(.display(28))
                if let origin = CarrierGuess.origin(number) {
                    Text(origin).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    ForEach(options.filter { $0 != chosen }.prefix(4)) { other in
                        Button(other.name) { carrier = other }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    Menu("Other…") {
                        ForEach(ParcelCarrier.allCases) { option in Button(option.name) { carrier = option } }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .controlSize(.small)
                    if carrier != nil {
                        Button("Automatic") { carrier = nil }.buttonStyle(.borderless).controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
            Spacer()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: info.color).opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(hex: info.color).opacity(0.35), lineWidth: 1))
        .animation(.snappy, value: info.id)
    }

    private var suggestionsPanel: some View {
        Panel("Found in your email") {
            VStack(spacing: 8) {
                ForEach(parcels.suggestions) { suggestion in
                    HStack {
                        Image(systemName: "envelope")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title).font(.callout.weight(.semibold))
                            Text("\(suggestion.number) · \(suggestion.carrier.name)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Add") { parcels.add(suggestion.number, title: suggestion.title, carrier: suggestion.carrier) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button { parcels.dismiss(suggestion) } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .help("Not a parcel")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ items: [Parcel], empty: String) -> some View {
        if items.isEmpty {
            if !empty.isEmpty {
                Surface {
                    Text(empty).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
        } else {
            VStack(spacing: 10) {
                ForEach(items) { parcel in row(parcel) }
            }
        }
    }

    private func color(_ status: ParcelStatus) -> Color {
        switch status {
        case .delivered: return Theme.good
        case .out, .ready: return Theme.ember
        case .problem: return Theme.warn
        case .transit, .ordered: return Theme.seriesA
        case .unknown: return .secondary
        }
    }

    private func row(_ parcel: Parcel) -> some View {
        let open = selected == parcel.id
        return Surface {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.snappy) { selected = open ? nil : parcel.id }
                    renaming = parcel.title
                } label: {
                    HStack(spacing: 12) {
                        ZStack(alignment: .bottomTrailing) {
                            CarrierBadge(carrier: CarrierGuess.carrier(parcel.carrier.rawValue), size: 40)
                            Image(systemName: parcel.status.symbol)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(color(parcel.status)))
                                .offset(x: 5, y: 5)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(parcel.title).font(.headline)
                            Text(parcel.statusText ?? parcel.status.title)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            ProgressBar(progress: parcel.status.progress, color: color(parcel.status), height: 5)
                                .frame(maxWidth: 320)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            if let expected = parcel.expected, parcel.status != .delivered {
                                Text(expected).font(.callout.weight(.semibold))
                            }
                            Text(parcel.carrier.name).font(.caption).foregroundStyle(.secondary)
                            if parcels.checking.contains(parcel.id) {
                                ProgressView().controlSize(.small)
                            } else if let checked = parcel.checked {
                                Text("Checked \(checked.formatted(.relative(presentation: .named)))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if open { detail(parcel) }
            }
        }
    }

    private func detail(_ parcel: Parcel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            if let problem = parcel.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Theme.warn)
            }
            if parcel.events.isEmpty {
                Text(parcels.online ? "No steps yet. Press Check now." : "Turn on online checking to see each step here, or open the carrier's page.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(parcel.events.enumerated()), id: \.element.id) { index, event in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(index == 0 ? color(parcel.status) : Theme.track)
                                    .frame(width: 10, height: 10)
                                    .padding(.top, 4)
                                if index < parcel.events.count - 1 {
                                    Rectangle().fill(Theme.track).frame(width: 2).frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.text).font(index == 0 ? .callout.weight(.semibold) : .callout)
                                Text([event.when, event.place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.bottom, 12)
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Name", text: $renaming)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .onSubmit { parcels.update(parcel.id) { $0.title = renaming } }
                Picker("", selection: Binding(get: { parcel.carrier }, set: { new in parcels.update(parcel.id) { $0.carrier = new } })) {
                    ForEach(ParcelCarrier.allCases) { Text($0.name).tag($0) }
                }
                .labelsHidden()
                .frame(width: 190)
                Text(parcel.number)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
            }
            HStack(spacing: 8) {
                if parcels.online {
                    Button { Task { await parcels.refresh(parcel.id) } } label: { Label("Check now", systemImage: "arrow.clockwise") }
                        .disabled(parcels.checking.contains(parcel.id))
                }
                if let url = parcel.carrier.url(parcel.number) {
                    Button { NSWorkspace.shared.open(url) } label: { Label("Open on \(parcel.carrier.name)", systemImage: "safari") }
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(parcel.number, forType: .string)
                } label: { Label("Copy number", systemImage: "doc.on.doc") }
                Spacer()
                Button(parcel.archived ? "Move back" : "Mark delivered") {
                    parcels.update(parcel.id) { p in
                        p.archived.toggle()
                        if p.archived { p.status = .delivered; p.deliveredAt = p.deliveredAt ?? Date() }
                    }
                }
                Button(role: .destructive) { parcels.remove(parcel.id) } label: { Label("Remove", systemImage: "trash") }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func add() {
        if carrier == nil { carrier = guessed }
        guard parcels.add(number, title: title, carrier: carrier) != nil else { return }
        number = ""
        title = ""
        carrier = nil
    }
}

/// A round badge with the carrier's letters in its colour.
struct CarrierBadge: View {
    var carrier: CarrierGuess.Carrier
    var size: CGFloat

    var body: some View {
        Text(carrier.mark)
            .font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: carrier.color).gradient))
            .shadow(color: Color(hex: carrier.color).opacity(0.35), radius: size / 10, y: size / 20)
    }
}

extension Color {
    /// A colour from 0xRRGGBB.
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
