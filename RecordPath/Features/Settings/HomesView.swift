import SwiftUI
import SwiftData
import MapKit

/// The person's homes: the ones they set or marked, the one worked out for them, and a way to
/// add another. Going back to any of them is no trip.
struct HomesView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.endDate != nil && $0.activityRaw == nil }, sort: \Trip.startDate, order: .reverse)
    private var trips: [Trip]
    private var homes = Homes.shared
    private var summaries = PlaceSummaries.shared
    @State private var list: HomeList?
    @State private var adding = false

    /// The trips that were nothing but a visit home. One with photos or words of its own is
    /// left to the person to find and delete.
    private var visits: [Trip] {
        guard let list, !list.visits.isEmpty else { return [] }
        return trips.filter { list.visits.contains($0.id) && $0.notes.isEmpty && ($0.photos ?? []).isEmpty }
    }

    var body: some View {
        CardForm {
            CardSection(inset: HomeRow.textInset) {
                if let list {
                    // Where they live comes first, and then the homes by the nights spent there.
                    if let usual = list.usual { HomeRow(usual: usual) }
                    ForEach(list.homes) { home in
                        CardLinkRow { HomeEditor(entry: home) } label: { HomeRow(entry: home) }
                    }
                }
                Button { adding = true } label: {
                    HStack(spacing: HomeRow.gap) {
                        Image(systemName: "plus")
                            .font(.title3.weight(.semibold))
                            .frame(width: HomeRow.side, height: HomeRow.side)
                            .background(Theme.brand.opacity(0.14), in: .tile)
                        Text("添加")
                    }
                }
            } footer: {
                Text("回到任何一个家，都不算旅程。")
            }

            let visits = visits
            if !visits.isEmpty {
                CardSection {
                    ForEach(visits) { trip in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: trip.title).lineLimit(1)
                                Text(verbatim: trip.dateRangeText).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            RemoveButton("移除", asking: "移除“\(trip.title)”？", note: Self.kept) { remove([trip]) }
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                } header: {
                    HStack {
                        Text("只是回家的旅程")
                        Spacer()
                        if visits.count > 1 {
                            RemoveButton("全部移除", asking: "移除这 \(visits.count) 段旅程？", note: Self.kept) { remove(visits) }
                        }
                    }
                }
            }
        }
        .animation(Theme.quick, value: list?.homes)
        .animation(Theme.quick, value: visits.map(\.id))
        .navigationTitle("家")
        .solidSheetBarWhenScrolled()
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { AddHomeSheet(list: list ?? HomeList()) }
        .task(id: Reading(revision: summaries.revision, homes: homes.all, trips: trips.map(\.id))) {
            let set = homes.all, trips = trips.map { (id: $0.id, interval: $0.interval) }
            let made = await summaries.compute { HomeList(stays: $0, homes: set, trips: trips) }
            if !Task.isCancelled { list = made ?? HomeList() }
        }
    }

    private static let kept: LocalizedStringKey = "轨迹和地点仍保留在每天的记录里。"

    /// What the page was worked out from.
    private struct Reading: Equatable {
        let revision: Int
        let homes: [Home]
        let trips: [UUID]
    }

    private func remove(_ trips: [Trip]) {
        for trip in trips {
            PostcardMail.cancel(for: trip.id)
            context.delete(trip)
        }
        try? context.save()
    }
}

/// Takes something out after asking, the question pointing at the button itself.
private struct RemoveButton: View {
    private let title: LocalizedStringKey
    /// A whole row of its own, in red, when it has a symbol.
    private let symbol: String?
    private let question: LocalizedStringKey
    private let note: LocalizedStringKey
    private let perform: () -> Void
    @State private var asking = false

    init(_ title: LocalizedStringKey, symbol: String? = nil, asking question: LocalizedStringKey, note: LocalizedStringKey, perform: @escaping () -> Void) {
        (self.title, self.symbol, self.question, self.note, self.perform) = (title, symbol, question, note, perform)
    }

    var body: some View {
        VStack {
            if let symbol {
                Button(title, systemImage: symbol, role: .destructive) { asking = true }
            } else {
                Button(title) { asking = true }.buttonStyle(.borderless).foregroundStyle(Theme.brand)
            }
        }
        .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) {
            Button("移除", role: .destructive, action: perform)
        } message: {
            Text(note)
        }
    }
}

/// The same page on its own, from where trips are offered.
struct HomesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HomesView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                }
        }
    }
}

/// The line in Settings that opens the page: the homes by name, or the city worked out.
struct HomesRow: View {
    @Environment(\.modelContext) private var context
    private var summaries = PlaceSummaries.shared
    @State private var names: [String] = []

    var body: some View {
        CardLinkRow {
            HomesView()
        } label: {
            CardValueRow {
                Label("家", systemImage: "house.fill")
            } value: {
                Text(verbatim: names.prefix(3).listed).lineLimit(1)
            }
        }
        .task(id: summaries.revision) { names = await HomeList.summary(in: context.container) }
    }
}

// MARK: - A line

private struct HomeRow: View {
    static let side: CGFloat = 56
    static let gap: CGFloat = 14
    /// Where the words start, from the card's edge.
    static let textInset: CGFloat = 16 + side + gap

    let title: String
    let detail: String
    let coordinate: CLLocationCoordinate2D
    var isArea = false

    init(entry: HomeEntry) {
        title = entry.name
        detail = entry.nights > 0 ? [entry.city, Self.slept(entry.nights)].compactMap { $0 }.joined(separator: " · ")
            : [entry.place, entry.city].compactMap { $0 }.filter { $0 != entry.name }.removingDuplicates().joined(separator: " · ")
        coordinate = entry.coordinate
        isArea = entry.isArea
    }

    init(usual: HomeList.Place) {
        title = usual.city ?? usual.name
        detail = [String(localized: "自动识别", bundle: .appLanguage), usual.nights > 0 ? Self.slept(usual.nights) : nil].compactMap { $0 }.joined(separator: " · ")
        coordinate = usual.coordinate
    }

    static func slept(_ nights: Int) -> String { String(localized: "住过 \(nights) 晚", bundle: .appLanguage) }

    var body: some View {
        HStack(spacing: Self.gap) {
            HomePicture(coordinate: coordinate, isArea: isArea)
                .frame(width: Self.side, height: Self.side)
                .clipShape(.tile)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The streets round a home, small and dark, with a lit house in the middle.
private struct HomePicture: View {
    let coordinate: CLLocationCoordinate2D
    var isArea = false
    @State private var picture: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.07, blue: 0.13)
            if let picture { Image(uiImage: picture).resizable().transition(.opacity) }
            RadialGradient(colors: [Theme.brand.opacity(0.42), .clear], center: .center, startRadius: 0, endRadius: 24)
            Image(systemName: "house.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .shadow(color: .black.opacity(0.6), radius: 3)
        }
        .task(id: "\(coordinate.latitude)|\(coordinate.longitude)|\(isArea)") {
            let made = await Self.make(coordinate, across: isArea ? 8_000 : 1_400)
            guard !Task.isCancelled, let made else { return }
            withAnimation(Theme.quick) { picture = made }
        }
        .accessibilityHidden(true)
    }

    private static func make(_ coordinate: CLLocationCoordinate2D, across metres: CLLocationDistance) async -> UIImage? {
        let key = "\(coordinate.latitude)|\(coordinate.longitude)|\(metres)" as NSString
        if let kept = cache.object(forKey: key) { return kept }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: coordinate.onMap, latitudinalMeters: metres, longitudinalMeters: metres)
        // Drawn larger than shown, so names on the map aren't cut off or louder than the house.
        options.size = CGSize(width: 168, height: 168)
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let image = try? await MKMapSnapshotter(options: options).start().image else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Adding one

/// Where is it: one of the places slept at, a tap away, or anywhere the map knows by name.
struct AddHomeSheet: View {
    /// What the homes page knows, or nothing yet when opened from somewhere else.
    @State var list: HomeList?
    /// Places been to today, offered first when the person says they are home right now.
    var today: [HomeList.Place] = []

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var completer = WishPlaceSearch.Completer()
    @State private var resolving: MKLocalSearchCompletion?
    @State private var failed = false
    @State private var picked: HomeDraft?

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Each of today's places once, with all the nights known there.
    private var todays: [HomeList.Place] {
        today.reduce(into: []) { found, place in
            if !found.contains(where: { $0.isBy(place) }) { found.append(list?.places.first { $0.isBy(place) } ?? place) }
        }
    }
    private var suggestions: [HomeList.Place] {
        (list?.suggestions ?? []).filter { place in !today.contains { $0.isBy(place) } }
    }

    var body: some View {
        NavigationStack {
            List {
                if isSearching {
                    ForEach(completer.results, id: \.self) { result in
                        row(symbol: "mappin.circle.fill", title: result.title, detail: result.subtitle, isBusy: resolving == result) { pick(result) }
                            .disabled(resolving != nil)
                    }
                } else {
                    section("今天去过的地方", todays)
                    section("住过的地方", suggestions)
                }
            }
            .listStyle(.plain)
            .overlay {
                if isSearching {
                    if completer.results.isEmpty, completer.isDone { ContentUnavailableView.search(text: query) }
                } else if today.isEmpty, suggestions.isEmpty {
                    ContentUnavailableView("家在哪儿？", systemImage: "house")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("小区、地址、城市"))
            .onChange(of: query) { _, text in completer.search(text) }
            .navigationTitle("添加一个家")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
            .navigationDestination(item: $picked) { draft in HomeEditor(draft: draft) { dismiss() } }
            .alert("没能找到这个地方", isPresented: $failed) {
                Button("好") {}
            } message: {
                Text("检查一下网络，或者换个名字再试。")
            }
        }
        .task {
            guard list == nil else { return }
            let set = Homes.shared.all
            list = await PlaceSummaries.shared.compute { HomeList(stays: $0, homes: set) }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ places: [HomeList.Place]) -> some View {
        if !places.isEmpty {
            Section {
                ForEach(places) { place in
                    row(symbol: "house.circle.fill", title: place.name,
                        detail: [place.city == place.name ? nil : place.city, place.nights > 0 ? HomeRow.slept(place.nights) : nil]
                            .compactMap { $0 }.joined(separator: " · ")) {
                        picked = HomeDraft(place, name: name(at: place.location))
                    }
                }
            } header: {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .secondaryLabel)).textCase(nil)
            }
            .listSectionSeparator(.hidden)
        }
    }

    private func row(symbol: String, title: String, detail: String, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).foregroundStyle(.primary).lineLimit(1)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if isBusy { ProgressView() }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The name to begin with: "家" where the person lives, "老家" for the first one elsewhere.
    private func name(at place: CLLocation) -> String {
        let taken = (list?.homes ?? []).map(\.name)
        let lives = list?.usual.map { $0.location.distance(from: place) <= TripFinder.awayDistance } ?? (taken.isEmpty)
        return Home.names.dropFirst(lives ? 0 : 1).first { !taken.contains($0) } ?? ""
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        resolving = result
        Task {
            defer { resolving = nil }
            guard let found = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: result)).start(), let item = found.mapItems.first else {
                failed = true
                return
            }
            var draft = HomeDraft(item, title: result.title, region: found.boundingRegion)
            draft.name = name(at: draft.location)
            if draft.span <= HomeEditor.townSpan, let bed = list?.bed(near: draft.location) {
                (draft.latitude, draft.longitude) = (bed.latitude, bed.longitude)
            }
            picked = draft
        }
    }
}

/// A home about to be set: somewhere on the map, with a name to start from.
struct HomeDraft: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var place: String?
    var city: String?
    var countryCode: String?
    /// GPS, as everything recorded is.
    var latitude: Double
    var longitude: Double
    /// How much of the map to show, in degrees north to south.
    var span: Double
    /// Found by name: the map can still be moved to the very house. A place the person slept at
    /// is where it is.
    var canMove: Bool

    init(_ place: HomeList.Place, name: String) {
        self.name = name
        self.place = place.name
        (city, countryCode, latitude, longitude) = (place.city, place.countryCode, place.latitude, place.longitude)
        (span, canMove) = (0.008, false)
    }

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    init(_ item: MKMapItem, title: String, region: MKCoordinateRegion) {
        name = ""
        let gps = ChinaCoordinates.gps(fromMap: item.location.coordinate)
        place = item.name ?? title
        city = CityName.of(item, at: CLLocation(latitude: gps.latitude, longitude: gps.longitude))
        countryCode = item.addressRepresentations?.region?.identifier
        (latitude, longitude, canMove) = (gps.latitude, gps.longitude, true)
        span = min(max(region.span.latitudeDelta, 0.006), 2)
    }
}

// MARK: - One home

/// A home's place on the map and its name: put down for the first time, or changed later.
struct HomeEditor: View {
    private let entry: HomeEntry?
    private let onAdd: () -> Void
    @State private var draft: HomeDraft?
    @State private var name: String
    @State private var camera: MapCameraPosition
    @State private var region: MKCoordinateRegion
    @State private var isMoving = false
    @Environment(\.modelContext) private var context
    @Environment(\.placeTagger) private var tagger
    @Environment(\.dismiss) private var dismiss

    /// Shown wider than this, the map stands for a town and not a house.
    static let townSpan = 0.045

    init(draft: HomeDraft, onAdd: @escaping () -> Void) {
        let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: draft.latitude, longitude: draft.longitude).onMap,
                                        span: MKCoordinateSpan(latitudeDelta: draft.span, longitudeDelta: draft.span))
        entry = nil
        self.onAdd = onAdd
        _draft = State(initialValue: draft)
        _name = State(initialValue: draft.name)
        _region = State(initialValue: region)
        _camera = State(initialValue: .region(region))
    }

    init(entry: HomeEntry) {
        let span = entry.isArea ? 0.3 : 0.008
        let region = MKCoordinateRegion(center: entry.coordinate.onMap, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
        self.entry = entry
        onAdd = {}
        _draft = State(initialValue: nil)
        _name = State(initialValue: entry.name)
        _region = State(initialValue: region)
        _camera = State(initialValue: .region(region))
    }

    private var canMove: Bool { draft?.canMove == true }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The town alone is meant while the map shows all of it.
    private var isArea: Bool { entry?.isArea ?? (canMove && region.span.latitudeDelta > Self.townSpan) }
    private var title: String {
        let place = draft?.place ?? entry?.place, city = draft?.city ?? entry?.city
        return (isArea ? city ?? place : place ?? city) ?? ""
    }
    private var detail: String {
        let city = draft != nil ? draft?.city : entry?.city, code = draft?.countryCode ?? entry?.countryCode
        return [city, code.flatMap { appLocale.regionName($0) }].compactMap { $0 }.filter { $0 != title }.removingDuplicates().joined(separator: " · ")
    }

    var body: some View {
        CardForm {
            VStack(alignment: .leading, spacing: 14) {
                map
                    .frame(height: 300)
                    .clipShape(.card)
                VStack(alignment: .leading, spacing: 3) {
                    if !title.isEmpty { Text(verbatim: title).font(.title3.weight(.semibold)).lineLimit(2) }
                    if !detail.isEmpty { Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 16)
            }

            // The names to choose from stay in view above the keyboard while another is written.
            VStack(alignment: .leading, spacing: 10) {
                Text("名称").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 16)
                HStack(spacing: 8) {
                    ForEach(Home.names, id: \.self) { offered in
                        Button { name = offered } label: {
                            Text(verbatim: offered)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(trimmed == offered ? AnyShapeStyle(Theme.onBrand) : AnyShapeStyle(.primary))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(trimmed == offered ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground)), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                CardSection {
                    TextField("名称", text: $name).submitLabel(.done)
                }
            }

            if let entry {
                CardSection {
                    RemoveButton("移除", symbol: "trash", asking: "移除“\(entry.name)”？", note: "轨迹和地点都会留着，那里不再算是家。", perform: remove)
                }
            }
        }
        .safeAreaPadding(.bottom, 16)
        .navigationTitle(entry == nil ? "添加一个家" : "家")
        .solidSheetBarWhenScrolled()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(entry == nil ? "添加" : "完成", systemImage: "checkmark", action: save)
                    .disabled(trimmed.isEmpty || isMoving)
            }
        }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: canMove ? [.pan, .zoom] : [])
            .mapStyle(canMove ? .standard(elevation: .flat) : .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .onMapCameraChange(frequency: .continuous) { change in
                guard canMove, !isMoving, moved(from: region, to: change.region) else { return }
                withAnimation(Theme.quick) { isMoving = true }
            }
            .onMapCameraChange(frequency: .onEnd) { change in
                let before = region
                region = change.region
                withAnimation(Theme.quick) { isMoving = false }
                if canMove, moved(from: before, to: change.region) { settle(on: change.region.center) }
            }
            // The house stands still in the middle, and the map is moved under it.
            .overlay { HomePin(lifted: isMoving).allowsHitTesting(false) }
            .overlay(alignment: .top) {
                if canMove {
                    Text("拖动地图，把房子放到准确的位置")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: .capsule)
                        .padding(.top, 12)
                        .opacity(isMoving ? 0 : 1)
                        .allowsHitTesting(false)
                }
            }
    }

    private func moved(from old: MKCoordinateRegion, to new: MKCoordinateRegion) -> Bool {
        abs(old.center.latitude - new.center.latitude) > new.span.latitudeDelta * 0.01 || abs(old.center.longitude - new.center.longitude) > new.span.longitudeDelta * 0.01
    }

    /// The map was moved: the home is where the house stands now, and takes the name of what's there.
    private func settle(on center: CLLocationCoordinate2D) {
        let gps = ChinaCoordinates.gps(fromMap: center)
        draft?.latitude = gps.latitude
        draft?.longitude = gps.longitude
        Task {
            guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: gps.latitude, longitude: gps.longitude)) else { return }
            request.preferredLocale = appLocale
            guard let item = try? await request.mapItems.first, draft?.latitude == gps.latitude, draft?.longitude == gps.longitude else { return }
            let city = CityName.of(item, at: CLLocation(latitude: gps.latitude, longitude: gps.longitude))
            withAnimation(Theme.quick) {
                draft?.place = PlaceTagger.spotStreet(item) ?? item.name ?? city
                draft?.city = city
                draft?.countryCode = item.addressRepresentations?.region?.identifier ?? draft?.countryCode
            }
        }
    }

    private func remove() {
        guard let entry else { return }
        Homes.shared.remove(entry, in: context)
        // Its visits get the names the map has for them back.
        tagger?.enqueue()
        dismiss()
    }

    private func save() {
        if let entry {
            if trimmed != entry.name { Homes.shared.rename(entry, to: trimmed, in: context) }
            dismiss()
        } else if let draft {
            Homes.shared.add(Home(name: trimmed, latitude: draft.latitude, longitude: draft.longitude,
                                  place: isArea && draft.city != nil ? nil : draft.place, city: draft.city,
                                  countryCode: draft.countryCode, isArea: isArea), in: context)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onAdd()
        }
    }
}

/// A house on a pin, its point in the middle of the map; it lifts while the map moves under it.
private struct HomePin: View {
    let lifted: Bool
    private static let height: CGFloat = 48

    var body: some View {
        VStack(spacing: -3) {
            Image(systemName: "house.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.onBrand)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.brand))
                .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                .zIndex(1)
            Capsule().fill(.white).frame(width: 3, height: Self.height - 33)
        }
        .frame(height: Self.height)
        .shadow(color: .black.opacity(0.35), radius: lifted ? 8 : 3, y: lifted ? 6 : 1)
        .offset(y: -Self.height / 2 - (lifted ? 8 : 0))
        .accessibilityHidden(true)
    }
}
