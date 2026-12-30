import SwiftUI
import SwiftData
import CoreLocation

/// A month calendar read like a travel diary: the days with recorded tracks or stays are
/// marked, a trip's days are joined by a band, and the day a city or country was first visited
/// carries a small stamp. Tapping a day shows a line about it; tapping again opens it.
struct RecordedDayCalendar: View {
    /// The day open on the Today page.
    let selection: Date
    let open: (Date) -> Void
    @Environment(\.modelContext) private var context
    @State private var month: Date
    @State private var recorded: Set<Date> = []
    /// The month those days are in: for a moment after paging it's still the one before.
    @State private var countedMonth: Date?
    /// The day tapped once, with its line showing under the calendar.
    @State private var focused: Date?
    /// The tapped day's line, with three places down to one: the longest that fits is shown.
    @State private var glance: [String] = []
    /// Showing every month at once, to jump years back without paging month by month.
    @State private var choosingMonth = false
    /// The first day of every month with something recorded, for the month chooser.
    @State private var recordedMonths: Set<Date> = []
    @Query(filter: #Predicate<Trip> { $0.activityRaw == nil }) private var savedTrips: [Trip]
    @AppStorage("foundTrips.dismissed") private var dismissedTrips = ""
    private var summaries = PlaceSummaries.shared

    static let gold = Color(red: 0.93, green: 0.80, blue: 0.50)

    private let calendar: Calendar = {
        var calendar = Calendar.current
        calendar.locale = appLocale
        return calendar
    }()

    init(selection: Date, open: @escaping (Date) -> Void) {
        self.selection = selection
        self.open = open
        let day = Calendar.current.startOfDay(for: selection)
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: day)?.start ?? Date())
        _focused = State(initialValue: day)
    }

    private var isCurrentMonth: Bool { calendar.isDate(month, equalTo: Date(), toGranularity: .month) }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private var leading: Int { (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7 }

    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: leading) + days
    }

    private var trips: [CalendarDiary.TripSpan] {
        let dismissed = Set(dismissedTrips.split(separator: ",").map(String.init))
        return CalendarDiary.spans(
            saved: savedTrips.map { ($0.startDate, $0.endDate ?? Date(), $0.title) },
            found: summaries.foundTrips.filter { !dismissed.contains($0.id) }.map { ($0.start, $0.end, $0.title) },
            calendar: calendar)
    }

    private var firstVisits: [Date: CalendarDiary.FirstVisit] {
        CalendarDiary.firstVisits(entries: summaries.stamps.passport, cities: summaries.stamps.cities, calendar: calendar)
    }

    /// The tapped day, with its line to show. One without a record says so, and opens as well: a route can be put in there.
    /// Not the one already open, which has just said it.
    private var glancing: Date? {
        guard let focused else { return nil }
        if recorded.contains(focused) { return glance.contains(where: { !$0.isEmpty }) ? focused : nil }
        guard countedMonth == month, calendar.isDate(focused, equalTo: month, toGranularity: .month),
              !calendar.isDate(focused, inSameDayAs: selection) else { return nil }
        return focused
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button {
                    withAnimation(Theme.quick) { choosingMonth.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(month.formatted(.dateTime.year().month(.wide).locale(appLocale)))
                            .contentTransition(.numericText())
                        Image(systemName: "chevron.forward")
                            .font(.subheadline.weight(.bold))
                            .rotationEffect(.degrees(choosingMonth ? 90 : 0))
                            .foregroundStyle(Theme.brand)
                    }
                    .font(.title3.bold())
                    .foregroundStyle(choosingMonth ? Theme.brand : Color.primary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("选择年份和月份"))
                Spacer()
                if !choosingMonth {
                    Button("上个月", systemImage: "chevron.left") { shiftMonth(-1) }
                        .labelStyle(.iconOnly)
                    Button("下个月", systemImage: "chevron.right") { shiftMonth(1) }
                        .labelStyle(.iconOnly)
                        .disabled(isCurrentMonth)
                }
            }
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 4)

            if choosingMonth {
                MonthChooser(selected: month, recorded: recordedMonths, calendar: calendar) { picked in
                    withAnimation(Theme.quick) {
                        month = picked
                        choosingMonth = false
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                dayGrid
                    .transition(.opacity)
            }
        }
        .task(id: month) { loadRecordedDays() }
        .task { recordedMonths = await Self.loadRecordedMonths(in: context.container, calendar: calendar) }
        .task(id: focused) { loadGlance() }
    }

    private var dayGrid: some View {
        let trips = trips
        let pieces = CalendarDiary.pieces(for: trips, month: month, leading: leading, calendar: calendar)
        let firsts = firstVisits
        return VStack(spacing: 14) {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: columns, spacing: 6) {
                // By position: in English two days share "T" and two "S".
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { index, day in
                    if let day {
                        dayCell(day, band: pieces[index], first: firsts[day],
                                trip: pieces[index] == nil ? nil : CalendarDiary.trip(on: day, in: trips, calendar: calendar))
                    } else {
                        Color.clear.frame(height: 47)
                    }
                }
            }

            footer(trip: glancing.flatMap { CalendarDiary.trip(on: $0, in: trips, calendar: calendar) })
                .frame(minHeight: 44, alignment: .top)
        }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                guard abs(value.translation.width) > 60 else { return }
                shiftMonth(value.translation.width > 0 ? -1 : 1)
            }
        )
    }

    /// The tapped day's places and distance, opening it when tapped; otherwise the month's count.
    @ViewBuilder
    private func footer(trip: CalendarDiary.TripSpan?) -> some View {
        if let day = glancing {
            let isRecorded = recorded.contains(day)
            let lines = isRecorded ? glance : [String(localized: "没有记录", bundle: .appLanguage)]
            Button { open(day) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let trip {
                            Text(trip.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Self.gold)
                                .lineLimit(1)
                        }
                        // Whole places dropped rather than a name cut in half.
                        ViewThatFits(in: .horizontal) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                Text(line).lineLimit(1)
                                    .fixedSize(horizontal: index < lines.count - 1, vertical: false)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(isRecorded ? .primary : .secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("打开这一天"))
            .id(day)
            .transition(.opacity)
        } else {
            HStack(spacing: 6) {
                Circle().fill(Theme.brand).frame(width: 6, height: 6)
                Text("有记录的日子").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("这个月 \(recorded.count) 天").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .transition(.opacity)
        }
    }

    private func dayCell(_ day: Date, band: CalendarDiary.BandPiece?, first: CalendarDiary.FirstVisit?,
                         trip: CalendarDiary.TripSpan?) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selection)
        let isFocused = focused.map { calendar.isDate(day, inSameDayAs: $0) } ?? false
        let isToday = calendar.isDateInToday(day)
        let isFuture = day > Date()
        let hasData = recorded.contains(day)
        return Button {
            tap(day)
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    if let band {
                        TripBand(roundedStart: band.roundedStart, roundedEnd: band.roundedEnd)
                            .fill(Self.gold.opacity(0.15))
                            .frame(height: 28)
                    }
                    Circle()
                        .fill(isSelected ? Theme.brand : .clear)
                        .frame(width: 36, height: 36)
                    if isFocused && !isSelected {
                        Circle()
                            .strokeBorder(Theme.brand, lineWidth: 1.5)
                            .frame(width: 36, height: 36)
                    }
                    Text("\(calendar.component(.day, from: day))")
                        .font(.body.weight(isSelected || isToday || isFocused ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.black : isToday ? Theme.brand : isFuture ? Color.secondary.opacity(0.4) : Color.primary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                Group {
                    if let first {
                        FirstVisitMark(visit: first, seed: StampSeed.of("\(day.timeIntervalSince1970)"))
                    } else {
                        Circle()
                            .fill(hasData ? Theme.brand : .clear)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 9)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(day.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: appLocale)))
        .accessibilityValue(accessibilityValue(hasData: hasData, first: first, trip: trip))
        .accessibilityHint(isFocused ? Text("打开这一天") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityValue(hasData: Bool, first: CalendarDiary.FirstVisit?, trip: CalendarDiary.TripSpan?) -> String {
        var parts: [String] = []
        if hasData { parts.append(String(localized: "有记录", bundle: .appLanguage)) }
        if let trip { parts.append(trip.title) }
        switch first {
        case .country(let code):
            parts.append(String(localized: "首次到访 \(appLocale.regionName(code) ?? code)", bundle: .appLanguage))
        case .city(let name, _, _, _):
            parts.append(String(localized: "首次到访 \(name)", bundle: .appLanguage))
        case nil: break
        }
        return parts.joined(separator: ", ")
    }

    /// The first tap on a day shows its line; a second one opens it.
    private func tap(_ day: Date) {
        if let focused, calendar.isDate(day, inSameDayAs: focused) {
            open(day)
        } else {
            withAnimation(Theme.quick) { focused = day }
        }
    }

    private func shiftMonth(_ value: Int) {
        guard let next = calendar.date(byAdding: .month, value: value, to: month), next <= Date() else { return }
        withAnimation(Theme.quick) { month = next }
    }

    private func loadGlance() {
        guard let focused else { glance = []; return }
        let day = calendar.dayInterval(for: focused)
        let start = day.start, end = day.end
        let stays = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival < end && ($0.departure ?? end) > start },
                                          sortBy: [SortDescriptor(\.arrival)])
        let places = ((try? context.fetch(stays)) ?? []).map { stay in
            let from = max(stay.arrival, start), to = min(stay.departure ?? Date(), end)
            return CalendarDiary.Place(name: stay.displayName, arrival: stay.arrival, duration: max(to.timeIntervalSince(from), 0))
        }
        // Counted as the day's page counts it: a journey on the day it set off, whole.
        let from = start.addingTimeInterval(-Timeline.dayReach), to = end.addingTimeInterval(Timeline.dayReach)
        let nearbyStays = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival < to && ($0.departure ?? to) > from })
        let chunks = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate >= from && $0.startDate < to },
                                                 sortBy: [SortDescriptor(\.startDate)])
        let distance = Timeline.day(day, stays: (try? context.fetch(nearbyStays)) ?? [], chunks: (try? context.fetch(chunks)) ?? [])
            .chunks.reduce(0) { $0 + $1.distance }
        glance = [3, 2, 1].map { CalendarDiary.glance(places: places, distance: distance, limit: $0) }.removingDuplicates()
    }

    private func loadRecordedDays() {
        guard let end = calendar.date(byAdding: .month, value: 1, to: month) else { return }
        let start = month
        var days = Set<Date>()
        let chunks = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.startDate >= start && $0.startDate < end })
        for chunk in (try? context.fetch(chunks)) ?? [] { days.insert(calendar.startOfDay(for: chunk.startDate)) }
        // Every day a stay touches, so a whole day spent at home still shows.
        let stays = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival < end && ($0.departure ?? end) >= start })
        for stay in (try? context.fetch(stays)) ?? [] {
            var day = calendar.startOfDay(for: max(stay.arrival, start))
            let last = min(stay.departure ?? Date(), end.addingTimeInterval(-1))
            while day <= last {
                days.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        recorded = days
        countedMonth = start
    }

    /// Every month with something in it, told from the whole history: worked out in the background.
    private static func loadRecordedMonths(in container: ModelContainer, calendar: Calendar) async -> Set<Date> {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            var days = Set<Date>(), months = Set<Date>()
            func add(_ date: Date) {
                // Most of a day's places and tracks fall on the same day: its month is asked for once.
                guard days.insert(calendar.startOfDay(for: date)).inserted else { return }
                if let start = calendar.dateInterval(of: .month, for: date)?.start { months.insert(start) }
            }
            var chunks = FetchDescriptor<TrackChunk>()
            chunks.propertiesToFetch = [\.startDate]
            for chunk in (try? context.fetch(chunks)) ?? [] { add(chunk.startDate) }
            var stays = FetchDescriptor<Stay>()
            stays.propertiesToFetch = [\.arrival]
            for stay in (try? context.fetch(stays)) ?? [] { add(stay.arrival) }
            return months
        }.value
    }
}

/// A day cell's part of a trip band: the full width of the cell, with a round end centred on
/// the number where the trip starts or ends.
private struct TripBand: Shape {
    let roundedStart: Bool
    let roundedEnd: Bool

    func path(in rect: CGRect) -> Path {
        let radius = rect.height / 2
        // Round ends sit just outside the 36-point circle round the number.
        let reach: CGFloat = 19
        let minX = roundedStart ? rect.midX - reach : rect.minX
        let maxX = roundedEnd ? rect.midX + reach : rect.maxX
        return UnevenRoundedRectangle(topLeadingRadius: roundedStart ? radius : 0, bottomLeadingRadius: roundedStart ? radius : 0,
                                      bottomTrailingRadius: roundedEnd ? radius : 0, topTrailingRadius: roundedEnd ? radius : 0,
                                      style: .continuous)
            .path(in: CGRect(x: minX, y: rect.minY, width: maxX - minX, height: rect.height))
    }
}

/// A first visit, as a stamp pressed small: a city in its own stamp's shape and ink, a country
/// as a round double-ringed entry mark.
private struct FirstVisitMark: View {
    let visit: CalendarDiary.FirstVisit
    let seed: UInt64

    var body: some View {
        let tilt = Double(seed % 1300) / 100 - 6.5
        Group {
            switch visit {
            case .country(let code):
                let ink = CountryStampStyle.of(code).ink.lit(true)
                ZStack {
                    Circle().strokeBorder(ink, lineWidth: 1.1)
                    Circle().inset(by: 2.6).fill(ink)
                }
                .frame(width: 9, height: 9)
            case .city(let name, let countryCode, let latitude, let longitude):
                let style = CityStampStyle.of(city: name, countryCode: countryCode,
                                              coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
                StampOutline(shape: style.shape, inset: 0.6)
                    .stroke(style.ink.lit(true), lineWidth: 1.2)
                    .frame(width: style.shape == .hexagon || style.shape == .ticket || style.shape == .oval ? 11 : 9, height: 9)
            }
        }
        .rotationEffect(.degrees(tilt))
    }
}

/// Every month from the first one with a record to this one, a year to a row of twelve, so
/// any month is one tap away. Months with records are marked.
private struct MonthChooser: View {
    let selected: Date
    let recorded: Set<Date>
    let calendar: Calendar
    let pick: (Date) -> Void

    private var years: [Int] {
        let now = calendar.component(.year, from: Date())
        let first = recorded.map { calendar.component(.year, from: $0) }.min() ?? now
        return Array((min(first, calendar.component(.year, from: selected))...now).reversed())
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(years, id: \.self) { year in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(verbatim: String(year)).font(.headline)
                                Spacer()
                                let count = months(of: year).filter { recorded.contains($0) }.count
                                if count > 0 {
                                    Text("\(count) 个月有记录").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(months(of: year), id: \.self) { cell($0) }
                            }
                        }
                        .id(year)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(calendar.component(.year, from: selected), anchor: .top) }
        }
    }

    private func months(of year: Int) -> [Date] {
        (1...12).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 1)) }
    }

    private func cell(_ month: Date) -> some View {
        let isSelected = calendar.isDate(month, equalTo: selected, toGranularity: .month)
        let isFuture = month > Date()
        let hasData = recorded.contains(month)
        return Button { pick(month) } label: {
            VStack(spacing: 3) {
                Text(month.formatted(.dateTime.month(.abbreviated).locale(appLocale)))
                    .font(.subheadline.weight(isSelected || hasData ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isSelected ? Color.black : isFuture ? Color.secondary.opacity(0.4) : hasData ? Color.primary : Color.secondary)
                Circle()
                    .fill(hasData ? (isSelected ? Color.black : Theme.brand) : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                RoundedRectangle.tile
                    .fill(isSelected ? Theme.brand : hasData ? Theme.brand.opacity(0.12) : Color.secondary.opacity(0.06))
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel(month.formatted(.dateTime.year().month(.wide).locale(appLocale)))
        .accessibilityValue(hasData ? String(localized: "有记录", bundle: .appLanguage) : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
