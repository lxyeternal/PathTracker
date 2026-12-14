import SwiftUI
import MapKit

// The top of the footprints page: the whole world as a globe at night with every place you've
// been glowing on it, the counts beneath it as plain figures, then countries by their flags,
// cities as small night maps and sights as pictures.

/// The page's night: what the globe floats in and everything below it sits on.
enum FootprintNight {
    static let sky = Color(red: 0.012, green: 0.016, blue: 0.035)
    static let deep = Color(red: 0.035, green: 0.05, blue: 0.10)

    /// Black, like the space the globe is drawn in, so the map has no edge against the page.
    static var background: some View { Color.black.ignoresSafeArea() }

    /// A warm light, like a city seen from orbit at night.
    static let glow = Color(red: 1.0, green: 0.78, blue: 0.42)
    static let secondary = Color.white.opacity(0.56)
    static let tertiary = Color.white.opacity(0.32)
    static let hairline = Color.white.opacity(0.10)
}

/// Every place you've been, on the Earth at night, with no frame: it floats in the page's sky.
/// Tapping it opens the full map.
struct FootprintGlobe: View {
    let dots: [MapDot]
    let home: CLLocationCoordinate2D?
    let cities: [CitySummary]
    /// Faces China instead of home when the page is counting China.
    var china = false

    @State private var position: MapCameraPosition
    @State private var arrived = false
    /// How far it has been spun east or west by a swipe, in degrees of longitude.
    @State private var spin: Double = 0
    @State private var spinAtStart: Double = 0
    /// Decided at the start of each drag: a sideways one turns the Earth, an upright one is
    /// left to the page's scrolling.
    @State private var dragIsSideways: Bool?
    /// The lights, worked out when the places change rather than on every frame of a turn.
    @State private var lights: [GlobeLight] = []
    /// Cities that have just appeared on the globe, each ringed once.
    @State private var halos: [CitySummary] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From this far out the Earth is a whole ball in the frame.
    private static let distance: CLLocationDistance = 23_000_000

    init(dots: [MapDot], home: CLLocationCoordinate2D?, cities: [CitySummary], china: Bool = false) {
        self.dots = dots
        self.home = home
        self.cities = cities
        self.china = china
        _lights = State(initialValue: Self.lights(for: dots))
        let center = china ? Self.chinaCenter : Self.center(home: home, dots: dots)
        // Starts turned a little to the west and settles on home, as if the globe had been spun.
        _position = State(initialValue: .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude - 60),
                                                          distance: Self.distance)))
    }

    /// China seen whole, a little south of its middle like home.
    private static let chinaCenter = CLLocationCoordinate2D(latitude: 27, longitude: 104)

    private var facing: CLLocationCoordinate2D { china ? Self.chinaCenter : Self.center(home: home, dots: dots) }

    private static func center(home: CLLocationCoordinate2D?, dots: [MapDot]) -> CLLocationCoordinate2D {
        // A little south of home, so home sits in the upper half where the eye lands.
        if let home { return CLLocationCoordinate2D(latitude: max(-30, min(30, home.latitude - 8)), longitude: home.longitude) }
        guard !dots.isEmpty else { return CLLocationCoordinate2D(latitude: 20, longitude: 110) }
        let lat = dots.map(\.coordinate.latitude).reduce(0, +) / Double(dots.count)
        let lon = dots.map(\.coordinate.longitude).reduce(0, +) / Double(dots.count)
        return CLLocationCoordinate2D(latitude: max(-30, min(30, lat - 8)), longitude: lon)
    }

    /// One glow per area: a city's hundred visits are one light seen from space, brighter and a
    /// little larger the more they are.
    private static func lights(for dots: [MapDot]) -> [GlobeLight] {
        GlobeLight.lights(dots.map { ($0.coordinate, $0.visits) }, cell: 1.2, limit: 140)
    }

    /// Changes whenever a place is added or visited again.
    private var placesSignature: Int { dots.reduce(dots.count) { $0 &+ $1.visits } }

    /// Lines from home to the cities you've travelled to, like routes on an airline's map.
    private var routes: [[CLLocationCoordinate2D]] {
        guard let home else { return [] }
        let from = CLLocation(latitude: home.latitude, longitude: home.longitude)
        return cities.lazy
            .filter { from.distance(from: CLLocation(latitude: $0.center.latitude, longitude: $0.center.longitude)) > 150_000 }
            .prefix(40)
            .map { [home.onMap, $0.center.onMap] }
    }

    var body: some View {
        Map(position: $position, interactionModes: []) {
            ForEach(Array(routes.enumerated()), id: \.offset) { _, line in
                MapPolyline(coordinates: line, contourStyle: .geodesic)
                    .stroke(FootprintNight.glow.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
            ForEach(lights) { light in
                Annotation("", coordinate: light.coordinate, anchor: .center) {
                    // Once is a faint point and home glows the strongest; eased so a trip's few
                    // days stay a small light beside the places lived in.
                    let s = pow(light.strength, 1.5)
                    Circle()
                        .fill(FootprintNight.glow.opacity(0.4 + 0.6 * s))
                        .frame(width: 2.5 + 5.5 * s, height: 2.5 + 5.5 * s)
                        .shadow(color: FootprintNight.glow.opacity(0.45 + 0.55 * s), radius: 1.5 + 3.5 * s)
                        .shadow(color: FootprintNight.glow.opacity(0.1 + 0.6 * s), radius: 3 + 12 * s)
                }
                .annotationTitles(.hidden)
            }
            ForEach(halos) { city in
                Annotation("", coordinate: city.center.onMap, anchor: .center) { GlobeHalo() }
                    .annotationTitles(.hidden)
            }
            if let home {
                Annotation("", coordinate: home.onMap, anchor: .center) {
                    Circle().fill(.white).frame(width: 7, height: 7)
                        .shadow(color: .white, radius: 6)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.imagery(elevation: .realistic))
        .mapControlVisibility(.hidden)
        .allowsHitTesting(false)
        // The sky above it runs into the navigation bar with no line between.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .environment(\.colorScheme, .dark)
        // The map itself takes no touches, so the whole area is made the button's.
        .contentShape(.rect)
        // A sideways swipe turns the Earth, and it runs on a little after the finger lifts.
        // Only a sideways one: an upright swipe is left to the page's scrolling.
        .overlay { Color.clear.contentShape(.rect).gesture(SidewaysPan { phase, translation, velocity in
            switch phase {
            case .began:
                spinAtStart = spin
                dragIsSideways = true
            case .changed:
                spin = spinAtStart - translation * Self.degreesPerPoint
                position = camera(spin: spin)
            case .ended:
                dragIsSideways = nil
                // Carried on as far as the finger was moving, settling slowly.
                spin -= max(-120, min(120, velocity * 0.25 * Self.degreesPerPoint))
                withAnimation(.smooth(duration: 1.4)) { position = camera(spin: spin) }
            }
        }) }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: dragIsSideways) { _, sideways in sideways == true }
        .task(id: placesSignature) { lights = Self.lights(for: dots) }
        .task {
            guard !arrived else { return }
            arrived = true
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.smooth(duration: 2.8)) {
                position = .camera(MapCamera(centerCoordinate: facing, distance: Self.distance))
            }
        }
        // A city that wasn't on the globe the last time it was shown gets a ring of light, once,
        // after the Earth has turned to face home.
        .task(id: cities.map(\.key)) { await ringNewCities() }
        // Switching between the world and China turns it back to face the one chosen.
        .onChange(of: china) {
            spin = 0
            withAnimation(.smooth(duration: 1.2)) { position = camera(spin: 0) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("全部足迹")
        .accessibilityAddTraits(.isButton)
    }

    static let glow = FootprintNight.glow

    private func ringNewCities() async {
        // Nothing to remember while the places are still loading.
        guard !cities.isEmpty else { return }
        let keys = cities.map(\.key)
        let shown = GlobeMemory.load()
        let new = GlobeMemory.newCities(current: keys, shown: shown)
        if !new.isEmpty {
            // Shown once the globe has turned to face home; leaving before then keeps them new.
            do { try await Task.sleep(for: .milliseconds(2600)) } catch { return }
            // A few at most, the latest visited: a burst of rings would be noise.
            halos = Array(cities.filter { new.contains($0.key) }.sorted { $0.lastVisit > $1.lastVisit }.prefix(6))
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 1600 : 1300))
            halos = []
        }
        GlobeMemory.save(GlobeMemory.remembered(current: keys, shown: shown))
    }

    /// A swipe across the whole globe turns it about a third of the way round.
    private static let degreesPerPoint = 0.35

    private func camera(spin: Double) -> MapCameraPosition {
        let center = facing
        var longitude = (center.longitude + spin).truncatingRemainder(dividingBy: 360)
        if longitude > 180 { longitude -= 360 } else if longitude < -180 { longitude += 360 }
        return .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: center.latitude, longitude: longitude),
                                 distance: Self.distance))
    }
}

/// The counts as figures written on the night: no tiles around them. A switch above them
/// turns the page from the whole world to China, and under them is how much of it has been
/// seen and how far that was.
struct FootprintFigures<Places: View>: View {
    @Binding var scope: ExploreProgress.Scope
    let progress: ExploreProgress
    /// Off for people not from China: the page is the world, with nothing to switch.
    var showsScopes = true
    /// The countries, between the figures and how much has been explored.
    @ViewBuilder var places: Places

    var body: some View {
        VStack(spacing: 14) {
            if showsScopes { scopePicker }
            // Written straight across the sky under the globe, with no plate or rules: four
            // numbers read in one go need nothing around them.
            HStack(alignment: .center, spacing: 0) {
                // Its own, shorter English: "Countries & Regions" doesn't fit a quarter of the row.
                figure(progress.regions, scope == .world
                       ? Text(String(localized: "figure.countries", defaultValue: "国家和地区", bundle: .appLanguage))
                       : Text("省份"))
                figure(progress.cities, Text("城市"))
                figure(progress.sights, Text("景点"))
                figure(progress.days, Text(verbatim: daysHeading))
            }
            .padding(.vertical, 6)
            places.padding(.bottom, 8)
            explored
        }
        .animation(.snappy, value: scope)
    }

    private var scopePicker: some View {
        HStack(spacing: 2) {
            ForEach(ExploreProgress.Scope.allCases) { option in
                Button {
                    scope = option
                } label: {
                    Text(option == .world ? "世界" : "中国")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(scope == option ? .white : FootprintNight.secondary)
                        .padding(.horizontal, 22).padding(.vertical, 7)
                        .background { if scope == option { Capsule().fill(.white.opacity(0.16)) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(scope == option ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.white.opacity(0.06)).overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5)))
        .sensoryFeedback(.selection, trigger: scope)
    }

    /// The share explored, a row of fine ticks lit in gold for it, and the distance behind it.
    private var explored: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(scope == .world ? "已探索世界" : "已探索中国")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 8)
                Text(verbatim: progress.shareText)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(FootprintNight.glow)
                    .contentTransition(.numericText())
            }
            ExploreTicks(share: progress.share, started: progress.reached > 0)
                .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if progress.distance >= 1_000 {
                    Text(scope == .world
                         ? String(localized: "走过 \(Format.distance(progress.distance))，约绕地球 \(progress.lapsText) 圈", bundle: .appLanguage)
                         : String(localized: "在中国走过 \(Format.distance(progress.distance))，约横穿中国 \(progress.lapsText) 次", bundle: .appLanguage))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 8)
                Text(verbatim: "\(progress.reached.formatted(.number.locale(appLocale))) / \(progress.total.formatted(.number.locale(appLocale)))")
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .font(.footnote).foregroundStyle(FootprintNight.secondary)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: Int, _ label: Text) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            label
                .font(.caption)
                .tracking(0.5)
                .foregroundStyle(FootprintNight.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The share explored as a row of fine ticks, as many lit in gold as it comes to: never fewer
/// than one once you've been somewhere.
private struct ExploreTicks: View {
    let share: Double
    let started: Bool

    var body: some View {
        GeometryReader { proxy in
            let count = max(1, Int((proxy.size.width + 4) / 6))
            let lit = started ? max(1, Int((share * Double(count)).rounded())) : 0
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule()
                        .fill(index < lit ? FootprintNight.glow : .white.opacity(0.12))
                        .frame(width: 2)
                        .shadow(color: index < lit ? FootprintNight.glow.opacity(0.7) : .clear, radius: 3)
                        .frame(maxWidth: .infinity)
                }
            }
            .animation(.smooth(duration: 0.6), value: lit)
        }
        .accessibilityHidden(true)
    }
}

/// A country's flag on a flat round badge: the whole flag, small, on a plain disc.
struct RoundFlag: View {
    let flag: String
    var size: CGFloat = 40
    /// The colour of whatever it sits on, for the thin ring that parts it from the one beside.
    var ring: Color = .black

    var body: some View {
        Text(flag)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(Color(white: 0.15), in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
            .padding(2)
            .background(ring, in: .circle)
    }
}

/// A country as a small flat round flag, one of a row swiped through.
struct CountryCoin: View {
    let country: CountrySummary

    var body: some View {
        RoundFlag(flag: country.flag, size: 38, ring: .clear)
            .contentShape(.circle)
            .accessibilityLabel(Text(verbatim: country.name))
    }
}

/// A province as a small round seal the size of a country's flag: its one-character name in
/// cinnabar on the dark stone, ringed the way a seal is cut.
struct ProvinceCoin: View {
    let province: Province

    private static let ink = Color(red: 0.95, green: 0.38, blue: 0.30)

    var body: some View {
        Text(verbatim: ProvinceSeal.character(for: province.id))
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(Self.ink)
            .frame(width: 38, height: 38)
            .background {
                Circle().fill(Color(white: 0.15))
                    .overlay(Circle().inset(by: 3.5).strokeBorder(Self.ink.opacity(0.45), lineWidth: 1))
                    .overlay(Circle().strokeBorder(FootprintNight.hairline, lineWidth: 0.5))
            }
            .padding(2)
            .contentShape(.circle)
            .accessibilityLabel(Text(verbatim: province.name))
    }
}

/// A section's title on the night page: small, spaced, quiet; "全部" at its end.
struct NightHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            trailing
                .font(.subheadline)
                .foregroundStyle(FootprintNight.secondary)
        }
        .padding(.horizontal, 4)
    }
}

/// One of the things you collect along the way: the passport, the visas, the places worth a
/// lifetime and the blind box. Four of them side by side, alike, each with its own small picture.
struct CollectionTile<Art: View>: View {
    let title: LocalizedStringKey
    let value: String
    let note: String
    @ViewBuilder var art: Art

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            art
                .frame(height: 64, alignment: .leading)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.top, 2)
            Text(note)
                .font(.caption)
                .foregroundStyle(FootprintNight.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 186, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(FootprintNight.hairline, lineWidth: 0.5))
        }
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

/// The four collections, two by two.
struct FootprintCollections: View {
    let book: StampBook
    private var documents = TravelDocuments.shared
    private var mustSee = MustSeeProgress.shared
    private var boxes = BlindBoxStore.shared
    private var summaries = PlaceSummaries.shared
    private var celebrations = Celebrations.shared

    init(book: StampBook) { self.book = book }

    var body: some View {
        VStack(spacing: 12) {
            // The passport and its stamps keep a row of their own, then the visas beside it in
            // the same shape; the two kinds of travel ideas share the row below.
            NavigationLink(value: StampBookRoute()) { passportRow }
            NavigationLink(value: VisaWalletRoute()) { visaRow }
            NavigationLink(value: MustSeeRoute()) { mustSeeRow }
            NavigationLink(value: BlindBoxRoute()) { blindBoxRow }
        }
        .buttonStyle(PressableStyle())
        .task(id: summaries.revision) { await mustSee.update(from: summaries.stays) }
    }

    /// The two lists side by side, a hundred places each: China and the world are two goals,
    /// not one of two hundred.
    private var mustSeeRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("此生必去").font(.headline).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
            }
            HStack(spacing: 18) {
                // The China hundred only for people from there.
                if MustSeeView.showsChina {
                    mustSeeTally("中国", count: mustSee.count(.china))
                    Rectangle().fill(FootprintNight.hairline).frame(width: 0.5)
                }
                mustSeeTally("世界", count: mustSee.count(.world))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NightPlate() }
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
    }

    private func mustSeeTally(_ title: LocalizedStringKey, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(FootprintNight.secondary)
                Spacer(minLength: 4)
                Text(verbatim: "\(count)")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.5), .orange], startPoint: .top, endPoint: .bottom))
                    .contentTransition(.numericText())
                Text(verbatim: "/ 100").font(.caption.weight(.medium)).foregroundStyle(FootprintNight.tertiary)
            }
            MiniLitGrid(lit: MustSeeView.filled(count, of: 100))
        }
        .frame(maxWidth: .infinity)
    }

    private var blindBoxRow: some View {
        WideRow {
            MysteryBox(open: 0, glow: 0.25)
                .scaleEffect(0.34)
                .frame(width: 70, height: 66)
        } text: {
            Text("旅行盲盒").font(.headline).foregroundStyle(.white)
            Text(boxes.waiting.isEmpty ? String(localized: "不知道去哪儿？这次让它替你选。", bundle: .appLanguage)
                                       : String(localized: "有 \(boxes.waiting.count) 张登机牌在等你", bundle: .appLanguage))
                .font(.footnote).foregroundStyle(FootprintNight.secondary)
        } trailing: {
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
        }
    }

    /// The latest few stamps, fanned like the ones on the passport's page.
    private var latestStamps: [Stamp] {
        Array((book.passport.filter { $0.kind == .entry } + book.provinces + book.cities).sorted { $0.date > $1.date }.prefix(3))
    }

    private var passportRow: some View {
        WideRow {
            // Landscape, spine along the top, as the passport inside is held.
            PassportCover(compact: true)
                .frame(width: 66, height: 46)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
        } text: {
            HStack(spacing: 7) {
                Text("护照与印章").font(.headline).foregroundStyle(.white)
                // Ceremonies closed before they were reached wait inside, marked by a small
                // gold dot until they're watched.
                if !celebrations.waiting.isEmpty {
                    Circle()
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.5), .orange], startPoint: .top, endPoint: .bottom))
                        .frame(width: 7, height: 7)
                        .shadow(color: .orange.opacity(0.6), radius: 3)
                        .accessibilityLabel(Text("有未观看的印章"))
                        .transition(.opacity.combined(with: .scale))
                }
            }
            .animation(.smooth, value: celebrations.waiting.isEmpty)
            // Abroad on one line, at home on the next: three counts on one line ran onto a
            // second at its last number.
            VStack(alignment: .leading, spacing: 1) {
                Text(entriesNote)
                Text(homeNote)
            }
            .font(.footnote)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(FootprintNight.secondary)
        } trailing: {
            ZStack(alignment: .trailing) {
                ForEach(Array(latestStamps.enumerated()), id: \.element.id) { index, stamp in
                    StampWithRoute(stamp: stamp)
                        .frame(width: 38, height: 34)
                        .rotationEffect(.degrees(stamp.tilt))
                        .offset(x: -CGFloat(latestStamps.count - 1 - index) * 17)
                }
            }
            .frame(width: 72, height: 40, alignment: .trailing)
        }
    }

    private var visaRow: some View {
        WideRow {
            visaStack
        } text: {
            Text("签证夹").font(.headline).foregroundStyle(.white)
            // A visa running out names its country, too long in some languages for one line
            // beside the flags.
            Text(visaNote).font(.footnote).foregroundStyle(FootprintNight.secondary).lineLimit(2)
        } trailing: {
            if validVisas > 0 {
                VStack(alignment: .trailing, spacing: 6) {
                    validFlags
                    Text("\(validVisas) 张有效")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(FootprintNight.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var stampCount: Int {
        book.passport.filter { $0.kind == .entry }.count + book.provinces.count + book.cities.count + book.specials.count
    }

    private var entriesNote: String {
        String(localized: "入境 \(book.passport.filter { $0.kind == .entry }.count)", bundle: .appLanguage)
    }

    /// Province seals are China's, so only people from there have them counted.
    private var homeNote: String {
        ExploreProgress.showsChina(home: book.home)
            ? String(localized: "省份 \(book.provinces.count) · 城市 \(book.cities.count)", bundle: .appLanguage)
            : String(localized: "城市 \(book.cities.count)", bundle: .appLanguage)
    }

    /// Where the visas still in date let you go, one flag each, laid over one another: the
    /// first few, then how many more. A Schengen visa shows Europe's.
    private var validFlags: some View {
        var seen = Set<String>()
        let codes = documents.sorted
            .filter { $0.kind != .passport && !$0.isExpired }
            .map { $0.isSchengen ? "EU" : $0.country }
            .filter { seen.insert($0).inserted }
        let shown = codes.prefix(Self.visaFlagsShown)
        let more = codes.count - shown.count
        return HStack(spacing: -7) {
            ForEach(Array(shown.enumerated()), id: \.element) { index, code in
                RoundFlag(flag: .flag(for: code), size: 24, ring: Color(white: 0.07))
                    .zIndex(Double(Self.visaFlagsShown - index))
            }
            if more > 0 {
                Text(verbatim: "+\(more)")
                    .font(.caption2.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Color(white: 0.15), in: .circle)
                    .padding(2)
                    .background(Color(white: 0.07), in: .circle)
            }
        }
        .accessibilityHidden(true)
    }

    private static let visaFlagsShown = 3

    private var validVisas: Int { documents.all.filter { $0.kind != .passport && !$0.isExpired }.count }

    private var visaNote: String {
        let sorted = documents.sorted
        if sorted.isEmpty { return String(localized: "拍下签证页来添加", bundle: .appLanguage) }
        if let soon = sorted.first(where: \.isExpiringSoon) {
            let name = soon.kind == .passport ? String(localized: "护照", bundle: .appLanguage) : soon.countryName
            return String(localized: "\(name) \(soon.daysLeft()) 天后到期", bundle: .appLanguage)
        }
        return String(localized: "都在有效期内", bundle: .appLanguage)
    }

    private var litCount: Int { (MustSeeView.showsChina ? mustSee.count(.china) : 0) + mustSee.count(.world) }

    private var boxNote: String {
        boxes.waiting.isEmpty ? String(localized: "抽一个目的地", bundle: .appLanguage)
            : String(localized: "待出发的登机牌", bundle: .appLanguage)
    }

    private var visaStack: some View {
        let sorted = documents.sorted
        return ZStack(alignment: .bottomLeading) {
            if sorted.isEmpty {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(FootprintNight.tertiary, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 70, height: 46)
                    .overlay(Image(systemName: "plus").font(.headline).foregroundStyle(FootprintNight.secondary))
            } else {
                ForEach(Array(sorted.prefix(3).enumerated().reversed()), id: \.element.id) { index, document in
                    VisaCard(document: document)
                        .frame(width: 62)
                        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
                        .rotationEffect(.degrees(Double(index) * -7), anchor: .bottomLeading)
                        .offset(x: CGFloat(index) * 4, y: CGFloat(index) * -4)
                }
            }
        }
        .frame(width: 76, height: 58, alignment: .bottomLeading)
    }
}

/// The faint plate every group on the night page sits on.
struct NightPlate: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(FootprintNight.hairline, lineWidth: 0.5))
    }
}

/// A full-width row in the same material as the tiles: a picture, two lines, something on the right.
private struct WideRow<Art: View, Words: View, Trailing: View>: View {
    @ViewBuilder var art: Art
    @ViewBuilder var text: Words
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            // One width for every row's picture, so the titles line up.
            art.frame(width: 76, alignment: .center)
            VStack(alignment: .leading, spacing: 3) { text }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [.white.opacity(0.075), .white.opacity(0.035)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(FootprintNight.hairline, lineWidth: 0.5))
        }
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
    }
}

/// How many of the two hundred places are lit, as a thin gold ring.
private struct MustSeeRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(0.015, min(1, fraction)))
                .stroke(AngularGradient(colors: [Color(red: 1, green: 0.86, blue: 0.5), .orange, Color(red: 1, green: 0.86, blue: 0.5)], center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "star.fill")
                .font(.system(size: 18))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.5), .orange], startPoint: .top, endPoint: .bottom))
        }
        .frame(width: 58, height: 58)
    }
}

/// A city as a small night map of it, its name across the bottom.
struct CityCard: View {
    let city: CitySummary
    @State private var snapshot: UIImage?

    private static let cache = NSCache<NSString, UIImage>()
    private static let size = CGSize(width: 220, height: 150)

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.05, green: 0.08, blue: 0.14)
            if let snapshot {
                Image(uiImage: snapshot).resizable().scaledToFill()
                    // The city from above, cooled to the page's night.
                    .overlay { Self.night.opacity(0.45).blendMode(.multiply) }
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(city.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: "\(String.flag(for: city.countryCode))  \(days)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 14)
            // Above the map's own attribution in the corner.
            .padding(.bottom, 34)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .overlay { CityBeacon().offset(y: -28) }
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
        .task(id: city.key) {
            if let image = await Self.snapshot(of: city) {
                withAnimation(.easeOut(duration: 0.3)) { snapshot = image }
            }
        }
    }

    private static let night = Color(red: 0.04, green: 0.08, blue: 0.20)

    private var days: String { String(localized: "\(city.days) 天", bundle: .appLanguage) }

    private static func snapshot(of city: CitySummary) async -> UIImage? {
        let key = city.key as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: city.center.onMap, latitudinalMeters: 26_000, longitudinalMeters: 38_000)
        options.size = size
        // Satellite, so no road numbers or place names crowd the city's own name.
        options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        guard let image = try? await MKMapSnapshotter(options: options).start().image else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Where the city is on its card: a bright bead ringed in light, like a lamp seen from above.
private struct CityBeacon: View {
    var body: some View {
        let glow = FootprintNight.glow
        ZStack {
            Circle().fill(RadialGradient(colors: [glow.opacity(0.32), glow.opacity(0)], center: .center, startRadius: 4, endRadius: 22))
                .frame(width: 44, height: 44)
            Circle().strokeBorder(glow.opacity(0.55), lineWidth: 1)
                .frame(width: 24, height: 24)
            Circle().fill(glow)
                .frame(width: 11, height: 11)
                .overlay(Circle().strokeBorder(.white.opacity(0.95), lineWidth: 2))
                .shadow(color: glow.opacity(0.9), radius: 5)
        }
        .accessibilityHidden(true)
    }
}

/// A sight as a picture, its name over it.
struct SightPoster: View {
    let stay: Stay
    /// Off on a city's own page, where every sight is in that city.
    var showsCity = true

    var body: some View {
        let must = MustSee.place(for: stay)
        ZStack(alignment: .bottomLeading) {
            // Without a photo it's a map, drawn at night so the name over it reads; its mark
            // sits above the words.
            PlacePicture(stay: stay, coverID: must?.id, markOffset: -30)
                .environment(\.colorScheme, .dark)
            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(stay.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                // The city and the month; a city too long to share the line keeps it to itself.
                let month = stay.arrival.formatted(.dateTime.year().month(.twoDigits).locale(appLocale))
                ViewThatFits(in: .horizontal) {
                    Text([showsCity ? stay.city : nil, month].compactMap { $0 }.joined(separator: " · "))
                    Text(showsCity ? stay.city ?? month : month)
                }
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            // Above the map's own attribution in the corner.
            .padding(.bottom, 34)
        }
        .overlay(alignment: .topLeading) {
            if must != nil {
                // "Places for a Lifetime" is wider than the picture: the star then stands for it.
                ViewThatFits(in: .horizontal) {
                    MustSeeTag(compact: true)
                    MustSeeTag(compact: true, iconOnly: true)
                }
                .padding(10)
            }
        }
        .frame(width: 150, height: 200)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
    }
}

/// Opens a city's visits.
struct CityRoute: Hashable {
    let key: String
    let name: String
}

/// A pan that starts only when the finger moves more sideways than up or down, so the page
/// around it still scrolls.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    enum Phase { case began, changed, ended }
    let action: (Phase, CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let view = pan.view
        switch pan.state {
        case .began: action(.began, pan.translation(in: view).x, 0)
        case .changed: action(.changed, pan.translation(in: view).x, 0)
        case .ended, .cancelled: action(.ended, pan.translation(in: view).x, pan.velocity(in: view).x)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.2
        }
    }
}
