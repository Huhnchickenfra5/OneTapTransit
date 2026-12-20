import SwiftUI

// Layout follows Apple's watchOS guidance: the one answer you need first, in large type; a short list
// you scroll with the Digital Crown; at most one level of detail. All text uses system text styles,
// so it grows with the watch's own text-size setting (Settings > Display & Brightness > Text Size).

// MARK: - Root

struct TripsScreen: View {
    @ObservedObject var store: TripStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Transit")
                .screenBackground(Palette.accent)
        }
        .onAppear { store.refreshIfStale() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshIfStale() }
        }
    }

    @ViewBuilder private var content: some View {
        if let plan = store.plan {
            PlanList(plan: plan, store: store)
        } else if let message = store.status.failureMessage {
            MessageView(message: message) { store.refresh() }
        } else {
            LoadingView(locating: store.status == .locating)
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
    let leg: Leg

    var body: some View {
        Text(leg.label.isEmpty ? "?" : leg.label)
            .strikethrough(leg.cancelled)
            .font(.headline.weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(.white)
            .background(LineStyle.color(leg), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
}

enum Palette {
    static let accent = Color(hex: 0x00586A)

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
        switch leg.mode {
        case "UBAHN":
            switch leg.label {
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

#if os(watchOS)
extension View {
    /// watchOS 10+ tinted background behind the navigation stack.
    func screenBackground(_ color: Color) -> some View {
        containerBackground(color.gradient, for: .navigation)
    }
}
#else
extension View {
    func screenBackground(_ color: Color) -> some View { self }
}
#endif
