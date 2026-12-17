import SwiftUI
#if os(iOS)
import UIKit
#endif

struct RootView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    @EnvironmentObject var settings: AppSettings
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var isCompact: Bool {
        #if os(iOS)
        return sizeClass == .compact
        #else
        return false
        #endif
    }

    var body: some View {
        @Bindable var appState = appState
        Group {
            if isCompact {
                // iPhone: the grid directly; calendar list lives in a sheet
                // (a collapsed NavigationSplitView would strand users on the
                // sidebar with no path to the detail column). The stack only
                // hosts iPhone Duo's side bar (CalendarChrome); its own bar
                // is hidden everywhere else.
                NavigationStack { CalendarDetailView() }
                    .sheet(isPresented: $appState.showCalendarsSheet) {
                        NavigationStack { SidebarView() }
                    }
            } else {
                NavigationSplitView(columnVisibility: $appState.columnVisibility) {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
                } detail: {
                    // Drawer overlays the calendar instead of pushing it aside.
                    CalendarDetailView()
                        .overlay(alignment: .trailing) {
                            if let ctx = appState.panelContext {
                                EventPanelView(context: ctx)
                                    .id(ctx.id)
                                    .frame(width: 320)
                                    .frame(maxHeight: .infinity)
                                    .overlay(alignment: .leading) { CWT.rule.frame(width: 1) }
                                    .transition(.move(edge: .trailing))
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: appState.panelContext == nil)
                }
            }
        }
        .task {
            await store.requestAccess()
            // Don't rely on onChange(accessState) for the first fetch: the
            // accounts sink can flip it to .granted before this view attaches,
            // so no change ever fires and the window stays empty until a
            // keypress moves the date.
            fetchVisible()
            #if os(macOS)
            KeyMonitor.install(appState: appState, store: store)
            #endif
        }
        .onChange(of: appState.currentDate) { fetchVisible() }
        .onChange(of: appState.viewMode) {
            appState.adjusting = nil
            fetchVisible()
        }
        .onChange(of: store.accessState) { fetchVisible() }
        .onChange(of: store.events) { reresolveSelection() }
        .sheet(item: compactSheetBinding) { ctx in
            NavigationStack {
                EventPanelView(context: ctx, isSheet: true)
            }
        }
        .overlay {
            // Always mounted, shown by opacity: inserting the palette on
            // demand wedged its first open (the insertion transaction left
            // the subtree's updates dead — typing searched but the list
            // never changed). A mounted-but-hidden view has no insertion.
            CommandPalette()
                .opacity(appState.paletteOpen ? 1 : 0)
                .allowsHitTesting(appState.paletteOpen)
        }
        .overlay(alignment: .bottom) {
            if appState.availabilityMode {
                AvailabilityBar()
                    .padding(.bottom, 16)
            } else if let event = appState.adjusting {
                AdjustBar(event: event)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let toast = appState.toast {
                Text(toast)
                    .font(CWT.mono(12))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(CWT.paper)
                    .overlay(Rectangle().strokeBorder(CWT.ink, lineWidth: 1))
                    .padding(14)
                    // Clear of the armed event's Delete / Done bar.
                    .padding(.bottom, appState.adjusting == nil ? 0 : 56)
                    .task {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        appState.toast = nil
                    }
            }
        }
        .confirmationDialog(
            "This is a repeating event.",
            isPresented: $appState.showSpanDialog,
            titleVisibility: .visible
        ) {
            Button("This event only") { appState.resolveSpanAction(span: .thisEvent, store: store) }
            Button("This and all future events") { appState.resolveSpanAction(span: .futureEvents, store: store) }
            Button("Cancel", role: .cancel) { appState.resolveSpanAction(span: nil, store: store) }
        }
        .confirmationDialog(
            store.notifyPrompt.map { "\($0.title) — email \($0.guestCount == 1 ? "the guest" : "\($0.guestCount) guests")?" } ?? "",
            isPresented: Binding(get: { store.notifyPrompt != nil }, set: { if !$0 { store.resolveNotifyPrompt(false) } }),
            titleVisibility: .visible
        ) {
            Button("Send email") { store.resolveNotifyPrompt(true) }
            Button("Don't send") { store.resolveNotifyPrompt(false) }
        } message: {
            Text("Google notifies guests by email. You can change the default in Settings.")
        }
        .onChange(of: store.toast) { _, message in
            if let message { appState.toast = message; store.toast = nil }
        }
        .sheet(isPresented: $appState.showSettingsSheet) {
            NavigationStack {
                SettingsView()
                    .environmentObject(settings)
                    .environmentObject(store)
                    .navigationTitle("Settings")
                    #if os(iOS)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { appState.showSettingsSheet = false }
                        }
                    }
                    #endif
            }
        }
    }

    private var compactSheetBinding: Binding<EditorContext?> {
        Binding(
            get: { isCompact ? appState.panelContext : nil },
            set: { appState.panelContext = $0 }
        )
    }

    private func fetchVisible() {
        let cal = appState.calendar
        var interval: DateInterval?
        switch appState.viewMode {
        case .month:
            let days = cal.monthGrid(for: appState.currentDate)
            if let first = days.first, let last = days.last {
                interval = DateInterval(start: first, end: cal.date(byAdding: .day, value: 1, to: last) ?? last)
            }
        case .year:
            let year = cal.component(.year, from: appState.currentDate)
            if let jan1 = cal.date(from: DateComponents(year: year, month: 1, day: 1)),
               let nextJan = cal.date(from: DateComponents(year: year + 1, month: 1, day: 8)) {
                interval = DateInterval(start: cal.startOfWeek(for: jan1), end: nextJan)
            }
        default:
            let days = appState.visibleDays
            if let first = days.first, let last = days.last {
                interval = DateInterval(start: cal.startOfDay(for: first), end: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: last)) ?? last)
            }
        }
        if let interval { store.ensureFetched(interval) }
    }

    /// After a store refresh, re-point the open panel at the refreshed event instance.
    private func reresolveSelection() {
        // The armed event follows reloads; it disarms once it is gone (deleted,
        // a cancelled series edit, or scrolled out of the fetched range).
        if let armed = appState.adjusting {
            let key = eventKey(armed)
            let match = store.events.first(where: { eventKey($0) == key })
            if match !== armed { appState.adjusting = match }
        }
        guard let ctx = appState.panelContext, !ctx.isNew else { return }
        let key = eventKey(ctx.event)
        if let match = store.events.first(where: { eventKey($0) == key }), match !== ctx.event {
            appState.panelContext = EditorContext(event: match, isNew: false)
        }
    }
}

struct CalendarDetailView: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var didSetInitialMode = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if store.accessState == .denied {
                AccessDeniedView()
            } else {
                // No fades: each layer is opaque and the deeper view draws on
                // top, so zooms are pure geometry — the top view covers or
                // reveals the one below. During a grid↔month zoom BOTH views
                // stay mounted (gridMonthOverlap): the grid's header strip and
                // the month's rows are live the whole time; the only motion is
                // the grid's hour section folding, and the hidden view
                // unmounts after the fold. .transition sits INSIDE the .id
                // identity boundary — outside it, the id swap replaces the
                // subtree without ever consulting the transition.
                GeometryReader { geo in
                    // Read INSIDE this closure, next to gridMonthOverlap: read
                    // in the outer body, a transaction changing both let this
                    // closure re-run with the new overlap and a stale family —
                    // removing the MonthView, then rebuilding it from scratch.
                    let family = appState.viewMode.zoomFamily
                    let sheetTravel = max(geo.size.height - appState.stripBottomY, 0).snapped
                    ZStack {
                        if family == .year {
                            YearView(initialWeek: appState.calendar.date(from: DateComponents(
                                year: appState.calendar.component(.year, from: appState.currentDate), month: 1, day: 1))
                                .map { appState.calendar.startOfWeek(for: $0) })
                                .background(CWT.paper)
                                .transition(zoomTransition)
                                .id(ZoomFamily.year)
                                .zIndex(0)
                        }
                        // Under the grid: mid-slide, or parked below the
                        // viewport between visits (AppState.monthParked).
                        let monthUnder = appState.gridMonthOverlap || (family == .grid && appState.monthParked)
                        if family == .month || monthUnder {
                            // Grid↔month zoom: the real MonthView is itself
                            // the sliding layer (it used to be a throwaway
                            // sheet of rows, with the MonthView mounted again
                            // at cleanup — building every month row twice).
                            // While overlapping, its header + top week are
                            // clipped away so the grid's pinned strip is the
                            // only copy of the current week, and the rest
                            // slides up over the hour grid (or down off it).
                            // Settling is just dropping the clip — the rows
                            // under it are pixel-identical to the strip.
                            let clipTop = monthUnder ? appState.stripBottomY : 0
                            MonthView(initialWeek: appState.calendar.startOfWeek(
                                for: appState.monthScrollTarget ?? appState.currentDate))
                                .background(CWT.paper)
                                .padding(.top, -clipTop)
                                .clipped()
                                .padding(.top, clipTop)
                                .offset(y: monthUnder && !appState.monthCover ? sheetTravel : 0)
                                // Scoped to monthCover so the slide always
                                // animates (and nothing else rides along) no
                                // matter what shares the update cycle.
                                .animation(AppState.zoomAnimation, value: appState.monthCover)
                                .transition(zoomTransition)
                                .id(ZoomFamily.month)
                                .zIndex(3)
                        }
                        if family == .grid || (family == .month && appState.gridParked) {
                            TimeGridView(days: family == .grid ? appState.visibleDays : appState.gridParkedDays)
                                .transition(zoomTransition)
                                .id(ZoomFamily.grid)
                                .zIndex(2)
                        }
                    }
                    .clipped()
                    .coordinateSpace(name: "calBody")
                }
            }
        }
        #if os(iOS)
        .modifier(CalendarChrome())
        #endif
        .background(CWT.paper)
        #if os(macOS)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .navigation) { HeaderBar(part: .title) }.bare()
            ToolbarItem { Spacer() }.bare()
            ToolbarItem { HeaderBar(part: .controls) }.bare()
        }
        #endif
        .onAppear {
            #if os(iOS)
            if !didSetInitialMode, sizeClass == .compact,
               UserDefaults.standard.string(forKey: "lastViewMode") == nil {
                // Direct set: the launch default should not play a zoom.
                // A saved mode from the last quit wins over this default.
                appState.viewMode = .days(3)
            }
            #endif
            didSetInitialMode = true
        }
    }

    /// Apple Calendar-style zoom. Zooming out (week → month → year), the
    /// current view collapses vertically into the row band it occupies in the
    /// shallower view while that view's other rows slide in from above and
    /// below; zooming in plays the reverse — the band stretches to fill the
    /// screen as the deeper view grows out of it.
    private var zoomTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let spec = appState.zoomSpec
        // Grid↔month mounts/unmounts are instant; the fold itself is layout
        // animation inside the grid, not a view transition.
        guard spec.kind == .band, spec.direction != 0, spec.scale > 1 else { return .identity }
        let anchor = UnitPoint(x: 0.5, y: spec.anchorY)
        let identity = RowBandZoom(scaleY: 1, anchor: anchor)
        let stretched = RowBandZoom(scaleY: spec.scale, anchor: anchor)
        let collapsed = RowBandZoom(scaleY: 1 / spec.scale, anchor: anchor)
        if spec.direction > 0 {
            return .asymmetric(
                insertion: .modifier(active: collapsed, identity: identity),
                removal: .modifier(active: stretched, identity: identity)
            )
        } else {
            return .asymmetric(
                insertion: .modifier(active: stretched, identity: identity),
                removal: .modifier(active: collapsed, identity: identity)
            )
        }
    }
}

/// Vertical scale about a fixed anchor row — no fade. The anchor keeps the
/// shared week band pinned in place while the rest of the view compresses or
/// expands around it.
private struct RowBandZoom: ViewModifier {
    var scaleY: CGFloat
    var anchor: UnitPoint

    func body(content: Content) -> some View {
        content.scaleEffect(x: 1, y: scaleY, anchor: anchor)
    }
}

struct HeaderBar: View {
    @EnvironmentObject var store: CalendarStore
    @Environment(AppState.self) var appState
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #else
    @Environment(\.openSettings) private var openSettings
    #endif

    private var showsCalendarsButton: Bool {
        #if os(iOS)
        return sizeClass == .compact
        #else
        return false
        #endif
    }

    /// Compact controls on iOS keep the bar short.
    private var barControlSize: ControlSize {
        #if os(iOS)
        return .mini
        #else
        return .small
        #endif
    }

    /// macOS puts the two halves in the window's title bar (one row, no
    /// separate header); iOS draws the whole bar above the calendar. The
    /// single-control parts are the items of iPhone Duo's side bar
    /// (SideBarChrome), which draws the chrome itself.
    enum Part { case all, title, controls, month, calendars, today, view, share, search, add }
    var part = Part.all

    private var chrome: BarChrome { chrome(prominent: false) }
    private func chrome(prominent: Bool) -> BarChrome {
        BarChrome(prominent: prominent, bare: ![.all, .title, .controls].contains(part))
    }

    var body: some View {
        switch part {
        case .all: HStack(spacing: 10) { title; Spacer(); controls }.modifier(BarPadding())
        case .title: title
        case .controls: HStack(spacing: 8) { controls }.font(CWT.mono(11))
        case .month:
            // The side bar is one control wide: month over year.
            VStack(spacing: 2) {
                Text(appState.currentDate, format: .dateTime.month(.abbreviated))
                Text(appState.currentDate, format: .dateTime.year())
                if store.isRefreshing { ProgressView().controlSize(.mini) }
            }
            .font(CWT.mono(11))
        case .calendars: calendarsButton
        case .today: todayButton
        case .view: viewMenu
        case .share: shareButton
        case .search: searchButton
        case .add: addButton
        }
    }

    private struct BarPadding: ViewModifier {
        func body(content: Content) -> some View {
            // Bordered controls don't inherit the root environment font.
            content.font(CWT.mono(11)).padding(.horizontal, 10).padding(.vertical, 3)
        }
    }

    private var calendarsButton: some View {
        Button {
            appState.showCalendarsSheet = true
        } label: {
            Label("Calendars", systemImage: "sidebar.leading").labelStyle(.iconOnly)
        }
    }

    @ViewBuilder private var title: some View {
            if showsCalendarsButton {
                calendarsButton
                    .buttonStyle(.bordered)
                    .controlSize(barControlSize)
            }
            Text(Fmt.monthYear.string(from: appState.currentDate))
                #if os(iOS)
                .font(CWT.mono(12))
                #else
                .font(CWT.mono(15))
                #endif
                .lineLimit(1)
    }

    @ViewBuilder private var controls: some View {
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .padding(.trailing, 2)
            }
            todayButton
            viewMenu
            shareButton
            searchButton
            addButton
    }

    private var todayButton: some View {
        Button("Today") { appState.goToToday() }
            .modifier(chrome)
            // Never wraps: the month title gives way instead.
            .lineLimit(1)
            .fixedSize()
            .help("Today (T)")
    }

    private var shareButton: some View {
        Button {
            appState.toggleAvailabilityMode()
        } label: {
            Label("Share availability", systemImage: "square.and.arrow.up.on.square").labelStyle(.iconOnly)
        }
        .modifier(chrome(prominent: appState.availabilityMode))
        .help("Share availability (S)")
    }

    private var searchButton: some View {
        Button {
            appState.paletteOpen = true
        } label: {
            Label("Search", systemImage: "magnifyingglass").labelStyle(.iconOnly)
        }
        .modifier(chrome)
        .help("Search & commands (⌘K)")
    }

    private var addButton: some View {
            // No accounts yet: a disabled prominent button renders nearly invisible
            // on iOS, so show a plain one that leads to Settings instead.
            Button {
                if store.accessState == .granted {
                    appState.newEvent(store: store)
                } else {
                    #if os(iOS)
                    appState.showSettingsSheet = true
                    #else
                    openSettings()
                    #endif
                }
            } label: {
                Label("New event", systemImage: "plus").labelStyle(.iconOnly)
            }
            .modifier(chrome(prominent: store.accessState == .granted))
            .help(store.accessState == .granted ? "New event (C)" : "Add a Google account in Settings")
    }

    private var viewMenu: some View {
        Menu {
            Button { appState.setViewMode(.day) } label: { menuLabel("Day", "D", appState.viewMode == .day) }
            Button { appState.setViewMode(.week) } label: { menuLabel("Week", "W", appState.viewMode == .week) }
            Button { appState.setViewMode(.month) } label: { menuLabel("Month", "M", appState.viewMode == .month) }
            Button { appState.setViewMode(.year) } label: { menuLabel("Year", "Y", appState.viewMode == .year) }
            Divider()
            ForEach([2, 3, 4, 5, 9], id: \.self) { n in
                Button { appState.setViewMode(.days(n)) } label: {
                    menuLabel("\(n) days", "\(n)", appState.viewMode == .days(n))
                }
            }
        } label: {
            Text(appState.viewMode.title)
        }
        .menuStyle(.button)
        .modifier(chrome)
        .fixedSize()
        .help("Day (D) · Week (W) · Month (M) · 1–9 days")
    }

    @ViewBuilder
    private func menuLabel(_ title: String, _ key: String, _ selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}

/// Header button look. iOS: system bordered minis. macOS: the header lives
/// in the window toolbar, which strips system button borders and fonts, so
/// the chip is drawn here (square, Space Mono, ink fill when prominent).
struct BarChrome: ViewModifier {
    var prominent = false
    /// iPhone Duo's side bar draws its own glass; only the type is ours.
    var bare = false
    func body(content: Content) -> some View {
        #if os(iOS)
        if bare {
            if prominent, #available(iOS 26.0, *) {
                content.buttonStyle(.glassProminent).prominentLabel().font(CWT.mono(11))
            } else {
                content.font(CWT.mono(11))
            }
        } else {
            content
                .buttonStyle(prominent ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
                .prominentLabel(prominent)
                .controlSize(.mini)
        }
        #else
        content.buttonStyle(Chip(prominent: prominent))
        #endif
    }

    #if os(macOS)
    private struct Chip: ButtonStyle {
        let prominent: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(CWT.mono(11))
                .foregroundStyle(prominent ? CWT.paper : CWT.ink)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(prominent ? CWT.ink : CWT.paper3)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(Rectangle())
        }
    }
    #endif
}

#if os(iOS)
/// The iOS chrome around the calendar: the HeaderBar on top, or — where
/// iPhone Duo stacks its bars down the hardware side (closed, and open in
/// landscape) — the same controls as items in that side bar, which hands the
/// header's row back to the calendar.
struct CalendarChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(SideBarChrome())
        } else {
            content.modifier(TopBarChrome(sideBar: false))
        }
    }
}

private struct TopBarChrome: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    var sideBar: Bool

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if !sideBar {
                HeaderBar()
                Divider()
            }
            content
        }
        // The side bar's stack still reserves a strip for a top bar that
        // has nothing in it; the header ran to the top edge, so the
        // calendar does too.
        .ignoresSafeArea(.container, edges: sideBar ? .top : [])
        // The compact layout's NavigationStack is there only for the side
        // bar; a split view keeps its bar (it holds the sidebar toggle).
        .toolbar(sideBar || sizeClass != .compact ? .automatic : .hidden, for: .navigationBar)
    }
}

@available(iOS 27.1, *)
private struct SideBarChrome: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var edge
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .modifier(TopBarChrome(sideBar: edge != nil))
            .toolbar {
                if edge != nil {
                    item(.month).sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    if sizeClass == .compact { item(.calendars) }
                    item(.today)
                    item(.view)
                    item(.share)
                    item(.search)
                    ToolbarItem(placement: .bottomBar) { HeaderBar(part: .add) }
                }
            }
    }

    /// Text items lie flat by default; these all fit the bar's width.
    private func item(_ part: HeaderBar.Part) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { HeaderBar(part: part) }
            .axisBehavior(.verticalPreferred)
    }
}
#endif

#if os(macOS)
extension ToolbarContent {
    /// macOS 26 wraps every toolbar item in a glass capsule; the header's
    /// own bordered controls are the only chrome wanted.
    @ToolbarContentBuilder func bare() -> some ToolbarContent {
        if #available(macOS 26.0, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}
#endif

/// Type-erased button style so a style can be chosen conditionally.
struct AnyButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) {
        make = { AnyView(Button($0).buttonStyle(style)) }
    }
    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}

struct AvailabilityBar: View {
    @Environment(AppState.self) var appState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "cursorarrow.and.square.on.square.dashed")
            Text(appState.availabilitySlots.isEmpty
                 ? "Drag on the calendar to select available times"
                 : "\(appState.availabilitySlots.count) slot\(appState.availabilitySlots.count == 1 ? "" : "s") selected")
                .font(CWT.mono(12))
            if !appState.availabilitySlots.isEmpty {
                Button("Copy availability") {
                    Clipboard.copy(appState.availabilityText())
                    appState.toggleAvailabilityMode()
                }
                .buttonStyle(.borderedProminent)
                .prominentLabel()
                .controlSize(.small)
                Button("Clear") { appState.availabilitySlots.removeAll() }
                    .controlSize(.small)
            }
            Button("Done") { appState.toggleAvailabilityMode() }
                .controlSize(.small)
                .help("Esc")
        }
        .font(CWT.mono(11))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(CWT.paper)
        .overlay(Rectangle().strokeBorder(CWT.ink, lineWidth: 1))
    }
}

/// Shown while an event is armed by a long-press on the grid (iOS).
struct AdjustBar: View {
    @Environment(AppState.self) var appState
    @EnvironmentObject var store: CalendarStore
    let event: CalEvent

    var body: some View {
        HStack(spacing: 12) {
            Text(event.title ?? "Untitled")
                .font(CWT.mono(12))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                appState.adjusting = nil
                appState.requestDelete(event, store: store)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button("Done") { appState.adjusting = nil }
        }
        .font(CWT.mono(12))
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(CWT.paper)
        .overlay(Rectangle().strokeBorder(CWT.ink, lineWidth: 1))
    }
}

struct AccessDeniedView: View {
    @Environment(AppState.self) var appState
    @ObservedObject private var accounts = AccountManager.shared
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(CWT.mono(40))
                .foregroundStyle(CWT.inkSoft)
            Text("No Google account connected")
                .font(CWT.mono(13))
            Text("Fork Calendar talks to Google Calendar directly. Sign in with each account you want to see.")
                .font(CWT.mono(12))
                .foregroundStyle(CWT.inkSoft)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if settings.googleClientID.isEmpty {
                #if os(macOS)
                SettingsLink { Text("Open Settings to add an OAuth client…") }
                #else
                Button("Open Settings to add an OAuth client…") { appState.showSettingsSheet = true }
                #endif
            } else {
                Button(accounts.isSigningIn ? "Waiting for Google…" : "Add Google account…") {
                    Task { await accounts.addAccount() }
                }
                .buttonStyle(.borderedProminent)
                .prominentLabel()
                .disabled(accounts.isSigningIn)
            }
            if !accounts.statusMessage.isEmpty {
                Text(accounts.statusMessage)
                    .font(CWT.mono(10))
                    .foregroundStyle(CWT.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
