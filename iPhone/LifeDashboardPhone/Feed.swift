import SwiftUI

/// Keeps one piece of the Mac's state fresh on screen: asks for it every few seconds while
/// the screen is showing, and takes the Mac's answer to any change as the new truth.
@MainActor
final class Feed<Value: Decodable & Equatable>: ObservableObject {
    @Published private(set) var value: Value?
    /// Why the last refresh failed, if it did.
    @Published private(set) var problem: String?
    /// Why the last change failed, shown once and then cleared.
    @Published var notice: String?
    @Published private(set) var hasLoaded = false

    private let method: String
    private let interval: TimeInterval
    private let timeout: TimeInterval
    private var loop: Task<Void, Never>?
    // Replies are numbered so a slow, older one can never overwrite a newer one.
    private var issued = 0
    private var applied = 0

    init(_ method: String, every interval: TimeInterval, timeout: TimeInterval = 12) {
        self.method = method
        self.interval = interval
        self.timeout = timeout
    }

    func start() {
        guard loop == nil else { return }
        let pause = UInt64(max(0.5, interval) * 1_000_000_000)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                if self == nil { return }
                try? await Task.sleep(nanoseconds: pause)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        issued += 1
        let stamp = issued
        do {
            let fresh: Value = try await LinkClient.shared.call(method, timeout: timeout)
            apply(fresh, stamp)
            if problem != nil { problem = nil }
        } catch is CancellationError {
            return
        } catch {
            if stamp > applied {
                let text = error.localizedDescription
                if problem != text { problem = text }
            }
            if !hasLoaded { hasLoaded = true }
        }
    }

    /// Sends a change. The Mac replies with the state afterwards, which replaces what's shown.
    @discardableResult
    func send(_ change: String, _ params: [String: JSONValue] = [:], timeout: TimeInterval = 20) async -> Bool {
        issued += 1
        let stamp = issued
        do {
            let fresh: Value = try await LinkClient.shared.call(change, params, timeout: timeout)
            apply(fresh, stamp)
            if problem != nil { problem = nil }
            return true
        } catch LinkFailure.alreadyDone {
            await refresh()
            return true
        } catch is CancellationError {
            return false
        } catch {
            notice = error.localizedDescription
            Haptics.warning()
            // Whatever was shown optimistically is put right.
            await refresh()
            return false
        }
    }

    private func apply(_ fresh: Value, _ stamp: Int) {
        guard stamp > applied else { return }
        applied = stamp
        if value != fresh { value = fresh }
        if !hasLoaded { hasLoaded = true }
    }

    /// Shows a change immediately, before the Mac has confirmed it.
    func adjust(_ change: (inout Value) -> Void) {
        guard var copy = value else { return }
        change(&copy)
        // Any reply already on its way was asked for before this change, so it is ignored.
        applied = issued
        if value != copy { value = copy }
    }
}

/// Starts a feed when its screen appears and the app is in front, and stops it otherwise.
struct Polling<Value: Decodable & Equatable>: ViewModifier {
    @ObservedObject var feed: Feed<Value>
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                visible = true
                if scenePhase == .active { feed.start() }
            }
            .onDisappear {
                visible = false
                feed.stop()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if visible { feed.start() }
                } else {
                    feed.stop()
                }
            }
            .alert("That didn't go through", isPresented: Binding(
                get: { feed.notice != nil },
                set: { if !$0 { feed.notice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(feed.notice ?? "")
            }
    }
}

extension View {
    func polling<Value: Decodable & Equatable>(_ feed: Feed<Value>) -> some View {
        modifier(Polling(feed: feed))
    }
}
