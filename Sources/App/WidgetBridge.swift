import Foundation
#if os(iOS)
import WidgetKit
#endif

/// Writes the widget's event snapshot into the shared app-group container
/// and pokes WidgetKit when it changes. No-op on macOS (no widget there).
enum WidgetBridge {
    #if os(iOS)
    private static var lastPublished: Data?
    #endif

    /// Write the upcoming-events snapshot the widget renders (skipped when
    /// nothing changed: every store reload lands here).
    static func publish(_ items: [WidgetItem]) {
        #if os(iOS)
        guard let url = WidgetData.fileURL else { return }
        let sorted = items.sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
        guard let data = try? JSONEncoder().encode(sorted), data != lastPublished else { return }
        lastPublished = data
        try? data.write(to: url, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
