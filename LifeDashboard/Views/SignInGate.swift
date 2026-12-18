import SwiftUI

/// What a fresh download opens on: sign in or create an account (in the browser, which brings
/// you straight back), or use your own Anthropic key, before the dashboard appears. A coloured
/// panel on the left shows what's inside; the form is on the right.
struct SignInGate: View {
    @EnvironmentObject var account: Account
    @EnvironmentObject var secrets: Secrets

    enum Mode: String, CaseIterable, Identifiable {
        case signIn, signUp
        var id: String { rawValue }
        var title: String { self == .signIn ? "Sign in" : "Create account" }
    }

    @State private var mode: Mode = .signUp
    @State private var showKey = false
    @State private var key = ""
    @State private var keyProblem: String? = nil
    @State private var appeared = false

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                if geo.size.width >= 860 {
                    SignInHero(appeared: appeared)
                        .frame(width: min(560, geo.size.width * 0.44))
                }
                ScrollView {
                    form
                        .frame(maxWidth: 400)
                        .padding(.horizontal, 40)
                        .padding(.vertical, 48)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollIndicators(.never)
                .background(Theme.window)
            }
        }
        .onAppear {
            // Someone who has signed in on this Mac before is probably signing in again.
            if UserDefaults.standard.string(forKey: "account.email") != nil { mode = .signIn }
            withAnimation(.spring(duration: 0.8).delay(0.1)) { appeared = true }
        }
    }

    // MARK: The form

    private var form: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text(mode == .signIn ? "Welcome back" : "Get started")
                    .font(.display(34))
                Text(mode == .signIn
                     ? "Sign in to pick up where you left off. Your settings and data follow your account to every Mac."
                     : "Make a free account in a minute. Your settings and data follow it to every Mac you sign in on.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("", selection: $mode.animation(.snappy)) {
                ForEach(Mode.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(account.isSigningIn)

            if account.isSigningIn {
                waiting
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        account.signIn()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: mode == .signIn ? "person.crop.circle.fill" : "person.crop.circle.badge.plus")
                                .font(.title3)
                            Text(mode == .signIn ? "Sign in with your browser" : "Create account with your browser")
                                .font(.body.weight(.semibold))
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [Theme.ember, Theme.ember.opacity(0.82)], startPoint: .top, endPoint: .bottom))
                        )
                        .shadow(color: Theme.ember.opacity(0.35), radius: 10, y: 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)

                    Text(mode == .signIn
                         ? "A secure page opens in your browser. Sign in there with your email, and you're brought straight back here."
                         : "A secure page opens in your browser. Make your account there with your email, and you're brought straight back here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            }

            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                Text("or")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }

            ownKey

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 6) {
                Label("Joey runs on a shared Claude account: add $1 of credit after signing in; each reply costs a fraction of a cent.", systemImage: "sparkles")
                Label("Your day, habits and journal are kept on this Mac, and sync only through your own account.", systemImage: "lock.fill")
            }
            .labelStyle(GateNoteStyle())
        }
        .animation(.snappy, value: account.isSigningIn)
        .animation(.snappy, value: showKey)
    }

    /// While the browser is open: where things are up to.
    private var waiting: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepRow(1, "The page opened in your browser", done: true)
            stepRow(2, mode == .signIn ? "Sign in there with your email" : "Make your account there with your email", active: true)
            stepRow(3, "Life Dashboard opens by itself when you're done", done: false)
            HStack(spacing: 16) {
                Button("Open the page again") { account.signIn() }
                    .buttonStyle(.link)
                Button("Cancel") { account.cancelSignIn() }
                    .buttonStyle(.link)
                    .keyboardShortcut(.cancelAction)
            }
            .font(.callout)
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.ember.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.ember.opacity(0.25), lineWidth: 1)
        )
    }

    private func stepRow(_ number: Int, _ text: String, done: Bool = false, active: Bool = false) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(done ? Theme.good : (active ? Theme.ember : Color.primary.opacity(0.1)))
                    .frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                } else if active {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                } else {
                    Text("\(number)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(text)
                .font(.callout.weight(active ? .semibold : .regular))
                .foregroundStyle(done ? .secondary : .primary)
        }
    }

    // MARK: Your own key

    private var ownKey: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                showKey.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill")
                        .foregroundStyle(.secondary)
                    Text("Use my own Anthropic API key instead")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(showKey ? 180 : 0))
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(account.isSigningIn)

            if showKey {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        SecureField("sk-ant-…", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(useKey)
                        Button("Use Key", action: useKey)
                            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if let keyProblem {
                        Text(keyProblem)
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                    }
                    HStack(spacing: 4) {
                        Text("Kept only on this Mac, in a file only you can read. No account needed.")
                        Link("Get a key", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func useKey() {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix("sk-ant-"), clean.count > 30 else {
            keyProblem = "That doesn't look like an Anthropic key. They start with sk-ant-."
            return
        }
        keyProblem = nil
        secrets.set(.anthropicKey, clean)
        key = ""
    }
}

private struct GateNoteStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .foregroundStyle(.tertiary)
                .frame(width: 14)
            configuration.title
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}

// MARK: - The coloured panel

/// What's inside, on a warm gradient, with the features sliding in one after another.
private struct SignInHero: View {
    let appeared: Bool
    @State private var drift = false

    private let features: [(symbol: String, title: String, text: String)] = [
        ("sun.horizon.fill", "Your whole day", "Tasks, calendar, habits and a check-in on one screen."),
        ("circle.hexagongrid.circle.fill", "Joey, your assistant", "Ask anything by typing or talking. \(JoeyWords.He) can run your Mac too."),
        ("magnifyingglass", "Search everything", "⌥Space from any app: apps, files, clipboard, maths and Joey."),
        ("sensor.tag.radiowaves.forward.fill", "Tap In", "Tap your tag to come home or lock up when you leave.")
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(light: 0xF09A2E, dark: 0xC86A12), Color(light: 0xE0582C, dark: 0x9C3A1A), Color(light: 0x8F3E8F, dark: 0x4E2459)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Two soft lights that drift slowly.
            Circle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 420, height: 420)
                .blur(radius: 80)
                .offset(x: drift ? 160 : -80, y: drift ? -60 : 40)
            Circle()
                .fill(Color.yellow.opacity(0.16))
                .frame(width: 360, height: 360)
                .blur(radius: 90)
                .offset(x: drift ? -40 : 140, y: drift ? 420 : 300)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.22))
                            .frame(width: 52, height: 52)
                        Image(systemName: "sun.horizon.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(.white)
                    }
                    Text("Life Dashboard")
                        .font(.display(24))
                        .foregroundStyle(.white)
                }

                Spacer(minLength: 30)

                Text("Your life,\nall in one place.")
                    .font(.display(44, weight: .bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 30)

                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(features.enumerated()), id: \.offset) { position, feature in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: feature.symbol)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.18)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text(feature.text)
                                    .font(.callout)
                                    .foregroundStyle(.white.opacity(0.82))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .opacity(appeared ? 1 : 0)
                        .offset(x: appeared ? 0 : -24)
                        .animation(.spring(duration: 0.7).delay(0.15 + Double(position) * 0.12), value: appeared)
                    }
                }

                Spacer(minLength: 30)

                Text("Made for Mac, with an iPhone app that works alongside it.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(44)
        }
        .clipped()
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}
