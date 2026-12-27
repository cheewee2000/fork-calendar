import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Day/N-day/week timeline. Renders three "pages" (previous / current / next
/// period) in a clipped strip so trackpad side-scrolling pans smoothly into
/// the neighboring weeks before snapping.
struct TimeGridView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    @EnvironmentObject var settings: AppSettings
    let days: [Date]

    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    private var gutterWidth: CGFloat { settings.gridGutterWidth }
    private var hourHeight: CGFloat { appState.hourHeight }

    /// iPhone landscape: height is scarce, so the header squeezes down to
    /// what it actually holds and the hours get the rest.
    private var isShort: Bool {
        #if os(iOS)
        return verticalSizeClass == .compact
        #else
        return false
        #endif
    }

    /// The week strip normally matches a month row exactly (the grid↔month
    /// zoom hands off pixel for pixel) and grows past it only while expanded.
    /// When short it shrinks to the date line plus the all-day lanes in use;
    /// it returns to full height for the duration of a zoom.
    private func stripHeight(lanes: Int) -> CGFloat {
        guard isShort, !appState.gridMonthOverlap else { return max(monthRowHeight, 28 + CGFloat(lanes) * 16) }
        return 26 + CGFloat(lanes) * 16 + (lanes > 0 ? 4 : 0)
    }
    #if os(iOS)
    @State private var gridScroll = ScrollPosition(edge: .top)
    @State private var didInitialScroll = false
    @State private var zoomBase: CGFloat?
    @State private var zoomAnchorHours: CGFloat = 0
    @State private var zoomAnchorY: CGFloat = 0
    #endif

    var body: some View {
        GeometryReader { outer in
            let pageWidth = max((outer.size.width - gutterWidth).snapped, 1)
            let colWidth = pageWidth / CGFloat(max(days.count, 1))
            let extDays = appState.visibleDays(pageOffset: -1, current: days) + days + appState.visibleDays(pageOffset: 1, current: days)
            let allStripBars = SpanLayout.bars(days: extDays, store: store, calendar: appState.calendar, stableLanes: true)
            // Collapsed, the strip is exactly a month row. Expanded, it grows to
            // every all-day lane, stopping where the hours would be squeezed out
            // (lanes past that still show as "+N").
            let laneCap = appState.allDayExpanded
                ? max(monthSpanLaneCap, Int(outer.size.height * 0.65 / 16)) : monthSpanLaneCap
            let stripBars = allStripBars.filter { $0.lane < laneCap }
            let stripLanes = (stripBars.map(\.lane).max() ?? -1) + 1
            let stripH = stripHeight(lanes: stripLanes)

            VStack(spacing: 0) {
                // The strip's clipped content still hit-tests one page beyond
                // its bounds, so everything in the gutter column sits above it
                // (zIndex) to keep clicks from landing on invisible columns.
                // Dropped when short: the date cells below already name the weekday.
                if !isShort {
                HStack(spacing: 0) {
                    Color.clear.frame(width: gutterWidth, height: 1)
                    PagedStrip(pan: appState.pan, pageWidth: pageWidth) {
                        HStack(spacing: 0) {
                            ForEach(extDays, id: \.self) { day in
                                Text(weekdaySymbol(day))
                                    .font(CWT.mono(10))
                                    .foregroundStyle(CWT.inkSoft)
                                    .frame(width: colWidth)
                                    // New columns are pushed in by the layout,
                                    // not faded in (no-fade zoom policy).
                                    .transition(.identity)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .background(CWT.paper)
                .overlay(alignment: .leading) {
                    // Zone labels for the gutter columns; doubles as the click
                    // blocker keeping the strip's invisible out-of-bounds
                    // headers from receiving gutter clicks.
                    HStack(spacing: 0) {
                        ForEach(settings.secondaryTZs, id: \.self) { id in
                            Text(TimeZone(identifier: id)?.abbreviation(for: gutterDay) ?? AppSettings.timeZoneLabel(id))
                                .font(CWT.mono(8))
                                .foregroundStyle(CWT.inkFaint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(width: AppSettings.secondaryZoneWidth, alignment: .trailing)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 2)
                    .frame(width: gutterWidth, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                Divider()
                }
                // The shared week strip: the same MonthCell + MonthSpanBar
                // the month view renders its rows with, so the dates and
                // all-day events on both sides of a grid↔month zoom are
                // identical pixels and the fold hands off invisibly.
                HStack(alignment: .top, spacing: 0) {
                    // Gutter month label; also blocks clicks from reaching the
                    // strip's invisible out-of-bounds content.
                    MonthRowGutter(
                        weekStart: appState.calendar.startOfWeek(for: days.first ?? appState.currentDate),
                        width: gutterWidth
                    )
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if allStripBars.contains(where: { $0.lane >= monthSpanLaneCap }) {
                            Button { appState.toggleAllDay() } label: {
                                Image(systemName: appState.allDayExpanded ? "chevron.up" : "chevron.down")
                                    .font(CWT.mono(10))
                                    .foregroundStyle(CWT.ink)
                                    .padding(.leading, 6)
                                    .padding(.bottom, 8)
                                    .frame(width: gutterWidth, height: 60, alignment: .bottomLeading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(appState.allDayExpanded ? "Show fewer all-day events" : "Show all all-day events")
                        }
                    }
                    .zIndex(1)
                    PagedStrip(pan: appState.pan, pageWidth: pageWidth) {
                        ZStack(alignment: .topLeading) {
                            HStack(spacing: 0) {
                                ForEach(Array(extDays.enumerated()), id: \.element) { idx, day in
                                    let overflows = allStripBars.contains {
                                        $0.lane >= laneCap && $0.startIndex <= idx && idx <= $0.endIndex
                                    }
                                    MonthCell(day: day, cellW: colWidth, rowH: stripH,
                                              laneInset: CGFloat(stripLanes) * 16, showsTimedEvents: false,
                                              showsWeekday: true, dateLineInset: overflows ? 14 : 0, singleRow: true)
                                        .frame(width: colWidth, height: stripH)
                                        .transition(.identity)
                                }
                            }
                            ForEach(stripBars) { bar in
                                MonthSpanBar(bar: bar, cellW: colWidth, rowH: stripH, barsTop: 24, singleRow: true)
                            }
                            SpanOverflowMarkers(allBars: allStripBars, dayCount: extDays.count, cellW: colWidth,
                                                laneCap: laneCap, onTap: appState.toggleAllDay)
                        }
                        .frame(width: pageWidth * 3, alignment: .topLeading)
                    }
                }
                .frame(height: stripH)
                .clipped()
                .background(CWT.paper)
                // The month view clips itself above this line while sliding
                // over the hour grid, keeping this strip the only copy visible.
                .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named("calBody")).maxY }) { _, y in
                    appState.stripBottomY = y
                }
                Divider()
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        timeGutter
                            .zIndex(1)
                        PagedStrip(pan: appState.pan, pageWidth: pageWidth) {
                            ZStack(alignment: .topLeading) {
                                hourLines
                                HStack(spacing: 0) {
                                    ForEach(extDays, id: \.self) { day in
                                        if appState.gridNeighborsLive || days.contains(day) {
                                            DayColumn(day: day, colWidth: colWidth, hourHeight: hourHeight)
                                                .transition(.identity)
                                        } else {
                                            // Offscreen neighbor pages render as
                                            // empty space while a zoom/column
                                            // animation runs — see gridNeighborsLive.
                                            Color.clear.frame(width: colWidth)
                                                .transition(.identity)
                                        }
                                    }
                                }
                            }
                            .frame(width: pageWidth * 3)
                        }
                    }
                    .frame(height: hourHeight * 24)
                    .padding(.bottom, 20)
                    #if os(iOS)
                    .background { SideScrollPan(appState: appState) }
                    #endif
                }
                .background(CWT.paper)
                .onScrollGeometryChange(for: CGPoint.self, of: {
                    CGPoint(x: $0.contentOffset.y, y: $0.containerSize.height)
                }) { _, new in
                    appState.gridScrollY = new.x
                    let height = new.y
                    appState.gridViewportH = height
                    // Unzoomed, the 24 hours exactly fill the viewport (20 =
                    // the hour stack's bottom padding), whatever the window
                    // or the all-day strip does to its height; a zoom (iOS)
                    // multiplies that.
                    let hourHeight = (height - 20) / 24 * appState.gridZoom
                    if height > 100, abs(appState.hourHeight - hourHeight) > 0.01 {
                        appState.hourHeight = hourHeight
                    }
                    #if os(iOS)
                    scrollToNowOnce()
                    #endif
                }
                #if os(iOS)
                .scrollPosition($gridScroll)
                .scrollBounceBehavior(.basedOnSize)
                .simultaneousGesture(zoomGesture)
                .onAppear { scrollToNowOnce() }
                #else
                .scrollDisabled(true)
                #endif
            }
            // Column-geometry animation is scoped to zoomTick, not driven by
            // withAnimation transactions: a store publish coalescing into the
            // same update cycle used to strip the transaction and snap the
            // columns. Pans and event refreshes don't touch the tick, so they
            // never animate by accident.
            .animation(AppState.zoomAnimation, value: appState.zoomTick)
            .onAppear {
                appState.weekPageWidth = pageWidth
                appState.gridColumnWidth = colWidth
            }
            .onChange(of: outer.size.width) {
                appState.weekPageWidth = pageWidth
                appState.gridColumnWidth = colWidth
            }
            .onChange(of: days.count) {
                appState.gridColumnWidth = pageWidth / CGFloat(max(days.count, 1))
            }
            // Only when the columns change: tapping a date in the strip of a
            // grid resting mid-page used to snap it back by up to a page.
            .onChange(of: days) {
                guard !appState.isPanning else { return }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { appState.pan.offset = 0 }
            }
        }
    }

    #if os(iOS)
    /// A scroll offset kept inside the zoomed grid (20 = its bottom padding).
    private func clampedScrollY(_ y: CGFloat, hourHeight: CGFloat) -> CGFloat {
        max(0, min(y, hourHeight * 24 + 20 - appState.gridViewportH))
    }

    /// A zoomed grid opens an hour above now instead of at midnight. Called from both the
    /// first layout (viewport not known at onAppear) and onAppear (a later appearance,
    /// where the layout callback has nothing new to report).
    private func scrollToNowOnce() {
        guard !didInitialScroll, appState.gridViewportH > 100 else { return }
        didInitialScroll = true
        guard appState.gridZoom > 1 else { return }
        let hourHeight = (appState.gridViewportH - 20) / 24 * appState.gridZoom
        let now = CGFloat(appState.calendar.wallHours(of: Date(), in: Date()))
        gridScroll.scrollTo(y: clampedScrollY((now - 1) * hourHeight, hourHeight: hourHeight))
    }

    /// Pinch to zoom the hour scale, from the whole day filling the viewport up to
    /// 160 pt/hour, anchored at the pinch so the hours under the fingers stay put.
    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let viewportH = appState.gridViewportH
                guard viewportH > 100 else { return }
                let fit = (viewportH - 20) / 24
                if zoomBase == nil {
                    appState.isZooming = true
                    zoomBase = appState.gridZoom
                    zoomAnchorY = value.startAnchor.y * viewportH
                    zoomAnchorHours = (appState.gridScrollY + zoomAnchorY) / appState.hourHeight
                }
                let zoom = min(max(160 / fit, 1), max(1, (zoomBase ?? 1) * value.magnification))
                appState.gridZoom = zoom
                appState.hourHeight = fit * zoom
                gridScroll.scrollTo(y: clampedScrollY(zoomAnchorHours * fit * zoom - zoomAnchorY, hourHeight: fit * zoom))
            }
            .onEnded { _ in
                zoomBase = nil
                appState.isZooming = false
                UserDefaults.standard.set(Double(appState.gridZoom), forKey: "gridZoom")
            }
    }
    #endif

    private func weekdaySymbol(_ day: Date) -> String {
        let cal = appState.calendar
        return cal.veryShortWeekdaySymbols[cal.component(.weekday, from: day) - 1]
    }

    private var timeGutter: some View {
        // Squeezed hours (landscape with the all-day strip open) label every third.
        let labelStep = hourHeight < 12 ? 3 : 1
        return VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                let labeled = hour > 0 && hour % labelStep == 0
                HStack(spacing: 0) {
                    ForEach(settings.secondaryTZs, id: \.self) { id in
                        Group {
                            if labeled, let tz = TimeZone(identifier: id) {
                                Text(hourLabel(hour, timeZone: tz))
                                    .font(CWT.mono(9))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7) // "11:30a" in a half-hour zone
                                    .foregroundStyle(CWT.inkFaint)
                                    .offset(y: -6)
                            }
                        }
                        .frame(width: AppSettings.secondaryZoneWidth, alignment: .topTrailing)
                    }
                    Group {
                        if labeled {
                            Text(hourLabel(hour, timeZone: nil))
                                .font(CWT.mono(10))
                                .foregroundStyle(CWT.inkSoft)
                                .padding(.trailing, 5)
                                .offset(y: -6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                }
                .frame(width: gutterWidth, height: hourHeight, alignment: .top)
            }
        }
        .frame(width: gutterWidth)
        .contentShape(Rectangle())
        .contextMenu {
            Menu("Add time zone") {
                ForEach(AppSettings.curatedTimeZones.filter { !settings.secondaryTZs.contains($0) }, id: \.self) { id in
                    Button(AppSettings.timeZoneLabel(id)) { settings.secondaryTZs.append(id) }
                }
            }
            if !settings.secondaryTZs.isEmpty {
                Divider()
                ForEach(settings.secondaryTZs, id: \.self) { id in
                    Button("Remove \(AppSettings.timeZoneLabel(id))") {
                        settings.secondaryTZs.removeAll { $0 == id }
                    }
                }
            }
        }
    }

    private var hourLines: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                Color.clear
                    .frame(height: hourHeight)
                    .overlay(alignment: .top) {
                        Rectangle().fill(CWT.rule).frame(height: 1)
                    }
            }
        }
    }

    /// The day the gutter labels describe: the last displayed day, so zone
    /// offsets (DST) follow navigation. Last, not first, so a week that opens
    /// on a transition Sunday labels the six days after the switch.
    private var gutterDay: Date { appState.calendar.startOfDay(for: days.last ?? Date()) }

    private func hourLabel(_ hour: Int, timeZone: TimeZone?) -> String {
        // Wall-clock hour on gutterDay (same mapping as event placement).
        Fmt.compactHour(appState.calendar.date(atWallHours: Double(hour), in: gutterDay), timeZone: timeZone)
    }
}

/// Clips a 3-page-wide strip to one page and applies the live pan offset.
/// Observes only PanModel, so per-frame side-scroll updates re-render just
/// these three thin wrappers instead of the whole grid.
struct PagedStrip<Content: View>: View {
    @ObservedObject var pan: PanModel
    let pageWidth: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .offset(x: -pageWidth + pan.offset)
            .frame(width: pageWidth, alignment: .leading)
            .clipped()
            .coordinateSpace(name: PagedStripSpace.name)
    }
}

/// The visible page of a PagedStrip (x = 0 at its left edge).
enum PagedStripSpace { static let name = "pagedStrip" }

struct DayColumn: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    let day: Date
    let colWidth: CGFloat
    let hourHeight: CGFloat

    @State private var draftStart: CGFloat?
    @State private var draftEnd: CGFloat?

    var body: some View {
        let timed = store.events(on: day, calendar: appState.calendar).timed
        let positioned = EventLayout.layout(timed, rank: { store.sidebarRank($0.calendar?.calendarIdentifier) })
        ZStack(alignment: .topLeading) {
            if appState.calendar.isDateInWeekend(day) {
                CWT.paper3.opacity(0.55)
                    .allowsHitTesting(false)
            }
            Color.clear
                .contentShape(Rectangle())
                #if os(macOS)
                .gesture(createDrag)
                .gesture(SpatialTapGesture().onEnded { value in
                    // Single click never creates a timed event — only drags do
                    // (all-day events can still be made with one click up top).
                    if appState.availabilityMode {
                        addSlot(fromY: snap(value.location.y), toY: snap(value.location.y) + hourHeight / 2)
                    } else if appState.panelContext != nil {
                        appState.closePanel()
                    }
                })
                #endif

            #if os(iOS)
            // Long-press drops a 1-hour draft; drag adjusts; release opens the
            // editor. Sits below the event blocks so their layers win touches.
            LongPressDrag(
                onTap: { _ in
                    if appState.adjusting != nil {
                        appState.adjusting = nil
                    } else if appState.panelContext != nil {
                        appState.closePanel()
                    }
                },
                onBegan: { point in
                    draftStart = snap(point.y)
                    draftEnd = (draftStart ?? 0) + hourHeight
                },
                onMoved: { point, translation in
                    if abs(translation.height) > 8 { draftEnd = snap(point.y) }
                },
                onEnded: { completed in
                    defer {
                        draftStart = nil
                        draftEnd = nil
                    }
                    guard completed, let s = draftStart, var e = draftEnd else { return }
                    if abs(e - s) < hourHeight / 4 { e = s + hourHeight }
                    if appState.availabilityMode {
                        addSlot(fromY: min(s, e), toY: max(s, e))
                    } else {
                        createEvent(fromY: min(s, e), toY: max(s, e))
                    }
                }
            )
            #endif

            if let s = draftStart, let e = draftEnd {
                Rectangle()
                    .fill(draftColor.opacity(0.22))
                    .overlay(Rectangle().strokeBorder(draftColor.opacity(0.6)))
                    .frame(width: colWidth - 6, height: max(abs(e - s), 10))
                    .offset(x: 2, y: min(s, e))
                    .allowsHitTesting(false)
            }

            // Drag-created event awaiting save: keep its box visible while the
            // details panel is open.
            if let ctx = appState.panelContext, ctx.isNew, !ctx.event.isAllDay,
               let s = ctx.event.startDate, let e = ctx.event.endDate {
                let cal = appState.calendar
                let top = cal.wallHours(of: s, in: day), bottom = cal.wallHours(of: e, in: day)
                if top < 24, bottom > 0 {
                    let y = CGFloat(top) * hourHeight
                    let h = CGFloat(bottom - top) * hourHeight
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.22))
                        .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.6)))
                        .frame(width: colWidth - 6, height: max(h, 10))
                        .offset(x: 2, y: y)
                        .allowsHitTesting(false)
                }
            }

            ForEach(appState.availabilitySlots.filter { $0.start.isSameDay(as: day, calendar: appState.calendar) }) { slot in
                let top = appState.calendar.wallHours(of: slot.start, in: day)
                let y = CGFloat(top) * hourHeight
                let h = CGFloat(appState.calendar.wallHours(of: slot.end, in: day) - top) * hourHeight
                Rectangle()
                    .fill(CWT.signalGreen.opacity(0.25))
                    .overlay(Rectangle().strokeBorder(CWT.signalGreen.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4])))
                    .frame(width: colWidth - 6, height: max(h, 8))
                    .offset(x: 2, y: y)
                    .onTapGesture {
                        appState.availabilitySlots.removeAll { $0.id == slot.id }
                    }
            }

            ForEach(positioned) { item in
                EventBlockView(item: item, day: day, colWidth: colWidth, hourHeight: hourHeight)
            }

            if day.isSameDay(as: Date(), calendar: appState.calendar) {
                NowLine(hourHeight: hourHeight)
            }
        }
        .frame(width: colWidth, height: hourHeight * 24)
        .overlay(alignment: .leading) {
            Rectangle().fill(CWT.rule).frame(width: 1)
        }
        #if os(macOS)
        .onContinuousHover { phase in
            if case .active(let p) = phase { appState.pasteTarget = (date(atY: snap(p.y)), true) }
        }
        #endif
    }

    private var draftColor: Color {
        appState.availabilityMode ? CWT.signalGreen : .accentColor
    }

    private var createDrag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                if draftStart == nil { draftStart = snap(value.startLocation.y) }
                draftEnd = snap(value.location.y)
            }
            .onEnded { _ in
                if let s = draftStart, let e = draftEnd, abs(e - s) >= hourHeight / 8 {
                    if appState.availabilityMode {
                        addSlot(fromY: min(s, e), toY: max(s, e))
                    } else {
                        createEvent(fromY: min(s, e), toY: max(s, e))
                    }
                }
                draftStart = nil
                draftEnd = nil
            }
    }

    private func snap(_ y: CGFloat) -> CGFloat {
        // Same zoom-dependent step as event drags: 5/10/15-minute snapping.
        let minutes: CGFloat = hourHeight >= 112 ? 5 : hourHeight >= 64 ? 10 : 15
        let step = hourHeight * minutes / 60
        return (y / step).rounded() * step
    }

    private func date(atY y: CGFloat) -> Date {
        let clamped = max(0, min(y, hourHeight * 24))
        let hours = Double(clamped / hourHeight)
        return appState.calendar.date(atWallHours: hours, in: day)
    }

    private func createEvent(fromY: CGFloat, toY: CGFloat) {
        let start = date(atY: fromY)
        var end = date(atY: toY)
        if end <= start { end = start.addingTimeInterval(1800) }
        appState.newEvent(store: store, start: start, end: end)
    }

    private func addSlot(fromY: CGFloat, toY: CGFloat) {
        let start = date(atY: fromY)
        var end = date(atY: toY)
        if end <= start { end = start.addingTimeInterval(1800) }
        appState.availabilitySlots.append(AvailabilitySlot(start: start, end: end))
    }
}

struct NowLine: View {
    let hourHeight: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let y = CGFloat(Calendar.autoupdatingCurrent.wallHours(of: context.date, in: context.date)) * hourHeight
            HStack(spacing: 0) {
                Rectangle().fill(CWT.signalRed).frame(width: 5, height: 5)
                Rectangle().fill(CWT.signalRed).frame(height: 1)
            }
            .offset(y: y - 2.5)
        }
        .allowsHitTesting(false)
    }
}

struct EventBlockView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    @ObservedObject private var invoices = InvoiceLink.shared
    @Environment(\.openURL) private var openURL
    let item: PositionedEvent
    let day: Date
    let colWidth: CGFloat
    let hourHeight: CGFloat

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging = false
    @State private var moveTranslation: CGSize = .zero
    @State private var resizeDelta: CGFloat = 0
    @State private var resizingTop = false
    @State private var isResizing = false
    @State private var resizeTranslation: CGFloat = 0

    private var isEditable: Bool {
        item.event.canEdit
    }

    /// The primary copy plus any merged duplicates from other calendars.
    private var copies: [CalEvent] { [item.event] + item.duplicates }

    var body: some View {
        let cal = appState.calendar
        let top = item.event.startDate.map { cal.wallHours(of: $0, in: day) } ?? 0
        let bottom = item.event.endDate.map { cal.wallHours(of: $0, in: day) } ?? 24
        var y = CGFloat(top) * hourHeight
        var height = max(CGFloat(bottom - top) * hourHeight, 16)
        let subWidth = (colWidth - 6) / CGFloat(item.columnCount)
        let x = 2 + subWidth * CGFloat(item.column)
        let color = item.event.calendar?.displayColor ?? Color.accentColor
        let isSelected = appState.selectedKey == item.id
        let isArmed = appState.adjustingKey == item.id
        #if os(iOS)
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
        let startsHere = (item.event.startDate ?? dayStart) >= dayStart
        let endsHere = (item.event.endDate ?? dayEnd) <= dayEnd
        #endif
        let isPast = (item.event.endDate ?? Date()) < Date()
        let joinURL = MeetLink.url(for: item.event)
        let awaiting = item.event.needsMyResponse

        if isResizing {
            if resizingTop {
                y += resizeDelta
                height = max(height - resizeDelta, hourHeight / 4)
            } else {
                height = max(height + resizeDelta, hourHeight / 4)
            }
        }

        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Text(item.event.title ?? "Untitled")
                    .font(CWT.mono(11))
                    .lineLimit(height > 32 ? 2 : 1)
                if joinURL != nil, height > 20, subWidth > 60 {
                    Image(systemName: "video.fill")
                        .font(CWT.mono(8))
                }
                if invoices.billed.contains(item.event.id) {
                    Image(systemName: "dollarsign")
                        .font(CWT.mono(8))
                }
            }
            if height > 34 || isResizing || isDragging, let s = item.event.startDate, let e = item.event.endDate {
                // Live readout: while resizing/moving, show the times the
                // commit would produce (deltas are already snapped).
                let resizeMin = Double(resizeDelta / hourHeight) * 60
                let moveMin = Double(dragOffset.height / hourHeight) * 60
                let ds = isResizing ? (resizingTop ? s.addingTimeInterval(resizeMin * 60) : s)
                       : isDragging ? s.addingTimeInterval(moveMin * 60) : s
                let de = isResizing ? (resizingTop ? e : e.addingTimeInterval(resizeMin * 60))
                       : isDragging ? e.addingTimeInterval(moveMin * 60) : e
                Text(Fmt.interval.string(from: ds, to: de))
                    .font(CWT.mono(9))
                    .opacity(0.75)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(color)
        .padding(.leading, 4 + CalendarStrips.totalWidth(count: copies.count))
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .frame(width: max(subWidth - 2, 12), height: height, alignment: .topLeading)
        .background(Rectangle().fill(color.opacity(
            awaiting ? 0.07 : isSelected || isArmed ? 0.28 : 0.16
        )))
        .overlay(alignment: .leading) {
            // One strip per calendar this event lives on; dashed = awaiting my RSVP.
            CalendarStrips(copies: copies)
                .padding(.vertical, 1)
        }
        .clipShape(Rectangle())
        .overlay { if item.event.myParticipantStatus == .declined { DeclinedSlash(color: color) } }
        .overlay {
            if awaiting {
                Rectangle()
                    .strokeBorder(color, style: StrokeStyle(lineWidth: isSelected ? 1.8 : 1.2, dash: [4, 3]))
            } else if isSelected || isArmed {
                Rectangle().strokeBorder(color, lineWidth: 1.5)
            }
        }
        #if os(macOS)
        .overlay(alignment: .top) {
            if showsResizeHandles(isSelected: isSelected) {
                resizeHandle(top: true)
            }
        }
        .overlay(alignment: .bottom) {
            if showsResizeHandles(isSelected: isSelected) {
                resizeHandle(top: false)
            }
        }
        #endif
        .opacity((isDragging ? 0.7 : 1) * (isPast && !isSelected && !isArmed ? 0.55 : 1))
        #if os(iOS)
        .overlay {
            LongPressDrag(
                onTap: { _ in appState.select(item.event) },
                onBegan: { _ in
                    guard isEditable, !appState.availabilityMode else { return }
                    isDragging = true
                    moveTranslation = .zero
                    // Stays armed after the finger lifts: handles + Delete bar.
                    appState.adjusting = item.event
                },
                onMoved: { _, translation in
                    guard isDragging else { return }
                    moveTranslation = translation
                    dragOffset = snappedMoveOffset(translation)
                },
                onEnded: { completed in
                    defer {
                        isDragging = false
                        dragOffset = .zero
                        moveTranslation = .zero
                    }
                    guard completed, isEditable, isDragging else { return }
                    commitMove(moveTranslation)
                }
            )
        }
        // Above the move layer, so a touch on a handle resizes instead.
        // Each handle only shows on the day segment that holds that edge.
        .overlay(alignment: .top) {
            if showsResizeHandles(isSelected: isSelected || isArmed), startsHere {
                touchHandle(top: true, color: color, blockHeight: height)
            }
        }
        .overlay(alignment: .bottom) {
            if showsResizeHandles(isSelected: isSelected || isArmed), endsHere {
                touchHandle(top: false, color: color, blockHeight: height)
            }
        }
        .zIndex(isArmed ? 1 : 0)
        #endif
        .offset(x: x + dragOffset.width, y: y + dragOffset.height)
        .onTapGesture { appState.select(item.event) }
        #if os(macOS)
        .gesture(moveDrag)
        .contextMenu { contextMenuItems(joinURL: joinURL) }
        #endif
    }

    /// On touch, handles appear only on the selected event so drags on
    /// unselected blocks scroll the grid (Notion Calendar behavior).
    private func showsResizeHandles(isSelected: Bool) -> Bool {
        guard isEditable, !appState.availabilityMode else { return false }
        #if os(iOS)
        return isSelected
        #else
        return true
        #endif
    }

    @ViewBuilder
    private func contextMenuItems(joinURL: URL?) -> some View {
        if item.event.attendees?.isEmpty == false {
            Menu("RSVP") {
                Button("Going") { rsvp(.accepted) }
                Button("Maybe") { rsvp(.tentative) }
                Button("Not going") { rsvp(.declined) }
            }
        }
        if let joinURL {
            Button {
                openURL(joinURL)
            } label: {
                Label("Join meeting", systemImage: "video")
            }
        }
        Button {
            appState.select(item.event)
        } label: {
            Label("Open", systemImage: "sidebar.right")
        }
        #if os(macOS)
        Button {
            appState.copyEvent(item.event, store: store)
        } label: {
            Label("Copy", systemImage: "doc.on.doc")
        }
        #endif
        if isEditable {
            Button {
                store.duplicate(item.event)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Menu("Move to calendar") {
                ForEach(store.writableCalendars, id: \.calendarIdentifier) { cal in
                    Button(cal.title) { store.move(item.event, to: cal) }
                }
            }
        }
        Button {
            Clipboard.copy(item.event.title ?? "")
        } label: {
            Label("Copy title", systemImage: "doc.on.doc")
        }
        Button {
            appState.billEvent(item.event)
        } label: {
            Label(invoices.billed.contains(item.event.id) ? "Bill to another invoice…" : "Bill to invoice…", systemImage: "dollarsign.circle")
        }
        if isEditable {
            Divider()
            Button(role: .destructive) {
                appState.requestDelete(item.event, store: store)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func rsvp(_ status: ParticipantStatus) {
        let event = item.event
        let s = store
        Task { await s.respond(event, status: status) }
    }

    private func resizeHandle(top: Bool) -> some View {
        Color.clear
            .frame(height: 7)
            .contentShape(Rectangle())
            #if os(macOS)
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            #endif
            .gesture(
                // Global space: the handle MOVES with the resize preview, so
                // a local-space translation oscillated between snap steps
                // (the applied delta fed back into the measurement — jitter).
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        isResizing = true
                        resizingTop = top
                        // Live preview snaps to the zoom-dependent step
                        let step = hourHeight * snapMinutes / 60
                        resizeDelta = (value.translation.height / step).rounded() * step
                    }
                    .onEnded { value in
                        defer {
                            isResizing = false
                            resizeDelta = 0
                        }
                        commitResize(top: top, translation: value.translation.height)
                    }
            )
    }

    private func commitResize(top: Bool, translation: CGFloat) {
        let minutes = (Double(translation / hourHeight) * 60 / snapMinutes).rounded() * snapMinutes
        guard minutes != 0 else { return }
        let snapshot = EventSnapshot(item.event)
        if top {
            let newStart = appState.calendar.date(item.event.startDate, movedByWallMinutes: minutes)
            guard newStart < item.event.endDate else { return }
            item.event.startDate = newStart
        } else {
            let newEnd = appState.calendar.date(item.event.endDate, movedByWallMinutes: minutes)
            guard newEnd > item.event.startDate else { return }
            item.event.endDate = newEnd
        }
        appState.commitChange(to: item.event, snapshot: snapshot, isNew: false, store: store)
    }

    #if os(iOS)
    /// Finger-sized start/end handle: a visible knob on the edge with a touch
    /// strip that reaches 18pt outside the block and a little way inside it
    /// (less on short blocks, so the middle still moves and opens the event).
    private func touchHandle(top: Bool, color: Color, blockHeight: CGFloat) -> some View {
        let outside: CGFloat = 18
        let inside = min(12, blockHeight / 4)
        return Color.clear
            .frame(height: outside + inside)
            .overlay(alignment: top ? .topTrailing : .bottomLeading) {
                Rectangle().fill(CWT.paper)
                    .overlay(Rectangle().strokeBorder(color, lineWidth: 1.5))
                    .frame(width: 11, height: 11)
                    .padding(.horizontal, 8)
                    .padding(top ? .top : .bottom, outside - 5.5)
            }
            .overlay {
                LongPressDrag(
                    minimumPressDuration: 0,
                    haptic: false,
                    onBegan: { _ in
                        isResizing = true
                        resizingTop = top
                        resizeTranslation = 0
                        resizeDelta = 0
                    },
                    onMoved: { _, translation in
                        resizeTranslation = translation.height
                        let step = hourHeight * snapMinutes / 60
                        let snapped = (translation.height / step).rounded() * step
                        if snapped != resizeDelta { Haptics.tick() }
                        resizeDelta = snapped
                    },
                    onEnded: { completed in
                        let translation = resizeTranslation
                        isResizing = false
                        resizeDelta = 0
                        resizeTranslation = 0
                        guard completed else { return }
                        commitResize(top: top, translation: translation)
                        // The key includes the start time; keep the event armed.
                        appState.adjusting = item.event
                    }
                )
            }
            .offset(y: top ? -outside : outside)
    }
    #endif

    /// Minute snap step for drags, finer as the hour scale zooms in.
    private var snapMinutes: Double {
        if hourHeight >= 112 { return 5 }
        if hourHeight >= 64 { return 10 }
        return 15
    }

    /// Live preview snaps to the zoom-dependent step and whole day columns
    private func snappedMoveOffset(_ translation: CGSize) -> CGSize {
        let step = hourHeight * snapMinutes / 60
        return CGSize(
            width: (translation.width / colWidth).rounded() * colWidth,
            height: (translation.height / step).rounded() * step
        )
    }

    private func commitMove(_ translation: CGSize) {
        let minuteDelta = (Double(translation.height / hourHeight) * 60 / snapMinutes).rounded() * snapMinutes
        let dayDelta = (translation.width / colWidth).rounded()
        guard minuteDelta != 0 || dayDelta != 0 else { return }
        // Days move by the calendar, not by 86,400 s: across a DST change the
        // block previewed at 9:00 used to be saved at 10:00 (or 8:00).
        let cal = appState.calendar
        let oldStart: Date = item.event.startDate
        let newStart = cal.date(cal.date(byAdding: .day, value: Int(dayDelta), to: oldStart) ?? oldStart,
                                movedByWallMinutes: minuteDelta)
        let interval = newStart.timeIntervalSince(oldStart)
        var isOption = false
        #if os(macOS)
        isOption = NSEvent.modifierFlags.contains(.option)
        #endif
        if isOption {
            store.duplicate(item.event, dayOffset: interval / 86400)
        } else {
            let snapshot = EventSnapshot(item.event)
            item.event.startDate = item.event.startDate.addingTimeInterval(interval)
            item.event.endDate = item.event.endDate.addingTimeInterval(interval)
            appState.commitChange(to: item.event, snapshot: snapshot, isNew: false, store: store)
        }
    }

    #if os(macOS)
    private var moveDrag: some Gesture {
        // Global space: the block follows the preview offset, so a
        // local-space translation would feed back and jitter (see resize).
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { value in
                guard isEditable else { return }
                isDragging = true
                dragOffset = snappedMoveOffset(value.translation)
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
    #endif

}
