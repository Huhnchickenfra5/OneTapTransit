import SwiftUI

// Layout follows Apple's watchOS guidance: the one answer you need first, in large type; a short list
// you scroll with the Digital Crown; at most one level of detail. All text uses system text styles,
// so it grows with the watch's own text-size setting (Settings > Display & Brightness > Text Size).
// Two pages: "Nearby" (the closest station fills the first screen with as many departures as fit, then
// the next two stations), and your trip. On the watch they are vertical pages: turn the Digital Crown
// past the end of one to reach the other. Each page has its own tint.

// MARK: - Root

struct TripsScreen: View {
    @ObservedObject var store: TripStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        pages
            .onAppear { store.refreshIfStale() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { store.refreshIfStale() }
            }
    }

    #if os(watchOS)
    private var pages: some View {
        NavigationStack {
            TabView {
                nearbyPage
                    .navigationTitle("Nearby")
                    .containerBackground(Palette.nearby.gradient, for: .tabView)
                tripPage
                    .navigationTitle("Trip")
                    .containerBackground(Palette.accent.gradient, for: .tabView)
            }
            .tabViewStyle(.verticalPage)
        }
    }
    #else
    private var pages: some View {
        TabView {
            NavigationStack {
                nearbyPage.navigationTitle("Nearby")
            }
            .tabItem { Label("Nearby", systemImage: "location.fill") }
            NavigationStack {
                tripPage.navigationTitle("Trip")
            }
            .tabItem { Label("Trip", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }
        }
    }
    #endif

    @ViewBuilder private var nearbyPage: some View {
        if let nearby = store.nearby, !nearby.boards.isEmpty {
            NearbyPage(state: nearby, store: store)
        } else if let message = store.nearby?.error ?? store.status.failureMessage, !store.isBusy {
            MessageView(message: message) { store.refresh() }
        } else {
            LoadingView(locating: store.status == .locating)
        }
    }

    @ViewBuilder private var tripPage: some View {
        if let plan = store.plan {
            PlanList(plan: plan, store: store)
        } else if let message = store.status.failureMessage {
            MessageView(message: message) { store.refresh() }
        } else {
            LoadingView(locating: store.status == .locating)
        }
    }
}

// MARK: - Nearby

/// The closest station fills exactly the first screen; the crown then scrolls to the next two.
struct NearbyPage: View {
    let state: NearbyState
    @ObservedObject var store: TripStore

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let nearest = state.boards.first {
                        NavigationLink {
                            StationBoardScreen(fallback: nearest, store: store)
                        } label: {
                            NearestStation(board: nearest)
                                .frame(height: max(geo.size.height - 4, 120), alignment: .top)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(state.boards.dropFirst()) { board in
                        NavigationLink {
                            StationBoardScreen(fallback: board, store: store)
                        } label: {
                            StationCard(board: board)
                        }
                        .buttonStyle(.plain)
                    }
                    RefreshButton(store: store)
                        .padding(.top, 4)
                    StatusLine(store: store)
                }
                .padding(.horizontal, 2)
            }
        }
    }
}

/// The closest station: a one-line name, then one line per departure, as many as fit on the screen.
struct NearestStation: View {
    let board: Board

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StationTitle(station: board.station, large: true)
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let upcoming = board.upcoming(now: context.date)
                if let error = board.error {
                    Text(error)
                        .font(.body)
                        .foregroundStyle(.orange)
                } else if upcoming.isEmpty {
                    Text("No departures in the next hour.")
                        .font(.headline)
                } else {
                    let must = board.firstOfEachMode(upcoming)
                    FitColumn(spacing: 5) {
                        ForEach(upcoming) { departure in
                            CompactDepartureRow(departure: departure, now: context.date, large: true)
                                .layoutValue(key: MustShow.self, value: must.contains(departure.id))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
        .contentShape(Rectangle())
    }
}

/// The next stations: name and their next few departures on a card (always including the next U-Bahn,
/// tram, bus ... if the station has them).
struct StationCard: View {
    let board: Board
    var rows = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            StationTitle(station: board.station, large: false)
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let upcoming = board.preview(now: context.date, count: rows)
                VStack(alignment: .leading, spacing: 5) {
                    if let error = board.error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if upcoming.isEmpty {
                        Text("No departures in the next hour.")
                            .font(.footnote)
                    } else {
                        ForEach(upcoming) { departure in
                            CompactDepartureRow(departure: departure, now: context.date, large: false)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// One line, so the departures get the screen: "Marienplatz        120 m ›". The name is still the
/// largest text of its block: title 2 for the closest station, title 3 on the cards (both bold).
struct StationTitle: View {
    let station: Station
    let large: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(station.name)
                .font(large ? .title2.weight(.bold) : .title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Spacer(minLength: 4)
            Text("\(station.meters) m")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

/// One line: "[U2] Feldmoching        4 min", with a small badge and small minutes so the destination is
/// readable. Minutes are green when live and on time, yellow or orange when late, white without live data;
/// a cancelled trip is struck through in red.
struct CompactDepartureRow: View {
    let departure: Departure
    let now: Date
    let large: Bool
    @ScaledMetric(relativeTo: .footnote) private var badgeWidth: CGFloat = 28

    private var minutes: Int { Fmt.minutesUntil(departure.time, now: now) }

    // The destination gets all the width the small badge and the small minutes leave; it shrinks a little
    // before it is cut off, so you can still recognize it.
    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            LineBadge(label: departure.label, mode: departure.mode, cancelled: departure.cancelled, compact: true)
                .frame(minWidth: badgeWidth, alignment: .leading)
            Text(departure.destination)
                .font(large ? .body : .footnote)
                .strikethrough(departure.cancelled)
                .foregroundStyle(departure.cancelled ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .leading)
            countdown
                .fixedSize()
        }
    }

    @ViewBuilder private var countdown: some View {
        if departure.cancelled {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.red)
        } else if minutes <= 0 {
            Text("now")
                .font(.system(.footnote, design: .rounded).weight(.bold))
                .foregroundStyle(Palette.departure(departure))
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(minutes)")
                    .font(.system(.footnote, design: .rounded).weight(.bold))
                    .monospacedDigit()
                Text("min")
                    .font(.caption2)
            }
            .foregroundStyle(Palette.departure(departure))
        }
    }
}

/// Marks a row FitColumn must find room for (the next departure of each kind of transport).
struct MustShow: LayoutValueKey {
    static let defaultValue = false
}

/// Stacks its rows top-down and shows only the rows that fit completely in the height it gets: first every
/// row marked MustShow, then the others in order until the next one doesn't fit. Shown rows keep their order;
/// the rest are moved out of sight (the parent clips them). With no height limit it shows them all.
struct FitColumn: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let total = sizes.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
        let width = proposal.width ?? (sizes.map(\.width).max() ?? 0)
        if let height = proposal.height, height.isFinite {
            return CGSize(width: width, height: height)
        }
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height }
        var shown = Array(repeating: false, count: subviews.count)
        var used: CGFloat = 0
        var count = 0

        func fits(_ index: Int) -> Bool {
            used + heights[index] + (count > 0 ? spacing : 0) <= bounds.height + 0.5
        }
        func take(_ index: Int) {
            used += heights[index] + (count > 0 ? spacing : 0)
            count += 1
            shown[index] = true
        }

        for index in subviews.indices where subviews[index][MustShow.self] && fits(index) {
            take(index)
        }
        for index in subviews.indices where !shown[index] && !subviews[index][MustShow.self] {
            guard fits(index) else { break }
            take(index)
        }

        var y = bounds.minY
        for index in subviews.indices {
            let rowProposal = ProposedViewSize(width: bounds.width, height: heights[index])
            if shown[index] {
                subviews[index].place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: rowProposal)
                y += heights[index] + spacing
            } else {
                subviews[index].place(at: CGPoint(x: bounds.minX, y: bounds.maxY + 4000), anchor: .topLeading, proposal: rowProposal)
            }
        }
    }
}

/// The board of one station: a row per line and direction, then a link to every departure by time.
struct BoardSections: View {
    let board: Board

    private var groups: [DepartureGroup] { board.groups(now: Date()) }

    var body: some View {
        Section {
            if let error = board.error {
                Text(error)
                    .font(.body)
                    .foregroundStyle(.orange)
            } else if groups.isEmpty {
                Text("No departures in the next hour.")
                    .font(.headline)
            } else {
                ForEach(groups) { group in
                    DepartureGroupRow(group: group)
                }
            }
        } header: {
            StationHeader(station: board.station)
        }
        if !board.departures.isEmpty {
            Section {
                NavigationLink {
                    AllDepartures(board: board)
                } label: {
                    Label("All departures by time", systemImage: "clock")
                        .font(.headline)
                }
            }
        }
    }
}

struct StationHeader: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(station.name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            HStack(spacing: 5) {
                ModeIcons(modes: station.modes)
                Text("\(station.meters) m away")
                    .font(.footnote)
            }
        }
        .textCase(nil)
    }
}

/// "[U6] Klinikum Großhadern" over "2 min  then 12 · 22 min", then the platform.
struct DepartureGroupRow: View {
    let group: DepartureGroup

    private func upcoming(_ now: Date) -> [Departure] {
        let list = group.departures.filter { $0.time >= now.addingTimeInterval(-30) }
        return list.isEmpty ? [group.first] : list
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            DepartureGroupContent(departures: upcoming(context.date), now: context.date)
        }
    }
}

struct DepartureGroupContent: View {
    let departures: [Departure]
    let now: Date

    private var next: Departure { departures[0] }

    private var later: String {
        let minutes = departures.dropFirst().prefix(2).map { max(0, Fmt.minutesUntil($0.time, now: now)) }
        return minutes.isEmpty ? "" : "then " + minutes.map { String($0) }.joined(separator: " · ") + " min"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LineBadge(label: next.label, mode: next.mode, cancelled: next.cancelled)
                Text(next.destination)
                    .font(.body)
                    .lineLimit(2)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(next.cancelled ? "cancelled" : Fmt.countdown(to: next.time, now: now))
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.departure(next))
                if !next.cancelled, let delay = Fmt.delay(next.delay) {
                    Text(delay)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Palette.delay(next.delay))
                }
                Spacer(minLength: 2)
                Text(later)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let platform = next.platform, !platform.isEmpty {
                Text("Platform \(platform)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct AllDepartures: View {
    let board: Board

    var body: some View {
        List {
            ForEach(board.upcoming(now: Date())) { departure in
                DepartureRow(departure: departure)
            }
        }
        .navigationTitle("Departures")
    }
}

/// "23:31 +3" over "[S2] Petershausen" over "in 4 min · platform 2".
struct DepartureRow: View {
    let departure: Departure

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Fmt.time(departure.time))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.departure(departure))
                    if !departure.cancelled, let delay = Fmt.delay(departure.delay) {
                        Text(delay)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Palette.delay(departure.delay))
                    }
                }
                HStack(spacing: 6) {
                    LineBadge(label: departure.label, mode: departure.mode, cancelled: departure.cancelled)
                    Text(departure.destination)
                        .font(.body)
                        .lineLimit(2)
                }
                Text(Fmt.departureNote(departure, now: context.date))
                    .font(.footnote)
                    .foregroundStyle(departure.cancelled ? Color.red : Color.secondary)
            }
            .padding(.vertical, 2)
        }
    }
}

/// A station's whole board (opened by tapping a station on the Nearby page). Follows the store, so
/// a refresh updates it in place.
struct StationBoardScreen: View {
    let fallback: Board
    @ObservedObject var store: TripStore

    private var board: Board {
        store.nearby?.boards.first { $0.id == fallback.id } ?? fallback
    }

    var body: some View {
        List {
            BoardSections(board: board)
            Section {
                RefreshButton(store: store)
                StatusLine(store: store)
            }
        }
        .navigationTitle(board.station.name)
    }
}

/// Small colored icons for the kinds of transport at a station (U-Bahn, S-Bahn, tram, bus, train).
struct ModeIcons: View {
    let modes: [String]

    private static let order = ["UBAHN", "SBAHN", "TRAM", "BUS", "REGIONAL_BUS", "BAHN", "SCHIFF", "RUFTAXI"]

    private var shown: [String] {
        var seen = Set<String>()
        return Self.order.filter { modes.contains($0) }.filter { mode in
            let symbol = LineStyle.symbol(mode)
            return seen.insert(symbol).inserted
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(shown, id: \.self) { mode in
                Image(systemName: LineStyle.symbol(mode))
                    .font(.footnote)
                    .foregroundStyle(LineStyle.color(mode: mode, label: ""))
            }
        }
    }
}

struct PlanList: View {
    let plan: Plan
    @ObservedObject var store: TripStore

    var body: some View {
        List {
            if let trip = plan.chosen {
                Section {
                    NavigationLink {
                        TripDetail(trip: trip)
                    } label: {
                        HeroCard(trip: trip)
                    }
                    .listRowBackground(HeroBackground(color: LineStyle.color(trip.firstRide)))
                } header: {
                    StopHeader(name: trip.destination.name, note: plan.note)
                }

                if !plan.moreOptions.isEmpty {
                    Section {
                        ForEach(plan.moreOptions) { option in
                            NavigationLink {
                                TripDetail(trip: option)
                            } label: {
                                TripRow(trip: option)
                            }
                        }
                    } header: {
                        SectionTitle(text: "More options")
                    }
                }
            } else {
                Section {
                    Text("No trips found right now.")
                        .font(.headline)
                }
            }

            if !plan.otherStops.isEmpty {
                Section {
                    ForEach(plan.otherStops) { stop in
                        NavigationLink {
                            StopTrips(stop: stop, now: plan.made)
                        } label: {
                            StopRow(stop: stop, now: plan.made)
                        }
                    }
                } header: {
                    SectionTitle(text: "Other stops")
                }
            }

            Section {
                RefreshButton(store: store)
                StatusLine(store: store)
            }
        }
    }
}

// MARK: - The chosen trip

struct HeroCard: View {
    let trip: Trip

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.leaveCaption(trip.leave, now: context.date))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Spacer(minLength: 2)
                    if trip.isLive { LiveDot() }
                }
                Text(Fmt.countdown(to: trip.leave, now: context.date))
                    .font(.system(.title, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Palette.countdown(trip.leave, now: context.date))
                RideChain(trip: trip)
                Text("\(Fmt.time(trip.leave)) → \(Fmt.time(trip.arrive))")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                if let ride = trip.firstRide {
                    BoardingLine(leg: ride)
                }
                Text(Fmt.summary(trip))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if trip.cancelled {
                    Text("Cancelled")
                        .font(.headline)
                        .foregroundStyle(.red)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

struct HeroBackground: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(color.opacity(0.55).gradient)
    }
}

/// "22:02 +1 · Marienplatz, platform 1" for where you get on.
struct BoardingLine: View {
    let leg: Leg

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(Fmt.time(leg.departure))
                    .monospacedDigit()
                    .foregroundStyle(Palette.time(delay: leg.departureDelay, live: leg.realTime))
                if let delay = Fmt.delay(leg.departureDelay) {
                    Text(delay)
                        .foregroundStyle(Palette.delay(leg.departureDelay))
                }
                Text(leg.label)
            }
            .font(.footnote.weight(.semibold))
            Text(Fmt.stopName(leg.fromName, platform: leg.platform))
                .font(.footnote)
                .lineLimit(2)
        }
    }
}

// MARK: - Rows

struct TripRow: View {
    let trip: Trip

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Fmt.time(trip.leave))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Spacer(minLength: 4)
                    Text(Fmt.countdown(to: trip.leave, now: context.date))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                RideChain(trip: trip)
                Text("arrive \(Fmt.time(trip.arrive)) · \(trip.minutes) min")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .opacity(trip.cancelled ? 0.5 : 1)
        }
    }
}

struct StopRow: View {
    let stop: StopResult
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stop.destination.name)
                .font(.headline)
                .lineLimit(2)
            if let trip = Planner.bestSoon(stop, now: now) {
                RideChain(trip: trip)
                Text("\(Fmt.time(trip.leave)) → \(Fmt.time(trip.arrive))")
                    .font(.body)
                    .monospacedDigit()
                if trip.destination.walkMinutes > 0, !AppConfig.finalLabel.isEmpty {
                    Text("≈ \(Fmt.time(trip.eta)) \(AppConfig.finalLabel)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let error = stop.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Text("No service soon")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct StopHeader: View {
    let name: String
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let note {
                Text(note)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            Text("To \(name)")
                .font(.headline)
                .foregroundStyle(.primary)
        }
        .textCase(nil)
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .textCase(nil)
    }
}

// MARK: - Line badges

struct LineBadge: View {
    let label: String
    let mode: String
    var cancelled: Bool = false
    var compact: Bool = false       // small badge for the one-line departure rows

    var body: some View {
        Text(label.isEmpty ? "?" : label)
            .strikethrough(cancelled)
            .font(compact ? .footnote.weight(.heavy) : .headline.weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, compact ? 1 : 2)
            .foregroundStyle(.white)
            .background(LineStyle.color(mode: mode, label: label), in: RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous))
    }
}

extension LineBadge {
    init(leg: Leg) {
        self.init(label: leg.label, mode: leg.mode, cancelled: leg.cancelled)
    }
}

/// U3 › U6 › 100 (at most three badges, then "+n").
struct RideChain: View {
    let trip: Trip

    private var rides: [Leg] { trip.rides }

    var body: some View {
        HStack(spacing: 3) {
            if rides.isEmpty {
                Label("Walk", systemImage: "figure.walk")
                    .font(.headline)
            } else {
                ForEach(Array(rides.prefix(3).enumerated()), id: \.offset) { pair in
                    if pair.offset > 0 {
                        Image(systemName: "chevron.compact.right")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    LineBadge(leg: pair.element)
                }
                if rides.count > 3 {
                    Text("+\(rides.count - 3)")
                        .font(.footnote.weight(.semibold))
                }
            }
        }
    }
}

struct LiveDot: View {
    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(Color.green)
                .frame(width: 7, height: 7)
            Text("live")
                .font(.footnote)
                .foregroundStyle(.green)
        }
    }
}

// MARK: - Details

struct TripDetail: View {
    let trip: Trip

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Fmt.time(trip.leave)) → \(Fmt.time(trip.arrive))")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(Fmt.summary(trip))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                ForEach(trip.legs) { leg in
                    if leg.isWalk {
                        WalkRow(leg: leg)
                    } else {
                        RideRow(leg: leg)
                    }
                }
                if trip.destination.walkMinutes > 0, !AppConfig.finalLabel.isEmpty {
                    Label {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Walk ~\(trip.destination.walkMinutes) min")
                                .font(.headline)
                            Text("≈ \(Fmt.time(trip.eta)) \(AppConfig.finalLabel)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "mappin.and.ellipse")
                    }
                }
            }
        }
        .navigationTitle("Route")
    }
}

struct RideRow: View {
    let leg: Leg

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                LineBadge(leg: leg)
                Text(leg.direction)
                    .font(.footnote)
                    .lineLimit(2)
            }
            StopTimeLine(time: leg.departure, delay: leg.departureDelay, live: leg.realTime,
                         name: Fmt.stopName(leg.fromName, platform: leg.platform))
            StopTimeLine(time: leg.arrival, delay: leg.arrivalDelay, live: leg.realTime,
                         name: leg.toName)
            if leg.cancelled {
                Text("Cancelled")
                    .font(.headline)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }
}

struct StopTimeLine: View {
    let time: Date
    let delay: Int
    let live: Bool
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(Fmt.time(time))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.time(delay: delay, live: live))
                if let text = Fmt.delay(delay) {
                    Text(text)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Palette.delay(delay))
                }
            }
            Text(name)
                .font(.body)
                .lineLimit(2)
        }
    }
}

struct WalkRow: View {
    let leg: Leg

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 0) {
                Text(leg.minutes > 0 ? "Walk \(leg.minutes) min" : "Walk")
                    .font(.headline)
                Text(leg.meters > 0 ? "\(leg.meters) m to \(leg.toName)" : "to \(leg.toName)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } icon: {
            Image(systemName: "figure.walk")
        }
    }
}

struct StopTrips: View {
    let stop: StopResult
    let now: Date

    private var upcoming: [Trip] { stop.trips.filter { Planner.isUpcoming($0, now: now) } }

    var body: some View {
        List {
            if let error = stop.error {
                Text(error)
                    .font(.body)
                    .foregroundStyle(.orange)
            } else if upcoming.isEmpty {
                Text("No trips found.")
                    .font(.headline)
            } else {
                ForEach(upcoming) { trip in
                    NavigationLink {
                        TripDetail(trip: trip)
                    } label: {
                        TripRow(trip: trip)
                    }
                }
            }
        }
        .navigationTitle(stop.destination.name)
    }
}

// MARK: - Status, loading, errors

struct RefreshButton: View {
    @ObservedObject var store: TripStore

    var body: some View {
        Button {
            store.refresh()
        } label: {
            Label(store.isBusy ? "Updating…" : "Refresh", systemImage: "arrow.clockwise")
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .disabled(store.isBusy)
    }
}

struct StatusLine: View {
    @ObservedObject var store: TripStore

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let message = store.status.failureMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if let updated = store.updated {
                Text("Updated \(Fmt.time(updated)) · times from MVG")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(Color.clear)
    }
}

struct LoadingView: View {
    let locating: Bool

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(locating ? "Finding you…" : "Asking MVG…")
                .font(.headline)
        }
    }
}

struct MessageView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.body)
                    .multilineTextAlignment(.center)
                Button("Try again", action: retry)
                    .font(.headline)
            }
            .padding(.vertical, 8)
        }
    }
}

// MARK: - Formatting and colors

enum Fmt {
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func time(_ date: Date) -> String { clock.string(from: date) }

    static func minutesUntil(_ date: Date, now: Date) -> Int {
        Int((date.timeIntervalSince(now) / 60).rounded(.up))
    }

    static func leaveCaption(_ leave: Date, now: Date) -> String {
        minutesUntil(leave, now: now) <= 0 ? "Leave" : "Leave in"
    }

    static func countdown(to date: Date, now: Date) -> String {
        let minutes = minutesUntil(date, now: now)
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    static func delay(_ minutes: Int) -> String? {
        if minutes > 0 { return "+\(minutes)" }
        if minutes < 0 { return "\(minutes)" }
        return nil
    }

    static func stopName(_ name: String, platform: String?) -> String {
        guard let platform, !platform.isEmpty else { return name }
        return "\(name), platform \(platform)"
    }

    static func summary(_ trip: Trip) -> String {
        var parts = ["\(trip.minutes) min"]
        switch trip.changes {
        case 0: parts.append(trip.rides.isEmpty ? "walk only" : "direct")
        case 1: parts.append("1 change")
        default: parts.append("\(trip.changes) changes")
        }
        if trip.destination.walkMinutes > 0, !AppConfig.finalLabel.isEmpty {
            parts.append("≈ \(time(trip.eta)) \(AppConfig.finalLabel)")
        }
        return parts.joined(separator: " · ")
    }

    /// "in 4 min · platform 2" (or "cancelled · platform 2").
    static func departureNote(_ departure: Departure, now: Date) -> String {
        var parts = [departure.cancelled ? "cancelled" : "in " + countdown(to: departure.time, now: now)]
        if departure.cancelled == false, Fmt.minutesUntil(departure.time, now: now) <= 0 { parts[0] = "now" }
        if let platform = departure.platform, !platform.isEmpty { parts.append("platform \(platform)") }
        return parts.joined(separator: " · ")
    }
}

enum Palette {
    static let accent = Color(hex: 0x00586A)
    static let nearby = Color(hex: 0x23306E)

    /// Live and on time: green; late: yellow/orange; cancelled: red; no live data: white.
    static func departure(_ departure: Departure) -> Color {
        if departure.cancelled { return .red }
        return time(delay: departure.delay, live: departure.live)
    }

    static func time(delay: Int, live: Bool) -> Color {
        guard live else { return .primary }
        if delay >= 3 { return .orange }
        if delay > 0 { return .yellow }
        return .green
    }

    static func delay(_ minutes: Int) -> Color {
        minutes >= 5 ? .red : .orange
    }

    static func countdown(_ leave: Date, now: Date) -> Color {
        Fmt.minutesUntil(leave, now: now) <= 2 ? .orange : .primary
    }
}

/// MVG's line colors.
enum LineStyle {
    static func color(_ leg: Leg?) -> Color {
        guard let leg else { return Palette.accent }
        return color(mode: leg.mode, label: leg.label)
    }

    static func symbol(_ mode: String) -> String {
        switch mode {
        case "UBAHN": return "tram.fill.tunnel"
        case "SBAHN", "BAHN": return "train.side.front.car"
        case "TRAM": return "tram.fill"
        case "SCHIFF": return "ferry.fill"
        case "PEDESTRIAN": return "figure.walk"
        default: return "bus.fill"
        }
    }

    static func color(mode: String, label: String) -> Color {
        switch mode {
        case "UBAHN":
            switch label {
            case "U1", "U7": return Color(hex: 0x52822F)
            case "U2", "U8": return Color(hex: 0xC20831)
            case "U3": return Color(hex: 0xEC6726)
            case "U4": return Color(hex: 0x00A984)
            case "U5": return Color(hex: 0xBC7A00)
            default: return Color(hex: 0x0065AE)
            }
        case "SBAHN": return Color(hex: 0x408335)
        case "TRAM": return Color(hex: 0xD82020)
        case "BUS", "REGIONAL_BUS": return Color(hex: 0x00586A)
        case "BAHN": return Color(hex: 0x6E6E6E)
        default: return Color.gray
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
