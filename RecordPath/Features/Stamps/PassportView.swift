import SwiftUI
import MapKit

// MARK: - The passport

/// A passport held the way it's read at a border desk: landscape, spine along the top. Closed,
/// the cover leans with the phone and its foil catches the light; tapped, it flips up over the
/// spine and lies above as the world map printed inside it, which stays put. Below it the pages
/// lift away one at a time over the spine: the holder's page, then the border stamps in the
/// order they were earned, six to a page.
struct PassportBook: View {
    let book: StampBook
    var onSelect: (Stamp) -> Void = { _ in }
    /// Open past the cover.
    @State private var opened = false
    /// The cover on its way over, 0 shut to 180 lying open above.
    @State private var coverMoving = false
    @State private var coverAngle: Double = 0
    /// The page showing below the map.
    @State private var page = 0
    /// A page lifting away or settling back, 0 lying flat to 90 on edge at the spine.
    @State private var moving: Int?
    /// The page a ribbon turned to, lying under the one lifting away.
    @State private var landing: Int?
    @State private var angle: Double = 0
    /// The page last read, opened onto next time.
    @AppStorage("passport.page") private var savedPage = 0
    /// How far the upper half of the book is laid out, 0 closed to 1 open.
    @State private var open: CGFloat = 0
    @State private var width: CGFloat = 360
    private var style = PassportStyle.shared
    private var tilt = CardTilt.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Listening to the phone's motion; never while motion is reduced.
    @State private var following = false

    init(book: StampBook, onSelect: @escaping (Stamp) -> Void = { _ in }) {
        self.book = book
        self.onSelect = onSelect
    }

    static let perPage = 8
    /// A passport page, 125 × 88 mm, read landscape.
    static let pageAspect: CGFloat = 125 / 88
    /// How much leather shows round the pages of the open book.
    private static let rim: CGFloat = 5
    private static let swing = Animation.spring(response: 0.62, dampingFraction: 0.86)
    private static let lift = Animation.easeInOut(duration: 0.42)

    private var stampPages: [[Stamp]] {
        stride(from: 0, to: book.passport.count, by: Self.perPage).map { Array(book.passport[$0..<min($0 + Self.perPage, book.passport.count)]) }
    }

    /// The pages under the map in order: the holder's page, the stamp pages, and an empty page
    /// waiting for the next stamp unless the last one has room.
    private func pages(_ theme: PassportTheme) -> [AnyView] {
        let stampPages = stampPages
        var pages = [AnyView(PassportDataPage(book: book, theme: theme))]
        for (index, stamps) in stampPages.enumerated() {
            pages.append(AnyView(PassportStampPage(stamps: stamps, number: index + 1, theme: theme, onSelect: onSelect)))
        }
        if stampPages.last.map({ $0.count == Self.perPage }) ?? true {
            pages.append(AnyView(PassportStampPage(stamps: [], number: stampPages.count + 1, theme: theme, onSelect: onSelect)))
        }
        return pages
    }

    var body: some View {
        let theme = style.theme
        let pages = pages(theme)
        let last = pages.count - 1
        let pageWidth = max(width - 2 * Self.rim, 1)
        let pageHeight = pageWidth / Self.pageAspect
        let closed = !opened && !coverMoving
        let pageShape = UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 12, bottomTrailing: 12))

        VStack(spacing: 14) {
            VStack(spacing: 0) {
                // Above: the map inside the cover, once it's open.
                ZStack {
                    if opened && !coverMoving {
                        readBlock(theme, read: page)
                        PassportAtlasPage(book: book, theme: theme)
                            .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, topTrailing: 12)))
                            .overlay(alignment: .bottom) { Self.crease(top: false).frame(height: 18) }
                            .contentShape(.rect)
                            .onTapGesture { back() }
                    }
                }
                .frame(width: pageWidth, height: pageHeight * open, alignment: .bottom)
                .padding(.top, Self.rim * open)

                // Below: the cover while shut; then the pages, one lifting away over the next.
                ZStack(alignment: .top) {
                    pageBlock(theme, closed: closed, remaining: last - page)
                    if closed {
                        PassportCover(theme: theme)
                            .clipShape(Self.coverShape)
                            .contentShape(.rect)
                            .onTapGesture { forward(last: last) }
                    } else {
                        let under = moving == page ? landing ?? page + 1 : page
                        Group {
                            if pages.indices.contains(under) { pages[under] } else { PassportEndpaper(theme: theme) }
                        }
                        .clipShape(pageShape)
                        .overlay(alignment: .top) { Self.crease(top: true).frame(height: 18) }
                        .contentShape(.rect)
                        .onTapGesture { forward(last: last) }

                        if let moving, pages.indices.contains(moving) {
                            LiftingPage(page: pages[moving], shape: pageShape, angle: angle)
                                .allowsHitTesting(false)
                        }
                        if coverMoving {
                            TurningLeaf(front: AnyView(PassportCover(theme: theme)), back: AnyView(PassportAtlasPage(book: book, theme: theme)),
                                        frontShape: Self.coverShape, angle: coverAngle)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(width: pageWidth, height: pageHeight)
                .padding(.bottom, Self.rim * open)
            }
            .frame(maxWidth: .infinity)
            .background {
                // The cover's leather round the open pages.
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.leather.gradient)
                    .frame(width: pageWidth + 2 * Self.rim)
                    .opacity(open)
            }
            // Ribbons sewn into the spine, their ends hanging out below the pages.
            .background(alignment: .bottom) {
                if hasRibbons {
                    PassportRibbons(marks: bookmarks, current: opened ? page : nil, drop: Self.ribbonDrop) { turn(to: $0, last: last) }
                        .frame(width: pageWidth - 28, alignment: .trailing)
                        .offset(y: Self.ribbonDrop)
                }
            }
            // Closed, it lies in the hand and leans with it.
            .rotation3DEffect(.degrees(closed ? tilt.x * 6 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(closed ? -tilt.y * 5 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
            .shadow(color: .black.opacity(0.30), radius: 22, y: 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = min($0, 420) }
            .gesture(DragGesture(minimumDistance: 24).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height), abs(dx) > 40 else { return }
                if dx < 0 { forward(last: last) } else { back() }
            })
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("护照"))
            .accessibilityValue(Text(String(localized: "第 \(position + 1) / \(last + 2) 页", bundle: .appLanguage)))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: forward(last: last)
                case .decrement: back()
                @unknown default: break
                }
            }
            .id(book.passport.map(\.id) + [theme.rawValue])
            .padding(.bottom, hasRibbons ? Self.ribbonDrop - 6 : 0)

            VStack(spacing: 8) {
                PageMarks(count: last + 2, current: position)
                Text(opened ? String(localized: "轻点下页往后翻，轻点上页往回翻", bundle: .appLanguage)
                            : String(localized: "轻点封面，翻开护照", bundle: .appLanguage))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .contentTransition(.opacity)
                    .animation(.smooth, value: opened)
            }
            if !style.hasChosen {
                PassportFirstChoice(style: style)
                    .padding(.top, 6)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .scale(scale: 0.95, anchor: .top))))
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: position)
        .onChange(of: style.theme) { reset() }
        .onChange(of: book.passport.count) { reset() }
        .onAppear { follow(!reduceMotion) }
        .onDisappear { follow(false) }
        .onChange(of: reduceMotion) { follow(!reduceMotion) }
    }

    private func follow(_ on: Bool) {
        guard on != following else { return }
        following = on
        if on { tilt.start() } else { tilt.stop() }
    }

    /// Where the dots stand: the cover, then each page.
    private var position: Int { opened ? page + 1 : 0 }

    private static let coverShape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: 5, bottomLeading: 16, bottomTrailing: 16, topTrailing: 5),
                                                           style: .continuous)

    // MARK: Turning

    private var busy: Bool { coverMoving || moving != nil }

    private var bookmarks: PassportBookmarks { PassportBookmarks(passport: book.passport, perPage: Self.perPage) }
    private var hasRibbons: Bool { bookmarks.recent != nil }
    /// How far the ribbons hang below the book.
    static let ribbonDrop: CGFloat = 40

    /// Straight to a page, from a ribbon: one leaf lifts away and the page is there beneath it.
    private func turn(to target: Int, last: Int) {
        guard !busy else { return }
        let target = min(max(target, 0), last)
        if !opened {
            savedPage = target
            forward(last: last)
        } else if target > page {
            moving = page
            landing = target
            angle = 0
            withAnimation(Self.lift) { angle = 90 } completion: {
                page = target
                savedPage = target
                moving = nil
                landing = nil
            }
        } else if target < page {
            // The page comes back down over the one being read.
            moving = target
            angle = 90
            withAnimation(Self.lift) { angle = 0 } completion: {
                page = target
                savedPage = target
                moving = nil
            }
        }
    }

    private func forward(last: Int) {
        guard !busy else { return }
        if !opened {
            // Opens where it was left.
            page = PassportBookmarks.restored(savedPage, last: last)
            coverMoving = true
            coverAngle = 0
            withAnimation(Self.swing) {
                coverAngle = 180
                open = 1
            } completion: {
                opened = true
                coverMoving = false
            }
        } else if page < last {
            moving = page
            angle = 0
            withAnimation(Self.lift) { angle = 90 } completion: {
                page += 1
                savedPage = page
                moving = nil
            }
        }
    }

    private func back() {
        guard !busy, opened else { return }
        if page > 0 {
            moving = page - 1
            angle = 90
            withAnimation(Self.lift) { angle = 0 } completion: {
                page -= 1
                savedPage = page
                moving = nil
            }
        } else {
            // The cover comes back down over the first page.
            opened = false
            coverMoving = true
            coverAngle = 180
            withAnimation(Self.swing) {
                coverAngle = 0
                open = 0
            } completion: {
                coverMoving = false
            }
        }
    }

    private func reset() {
        opened = false
        coverMoving = false
        coverAngle = 0
        page = 0
        moving = nil
        landing = nil
        angle = 0
        open = 0
    }

    // MARK: Pieces

    /// The edges of the pages under the top one, a hair lower each, so the book has a thickness.
    /// The edges of the pages still to come, under the open one: thinner as you read on.
    private func pageBlock(_ theme: PassportTheme, closed: Bool, remaining: Int) -> some View {
        let edges = closed ? min(3, max(1, stampPages.count)) : min(4, remaining)
        return ZStack(alignment: .top) {
            if edges > 0 {
                ForEach((1...edges).reversed(), id: \.self) { step in
                    UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 12, bottomTrailing: 12))
                        .fill(theme.paper.mix(with: theme.leather, by: 0.18 + 0.12 * Double(step)))
                        .padding(.horizontal, closed ? 3 : 0)
                        .offset(y: CGFloat(step) * 1.6)
                }
            }
        }
        .animation(.smooth, value: edges)
    }

    /// The pages already read, gathered behind the map: thicker the further in you are.
    private func readBlock(_ theme: PassportTheme, read: Int) -> some View {
        let edges = min(4, read)
        return ZStack(alignment: .bottom) {
            if edges > 0 {
                ForEach((1...edges).reversed(), id: \.self) { step in
                    UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, topTrailing: 12))
                        .fill(theme.paper.mix(with: theme.leather, by: 0.18 + 0.12 * Double(step)))
                        .offset(y: -CGFloat(step) * 1.6)
                }
            }
        }
        .animation(.smooth, value: edges)
    }

    /// The shade where a page dips into the spine.
    private static func crease(top: Bool) -> some View {
        LinearGradient(colors: [.black.opacity(0.16), .black.opacity(0.04), .clear],
                       startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
            .allowsHitTesting(false)
    }
}

/// The cover turning over the spine at its top edge: its front while it still faces you, then
/// the map printed inside it, darkening as it stands on edge.
private struct TurningLeaf: View, Animatable {
    let front: AnyView
    let back: AnyView
    let frontShape: UnevenRoundedRectangle
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let shade = sin(angle * .pi / 180) * 0.28
        ZStack(alignment: .top) {
            // Its shade on the page beneath, while it's still on this side of the spine.
            if angle < 90 { FoldShadow(angle: angle) }
            leaf(shade: shade)
                .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.35)
                .shadow(color: .black.opacity(shade * 0.8), radius: 12, y: 6)
        }
    }

    private func leaf(shade: Double) -> some View {
        ZStack {
            if angle > 90 {
                back
                    .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, topTrailing: 12)))
                    // Turned over, the inside is upside down until the cover lands.
                    .rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0))
            } else {
                front.clipShape(frontShape)
            }
            Color.black.opacity(shade).allowsHitTesting(false)
            if angle <= 90 { FoldCurl(angle: angle) }
        }
    }
}

/// A page lifting away over the spine, or settling back: it tips up on its top edge,
/// darkening most along the fold and casting a soft shade on the page beneath, until it
/// stands on edge and is gone.
private struct LiftingPage: View, Animatable {
    let page: AnyView
    let shape: UnevenRoundedRectangle
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let shade = sin(angle * .pi / 180) * 0.26
        ZStack(alignment: .top) {
            FoldShadow(angle: angle).clipShape(shape)
            page
                .clipShape(shape)
                .overlay { shape.fill(.black.opacity(shade)).allowsHitTesting(false) }
                .overlay { FoldCurl(angle: angle).clipShape(shape) }
                .rotation3DEffect(.degrees(-angle), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.35)
                .opacity(angle > 80 ? (90 - angle) / 10 : 1)
                .shadow(color: .black.opacity(shade * 0.7), radius: 10, y: 8)
        }
    }
}

/// Silk ribbons hanging from the bottom of the book: the latest stamps, a year, a country.
/// The ribbon for the page being read hangs a little lower.
private struct PassportRibbons: View {
    let marks: PassportBookmarks
    /// The open page, nil while the book is shut.
    let current: Int?
    let drop: CGFloat
    let onTurn: (Int) -> Void

    private static let gold = Color(red: 0.80, green: 0.62, blue: 0.30)
    private static let cinnabar = Color(red: 0.66, green: 0.16, blue: 0.14)
    private static let ink = Color(red: 0.16, green: 0.24, blue: 0.40)

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if let recent = marks.recent {
                Button { onTurn(recent) } label: {
                    ribbon(String(localized: "最近", bundle: .appLanguage), color: Self.gold, here: current == recent)
                }
                .accessibilityLabel(Text("最近"))
            }
            if marks.years.count > 1 {
                Menu {
                    ForEach(marks.years, id: \.key) { mark in
                        Button(mark.key) { onTurn(mark.page) }
                    }
                } label: {
                    ribbon(String(localized: "年份", bundle: .appLanguage), color: Self.cinnabar,
                           here: current.map { page in marks.years.contains { $0.page == page } } ?? false)
                }
            }
            if marks.countries.count > 1 {
                Menu {
                    ForEach(marks.countries, id: \.key) { mark in
                        Button {
                            onTurn(mark.page)
                        } label: {
                            Text(verbatim: "\(String.flag(for: mark.key))  \(WorldInsights.countryName(code: mark.key, fallback: mark.key))")
                        }
                    }
                } label: {
                    ribbon(String(localized: "国家", bundle: .appLanguage), color: Self.ink,
                           here: current.map { page in marks.countries.contains { $0.page == page } } ?? false)
                }
            }
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: current)
    }

    /// A length of silk, cut with a swallowtail; its top tucked under the pages.
    private func ribbon(_ label: String, color: Color, here: Bool) -> some View {
        let tucked: CGFloat = 20
        return Text(verbatim: label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.92))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.top, tucked + 11)
            .frame(minWidth: 32)
            .frame(height: tucked + drop + (here ? 4 : 0), alignment: .top)
            .background {
                Swallowtail()
                    .fill(LinearGradient(colors: [color.mix(with: .black, by: 0.25), color, color.mix(with: .white, by: 0.08)],
                                         startPoint: .leading, endPoint: .trailing))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            }
            .contentShape(Swallowtail())
            .offset(y: -tucked)
            .frame(height: drop + 4, alignment: .top)
    }
}

/// A ribbon's end, a notch cut up into it.
private struct Swallowtail: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(rect.width * 0.35, 7)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notch))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Where you are in the passport: a dot for each page, the open one drawn long; numbers once
/// there are too many pages for dots.
private struct PageMarks: View {
    let count: Int
    let current: Int

    var body: some View {
        Group {
            if count <= 10 {
                HStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { index in
                        Capsule()
                            .fill(index == current ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                            .frame(width: index == current ? 16 : 6, height: 6)
                    }
                }
                .animation(.snappy, value: current)
            } else {
                Text(verbatim: "\(current + 1) / \(count)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.smooth, value: current)
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}

/// Print on the passport's pages: in Chinese, as the book is laid out, or in Traditional
/// Chinese or Japanese when the app is.
enum PassportPrint {
    /// The app's name in this language is the Latin one, not 漫迹 or 漫跡.
    static var latinName: Bool { AppInfo.name.uppercased() == "WAYTRACE" }

    static func text(_ zh: String, ja: String) -> String {
        switch appLocalization {
        case "ja": ja
        case "zh-Hant": zh.traditional
        default: zh
        }
    }
}

// MARK: - Cover

/// The leather cover, its foil catching the light as the phone tilts. Landscape with the spine along the
/// top, as the passport is held; upright, spine at the left, where it's drawn small.
struct PassportCover: View {
    var compact = false
    /// The chosen theme unless given.
    var theme: PassportTheme?
    private var tilt = CardTilt.shared

    init(compact: Bool = false, theme: PassportTheme? = nil) {
        self.compact = compact
        self.theme = theme
    }

    static let leather = Color(red: 0.37, green: 0.08, blue: 0.13)
    static let gold = LinearGradient(colors: [Color(red: 0.93, green: 0.80, blue: 0.50), Color(red: 0.75, green: 0.58, blue: 0.30),
                                              Color(red: 0.95, green: 0.84, blue: 0.56)], startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        let theme = theme ?? PassportStyle.shared.theme
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            let unit = (landscape ? proxy.size.height * PassportBook.pageAspect : proxy.size.width) / 300
            let spine = 4 * unit, edge = 18 * unit
            ZStack {
                UnevenRoundedRectangle(cornerRadii: landscape
                                       ? .init(topLeading: spine, bottomLeading: edge, bottomTrailing: edge, topTrailing: spine)
                                       : .init(topLeading: spine, bottomLeading: spine, bottomTrailing: edge, topTrailing: edge),
                                       style: .continuous)
                    .fill(theme.leather.gradient)
                    .overlay {
                        LeatherGrain(compact: compact)
                            .opacity((compact ? 0.55 : 0.85) * (theme == .midnight ? 0.8 : 1))
                            .clipShape(.rect(cornerRadius: 14 * unit))
                    }
                    // Light falling on the hide from above.
                    .overlay {
                        LinearGradient(colors: [.white.opacity(0.07), .clear, .black.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                            .clipShape(.rect(cornerRadius: 14 * unit))
                    }
                // Pressed into the leather: a shadow above the foil, a catch of light below.
                foil(unit: unit, theme: theme, landscape: landscape)
                    .foregroundStyle(.black.opacity(0.22))
                    .offset(y: -0.45 * unit)
                foil(unit: unit, theme: theme, landscape: landscape)
                    .foregroundStyle(.white.opacity(0.10))
                    .offset(y: 0.45 * unit)
                // The foil itself, a touch matte, the leather's grain showing through it.
                ZStack {
                    theme.foil.opacity(0.86)
                    LeatherGrain(compact: compact).opacity(0.3)
                    // Its sheen, gliding as the phone tilts; still when it doesn't.
                    FoilSheen(tilt: compact ? .zero : CGPoint(x: tilt.x, y: tilt.y))
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .mask { foil(unit: unit, theme: theme, landscape: landscape) }
                .allowsHitTesting(false)
                // The spine's fold.
                if landscape {
                    LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 8 * unit).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    Rectangle().fill(.black.opacity(0.18)).frame(width: 6 * unit).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private func foil(unit: CGFloat, theme: PassportTheme, landscape: Bool) -> some View {
        if landscape {
            // The emblem at the left, the words beside it, the chip mark in the corner.
            HStack(spacing: 24 * unit) {
                emblem(unit: unit, theme: theme, size: 92)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: PassportPrint.text("护照", ja: "旅券")).font(.system(size: 24 * unit, weight: .semibold)).tracking(10 * unit)
                    Text(verbatim: "PASSPORT").font(.custom("AcademyEngravedLetPlain", fixedSize: 15 * unit)).tracking(4.5 * unit).padding(.top, 2 * unit)
                    Rectangle().frame(width: 70 * unit, height: 0.6 * unit).padding(.vertical, 10 * unit)
                    // Where the app's name is already Waytrace, once is enough.
                    if !PassportPrint.latinName { Text(AppInfo.name).font(.system(size: 11 * unit, weight: .semibold)).tracking(4 * unit).padding(.bottom, 2 * unit) }
                    Text(verbatim: "WAYTRACE").font(.custom("AcademyEngravedLetPlain", fixedSize: PassportPrint.latinName ? 10 * unit : 8 * unit)).tracking(3.5 * unit)
                }
            }
            .offset(y: 3 * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .resizable().scaledToFit()
                    .frame(width: 20 * unit, height: 13 * unit)
                    .padding(.trailing, 20 * unit).padding(.bottom, 16 * unit)
            }
        } else {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(verbatim: PassportPrint.text("护照", ja: "旅券")).font(.system(size: 34 * unit, weight: .semibold)).tracking(14 * unit)
                Text(verbatim: "PASSPORT").font(.custom("AcademyEngravedLetPlain", fixedSize: 22 * unit)).tracking(7 * unit).padding(.top, 4 * unit)
                emblem(unit: unit, theme: theme, size: 142).padding(.vertical, 30 * unit)
                if !PassportPrint.latinName { Text(AppInfo.name).font(.system(size: 17 * unit, weight: .semibold)).tracking(6 * unit).padding(.bottom, 2 * unit) }
                Text(verbatim: "WAYTRACE").font(.custom("AcademyEngravedLetPlain", fixedSize: PassportPrint.latinName ? 15 * unit : 12 * unit)).tracking(5 * unit)
                Spacer(minLength: 0)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .resizable().scaledToFit()
                    .frame(width: 22 * unit, height: 14 * unit)
                    .padding(.bottom, 22 * unit)
            }
        }
    }

    /// The ringed emblem with its circle of stars, `size` points across at full scale.
    private func emblem(unit: CGFloat, theme: PassportTheme, size: CGFloat) -> some View {
        let k = size / 142
        return ZStack {
            Circle().stroke(lineWidth: 2.2 * unit * k)
            Circle().inset(by: 9 * unit * k).stroke(lineWidth: 0.8 * unit * k)
            Image(systemName: theme.emblem).resizable().scaledToFit()
                .frame(width: (theme == .burgundy ? 66 : 60) * unit * k, height: (theme == .burgundy ? 66 : 60) * unit * k)
            ForEach(0..<12) { i in
                // Resized rather than set in type: fonts stop shrinking at a point or so.
                Image(systemName: "star.fill").resizable().scaledToFit().frame(width: 6 * unit * k, height: 6 * unit * k)
                    .offset(y: -63 * unit * k)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
        }
        .frame(width: size * unit, height: size * unit)
    }
}

// MARK: - Pages

/// The inside of a cover: the page's paper, the emblem watermarked large and faint.
private struct PassportEndpaper: View {
    let theme: PassportTheme

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 300
            ZStack {
                StampPaper(theme: theme)
                Image(systemName: theme.emblem)
                    .resizable().scaledToFit()
                    .frame(width: 64 * unit, height: 64 * unit)
                    .foregroundStyle(theme.guilloche.opacity(0.35))
                Circle().stroke(theme.guilloche.opacity(0.45), lineWidth: 0.6 * unit).frame(width: 96 * unit, height: 96 * unit)
                Circle().stroke(theme.guilloche.opacity(0.3), lineWidth: 0.5 * unit).frame(width: 104 * unit, height: 104 * unit)
                Text(verbatim: PassportPrint.latinName ? "WAYTRACE" : "WAYTRACE · \(AppInfo.name)")
                    .font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 8 * unit)).tracking(3 * unit)
                    .foregroundStyle(theme.guilloche)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 12 * unit)
            }
        }
    }
}

/// Inside the front cover, facing the holder's page: the world with every country you've been
/// to lit, and their flags along the foot.
private struct PassportAtlasPage: View {
    let book: StampBook
    let theme: PassportTheme

    /// The lit countries' ink: warm, like lamplight on the page.
    static let lit = Color(red: 0.93, green: 0.52, blue: 0.20)

    /// Home first, then the order they were first entered, then any left over.
    private var visited: [String] {
        var order: [String] = []
        var seen = Set<String>()
        for code in [book.home].compactMap({ $0 }) + book.passport.filter { $0.kind == .entry }.compactMap(\.countryCode)
            + book.countries.sorted() where book.countries.contains(code) && seen.insert(code).inserted {
            order.append(code)
        }
        return order
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 300
            let visited = visited
            ZStack(alignment: .top) {
                StampPaper(theme: theme)
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: PassportPrint.text("足迹", ja: "足あと") + " · FOOTPRINTS")
                            .font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 8.5 * unit)).tracking(1.6 * unit)
                        Spacer()
                        Text(verbatim: "\(visited.count) / 243")
                            .font(.system(size: 9 * unit, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(theme.printed)

                    AtlasMap(visited: visited, crossings: book.crossings, routes: book.routes, residences: book.residences, land: theme.guilloche.mix(with: theme.printed, by: 0.12),
                             grid: theme.guilloche, lit: Self.lit)
                        .frame(height: (proxy.size.width - 28 * unit) * AtlasShapes.aspect)
                        .padding(.top, 7 * unit)

                    Spacer(minLength: 0)
                    flags(visited, unit: unit)
                    Spacer(minLength: 0)
                    continents(Set(visited), unit: unit)
                }
                .padding(.horizontal, 14 * unit)
                .padding(.vertical, 11 * unit)
            }
        }
    }

    /// A flag for each country in the order they were reached, home set apart at the head;
    /// a second row once there are more than fit in one.
    private func flags(_ codes: [String], unit: CGFloat) -> some View {
        let limit = 20
        let shown = Array(codes.prefix(codes.count > limit ? limit - 1 : limit))
        let rows = shown.count > 10 ? [Array(shown.prefix((shown.count + 1) / 2)), Array(shown.dropFirst((shown.count + 1) / 2))] : [shown]
        let size: CGFloat = rows.count > 1 ? 14 : 17
        let extra = codes.count - shown.count
        return VStack(spacing: 5 * unit) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(alignment: .top, spacing: (rows.count > 1 ? 7 : 8) * unit) {
                    ForEach(row, id: \.self) { code in
                        flag(code, size: size, unit: unit)
                        if code == book.home && code != codes.last {
                            Rectangle().fill(theme.printed.opacity(0.25))
                                .frame(width: 0.6 * unit, height: size * 1.25 * unit)
                                .padding(.horizontal, 1 * unit)
                        }
                    }
                    if rowIndex == rows.count - 1, extra > 0 {
                        Text(verbatim: "+\(extra)")
                            .font(.system(size: 8 * unit, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.printed.opacity(0.7))
                            .frame(height: size * 1.2 * unit)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func flag(_ code: String, size: CGFloat, unit: CGFloat) -> some View {
        VStack(spacing: 1.5 * unit) {
            Text(String.flag(for: code))
                .font(.system(size: size * unit))
                .shadow(color: .black.opacity(0.18), radius: 1.2 * unit, y: 0.8 * unit)
            Text(verbatim: code == "TW" ? WorldInsights.countryName(code: code, fallback: nil) : VisaScanner.alpha3(code) ?? code)
                .font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 5.6 * unit)).tracking(0.6 * unit)
                .foregroundStyle(theme.printed.opacity(code == book.home ? 0.95 : 0.6))
        }
    }

    /// The five inhabited continents along the foot, the ones reached printed in full.
    private func continents(_ codes: Set<String>, unit: CGFloat) -> some View {
        let names: [(String, String)] = [("142", "ASIA"), ("150", "EUROPE"), ("002", "AFRICA"), ("019", "AMERICAS"), ("009", "OCEANIA")]
        let reached = Set(Continent.all.filter { !Set($0.regions).isDisjoint(with: codes) }.map(\.id))
        return HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Circle().fill(theme.printed.opacity(0.3)).frame(width: 1.6 * unit, height: 1.6 * unit)
                        .frame(maxWidth: .infinity)
                }
                Text(verbatim: item.1)
                    .font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 6.5 * unit)).tracking(1.3 * unit)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(reached.contains(item.0) ? Self.lit.mix(with: .black, by: 0.3) : theme.printed.opacity(0.28))
            }
        }
        .padding(.horizontal, 6 * unit)
        .padding(.top, 2 * unit)
    }
}

/// The world in a flat, plain projection, cut to the latitudes people live in: graticule,
/// land, and the visited countries lit.
private struct AtlasMap: View {
    let visited: [String]
    let crossings: [Crossing]
    let routes: [AtlasRoute]
    /// Where life was, ringed.
    let residences: Set<String>
    let land: Color
    let grid: Color
    let lit: Color

    /// Where each country's dot goes: the place it was entered and left by, or its middle.
    /// Worked out here rather than in the canvas, which draws off the main actor.
    private var anchors: [String: CGPoint] {
        let gateways = Crossing.gateways(crossings)
        var anchors: [String: CGPoint] = [:]
        for code in Set(visited).union(gateways.keys) {
            anchors[code] = gateways[code].map(AtlasShapes.point) ?? AtlasShapes.anchor(code)
        }
        return anchors
    }

    var body: some View {
        let anchors = anchors
        let ways = routes
        Canvas { context, size in
            let scale = CGAffineTransform(scaleX: size.width, y: size.height)
            var lines = Path()
            for lon in stride(from: -150.0, through: 150, by: 30) {
                let x = AtlasShapes.point(CLLocationCoordinate2D(latitude: 0, longitude: lon)).x * size.width
                lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height))
            }
            for lat in stride(from: -30.0, through: 60, by: 30) {
                let y = AtlasShapes.point(CLLocationCoordinate2D(latitude: lat, longitude: 0)).y * size.height
                lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(lines, with: .color(grid.opacity(0.6)), style: StrokeStyle(lineWidth: 0.4, dash: [1.5, 2]))
            // A canvas draws past its own edges: Antarctica would lie under the flags.
            var map = context
            map.clip(to: Path(CGRect(origin: .zero, size: size)))
            map.fill(AtlasShapes.land().applying(scale), with: .color(land))
            var glow = context
            glow.addFilter(.shadow(color: lit.opacity(0.7), radius: 3))
            for code in visited {
                glow.fill(AtlasShapes.country(code).applying(scale), with: .color(lit))
            }

            // The ways really travelled from one country to the next, bowed like flights on a
            // route map, there on one side and back on the other.
            let k = size.width / 300
            let ink = lit.mix(with: .black, by: 0.35)
            let points = anchors.mapValues { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
            var routes = Path()
            for way in ways {
                routes.move(to: CGPoint(x: way.start.x * k, y: way.start.y * k))
                routes.addQuadCurve(to: CGPoint(x: way.end.x * k, y: way.end.y * k),
                                    control: CGPoint(x: way.control.x * k, y: way.control.y * k))
            }
            map.stroke(routes, with: .color(ink.opacity(0.75)),
                       style: StrokeStyle(lineWidth: 0.6 * k, lineCap: .round, dash: [2.2 * k, 1.5 * k]))
            func disc(_ centre: CGPoint, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
            }
            let lived = residences.compactMap { points[$0] }
            for (code, point) in points where !residences.contains(code) {
                // A neighbour under the ring would only smudge it.
                guard lived.allSatisfy({ hypot($0.x - point.x, $0.y - point.y) > 4.5 * k }) else { continue }
                context.fill(disc(point, 1.9 * k), with: .color(ink))
                context.fill(disc(point, 0.8 * k), with: .color(.white))
            }
            for point in lived {
                context.stroke(disc(point, 3.6 * k), with: .color(ink), lineWidth: 0.9 * k)
                context.fill(disc(point, 1.7 * k), with: .color(ink))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Outlines for the atlas page, in the unit square, made once.
@MainActor
enum AtlasShapes {
    nonisolated static let north = 83.0, south = -56.0
    /// Height over width.
    nonisolated static let aspect: CGFloat = (north - south) / 360

    private static var landPath: Path?
    private static var countries: [String: Path] = [:]

    nonisolated static func point(_ c: CLLocationCoordinate2D) -> CGPoint {
        CGPoint(x: (c.longitude + 180) / 360, y: (north - c.latitude) / (north - south))
    }

    static func land() -> Path {
        if let landPath { return landPath }
        var path = Path()
        for (_, rings) in CountryBorders.all() { path.addPath(outline(rings)) }
        landPath = path
        return path
    }

    private static var anchors: [String: CGPoint?] = [:]

    /// Where a route to the country ends: the middle of its largest piece of land, so France
    /// is France and not halfway to its islands.
    static func anchor(_ code: String) -> CGPoint? {
        if let cached = anchors[code] { return cached }
        let ring = CountryBorders.rings(for: code).max { $0.count < $1.count } ?? []
        var result: CGPoint?
        if !ring.isEmpty {
            let points = ring.map(point)
            result = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count),
                             y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        }
        anchors[code] = result
        return result
    }

    static func country(_ code: String) -> Path {
        if let path = countries[code] { return path }
        let path = outline(CountryBorders.rings(for: code))
        countries[code] = path
        return path
    }

    /// Rings thinned to what shows at this size, broken where they cross the date line.
    private static func outline(_ rings: [[CLLocationCoordinate2D]]) -> Path {
        var path = Path()
        for ring in rings {
            var last: CGPoint?
            for coordinate in ring {
                let p = point(coordinate)
                if let l = last {
                    if abs(p.x - l.x) > 0.5 { path.closeSubpath(); path.move(to: p); last = p; continue }
                    if abs(p.x - l.x) < 0.0015, abs(p.y - l.y) < 0.004 { continue }
                    path.addLine(to: p)
                } else {
                    path.move(to: p)
                }
                last = p
            }
            path.closeSubpath()
        }
        return path
    }
}

/// The holder's page, laid out as a passport's data page is: the picture at the left, the
/// particulars beside it, a signature, and the machine-readable lines along the foot.
private struct PassportDataPage: View {
    let book: StampBook
    let theme: PassportTheme

    private var printed: Color { theme.printed }

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 300
            ZStack(alignment: .topLeading) {
                StampPaper(theme: theme)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: PassportPrint.text("漫迹护照", ja: "旅券") + " · WAYTRACE PASSPORT")
                            .font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 8.5 * unit)).tracking(1.2 * unit)
                        Spacer()
                        Text(verbatim: "P  " + (book.home.flatMap(VisaScanner.alpha3) ?? ""))
                            .font(.system(size: 9 * unit, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(printed)

                    HStack(alignment: .top, spacing: 12 * unit) {
                        portrait(unit: unit)
                        VStack(alignment: .leading, spacing: 6 * unit) {
                            HStack(alignment: .top, spacing: 10 * unit) {
                                field(PassportPrint.text("签发国", ja: "発行国") + " / ISSUED BY",
                                      book.home.map { WorldInsights.countryName(code: $0, fallback: nil) } ?? "—", unit: unit)
                                field(PassportPrint.text("签发日期", ja: "発行年月日") + " / DATE OF ISSUE", book.since.map(StampDate.long) ?? "—", unit: unit)
                            }
                            HStack(alignment: .top, spacing: 10 * unit) {
                                field(PassportPrint.text("国家和地区", ja: "国・地域") + " / COUNTRIES", "\(book.countries.count)", unit: unit)
                                field(PassportPrint.text("入境章", ja: "入国スタンプ") + " / ENTRY STAMPS",
                                      "\(book.passport.filter { $0.kind == .entry }.count)", unit: unit)
                            }
                            HStack(alignment: .top, spacing: 10 * unit) {
                                field(PassportPrint.text("省份", ja: "省") + " / PROVINCES", "\(book.provinces.count)", unit: unit)
                                field(PassportPrint.text("城市", ja: "都市") + " / CITIES", "\(book.cities.count)", unit: unit)
                            }
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: PassportPrint.text("持照人签名", ja: "所持人自署") + " / SIGNATURE")
                                    .font(.custom("AvenirNextCondensed-Medium", fixedSize: 6.5 * unit)).foregroundStyle(printed.opacity(0.6))
                                Text(verbatim: "Waytrace Traveller")
                                    .font(.custom("SnellRoundhand-Bold", fixedSize: 19 * unit))
                                    .foregroundStyle(Color(red: 0.12, green: 0.2, blue: 0.45))
                                    .rotationEffect(.degrees(-3))
                            }
                            .padding(.top, 1 * unit)
                        }
                    }
                    .padding(.top, 8 * unit)

                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 2 * unit) {
                        Text(mrz.0)
                        Text(mrz.1)
                    }
                    .font(.system(size: 10 * unit, weight: .medium, design: .monospaced))
                    .foregroundStyle(printed.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                }
                .padding(.horizontal, 14 * unit)
                .padding(.vertical, 11 * unit)

                Laminate(size: proxy.size)
            }
        }
    }

    /// Where the photo goes: the traveller's mark, the home flag in the corner, and a seal
    /// in foil pressed over its edge that changes colour as the page tilts.
    private func portrait(unit: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4 * unit).fill(printed.opacity(0.06))
            TravellerMark(tint: printed, u: unit)
            if let home = book.home {
                Text(String.flag(for: home)).font(.system(size: 11 * unit)).padding(4 * unit)
            }
        }
        .frame(width: 70 * unit, height: 90 * unit)
        .clipShape(.rect(cornerRadius: 4 * unit))
        .overlay(RoundedRectangle(cornerRadius: 4 * unit).stroke(printed.opacity(0.3), lineWidth: 0.6))
        .overlay(alignment: .bottomTrailing) {
            FoilSeal(emblem: theme.emblem, unit: unit)
                .frame(width: 26 * unit, height: 26 * unit)
                .offset(x: 6 * unit, y: 6 * unit)
        }
    }

    private func field(_ label: String, _ value: String, unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0.5 * unit) {
            Text(verbatim: label).font(.custom("AvenirNextCondensed-Medium", fixedSize: 6.5 * unit)).foregroundStyle(printed.opacity(0.6))
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.system(size: 12.5 * unit, weight: .semibold)).foregroundStyle(printed).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The two lines at the foot of a passport's data page, 44 characters each.
    private var mrz: (String, String) {
        func pad(_ text: String) -> String { String((text + String(repeating: "<", count: 44)).prefix(44)) }
        let home = book.home.flatMap(VisaScanner.alpha3) ?? "XXX"
        let issued = book.since.map { $0.formatted(.verbatim("\(year: .twoDigits)\(month: .twoDigits)\(day: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian))) } ?? "000000"
        return (pad("P<\(home)<WAYTRACE<<TRAVELLER"), pad("\(String(format: "%04d", book.passport.count))<\(issued)<\(book.provinces.count)<\(book.cities.count)"))
    }
}

/// The colours a foil throws back, in the order they pass as it turns in the light.
private let foilColors: [Color] = [
    Color(red: 0.86, green: 0.36, blue: 0.62), Color(red: 0.32, green: 0.50, blue: 0.95),
    Color(red: 0.18, green: 0.72, blue: 0.62), Color(red: 0.92, green: 0.66, blue: 0.20),
    Color(red: 0.56, green: 0.36, blue: 0.90), Color(red: 0.86, green: 0.36, blue: 0.62),
]

/// A round seal in foil, as laid over the photo on a real data page: its colours turn with
/// the phone.
private struct FoilSeal: View {
    let emblem: String
    let unit: CGFloat
    private var tilt: CardTilt { .shared }

    var body: some View {
        let turn = (tilt.x * 0.8 + tilt.y * 0.5) * 140
        AngularGradient(colors: foilColors, center: .center, angle: .degrees(35 + turn))
            .mask {
                ZStack {
                    Circle().stroke(lineWidth: 1.3 * unit)
                    Circle().inset(by: 3 * unit).stroke(style: StrokeStyle(lineWidth: 0.5 * unit, dash: [1 * unit, 1 * unit]))
                    ForEach(0..<12, id: \.self) { index in
                        Circle().frame(width: 1.4 * unit, height: 1.4 * unit)
                            .offset(y: -8.6 * unit)
                            .rotationEffect(.degrees(Double(index) * 30))
                    }
                    Image(systemName: emblem).resizable().scaledToFit()
                        .fontWeight(.semibold)
                        .frame(width: 10 * unit, height: 10 * unit)
                }
            }
            .opacity(0.8)
            .accessibilityHidden(true)
    }
}

/// The film over a data page: a faint band of colour that slides across as the phone tilts.
private struct Laminate: View {
    let size: CGSize
    private var tilt: CardTilt { .shared }

    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: foilColors[0].opacity(0.06), location: 0.3),
                               .init(color: foilColors[1].opacity(0.08), location: 0.5), .init(color: foilColors[3].opacity(0.06), location: 0.7),
                               .init(color: .clear, location: 1)],
                       startPoint: .leading, endPoint: .trailing)
            .frame(width: size.width * 0.4, height: size.height * 2.2)
            .rotationEffect(.degrees(28))
            .position(x: size.width * (0.62 + tilt.x * 0.45), y: size.height * (0.5 + tilt.y * 0.2))
            .frame(width: size.width, height: size.height)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One page of border stamps, scattered the way officers press them wherever there's room.
private struct PassportStampPage: View {
    let stamps: [Stamp]
    let number: Int
    let theme: PassportTheme
    /// For a picture to share: the stamps are down, seen before or not.
    var printed = false
    let onSelect: (Stamp) -> Void

    /// Where each stamp lands, as fractions of the page: spread over the whole page however
    /// many it holds, so a page with one or two isn't left half empty; past four, two
    /// staggered rows that let neighbours overlap a little, as a busy page does.
    private static func slots(_ count: Int) -> [CGPoint] {
        switch count {
        case 1: return [CGPoint(x: 0.50, y: 0.53)]
        case 2: return [CGPoint(x: 0.29, y: 0.50), CGPoint(x: 0.71, y: 0.57)]
        case 3: return [CGPoint(x: 0.21, y: 0.47), CGPoint(x: 0.50, y: 0.60), CGPoint(x: 0.79, y: 0.44)]
        case 4: return [CGPoint(x: 0.26, y: 0.34), CGPoint(x: 0.72, y: 0.32), CGPoint(x: 0.30, y: 0.72), CGPoint(x: 0.73, y: 0.70)]
        default:
            let top = (count + 1) / 2
            func row(_ n: Int, y: CGFloat, shift: CGFloat) -> [CGPoint] {
                let step = 0.80 / CGFloat(n)
                return (0..<n).map { CGPoint(x: 0.10 + step * (CGFloat($0) + 0.5) + shift, y: y + ($0 % 2 == 0 ? -0.02 : 0.02)) }
            }
            return row(top, y: 0.34, shift: -0.015) + row(count - top, y: 0.72, shift: top == count - top ? 0.03 : 0)
        }
    }

    /// Points per point of a stamp's own size: fewer stamps, pressed larger.
    private static func scale(_ count: Int) -> CGFloat {
        switch count {
        case ...2: 0.78
        case 3: 0.68
        case 4: 0.62
        case 5, 6: 0.5
        default: 0.43
        }
    }

    private static func jitter(_ seed: UInt64) -> CGPoint {
        var random = SeededRandom(seed)
        return CGPoint(x: (random.unit() - 0.5) * 0.06, y: (random.unit() - 0.5) * 0.09)
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 300
            ZStack {
                StampPaper(theme: theme)
                VStack {
                    Text(verbatim: PassportPrint.text("签证", ja: "査証") + " · VISAS").font(.custom("AvenirNextCondensed-DemiBold", fixedSize: 8 * unit)).tracking(3 * unit)
                    Spacer()
                    Text(verbatim: "— \(number) —").font(.system(size: 8 * unit, design: .monospaced))
                }
                .foregroundStyle(theme.guilloche.mix(with: .black, by: 0.1))
                .padding(.vertical, 9 * unit)

                if stamps.isEmpty {
                    VStack(spacing: 8 * unit) {
                        RoundedRectangle(cornerRadius: 10 * unit)
                            .stroke(theme.guilloche, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .frame(width: 130 * unit, height: 80 * unit)
                        Text("出国旅行时，入境的那一刻会自动盖在这里")
                            .font(.system(size: 10 * unit))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(theme.guilloche.mix(with: .black, by: 0.3))
                            .frame(width: 220 * unit)
                    }
                }

                let slots = Self.slots(stamps.count)
                let scale = Self.scale(stamps.count) * unit
                ForEach(Array(stamps.enumerated()), id: \.element.id) { index, stamp in
                    let slot = slots[index % slots.count]
                    let jitter = Self.jitter(stamp.seed)
                    let size = StampArt.size(for: stamp)
                    // No two stamps are quite the same size, the way no two officers press alike.
                    let vary = 0.92 + CGFloat(stamp.seed % 17) / 100
                    Button { onSelect(stamp) } label: {
                        StampArt(stamp: stamp)
                            .frame(width: size.width * scale * vary, height: size.height * scale * vary)
                    }
                    .buttonStyle(.plain)
                    .zIndex(Double(index))
                    .stampIn(stamp, delay: 0.3 + Double(index) * (stamps.count > 4 ? 0.16 : 0.4), printed: printed)
                    .position(x: (slot.x + jitter.x) * proxy.size.width, y: (slot.y + jitter.y) * proxy.size.height)
                }
            }
        }
    }
}

// MARK: - The Places card

/// The way into the passport from Places: the closed passport with the latest stamps fanned
/// beside it.
struct PassportCard: View {
    let book: StampBook

    private var latest: [Stamp] {
        Array((book.passport.filter { $0.kind == .entry } + book.provinces + book.cities).sorted { $0.date > $1.date }.prefix(3))
    }

    var body: some View {
        HStack(spacing: 16) {
            PassportCover(compact: true)
                .frame(width: 104, height: 73)
                .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text("护照与印章").font(.headline)
                Text("入境 \(book.passport.filter { $0.kind == .entry }.count) · 省份 \(book.provinces.count) · 城市 \(book.cities.count)")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ZStack(alignment: .leading) {
                    ForEach(Array(latest.enumerated()), id: \.element.id) { index, stamp in
                        StampWithRoute(stamp: stamp)
                            .frame(width: 52, height: 46)
                            .rotationEffect(.degrees(stamp.tilt))
                            .offset(x: CGFloat(index) * 40)
                    }
                }
                .frame(height: 48)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// The passport lying open, as a picture to share: the atlas inside the cover above, a page of
/// stamps below, the cover's leather round both, as the book shows them on the Footprints page.
struct PassportSpread: View {
    let book: StampBook
    let stamps: [Stamp]
    let theme: PassportTheme

    private static let rim: CGFloat = 5

    /// How tall the open book is at a width.
    static func height(width: CGFloat) -> CGFloat { (width - 2 * rim) / PassportBook.pageAspect * 2 + 2 * rim }

    var body: some View {
        GeometryReader { proxy in
            let pageWidth = proxy.size.width - 2 * Self.rim
            let pageHeight = pageWidth / PassportBook.pageAspect
            VStack(spacing: 0) {
                PassportAtlasPage(book: book, theme: theme)
                    .frame(width: pageWidth, height: pageHeight)
                    .clipShape(UnevenRoundedRectangle(cornerRadii: .init(topLeading: 12, topTrailing: 12)))
                    .overlay(alignment: .bottom) { crease(top: false) }
                PassportStampPage(stamps: Array(stamps.prefix(PassportBook.perPage)), number: 1, theme: theme, printed: true, onSelect: { _ in })
                    .frame(width: pageWidth, height: pageHeight)
                    .clipShape(UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 12, bottomTrailing: 12)))
                    .overlay(alignment: .top) { crease(top: true) }
            }
            .padding(Self.rim)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.leather.gradient))
        }
    }

    private func crease(top: Bool) -> some View {
        LinearGradient(colors: [.black.opacity(0.16), .black.opacity(0.04), .clear],
                       startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top)
            .frame(height: 18)
    }
}
