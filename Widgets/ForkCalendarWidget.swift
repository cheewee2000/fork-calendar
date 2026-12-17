import WidgetKit
import SwiftUI

// MARK: - Model

struct WidgetEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
}

struct UpNextEntry: TimelineEntry {
    let date: Date
    let hasAccess: Bool
    /// Today + the next two days, sorted by start (stable tiebreak on id).
    let events: [WidgetEvent]

    static let sample = UpNextEntry(
        date: .now, hasAccess: true,
        events: [
            WidgetEvent(id: "1", title: "Studio standup", start: .now.addingTimeInterval(1800),
                        end: .now.addingTimeInterval(5400), isAllDay: false, color: Color(hex: "7D6378")!),
            WidgetEvent(id: "2", title: "Anodizing pickup", start: .now.addingTimeInterval(9000),
                        end: .now.addingTimeInterval(12600), isAllDay: false, color: Color(hex: "2E7D4F")!),
            WidgetEvent(id: "3", title: "Pen Type-B run", start: .now.addingTimeInterval(16200),
                        end: .now.addingTimeInterval(19800), isAllDay: false, color: Color(hex: "D11D1D")!),
        ]
    )
}

// MARK: - Provider

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) {
        completion(context.isPreview ? .sample : load(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        let now = Date()
        let current = load(at: now)
        guard current.hasAccess else {
            completion(Timeline(entries: [current], policy: .after(now.addingTimeInterval(1800))))
            return
        }
        // Re-render at every event boundary, at midnight, and every 15 minutes
        // (the block timeline starts at "now", so it has to keep sliding),
        // for the next 12 hours; then start over.
        let cal = Calendar.autoupdatingCurrent
        let horizon = now.addingTimeInterval(12 * 3600)
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
            ?? now.addingTimeInterval(86400)
        var dates: Set<Date> = [now]
        if midnight < horizon { dates.insert(midnight) }
        for tick in stride(from: 900.0, to: 12 * 3600, by: 900) {
            dates.insert(now.addingTimeInterval(tick))
        }
        for e in current.events where !e.isAllDay {
            if e.start > now, e.start < horizon { dates.insert(e.start) }
            if e.end > now, e.end < horizon { dates.insert(e.end) }
        }
        let entries = dates.sorted().map {
            UpNextEntry(date: $0, hasAccess: true, events: current.events)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    /// Reads the snapshot the app publishes (today + 2 days, already filtered).
    private func load(at date: Date) -> UpNextEntry {
        guard let items = WidgetData.read() else {
            return UpNextEntry(date: date, hasAccess: false, events: [])
        }
        let cal = Calendar.autoupdatingCurrent
        let start = cal.startOfDay(for: date)
        // Three days, so a late-evening entry can still look a full 24h ahead.
        let end = cal.date(byAdding: .day, value: 3, to: start) ?? start.addingTimeInterval(259200)

        var seen = Set<String>()
        var events: [WidgetEvent] = []
        for e in items where e.start < end && e.end > start {
            // Same event mirrored across calendars collapses to one row.
            let key = "\(e.title)|\(e.start.timeIntervalSince1970)|\(e.end.timeIntervalSince1970)"
            guard seen.insert(key).inserted else { continue }
            events.append(WidgetEvent(
                id: e.id + String(e.start.timeIntervalSince1970),
                title: e.title, start: e.start, end: e.end,
                isAllDay: e.isAllDay || e.end.timeIntervalSince(e.start) >= 86400,
                color: Color(hex: e.colorHex) ?? Color(hex: "7D6378")!
            ))
        }
        return UpNextEntry(date: date, hasAccess: true, events: events)
    }
}

// MARK: - Formatting

enum WFmt {
    static let time: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j:mm")
        return f
    }()

    /// "9:00 AM" → "9:00a", 24h locales stay "14:00".
    static func compact(_ d: Date) -> String {
        String(time.string(from: d)
            .replacingOccurrences(of: "AM", with: "a")
            .replacingOccurrences(of: "PM", with: "p")
            .filter { !$0.isWhitespace })
    }
}

// MARK: - Row slicing

struct DaySlice {
    var today: [WidgetEvent] = []      // all-day first, then timed still ongoing/upcoming
    var tomorrow: [WidgetEvent] = []

    init(_ entry: UpNextEntry) {
        let cal = Calendar.autoupdatingCurrent
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: entry.date))
            ?? entry.date.addingTimeInterval(86400)
        let nextMidnight = cal.date(byAdding: .day, value: 1, to: midnight)
            ?? midnight.addingTimeInterval(86400)
        var todayAllDay: [WidgetEvent] = []
        var todayTimed: [WidgetEvent] = []
        for e in entry.events {
            if e.start >= nextMidnight { continue }
            if e.start >= midnight {
                if !e.isAllDay { tomorrow.append(e) }
            } else if e.isAllDay {
                if e.end > entry.date { todayAllDay.append(e) }
            } else if e.end > entry.date {
                todayTimed.append(e)
            }
        }
        today = todayAllDay + todayTimed
    }
}

// MARK: - Views

struct EventRow: View {
    let event: WidgetEvent
    let now: Date

    private var isNow: Bool { !event.isAllDay && event.start <= now && now < event.end }

    var body: some View {
        HStack(spacing: 6) {
            Rectangle().fill(event.color).frame(width: 2)
            Text(event.isAllDay ? "ALL" : WFmt.compact(event.start))
                .font(CWT.mono(11))
                .foregroundStyle(isNow ? CWT.signalRed : CWT.inkFaint)
                .frame(width: 44, alignment: .leading)
            Text(event.title)
                .font(CWT.mono(11))
                .foregroundStyle(CWT.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 15)
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(CWT.mono(9))
            .foregroundStyle(CWT.inkFaint)
            .frame(height: 12)
    }
}

struct MoreLabel: View {
    let count: Int
    var body: some View {
        Text("+\(count) MORE")
            .font(CWT.mono(9))
            .foregroundStyle(CWT.inkFaint)
    }
}

struct EmptyLabel: View {
    var body: some View {
        Text("NO EVENTS")
            .font(CWT.mono(10))
            .foregroundStyle(CWT.inkFaint)
    }
}

/// Event list that spills into tomorrow when today runs dry.
struct RowList: View {
    let entry: UpNextEntry
    let limit: Int

    var body: some View {
        let slice = DaySlice(entry)
        VStack(alignment: .leading, spacing: 3) {
            if slice.today.isEmpty && slice.tomorrow.isEmpty {
                EmptyLabel()
            } else if slice.today.isEmpty {
                SectionLabel(text: "TOMORROW")
                ForEach(slice.tomorrow.prefix(limit - 1)) { EventRow(event: $0, now: entry.date) }
                if slice.tomorrow.count > limit - 1 { MoreLabel(count: slice.tomorrow.count - (limit - 1)) }
            } else {
                ForEach(slice.today.prefix(limit)) { EventRow(event: $0, now: entry.date) }
                if slice.today.count > limit {
                    MoreLabel(count: slice.today.count - limit)
                } else if slice.today.count + 2 <= limit, !slice.tomorrow.isEmpty {
                    SectionLabel(text: "TOMORROW")
                    ForEach(slice.tomorrow.prefix(limit - slice.today.count - 1)) {
                        EventRow(event: $0, now: entry.date)
                    }
                }
            }
        }
    }
}

// MARK: - Block timeline (medium + large)

/// Lays the next 24 hours out as blocks whose height is proportional to
/// duration. Empty stretches longer than `gapCap` are squeezed down to
/// `gapCap` so a night of nothing doesn't eat the widget.
struct BlockLayout {
    struct Block: Identifiable {
        let event: WidgetEvent
        var y: CGFloat
        var height: CGFloat
        var column = 0
        var columns = 1
        var id: String { event.id }
    }
    struct Label: Identifiable {
        let y: CGFloat
        let text: String
        let isNow: Bool
        var id: String { "\(text)@\(y)" }
    }

    static let minBlockHeight: CGFloat = 15
    static let labelHeight: CGFloat = 11
    static let maxPointsPerHour: CGFloat = 44

    var blocks: [Block] = []
    var labels: [Label] = []
    /// Where tomorrow begins, if anything is scheduled past midnight.
    var midnightY: CGFloat?

    init(events: [WidgetEvent], now: Date, height: CGFloat, gapCap: TimeInterval) {
        let horizon: TimeInterval = 86400
        // (event, clipped start, clipped end) in seconds from now.
        let spans: [(WidgetEvent, TimeInterval, TimeInterval)] = events.compactMap { e in
            let s = max(0, e.start.timeIntervalSince(now))
            let t = min(horizon, e.end.timeIntervalSince(now))
            return t > s ? (e, s, t) : nil
        }.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.2 > $1.2 }
        guard !spans.isEmpty, height > 0 else { return }

        // Piecewise-linear time warp: busy time 1:1, long gaps capped.
        var anchors: [(t: TimeInterval, w: TimeInterval)] = [(0, 0)]
        var t: TimeInterval = 0, w: TimeInterval = 0
        for (_, s, e) in spans {
            if s > t {
                w += min(s - t, gapCap)
                t = s
                anchors.append((t, w))
            }
            if e > t {
                w += e - t
                t = e
                anchors.append((t, w))
            }
        }
        func warp(_ x: TimeInterval) -> TimeInterval {
            for i in 1..<anchors.count where x <= anchors[i].t {
                let a = anchors[i - 1], b = anchors[i]
                return b.t > a.t ? a.w + (x - a.t) / (b.t - a.t) * (b.w - a.w) : b.w
            }
            return w
        }
        guard w > 0 else { return }

        // Fit to the available height; shrink a little more if minimum
        // block heights push the tail off the bottom.
        var scale = min(height / CGFloat(w), Self.maxPointsPerHour / 3600)
        var placed: [Block] = []
        for _ in 0..<4 {
            placed = spans.map { e, s, t in
                let y = CGFloat(warp(s)) * scale
                return Block(event: e, y: y,
                             height: max(CGFloat(warp(t) - warp(s)) * scale, Self.minBlockHeight))
            }
            // A short event drawn at minimum height pushes whatever follows
            // it down, rather than colliding with it.
            for i in placed.indices {
                for j in 0..<i where spans[j].2 <= spans[i].1 {
                    placed[i].y = max(placed[i].y, placed[j].y + placed[j].height)
                }
            }
            let bottom = placed.map { $0.y + $0.height }.max() ?? 0
            if bottom <= height + 0.5 { break }
            scale *= height / bottom
        }

        // Side-by-side columns for anything that overlaps on screen.
        var clusterStart = 0
        var clusterBottom: CGFloat = -.infinity
        var columnBottoms: [CGFloat] = []
        func closeCluster(upTo end: Int) {
            for i in clusterStart..<end { placed[i].columns = max(1, columnBottoms.count) }
        }
        for i in placed.indices {
            if placed[i].y >= clusterBottom - 0.5 {
                closeCluster(upTo: i)
                clusterStart = i
                columnBottoms = []
            }
            let bottom = placed[i].y + placed[i].height
            if let c = columnBottoms.firstIndex(where: { $0 <= placed[i].y + 0.5 }) {
                placed[i].column = c
                columnBottoms[c] = bottom
            } else {
                placed[i].column = columnBottoms.count
                columnBottoms.append(bottom)
            }
            clusterBottom = max(clusterBottom, bottom)
        }
        closeCluster(upTo: placed.count)
        blocks = placed

        // Gutter: NOW at the top, then each start time that has room.
        labels = [Label(y: 0, text: "NOW", isNow: true)]
        var lastY: CGFloat = 0
        for b in placed where b.y - lastY >= Self.labelHeight && b.y + Self.labelHeight <= height + 0.5 {
            labels.append(Label(y: b.y, text: WFmt.compact(b.event.start), isNow: false))
            lastY = b.y
        }

        let cal = Calendar.autoupdatingCurrent
        if let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) {
            let m = midnight.timeIntervalSince(now)
            if m < t, spans.contains(where: { $0.2 > m }) {
                // Keep the rule between the last block of today and the
                // first of tomorrow even after blocks have been nudged.
                var y = CGFloat(warp(m)) * scale
                let before = zip(spans, placed).filter { $0.0.2 <= m }.map { $0.1.y + $0.1.height }.max()
                let after = zip(spans, placed).filter { $0.0.1 >= m }.map { $0.1.y }.min()
                if let before { y = max(y, before) }
                if let after { y = min(y, after) }
                midnightY = y
                // Sits just above the rule, only where it won't crowd a time.
                let ly = y - Self.labelHeight
                if labels.allSatisfy({ abs($0.y - ly) >= Self.labelHeight }) {
                    labels.append(Label(y: ly, text: "TMRW", isNow: false))
                }
            }
        }
    }
}

struct EventBlock: View {
    let event: WidgetEvent
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(event.color.opacity(0.22))
            Rectangle().fill(event.color).frame(width: 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(event.title)
                    .font(CWT.mono(10))
                    .foregroundStyle(CWT.ink)
                    .lineLimit(1)
                if height >= 27 {
                    Text("\(WFmt.compact(event.start))–\(WFmt.compact(event.end))")
                        .font(CWT.mono(8))
                        .foregroundStyle(CWT.inkSoft)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 2)
        }
        .frame(height: height, alignment: .topLeading)
        .clipped()
    }
}

/// Events happening right now that have no meaningful length to draw.
struct AllDayStrip: View {
    let events: [WidgetEvent]
    let limit: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(events.prefix(limit)) { e in
                ZStack(alignment: .leading) {
                    Rectangle().fill(e.color.opacity(0.22))
                    Rectangle().fill(e.color).frame(width: 2)
                    Text(e.title)
                        .font(CWT.mono(10))
                        .foregroundStyle(CWT.ink)
                        .lineLimit(1)
                        .padding(.leading, 6)
                        .padding(.trailing, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
            }
            if events.count > limit {
                Text("+\(events.count - limit)")
                    .font(CWT.mono(9))
                    .foregroundStyle(CWT.inkFaint)
            }
        }
        .frame(height: 14)
    }
}

/// Now → +24h. Ended events are gone; ongoing ones are cut off at now.
struct BlockTimeline: View {
    let entry: UpNextEntry
    let gapCap: TimeInterval
    let allDayLimit: Int

    private static let gutter: CGFloat = 42

    var body: some View {
        let now = entry.date
        let allDay = entry.events.filter { $0.isAllDay && $0.start <= now && now < $0.end }
        let timed = entry.events.filter {
            !$0.isAllDay && $0.end > now && $0.start < now.addingTimeInterval(86400)
        }
        VStack(alignment: .leading, spacing: 4) {
            if !allDay.isEmpty { AllDayStrip(events: allDay, limit: allDayLimit) }
            if timed.isEmpty {
                if allDay.isEmpty { EmptyLabel() }
                Spacer(minLength: 0)
            } else {
                GeometryReader { geo in
                    let layout = BlockLayout(events: timed, now: now,
                                             height: geo.size.height, gapCap: gapCap)
                    let lane = max(0, geo.size.width - Self.gutter)
                    ZStack(alignment: .topLeading) {
                        if let y = layout.midnightY {
                            Rectangle().fill(CWT.rule)
                                .frame(width: geo.size.width, height: 1)
                                .offset(y: y - 0.5)
                        }
                        ForEach(layout.labels) { label in
                            Text(label.text)
                                .font(CWT.mono(9))
                                .foregroundStyle(label.isNow ? CWT.signalRed : CWT.inkFaint)
                                .lineLimit(1)
                                .frame(width: Self.gutter, height: BlockLayout.labelHeight,
                                       alignment: .leading)
                                .offset(y: label.y + 1)
                        }
                        ForEach(layout.blocks) { b in
                            let w = lane / CGFloat(b.columns)
                            EventBlock(event: b.event, height: max(1, b.height - 1))
                                .frame(width: max(1, w - (b.columns > 1 ? 1 : 0)))
                                .offset(x: Self.gutter + CGFloat(b.column) * w, y: b.y)
                        }
                        Rectangle().fill(CWT.signalRed)
                            .frame(width: geo.size.width, height: 1)
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .clipped()
                }
            }
        }
    }
}

struct SmallView: View {
    let entry: UpNextEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.weekdayShort.string(from: entry.date).uppercased())
                    .font(CWT.mono(11))
                    .foregroundStyle(CWT.inkFaint)
                Spacer()
                Text(Fmt.dayNum.string(from: entry.date))
                    .font(CWT.mono(18))
                    .foregroundStyle(CWT.ink)
            }
            Rectangle().fill(CWT.rule).frame(height: 1)
            RowList(entry: entry, limit: 4)
            Spacer(minLength: 0)
        }
    }
}

struct MediumView: View {
    let entry: UpNextEntry
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.weekdayShort.string(from: entry.date).uppercased())
                    .font(CWT.mono(11))
                    .foregroundStyle(CWT.inkFaint)
                Text(Fmt.dayNum.string(from: entry.date))
                    .font(CWT.mono(30))
                    .foregroundStyle(CWT.ink)
                Text(Fmt.month.string(from: entry.date).uppercased())
                    .font(CWT.mono(11))
                    .foregroundStyle(CWT.inkFaint)
                Spacer(minLength: 0)
            }
            Rectangle().fill(CWT.rule).frame(width: 1)
            BlockTimeline(entry: entry, gapCap: 1800, allDayLimit: 2)
        }
    }
}

struct LargeView: View {
    let entry: UpNextEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.weekdayShort.string(from: entry.date).uppercased())
                    .font(CWT.mono(12))
                    .foregroundStyle(CWT.inkFaint)
                Spacer()
                Text("\(Fmt.month.string(from: entry.date).uppercased()) \(Fmt.dayNum.string(from: entry.date))")
                    .font(CWT.mono(12))
                    .foregroundStyle(CWT.ink)
            }
            Rectangle().fill(CWT.rule).frame(height: 1)
            BlockTimeline(entry: entry, gapCap: 3600, allDayLimit: 3)
        }
    }
}

struct RectangularView: View {
    let entry: UpNextEntry
    var body: some View {
        let slice = DaySlice(entry)
        let next = slice.today.first(where: { !$0.isAllDay }) ?? slice.tomorrow.first
        VStack(alignment: .leading, spacing: 1) {
            if let next {
                Text(next.title)
                    .font(CWT.mono(13))
                    .lineLimit(1)
                Text(next.start.isTomorrow(from: entry.date)
                     ? "TMRW \(WFmt.compact(next.start))"
                     : "\(WFmt.compact(next.start))–\(WFmt.compact(next.end))")
                    .font(CWT.mono(12))
            } else {
                Text("NO EVENTS").font(CWT.mono(12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InlineView: View {
    let entry: UpNextEntry
    var body: some View {
        let slice = DaySlice(entry)
        let next = slice.today.first(where: { !$0.isAllDay }) ?? slice.tomorrow.first
        if let next {
            Text("\(WFmt.compact(next.start)) \(next.title)")
        } else {
            Text("No events")
        }
    }
}

private extension Date {
    func isTomorrow(from reference: Date) -> Bool {
        !Calendar.autoupdatingCurrent.isDate(self, inSameDayAs: reference)
    }
}

struct AccessView: View {
    var body: some View {
        VStack(spacing: 4) {
            Text("FORK CALENDAR")
                .font(CWT.mono(10))
                .foregroundStyle(CWT.ink)
            Text("Open the app to sign in to Google")
                .font(CWT.mono(10))
                .foregroundStyle(CWT.inkFaint)
                .multilineTextAlignment(.center)
        }
    }
}

struct UpNextWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UpNextEntry

    var body: some View {
        Group {
            if !entry.hasAccess {
                AccessView()
            } else {
                switch family {
                case .systemSmall: SmallView(entry: entry)
                case .systemMedium: MediumView(entry: entry)
                case .accessoryRectangular: RectangularView(entry: entry)
                case .accessoryInline: InlineView(entry: entry)
                default: LargeView(entry: entry)
                }
            }
        }
        .containerBackground(CWT.paper, for: .widget)
    }
}

// MARK: - Widget

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpNext", provider: UpNextProvider()) { entry in
            UpNextWidgetView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("What's on now and over the next 24 hours, ink on paper.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryRectangular, .accessoryInline])
    }
}

@main
struct ForkCalendarWidgetBundle: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
    }
}
