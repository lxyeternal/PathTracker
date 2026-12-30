import SwiftUI
import Photos
import SwiftData
import MapKit

/// Every visit to one place, grouped so "我什么时候去过外滩？" has an answer.
/// A place to open, by the stay that stands for it. Cheap to make in a list; the visits
/// around it are gathered when the page opens.
struct PlaceAround: Hashable {
    let id: PersistentIdentifier

    init(_ stay: Stay) { id = stay.persistentModelID }
}

struct PlaceVisits: Identifiable, Hashable {
    let name: String
    let visits: [Stay]
    let latest: Stay
    let first: Stay

    init(name: String, visits: [Stay]) {
        self.name = name
        self.visits = visits
        let dated = visits.map { ($0, $0.arrival) }
        latest = dated.max { $0.1 < $1.1 }!.0
        first = dated.min { $0.1 < $1.1 }!.0
    }

    /// Its name alone isn't enough: two shops of one chain, or two spots known only by their
    /// city, share a name and are still different places.
    var id: String { "\(name)|\(latest.city ?? "")|\(first.id.uuidString)" }
    var totalTime: TimeInterval { visits.reduce(0) { $0 + $1.duration } }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.visits.count == rhs.visits.count }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// All visits to the place a stay belongs to.
    static func around(_ stay: Stay, in stays: [Stay]) -> PlaceVisits {
        let here = stay.location
        let members = stays.filter { $0.location.distance(from: here) <= KnownPlaces.radius }
        return PlaceVisits(name: stay.displayName, visits: members.isEmpty ? [stay] : members)
    }

    /// Groups stays by their display name within ~150 m, newest place first.
    static func group(_ stays: [Stay]) -> [PlaceVisits] {
        var groups: [(name: String, anchor: CLLocation, members: [Stay])] = []
        // Only places of the same name are worth measuring between.
        var named: [String: [Int]] = [:]
        for stay in stays {
            let name = stay.displayName, here = stay.location
            if let index = named[name]?.first(where: { groups[$0].anchor.distance(from: here) <= KnownPlaces.radius }) {
                groups[index].members.append(stay)
            } else {
                named[name, default: []].append(groups.count)
                groups.append((name, here, [stay]))
            }
        }
        return groups.map { PlaceVisits(name: $0.name, visits: $0.members) }
            .sorted { $0.latest.arrival > $1.latest.arrival }
    }
}

struct PlaceSearchResults: View {
    let query: String
    let stays: [Stay]
    let countries: [CountrySummary]

    private var matchingCountries: [CountrySummary] {
        countries.filter { $0.name.localizedStandardContains(query) || $0.code.localizedStandardContains(query) }
    }

    /// Provinces and cities been to, each opening its own page: where its roads are, and every visit.
    private var matchingProvinces: [(province: Province, days: Int)] {
        let visits = PlaceSummaries.shared.lightUp.provinces
        return Province.all.compactMap { province in
            guard let visit = visits[province.id], province.matches(search: query) else { return nil }
            return (province, visit.days.count)
        }
        .sorted { $0.days > $1.days }
    }

    private var matchingCities: [CitySummary] {
        // Beijing is found once, as the province it is.
        let whole = Set(Province.all.filter { ChinaCities.whole.contains($0.id) }.map(\.name))
        return PlaceSummaries.shared.world.cities.filter { city in
            city.name.localizedStandardContains(query) && !(ExploreProgress.chinaCodes.contains(city.countryCode) && whole.contains(city.name))
        }
    }

    /// The places found, and what for. Going through every place takes long enough to hold up
    /// the keyboard, so it is done in the background while the last answer stays on screen.
    @State private var found: (query: String, places: [PlaceVisits])?

    private func search() async {
        let query = query
        // A pause between letters, not a search for each.
        if found != nil { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        typealias Place = (name: String, visits: [PersistentIdentifier])
        let told = await PlaceSummaries.shared.compute { stays -> [Place] in
            PlaceVisits.group(stays.filter { stay in
                stay.displayName.localizedStandardContains(query)
                    || (stay.city?.localizedStandardContains(query) ?? false)
                    || (stay.street?.localizedStandardContains(query) ?? false)
                    || (stay.note?.localizedStandardContains(query) ?? false)
            }).map { ($0.name, $0.visits.map(\.persistentModelID)) }
        }
        guard !Task.isCancelled else { return }
        let own = Dictionary(stays.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        found = (query, (told ?? []).compactMap { place in
            let visits = place.visits.compactMap { own[$0] }
            return visits.isEmpty ? nil : PlaceVisits(name: place.name, visits: visits)
        })
    }

    var body: some View {
        let places = found?.places ?? []
        let countries = matchingCountries, provinces = matchingProvinces, cities = matchingCities
        VStack(alignment: .leading, spacing: 10) {
            if let found, found.query == query, places.isEmpty, countries.isEmpty, provinces.isEmpty, cities.isEmpty {
                ContentUnavailableView.search(text: query)
                    .padding(.top, 40)
            }
            if !countries.isEmpty {
                SectionHeader(title: "国家和地区")
                VStack(spacing: 0) {
                    ForEach(countries) { country in
                        NavigationLink(value: country) { row(country.flag, country.name, days: country.days.count) }.buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .background(.background.secondary, in: .card)
            }
            if !provinces.isEmpty {
                SectionHeader(title: "省份")
                VStack(spacing: 0) {
                    ForEach(provinces, id: \.province.id) { found in
                        NavigationLink(value: found.province) { row(nil, found.province.name, days: found.days) }.buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .background(.background.secondary, in: .card)
            }
            if !cities.isEmpty {
                SectionHeader(title: "城市")
                VStack(spacing: 0) {
                    ForEach(cities) { city in
                        NavigationLink(value: CityRoute(key: city.key, name: city.name)) {
                            row(.flag(for: city.countryCode), city.name, days: city.days)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .background(.background.secondary, in: .card)
            }
            if !places.isEmpty {
                SectionHeader(title: "地点", trailing: "\(places.count)")
                LazyVStack(spacing: 0) {
                    ForEach(places) { place in
                        NavigationLink(value: place) { PlaceVisitsRow(place: place) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .background(.background.secondary, in: .card)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: query) { await search() }
    }

    private func row(_ flag: String?, _ name: String, days: Int) -> some View {
        HStack(spacing: 14) {
            if let flag { Text(verbatim: flag).font(.system(size: 30)) }
            Text(verbatim: name).font(.body.weight(.semibold)).lineLimit(1)
            Spacer()
            Text("\(days) 天").foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, flag == nil ? 14 : 10)
        .contentShape(.rect)
    }
}

struct PlaceVisitsRow: View {
    let place: PlaceVisits

    var body: some View {
        HStack(spacing: 14) {
            PlaceIcon(category: place.latest.category, isLandmark: place.latest.isLandmark)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.body.weight(.semibold)).lineLimit(1)
                Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private var summary: String {
        let date = place.latest.arrival
        let last = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? date.formatted(.dateTime.month().day().locale(appLocale)) : date.formatted(.dateTime.year().month().day().locale(appLocale))
        let city = place.latest.city.map { "\($0) · " } ?? ""
        return place.visits.count == 1
            ? "\(city)\(last)"
            : String(localized: "\(city)\(place.visits.count) 次 · 最近 \(last)", bundle: .appLanguage)
    }
}

/// A place opened from Places: where it is, lit on the night map (or its photograph, for a
/// place worth a lifetime), how often and how long you were there, and every visit by year.
/// Each visit opens its day.
struct PlaceVisitsView: View {
    let place: PlaceVisits
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Stay?
    /// Visits deleted from this page, kept out of the list (and never touched again).
    @State private var deleted: Set<PersistentIdentifier> = []
    @State private var showsAll = false
    /// A sight's picture over the top (yours, else Wikipedia's), and the photos you took there below.
    @State private var picture: SightPicture?
    @State private var showsMap = false
    @State private var photos: [PHAsset] = []
    @State private var viewingAsset: AssetPagerStart?

    /// Visits listed before the rest fold away.
    private static let shown = 12

    private var sortedVisits: [Stay] {
        place.visits.filter { !deleted.contains($0.persistentModelID) }.sorted { $0.arrival > $1.arrival }
    }

    /// After a detail sheet closes, drops the visits it deleted; with none left, leaves the page.
    private func pruneDeleted() {
        let live = Set(PlaceSummaries.shared.marks.map(\.id))
        deleted = Set(place.visits.map(\.persistentModelID).filter { !live.contains($0) })
        if deleted.count == place.visits.count { dismiss() }
    }

    var body: some View {
        if let latest = sortedVisits.first, let first = sortedVisits.last {
            content(latest: latest, first: first)
        }
    }

    private func content(latest: Stay, first: Stay) -> some View {
        let must = MustSee.place(for: latest)
        let visits = sortedVisits
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if let must {
                    MustSeePlaceHeader(must: must, name: place.name, stays: visits)
                } else if let picture, !showsMap {
                    NightHero(title: place.name, subtitle: address(latest), recentreLabel: "回到这个地点", moved: false,
                              onRecentre: {}, accessory: pictureToggle) {
                        SightPictureView(picture: picture)
                    } eyebrow: {
                        eyebrow(latest)
                    }
                    .transition(.opacity)
                } else {
                    NightMapHero(stays: [latest], title: place.name, subtitle: address(latest), recentreLabel: "回到这个地点",
                                 accessory: picture == nil ? nil : pictureToggle) {
                        eyebrow(latest)
                    }
                    .transition(.opacity)
                }
                if must == nil, let credit = picture?.credit, !showsMap {
                    Link(destination: credit.page) {
                        Text("照片：\(credit.artist) · \(credit.license) · 维基共享资源")
                            .font(.caption2).foregroundStyle(FootprintNight.tertiary).lineLimit(1)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, -22)
                }
                Group {
                    HStack(alignment: .bottom, spacing: 12) {
                        // A count is short: the room goes to the time and the date beside it.
                        DetailFigure(text: "\(visits.count)", label: String(localized: "到访次数", bundle: .appLanguage))
                            .frame(width: 62, alignment: .leading)
                        DetailFigure(text: Format.duration(visits.reduce(0) { $0 + $1.duration }), splits: false,
                                     label: String(localized: "累计停留", bundle: .appLanguage))
                        DetailFigure(text: first.arrival.formatted(.dateTime.year().month(.abbreviated).locale(appLocale)),
                                     splits: false, label: String(localized: "第一次", bundle: .appLanguage))
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, must == nil ? -8 : -10)
                    if !photos.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            NightHeader(title: "在这里拍的照片") { Text(verbatim: "\(photos.count)") }
                            StayPhotoGrid(assets: photos) { viewingAsset = AssetPagerStart(id: $0.localIdentifier) }
                        }
                    }
                    history(visits)
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
        .nightDetailPage(title: place.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("编辑", systemImage: "pencil") { selected = latest }
            }
        }
        .sheet(item: $selected, onDismiss: pruneDeleted) { StayDetailView(stay: $0) }
        .fullScreenCover(item: $viewingAsset) { AssetPager(assets: photos, selection: $0.id) }
        .animation(Theme.quick, value: showsMap)
        .task(id: latest.id) {
            guard latest.isLandmark || must != nil else { return }
            // The photos of every visit, the newest first, up to the last thirty visits.
            let searches = visits.prefix(30).map { (DayPhotos.interval(of: $0), $0.location) }
            photos = await Task.detached(priority: .userInitiated) {
                searches.flatMap { DayPhotos.assets(in: $0.0, near: $0.1).reversed() }
            }.value
            guard must == nil, picture == nil else { return }
            let found = await SightPictures.picture(for: visits, name: place.name)
            withAnimation(Theme.quick) { picture = found }
        }
    }

    private func eyebrow(_ stay: Stay) -> some View {
        Group {
            if let kind = kind(stay) {
                Label(kind.title, systemImage: kind.symbol).labelStyle(.titleAndIcon).foregroundStyle(kind.tint)
            }
        }
    }

    /// Switches the top between the photograph and the map.
    private var pictureToggle: AnyView {
        AnyView(
            Button {
                showsMap.toggle()
            } label: {
                Image(systemName: showsMap ? "photo" : "map")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(showsMap ? "看照片" : "看地图")
        )
    }

    /// What kind of place it is, in its own colour; nothing when that isn't known.
    private func kind(_ stay: Stay) -> (title: String, symbol: String, tint: Color)? {
        if stay.isLandmark {
            return (String(localized: "place.kind.sight", defaultValue: "景点", bundle: .appLanguage), "star.fill", .yellow)
        }
        guard stay.category != .other, let label = stay.category.label else { return nil }
        return (label, stay.category.symbol, stay.category.tint)
    }

    /// The city and country (the street where no city is known), without whichever of them
    /// the place is already called.
    private func address(_ stay: Stay) -> String {
        var seen = Set([place.name])
        return [stay.city ?? stay.street, stay.countryCode.flatMap { appLocale.regionName($0) } ?? stay.country].compactMap { $0 }.filter { seen.insert($0).inserted }.joined(separator: " · ")
    }

    /// Every visit under its year, newest first; a long history folds after the first few.
    private func history(_ visits: [Stay]) -> some View {
        let rows = showsAll ? visits : Array(visits.prefix(Self.shown))
        let calendar = Calendar.current
        let years = Dictionary(grouping: rows) { calendar.component(.year, from: $0.arrival) }.sorted { $0.key > $1.key }
        let counts = Dictionary(grouping: visits) { calendar.component(.year, from: $0.arrival) }.mapValues(\.count)
        return VStack(alignment: .leading, spacing: 18) {
            ForEach(years, id: \.key) { year, members in
                VStack(alignment: .leading, spacing: 4) {
                    NightHeader(title: LocalizedStringKey(String(year))) { Text("\(counts[year] ?? members.count) 次") }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(members.enumerated()), id: \.element.id) { index, visit in
                            if index > 0 { FootprintNight.hairline.frame(height: 1).padding(.leading, 4) }
                            Button { navigator.show(day: visit.arrival) } label: { row(visit) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("详情", systemImage: "info.circle") { selected = visit }
                                }
                        }
                    }
                }
            }
            if visits.count > Self.shown, !showsAll {
                Button {
                    withAnimation(Theme.quick) { showsAll = true }
                } label: {
                    HStack(spacing: 4) {
                        Text("展开其余 \(visits.count - Self.shown) 次")
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TrackMap.light)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ visit: Stay) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(visit.arrival.formatted(.dateTime.month().day().weekday(.abbreviated).locale(appLocale)))
                    .font(.body.weight(.medium)).foregroundStyle(.white)
                Text("\(Format.time(visit.arrival, in: visit.localTimeZone)) · 停留 \(Format.duration(visit.duration))")
                    .font(.subheadline).foregroundStyle(FootprintNight.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}
