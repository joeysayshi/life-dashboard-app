import AppKit
import SwiftUI

/// Haptics on the trackpad (Force Touch trackpads and Magic Trackpads): small taps you feel under
/// your finger when something happens, like a button on the deck firing or a device being chosen.
enum Haptic {
    /// A light tap: a button pressed, a choice made.
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// Something settled into place: a window snapped, a slider reached a stop.
    static func snap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Something finished: cleaned, locked, sent.
    static func done() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}

extension View {
    /// Liquid Glass in any shape on macOS 26 and later (when switched on in Settings, General),
    /// and the frosted material before that, so floating panels and buttons match the cards.
    @ViewBuilder
    func glassBackground<S: Shape>(_ shape: S) -> some View {
        if #available(macOS 26, *) {
            if UserDefaults.standard.object(forKey: LiquidGlass.key) as? Bool ?? true {
                self.glassEffect(.regular, in: shape)
            } else {
                self.background(.regularMaterial, in: shape)
            }
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }
}
