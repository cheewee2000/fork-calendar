import Foundation
#if os(iOS)
import UIKit
#endif

/// Light haptic when a long-press interaction activates (iOS only).
enum Haptics {
    /// Faint click as a drag crosses a snap step (iOS only).
    static func tick() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }
}
