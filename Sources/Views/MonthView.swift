import SwiftUI

/// Row height shared by month rows and the time grid's week strip — the two
/// must render identically for the grid↔month zoom to hand off invisibly.
let monthRowHeight: CGFloat = 108

/// All-day lanes that fit a 108pt row (24pt header + 5 × 16pt bars). Bars
/// past the cap are dropped and surface as a per-day "+N" marker instead.
let monthSpanLaneCap = 5

/// Continuous vertically-scrolling month view (a stack of week rows spanning
/// ±1–2 years). The header month updates as you scroll; navigation scrolls here.
struct MonthView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    @EnvironmentObject var settings: AppSettings

    private let rowHeight: CGFloat = monthRowHeight
    /// Two-way scroll anchor: the week at the top of the viewport. Seeded at
    /// init so the first layout lands on the viewed week without instantiating
    /// the lazy rows above it (scrollTo(id:) built ~a year of rows to get
    /// there), and since it tracks the user's scrolling, re-renders can't
    /// re-assert a stale position.
    @State private var topWeek: Date?

    init(initialWeek: Date) {
        _topWeek = State(initialValue: initialWeek)
    }

    private var weeks: [Date] {
        let cal = appState.calendar
        // Same span as the year view (this year −2 … +3), so a year row
        // opened as a month is always in the list.
        let year = cal.component(.year, from: Date())
        guard let windowStart = cal.date(from: DateComponents(year: year - 2, month: 1, day: 1)),
              let windowEnd = cal.date(from: DateComponents(year: year + 4, month: 1, day: 1)) else { return [] }
        var result: [Date] = []
        var day = cal.startOfWeek(for: windowStart)
        while day < windowEnd {
            result.append(day)
            guard let next = cal.date(byAdding: .day, value: 7, to: day) else { break }
            day = next
        }
        return result
    }

    var body: some View {
        let cal = appState.calendar
        let allWeeks = weeks
        let gutter = settings.gridGutterWidth
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: gutter, height: 1)
                ForEach(Array(cal.orderedVeryShortWeekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(CWT.mono(10))
                        .foregroundStyle(CWT.inkSoft)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
            Divider()
            GeometryReader { geo in
                let cellW = (geo.size.width - gutter).snapped / 7
                // Only rows in or next to the viewport are real. The lazy
                // stack also pre-builds rows far outside it (the list's first
                // two, and at times a full screen above and below — 44 rows
                // instead of 16 in the commit that opens this view); those
                // stay empty until the scroll position reaches them.
                let liveFrom = topWeek.flatMap { cal.date(byAdding: .day, value: -7, to: $0) }
                let liveTo = topWeek.flatMap {
                    cal.date(byAdding: .day, value: 7 * (Int(ceil(geo.size.height / rowHeight)) + 2), to: $0)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(allWeeks, id: \.self) { weekStart in
                            if let liveFrom, let liveTo, weekStart < liveFrom || weekStart >= liveTo {
                                Color.clear.frame(height: rowHeight)
                            } else {
                                MonthWeekRow(weekStart: weekStart, cellW: cellW, rowH: rowHeight)
                                    .frame(height: rowHeight)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $topWeek, anchor: .top)
                .onAppear { appState.monthScrollTarget = nil } // consumed at init
                .onChange(of: appState.monthScrollTarget) {
                    guard let target = appState.monthScrollTarget else { return }
                    // Clamped to the list: a week that isn't in it can't be
                    // scrolled to, and every visible row rendered blank.
                    var week = cal.startOfWeek(for: target)
                    if let first = allWeeks.first, let last = allWeeks.last { week = min(max(week, first), last) }
                    if appState.viewMode == .month {
                        withAnimation(.linear(duration: 0.25)) {
                            topWeek = week
                        }
                    } else {
                        // Parked under a grid mode: follow silently.
                        topWeek = week
                    }
                    appState.monthScrollTarget = nil
                }
                .onChange(of: topWeek) { updateCurrentMonth() }
                // ↑ / ↓: one week row per press.
                .onChange(of: appState.rowScrollTick) {
                    guard appState.viewMode == .month, let top = topWeek,
                          let next = cal.date(byAdding: .day, value: 7 * appState.rowScrollDelta, to: top),
                          allWeeks.contains(next) else { return }
                    withAnimation(.linear(duration: 0.12)) { topWeek = next }
                }
            }
        }
    }

    /// The topmost visible week defines the header month while scrolling.
    private func updateCurrentMonth() {
        guard appState.viewMode == .month, let top = topWeek else { return }
        let cal = appState.calendar
        guard let representative = cal.date(byAdding: .day, value: 3, to: top) else { return }
        if !cal.isDate(representative, equalTo: appState.currentDate, toGranularity: .month) {
            appState.currentDate = representative
        }
    }
}

struct MonthWeekRow: View {
    let weekStart: Date
    let cellW: CGFloat
    let rowH: CGFloat
    @Environment(AppState.self) var appState
    @EnvironmentObject var store: CalendarStore
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let cal = appState.calendar
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        let allBars = SpanLayout.bars(days: days, store: store, calendar: cal)
        let bars = allBars.filter { $0.lane < monthSpanLaneCap }
        let laneCount = (bars.map(\.lane).max() ?? -1) + 1
        let barsTop: CGFloat = 24
        HStack(alignment: .top, spacing: 0) {
            MonthRowGutter(weekStart: weekStart, width: settings.gridGutterWidth)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        MonthCell(day: day, cellW: cellW, rowH: rowH, laneInset: CGFloat(laneCount) * 16)
                            .frame(width: cellW, height: rowH)
                    }
                }
                ForEach(bars) { bar in
                    MonthSpanBar(bar: bar, cellW: cellW, rowH: rowH, barsTop: barsTop)
                }
                SpanOverflowMarkers(allBars: allBars, dayCount: days.count, cellW: cellW)
            }
        }
        .onAppear {
            // Lazy rows fetch their own range: on tall windows many weeks are
            // visible beyond the header month's fetch window.
            if let end = cal.date(byAdding: .day, value: 7, to: weekStart) {
                store.ensureFetched(DateInterval(start: weekStart, end: end))
            }
        }
    }
}

/// "+N" markers in the day-number line for all-day events dropped past the
/// lane cap, so a crowded day never hides events silently. The time grid
/// makes them tappable (expands its all-day strip).
struct SpanOverflowMarkers: View {
    let allBars: [SpanBar]
    let dayCount: Int
    let cellW: CGFloat
    var laneCap = monthSpanLaneCap
    var onTap: (() -> Void)?

    var body: some View {
        let hidden = allBars.filter { $0.lane >= laneCap }
        if !hidden.isEmpty {
            ForEach(0..<dayCount, id: \.self) { idx in
                let n = hidden.filter { $0.startIndex <= idx && idx <= $0.endIndex }.count
                if n > 0 {
                    Text("+\(n)")
                        .font(CWT.mono(8))
                        .foregroundStyle(CWT.inkSoft)
                        .padding(.top, 6)
                        // The whole corner of the day-number line is the target.
                        .frame(width: max(min(cellW - 8, 44), 0), height: 24, alignment: .topTrailing)
                        .contentShape(Rectangle())
                        .onTapGesture { onTap?() }
                        .allowsHitTesting(onTap != nil)
                        .accessibilityAddTraits(onTap != nil ? .isButton : [])
                        .frame(width: max(cellW - 8, 0), alignment: .trailing)
                        .offset(x: CGFloat(idx) * cellW + 4)
                }
            }
        }
    }
}

/// Leading gutter cell for a week row: shows the month name on the row
/// containing the 1st (the same idea as the year view's gutter). Used by both
/// the month view and the time grid's week strip.
struct MonthRowGutter: View {
    @Environment(AppState.self) var appState
    let weekStart: Date
    let width: CGFloat

    var body: some View {
        Text(label)
            .font(CWT.mono(9))
            .foregroundStyle(CWT.inkSoft)
            .padding(.leading, 6)
            .padding(.top, 4)
            .frame(width: width, alignment: .topLeading)
    }

    private var label: String {
        appState.calendar.firstOfMonth(inWeekStarting: weekStart).map(Fmt.month.string) ?? ""
    }
}

/// A span bar in the month grid: drag to move (horizontal = days, vertical =
/// weeks), drag an edge to extend into a multi-day span.
struct MonthSpanBar: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    let bar: SpanBar
    let cellW: CGFloat
    let rowH: CGFloat
    let barsTop: CGFloat
    /// The time grid's week strip is one row: dragging down there must not
    /// count as weeks (a bar pulled toward the hours moved 7 days).
    var singleRow = false
    private func rows(_ dy: CGFloat) -> CGFloat { singleRow ? 0 : (dy / rowH).rounded() }

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var moveTranslation: CGSize = .zero
    @State private var resizeCols = 0
    @State private var resizingLead = false
    @State private var isResizing = false

    private var isEditable: Bool {
        bar.event.canEdit
    }

    var body: some View {
        var startIdx = bar.startIndex
        var endIdx = bar.endIndex
        if isResizing {
            if resizingLead {
                startIdx = min(startIdx + resizeCols, endIdx)
            } else {
                endIdx = max(endIdx + resizeCols, startIdx)
            }
        }

        return SpanBarView(event: bar.event, duplicates: bar.duplicates, compact: true)
            .frame(width: CGFloat(endIdx - startIdx + 1) * cellW - 6, height: 14)
            #if os(macOS)
            .overlay(alignment: .leading) { if isEditable { resizeHandle(lead: true) } }
            .overlay(alignment: .trailing) { if isEditable { resizeHandle(lead: false) } }
            #endif
            .opacity(isDragging || isResizing ? 0.75 : 1)
            .zIndex(isDragging ? 100 : 0)
            #if os(iOS)
            .overlay {
                LongPressDrag(
                    onTap: { _ in appState.select(bar.event) },
                    onBegan: { _ in
                        guard isEditable else { return }
                        isDragging = true
                        moveTranslation = .zero
                    },
                    onMoved: { _, translation in
                        guard isEditable else { return }
                        moveTranslation = translation
                        dragOffset = snappedOffset(translation)
                    },
                    onEnded: { completed in
                        let translation = moveTranslation
                        isDragging = false
                        dragOffset = .zero
                        moveTranslation = .zero
                        guard completed, isEditable else { return }
                        shift(byDays: moveDelta(translation))
                    }
                )
            }
            #endif
            .offset(
                x: CGFloat(startIdx) * cellW + 3 + dragOffset.width,
                y: barsTop + CGFloat(bar.lane) * 16 + dragOffset.height
            )
            #if os(macOS)
            .gesture(moveDrag)
            #endif
    }

    private func snappedOffset(_ translation: CGSize) -> CGSize {
        CGSize(
            width: (translation.width / cellW).rounded() * cellW,
            height: rows(translation.height) * rowH
        )
    }

    private func moveDelta(_ translation: CGSize) -> Int {
        Int((translation.width / cellW).rounded()) + 7 * Int(rows(translation.height))
    }


    private func shift(byDays delta: Int) {
        guard delta != 0 else { return }
        let cal = appState.calendar
        let snapshot = EventSnapshot(bar.event)
        bar.event.startDate = cal.date(byAdding: .day, value: delta, to: bar.event.startDate) ?? bar.event.startDate
        bar.event.endDate = cal.date(byAdding: .day, value: delta, to: bar.event.endDate) ?? bar.event.endDate
        appState.commitChange(to: bar.event, snapshot: snapshot, isNew: false, store: store)
    }

    private var moveDrag: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard isEditable else { return }
                isDragging = true
                dragOffset = snappedOffset(value.translation)
            }
            .onEnded { value in
                defer {
                    isDragging = false
                    dragOffset = .zero
                }
                guard isEditable else { return }
                shift(byDays: moveDelta(value.translation))
            }
    }

    private func resizeHandle(lead: Bool) -> some View {
        Color.clear
            .frame(width: 6)
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            #endif
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        isResizing = true
                        resizingLead = lead
                        resizeCols = Int((value.translation.width / cellW).rounded())
                    }
                    .onEnded { value in
                        defer {
                            isResizing = false
                            resizeCols = 0
                        }
                        let delta = Int((value.translation.width / cellW).rounded())
                            + 7 * Int(rows(value.translation.height))
                        guard delta != 0 else { return }
                        let cal = appState.calendar
                        let snapshot = EventSnapshot(bar.event)
                        if lead {
                            guard let newStart = cal.date(byAdding: .day, value: delta, to: bar.event.startDate),
                                  newStart < bar.event.endDate else { return }
                            bar.event.startDate = newStart
                        } else {
                            guard let newEnd = cal.date(byAdding: .day, value: delta, to: bar.event.endDate),
                                  newEnd > bar.event.startDate else { return }
                            bar.event.endDate = newEnd
                        }
                        appState.commitChange(to: bar.event, snapshot: snapshot, isNew: false, store: store)
                    }
            )
    }
}

struct MonthCell: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    @EnvironmentObject var settings: AppSettings
    let day: Date
    let cellW: CGFloat
    let rowH: CGFloat
    var laneInset: CGFloat = 0
    /// The time grid's week strip reuses this cell but shows timed events on
    /// the hour grid instead of as title chips.
    var showsTimedEvents = true
    /// Week views show the weekday ("Mon") beside the date number.
    var showsWeekday = false
    /// Room kept at the end of the date line for a "+N" marker.
    var dateLineInset: CGFloat = 0
    /// The time grid's week strip is one row: dragging down there must not
    /// count as weeks (a bar pulled toward the hours moved 7 days).
    var singleRow = false
    private func rows(_ dy: CGFloat) -> CGFloat { singleRow ? 0 : (dy / rowH).rounded() }

    /// Highlighted while drag-creating an all-day span, or covered by a
    /// drag-created event still open (unsaved) in the details panel.
    private var isInDraftRange: Bool {
        let cal = appState.calendar
        let key = cal.startOfDay(for: day)
        if let range = appState.monthDragRange { return range.contains(key) }
        if let ctx = appState.panelContext, ctx.isNew, ctx.event.isAllDay,
           let s = ctx.event.startDate, let e = ctx.event.endDate {
            let startDay = cal.startOfDay(for: s)
            let lastDay = cal.startOfDay(for: max(e.addingTimeInterval(-1), s))
            return key >= startDay && key <= lastDay
        }
        return false
    }

    var body: some View {
        let cal = appState.calendar
        let events = EventLayout.mergeDuplicates(
            (settings.monthAllDayOnly || !showsTimedEvents) ? [] : store.events(on: day, calendar: cal).timed,
            rank: { store.sidebarRank($0.calendar?.calendarIdentifier) }
        )
        let isToday = day.isSameDay(as: Date(), calendar: cal)
        let dayOfMonth = cal.component(.day, from: day)
        let month = cal.component(.month, from: day)
        let evenMonth = month % 2 == 0
        let isWeekend = cal.isDateInWeekend(day)

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(dayOfMonth == 1 ? monthDayLabel : Fmt.dayNum.string(from: day))
                    .font(CWT.mono(11))
                    .padding(.horizontal, isToday ? 5 : 0)
                    .frame(height: 20)
                    .background { if isToday { Rectangle().fill(CWT.signalRed) } }
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .fixedSize()
                if showsWeekday {
                    // "Fri", "F" or nothing: whatever a narrow column has
                    // room for, so the date itself is never cut off.
                    let weekday = cal.component(.weekday, from: day) - 1
                    ViewThatFits(in: .horizontal) {
                        Text(cal.shortWeekdaySymbols[weekday])
                        Text(cal.veryShortWeekdaySymbols[weekday])
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .font(CWT.mono(10))
                    .foregroundStyle(CWT.inkSoft)
                    .lineLimit(1)
                }
            }
            .padding(.leading, 3)
            .padding(.trailing, dateLineInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            if laneInset > 0 {
                Color.clear.frame(height: laneInset)
            }
            ForEach(Array(events.prefix(3).enumerated()), id: \.offset) { _, pair in
                MonthChip(event: pair.primary, duplicates: pair.duplicates, cellW: cellW, rowH: rowH)
            }
            if events.count > 3 {
                Text("\(events.count - 3) more")
                    .font(CWT.mono(9))
                    .foregroundStyle(CWT.inkSoft)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if os(iOS)
        // Directly behind the cell's content, so chips' own touch layers
        // stay above it, and in front of the fill and the content shape
        // below: placed after those it sat behind the cell's own hit area
        // and never received a touch (no tap, no long-press to create).
        .background {
            LongPressDrag(
                onTap: { _ in
                    if appState.panelContext != nil {
                        appState.closePanel()
                    } else {
                        appState.currentDate = day
                    }
                },
                onBegan: { _ in
                    updateDragRange(translation: .zero)
                },
                onMoved: { _, translation in
                    updateDragRange(translation: translation)
                },
                onEnded: { completed in
                    if completed {
                        finishDragCreate()
                    } else {
                        appState.monthDragRange = nil
                    }
                }
            )
        }
        #endif
        .background(
            (evenMonth ? CWT.monthBand : Color.clear)
                // Ink tint, not a paper tone: stays visible on both the
                // plain and the banded month.
                .overlay(isWeekend ? CWT.ink.opacity(0.04) : Color.clear)
                .overlay(isInDraftRange ? Color.accentColor.opacity(0.14) : Color.clear)
        )
        .overlay(alignment: .top) {
            Rectangle().fill(CWT.rule).frame(height: 1)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(CWT.ruleSoft).frame(width: 1)
        }
        .contentShape(Rectangle())
        #if os(macOS)
        .onTapGesture(count: 2) {
            appState.currentDate = day
            appState.setViewMode(.day)
        }
        .onTapGesture {
            appState.currentDate = day
            appState.pasteTarget = (day, false) // the day change above cleared it
        }
        .gesture(createDrag)
        .onHover { inside in if inside { appState.pasteTarget = (day, false) } }
        #endif
    }

    private func updateDragRange(translation: CGSize) {
        let cal = appState.calendar
        let delta = Int((translation.width / cellW).rounded())
            + 7 * Int(rows(translation.height))
        let anchor = cal.startOfDay(for: day)
        let target = cal.date(byAdding: .day, value: delta, to: anchor) ?? anchor
        appState.monthDragRange = min(anchor, target)...max(anchor, target)
    }

    private func finishDragCreate() {
        if let range = appState.monthDragRange {
            let cal = appState.calendar
            let end = cal.date(byAdding: .day, value: 1, to: range.upperBound) ?? range.upperBound
            appState.newEvent(store: store, start: range.lowerBound, end: end, allDay: true)
        }
        appState.monthDragRange = nil
    }

    /// Drag across cells to create a (multi-day) all-day event — horizontal =
    /// days, vertical = weeks, mirroring how chips move.
    private var createDrag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                updateDragRange(translation: value.translation)
            }
            .onEnded { _ in
                finishDragCreate()
            }
    }


    private var monthDayLabel: String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMM d")
        return f.string(from: day)
    }
}

struct MonthChip: View {
    @Environment(AppState.self) var appState
    @EnvironmentObject var store: CalendarStore
    let event: CalEvent
    /// Identical copies on other calendars, merged into this chip.
    var duplicates: [CalEvent] = []
    var cellW: CGFloat = 120
    var rowH: CGFloat = 108

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var moveTranslation: CGSize = .zero

    private var isEditable: Bool {
        event.canEdit
    }

    var body: some View {
        let color = event.calendar?.displayColor ?? Color.accentColor
        let isSelected = appState.selectedKey == eventKey(event)
        HStack(spacing: 4) {
            if duplicates.isEmpty, !event.needsMyResponse {
                Circle().fill(color).frame(width: 5, height: 5)
            } else {
                // One strip per calendar this event lives on; dashed = awaiting my RSVP.
                CalendarStrips(copies: [event] + duplicates)
                    .frame(height: 11)
            }
            if !event.isAllDay, let s = event.startDate {
                Text(Fmt.time.string(from: s))
                    .font(CWT.mono(9))
                    .foregroundStyle(CWT.inkSoft)
            }
            Text(event.title ?? "Untitled")
                .font(CWT.mono(9))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(Rectangle().fill(
            isDragging ? color.opacity(0.35) : color.opacity(isSelected ? 0.3 : event.isAllDay ? 0.16 : 0)
        ))
        .overlay { if event.myParticipantStatus == .declined { DeclinedSlash(color: color) } }
        .overlay {
            if event.needsMyResponse {
                Rectangle()
                    .strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .contentShape(Rectangle())
        .offset(dragOffset)
        .zIndex(isDragging ? 100 : 0)
        .opacity(isDragging ? 0.85 : 1)
        #if os(iOS)
        .overlay {
            LongPressDrag(
                onTap: { _ in appState.select(event) },
                onBegan: { _ in
                    guard isEditable else { return }
                    isDragging = true
                    moveTranslation = .zero
                },
                onMoved: { _, translation in
                    guard isEditable else { return }
                    moveTranslation = translation
                    dragOffset = translation
                },
                onEnded: { completed in
                    let translation = moveTranslation
                    isDragging = false
                    dragOffset = .zero
                    moveTranslation = .zero
                    guard completed, isEditable else { return }
                    commitMove(translation)
                }
            )
        }
        #endif
        .onTapGesture { appState.select(event) }
        #if os(macOS)
        .gesture(moveDrag)
        .contextMenu {
            Button("Copy") { appState.copyEvent(event, store: store) }
            if isEditable {
                Button("Duplicate") { store.duplicate(event) }
                Button("Delete", role: .destructive) { appState.requestDelete(event, store: store) }
            }
            Button("Copy title") { Clipboard.copy(event.title ?? "") }
        }
        #endif
    }

    private func commitMove(_ translation: CGSize) {
        let dayDelta = Int((translation.width / cellW).rounded())
            + 7 * Int((translation.height / rowH).rounded())
        guard dayDelta != 0 else { return }
        let snapshot = EventSnapshot(event)
        let cal = appState.calendar
        event.startDate = cal.date(byAdding: .day, value: dayDelta, to: event.startDate) ?? event.startDate
        event.endDate = cal.date(byAdding: .day, value: dayDelta, to: event.endDate) ?? event.endDate
        appState.commitChange(to: event, snapshot: snapshot, isNew: false, store: store)
    }

    /// Drag a chip to another day cell — horizontal = days, vertical = weeks.
    private var moveDrag: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard isEditable else { return }
                isDragging = true
                dragOffset = value.translation
            }
            .onEnded { value in
                defer {
                    isDragging = false
                    dragOffset = .zero
                }
                guard isEditable else { return }
                commitMove(value.translation)
            }
    }
}
