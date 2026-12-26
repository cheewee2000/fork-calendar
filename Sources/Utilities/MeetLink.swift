import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum MeetLink {
    private static let hosts = [
        "zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
        "webex.com", "whereby.com", "meet.jit.si", "around.co", "gather.town",
    ]

    /// First video-call link found in url, location, or notes.
    static func url(for event: CalEvent) -> URL? {
        if let link = event.hangoutLink, let u = URL(string: link) { return u }
        if let u = event.url, isMeetingURL(u) { return u }
        for text in [event.location, event.notes].compactMap({ $0 }) {
            if let u = firstMeetingURL(in: text) { return u }
        }
        return nil
    }

    static func isMeetingURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// One detector for the app: this runs in every event block's body, and
    /// building one per call was a measurable part of each grid render.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func firstMeetingURL(in text: String) -> URL? {
        guard let detector, text.contains(".") else { return nil }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap(\.url).first(where: isMeetingURL)
    }
}

enum Clipboard {
    static func copy(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }

    static func paste() -> String? {
        #if os(macOS)
        NSPasteboard.general.string(forType: .string)
        #else
        UIPasteboard.general.string
        #endif
    }
}
