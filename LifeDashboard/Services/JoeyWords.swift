import SwiftUI

// He, she or they: how the app talks about Joey (Settings, Joey, and JARVIS, Settings).
enum JoeyWords {
    static var pronoun: String {
        get { UserDefaults.standard.string(forKey: "joey.pronoun") ?? "he" }
        set { UserDefaults.standard.set(newValue, forKey: "joey.pronoun") }
    }
    static var he: String { pronoun == "she" ? "she" : pronoun == "they" ? "they" : "he" }
    static var He: String { he.prefix(1).uppercased() + he.dropFirst() }
    static var him: String { pronoun == "she" ? "her" : pronoun == "they" ? "them" : "him" }
    static var his: String { pronoun == "she" ? "her" : pronoun == "they" ? "their" : "his" }
    static var himself: String { pronoun == "she" ? "herself" : pronoun == "they" ? "themself" : "himself" }
    static var hes: String { pronoun == "she" ? "she's" : pronoun == "they" ? "they're" : "he's" }
}

/// The picker in Settings, Joey.
struct JoeyPronounSetting: View {
    @AppStorage("joey.pronoun") private var pronoun = "he"
    var body: some View {
        Picker("Joey is", selection: $pronoun) {
            Text("He").tag("he")
            Text("She").tag("she")
            Text("They").tag("they")
        }
        .pickerStyle(.segmented)
        InterfaceSetting()
        HStack {
            Button("Open full-screen \(Jarvis.displayName)") { JoeyInterface.use("full") }
            Text("\u{2325}\u{2318}J, or say \u{201C}Hey Joey, full screen\u{201D}.").font(.callout).foregroundStyle(.secondary)
        }
    }
}
