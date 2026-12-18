import SwiftUI
import UIKit

/// The Mac's screen, refreshed about once a second. Tap it to click there; type and press
/// keys from the bar underneath.
struct RemoteScreen: View {
    @EnvironmentObject var client: LinkClient
    @Environment(\.scenePhase) private var scenePhase

    enum TapMode: String, CaseIterable, Identifiable {
        case click = "Click"
        case doubleClick = "Double"
        case rightClick = "Right"

        var id: String { rawValue }

        var action: String {
            switch self {
            case .click: return "click"
            case .doubleClick: return "doubleClick"
            case .rightClick: return "rightClick"
            }
        }
    }

    @State private var image: UIImage?
    @State private var problem: String?
    @State private var live = true
    @State private var fetching = false
    @State private var mode: TapMode = .click
    @State private var zoom: CGFloat = 1
    @State private var typed = ""
    @State private var marker: CGPoint?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                if let image {
                    let width = max(1, geo.size.width * zoom)
                    let height = width * image.size.height / max(1, image.size.width)
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: width, height: height)
                            .overlay(alignment: .topLeading) {
                                if let marker {
                                    Circle()
                                        .strokeBorder(Color.accentColor, lineWidth: 2)
                                        .background(Circle().fill(Color.accentColor.opacity(0.25)))
                                        .frame(width: 28, height: 28)
                                        .offset(x: marker.x - 14, y: marker.y - 14)
                                        .allowsHitTesting(false)
                                }
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                SpatialTapGesture()
                                    .onEnded { tap in
                                        tapped(at: tap.location, shown: CGSize(width: width, height: height), image: image)
                                    }
                            )
                    }
                } else if let problem {
                    ScrollView {
                        Hint(symbol: "rectangle.slash", title: "Can't show the screen", message: problem)
                            .padding(20)
                        Button("Try again") {
                            Task { await fetch() }
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Black behind the picture of the screen; the ordinary page colour behind words.
            .background(image == nil ? Palette.page : Color.black.opacity(0.9))

            controls
        }
        .navigationTitle("Screen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Keep refreshing", isOn: $live)
                    Picker("Zoom", selection: $zoom) {
                        Text("Fit").tag(CGFloat(1))
                        Text("2\u{00D7}").tag(CGFloat(2))
                        Text("3\u{00D7}").tag(CGFloat(3))
                    }
                    Button {
                        Task { await fetch() }
                    } label: {
                        Label("Refresh now", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task(id: live && scenePhase == .active) {
            await fetch()
            while live, scenePhase == .active, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if Task.isCancelled { break }
                await fetch()
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 8) {
            if image != nil, let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Palette.warn)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Picker("A tap does", selection: $mode) {
                ForEach(TapMode.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                TextField("Type on the \(Words.computer)", text: $typed)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit(sendText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .glassCard(10)
                Button("Send", action: sendText)
                    .buttonStyle(.borderedProminent)
                    .disabled(typed.isEmpty)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    key("return", "Return")
                    key("delete.left", "BackSpace")
                    key("escape", "Escape")
                    key("arrow.right.to.line", "Tab")
                    key("space", "space")
                    key("arrow.left", "Left")
                    key("arrow.up", "Up")
                    key("arrow.down", "Down")
                    key("arrow.right", "Right")
                    scroll("chevron.up.2", "up")
                    scroll("chevron.down.2", "down")
                    if Words.isPC {
                        chord("Start", "win")
                        chord("Alt Tab", "alt+Tab")
                        chord("Ctrl W", "ctrl+w")
                        chord("Alt F4", "alt+F4")
                    } else {
                        chord("\u{2318}Space", "cmd+space")
                        chord("\u{2318}Tab", "cmd+Tab")
                        chord("\u{2318}W", "cmd+w")
                        chord("\u{2318}Q", "cmd+q")
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .pageWash()
    }

    private func key(_ symbol: String, _ name: String) -> some View {
        Button {
            act(["action": .string("key"), "text": .string(name)])
        } label: {
            Image(systemName: symbol)
                .frame(width: 40, height: 36)
                .glassCard(8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func chord(_ label: String, _ name: String) -> some View {
        Button {
            act(["action": .string("key"), "text": .string(name)])
        } label: {
            Text(label)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10)
                .frame(height: 36)
                .glassCard(8)
        }
        .buttonStyle(.plain)
    }

    private func scroll(_ symbol: String, _ direction: String) -> some View {
        Button {
            act(["action": .string("scroll"), "direction": .string(direction), "amount": .number(4)])
        } label: {
            Image(systemName: symbol)
                .frame(width: 40, height: 36)
                .glassCard(8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scroll \(direction)")
    }

    // MARK: Talking to the Mac

    private func fetch() async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        do {
            let screen: ScreenDTO = try await client.call("screen.get", timeout: 20)
            guard let data = Data(base64Encoded: screen.jpeg), let fresh = UIImage(data: data) else {
                problem = "The \(Words.computer) sent a picture this phone couldn't read."
                return
            }
            image = fresh
            problem = nil
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    private func tapped(at point: CGPoint, shown: CGSize, image: UIImage) {
        guard shown.width > 0, shown.height > 0 else { return }
        let pixelsWide = image.size.width * image.scale
        let pixelsHigh = image.size.height * image.scale
        let x = (point.x / shown.width * pixelsWide).rounded()
        let y = (point.y / shown.height * pixelsHigh).rounded()
        guard x >= 0, y >= 0, x <= pixelsWide, y <= pixelsHigh else { return }
        marker = point
        Haptics.tap()
        act(["action": .string(mode.action), "x": .number(Double(x)), "y": .number(Double(y))])
        if mode != .click { mode = .click }
    }

    private func sendText() {
        guard !typed.isEmpty else { return }
        let text = typed
        typed = ""
        act(["action": .string("type"), "text": .string(text)])
    }

    private func act(_ params: [String: JSONValue]) {
        Task {
            do {
                _ = try await client.run("screen.do", params, timeout: 30)
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            marker = nil
            await fetch()
        }
    }
}
