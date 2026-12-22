import SwiftUI
import SwiftData
import Photos
import MapKit

/// A trip in the list: a soft map of where it went with each city tagged, a calendar badge
/// that says when, a small pile of the photos taken, and how long and how far at a glance.
struct TripCard: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @State private var content: TripCards.Content?
    @State private var map: MapBackdrop?

    private let height: CGFloat = 150

    var body: some View {
        let shown = shown, cities = shown.cities, photos = shown.photos, photoCount = shown.photoCount
        let map = map ?? PictureStore.ready(pictureKey(cities))
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    mapLayer(map, size: geo.size)
                    cityTags(cities, map: map, size: geo.size)
                    DateBadge(interval: trip.interval).padding(10)
                    if !photos.isEmpty {
                        MiniPile(assets: photos)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(10)
                    }
                }
            }
            .frame(height: height)
            .clipped()

            // Two lines, both sides used: the name and its cities on the left, how long and
            // how much as figures on the right.
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(trip.coverEmoji).font(.headline)
                        Text(trip.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    if !cities.isEmpty {
                        Text(cities.prefix(5).map(\.name).joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 16) {
                    Fact(text: String(localized: "\(days) 天", bundle: .appLanguage))
                    if !cities.isEmpty {
                        Fact(text: String(localized: "\(cities.count) 座城市", bundle: .appLanguage))
                    }
                    if photoCount > 0 {
                        Fact(text: String(localized: "\(photoCount) 张照片", bundle: .appLanguage))
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.background.secondary)
        .clipShape(.card)
        .contentShape(.card)
        .foregroundStyle(.primary)
        .task(id: "\(trip.id)-\(trip.startDate.timeIntervalSince1970)-\(trip.endDate?.timeIntervalSince1970 ?? 0)") { await load() }
    }

    private var days: Int {
        let calendar = Calendar.current
        let last = max(trip.interval.start, trip.interval.end.addingTimeInterval(-1))
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.interval.start),
                                        to: calendar.startOfDay(for: last)).day ?? 0) + 1
    }

    @ViewBuilder
    private func mapLayer(_ map: MapBackdrop?, size: CGSize) -> some View {
        if let map {
            Image(uiImage: map.image).resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .transition(.opacity)
        } else {
            LinearGradient(colors: [Theme.brand.opacity(0.08), Theme.brand.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// A pin and a name for each city, the busiest first; a few at most so they stay readable.
    @ViewBuilder
    private func cityTags(_ cities: [CityGlow], map: MapBackdrop?, size: CGSize) -> some View {
        if let map {
            ForEach(Array(placedTags(cities, map: map, size: size).enumerated()), id: \.offset) { index, item in
                CityTag(name: item.name, prominent: index == 0)
                    .position(x: item.point.x, y: item.point.y - 14)
                    .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
        }
    }

    /// Busiest city first; a tag that would sit on another, or under the date badge, is left off.
    private func placedTags(_ cities: [CityGlow], map: MapBackdrop, size: CGSize) -> [(name: String, point: CGPoint)] {
        var placed: [(name: String, point: CGPoint)] = []
        for (city, unit) in zip(cities, map.pins) {
            let pin = CGPoint(x: unit.x * size.width, y: unit.y * size.height)
            guard pin.x > 4, pin.x < size.width - 4, pin.y > 30, pin.y < size.height - 6 else { continue }
            // The tag slides inward rather than running off the card; the dot moves with it.
            let half = CGFloat(city.name.count) * (city.name.unicodeScalars.first.map { $0.value > 0x2E80 } == true ? 7.5 : 4.2) + 14
            let point = CGPoint(x: min(max(pin.x, half + 6), size.width - half - 6), y: pin.y)
            let underBadge = point.x < 90 && point.y < 96
            let crowded = placed.contains { abs($0.point.x - point.x) < 70 && abs($0.point.y - point.y) < 34 }
            if !underBadge && !crowded { placed.append((city.name, point)) }
        }
        return placed
    }

    /// What the card says, from last time until it has been looked up again: a card scrolled
    /// back to is whole in its first frame.
    private var shown: TripCards.Content { content ?? TripCards.ready(TripCards.key(trip)) ?? .init() }

    private func pictureKey(_ cities: [CityGlow]) -> String {
        // The pins are drawn in the cities' order, which changes as places are added or renamed.
        let places = cities.prefix(4).map { "\($0.center.latitude),\($0.center.longitude)" }.joined(separator: ";")
        return "\(TripCards.key(trip))-\(colorScheme == .dark)-\(Int(Self.size.width))-\(appLocale.identifier)-\(places)"
    }

    private static var size: CGSize { CGSize(width: UIScreen.main.bounds.width - 32, height: 150) }

    private func load() async {
        let key = TripCards.key(trip), posted = (trip.photos ?? []).count
        var next = shown
        next.photoCount = max(next.photoCount, posted)
        if TripCards.isCurrent(key) {
            content = next
        } else {
            next.cities = await TripCards.cities(from: trip.startDate, to: trip.endDate ?? Date(), in: context.container)
            guard !Task.isCancelled else { return }
            content = next
        }

        let picture = pictureKey(next.cities), pins = Array(next.cities.prefix(4).map(\.center)), dark = colorScheme == .dark
        if let ready = PictureStore.ready(picture) {
            map = ready
        } else if let region = Self.region(around: pins) {
            let drawn = await PictureStore.picture(picture) {
                await MapBackdrop.render(region: region, size: Self.size, pins: pins, dark: dark)
            }
            guard !Task.isCancelled else { return }
            if let drawn { withAnimation(Theme.quick) { map = drawn } }
        }

        // The library is asked again each time: photos are taken and deleted outside the app.
        let found = await TripCards.photos(in: trip.interval)
        guard !Task.isCancelled else { return }
        next.photoCount = max(posted, found.count)
        let changed = next.photos.map(\.localIdentifier) != found.picked.map(\.localIdentifier)
        next.photos = found.picked
        TripCards.keep(next, for: key)
        if changed || content?.photoCount != next.photoCount { withAnimation(Theme.quick) { content = next } }
    }

    /// The cities with room around them; the right side is kept clear for the photos.
    private static func region(around coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let lats = coordinates.map(\.latitude)
        guard let minLat = lats.min(), let maxLat = lats.max() else { return nil }
        // Longitudes wrap: San Francisco and Shanghai are closest across the Pacific.
        let lons = coordinates.map(\.longitude).sorted()
        var widest = lons[0] + 360 - lons[lons.count - 1], west = lons[0]
        for (a, b) in zip(lons, lons.dropFirst()) where b - a > widest {
            widest = b - a
            west = b
        }
        let covered = 360 - widest
        let lonSpan = max(covered * (covered > 60 ? 1.6 : 2.0), 0.35)
        let latSpan = max((maxLat - minLat) * 2.4, lonSpan * 0.45)
        // Shifted right and down so the date badge in the top left covers nothing.
        var centerLon = west + covered / 2 - lonSpan * 0.1
        if centerLon > 180 { centerLon -= 360 }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2 + latSpan * 0.06,
                                                                 longitude: centerLon),
                                  span: MKCoordinateSpan(latitudeDelta: min(latSpan, 120), longitudeDelta: min(lonSpan, 300)))
    }
}

/// When, like a page torn from a calendar: the month on a coloured strip, the days large. The
/// year is the heading the card sits under, so it isn't printed again.
private struct DateBadge: View {
    let interval: DateInterval

    var body: some View {
        let calendar = Calendar.current
        let last = max(interval.start, interval.end.addingTimeInterval(-1))
        let sameMonth = calendar.isDate(interval.start, equalTo: last, toGranularity: .month)
        let startDay = calendar.component(.day, from: interval.start), endDay = calendar.component(.day, from: last)
        VStack(spacing: 0) {
            Text(interval.start.formatted(.dateTime.month(.abbreviated).locale(appLocale)) +
                 (sameMonth ? "" : "–" + last.formatted(.dateTime.month(.abbreviated).locale(appLocale))))
                .font(.caption2.weight(.heavy))
                .textCase(.uppercase)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(Color.red)
            Text(verbatim: startDay == endDay && sameMonth ? "\(startDay)" : "\(startDay)–\(endDay)")
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
        }
        .frame(minWidth: 54)
        .fixedSize()
        .background(.white)
        .clipShape(.tile)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
    }
}

private struct CityTag: View {
    let name: String
    let prominent: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(name)
                .font(prominent ? .footnote.weight(.bold) : .caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(.regularMaterial, in: .capsule)
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            Circle()
                .fill(prominent ? Theme.brand : Theme.brand.opacity(0.6))
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(.white, lineWidth: 2))
        }
        .fixedSize()
    }
}

/// Three photos fanned in a corner of the card.
private struct MiniPile: View {
    let assets: [PHAsset]

    var body: some View {
        ZStack {
            ForEach(Array(assets.prefix(3).enumerated()).reversed(), id: \.element.localIdentifier) { index, asset in
                AssetThumbnail(asset: asset, side: 60)
                    .frame(width: 50, height: 64)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    .rotationEffect(.degrees([-8.0, 6, -2][index]))
                    .offset(x: CGFloat(index) * -18, y: CGFloat(index) * 2)
            }
        }
        .padding(.leading, 44)
    }
}

/// "4 天" as a figure: the number large, what it counts small under it.
private struct Fact: View {
    let text: String

    var body: some View {
        let cut = text.firstIndex { !($0.isNumber || $0 == "," || $0 == ".") } ?? text.endIndex
        // "座城市" and "张照片" lose their measure word, which only reads right after the number.
        let unit = text[cut...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "座张"))
        VStack(spacing: 1) {
            Text(verbatim: String(text[..<cut]))
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .monospacedDigit()
            Text(verbatim: unit).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}
