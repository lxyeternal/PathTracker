import SwiftUI
import Photos
import CoreLocation
import CryptoKit

/// The picture at the top of a sight's page: a photo you took there, else a free photograph
/// of it from Wikipedia, else nothing (the page keeps its map).
enum SightPicture {
    case posted(TripPhoto)
    case own(PHAsset)
    case web(UIImage, SightPictures.Credit)

    var credit: SightPictures.Credit? {
        if case let .web(_, credit) = self { credit } else { nil }
    }
}

enum SightPictures {
    /// Who took a photograph from Wikimedia Commons, and on what terms it may be shown.
    struct Credit: Codable, Hashable, Sendable {
        let artist: String
        let license: String
        let page: URL
    }

    /// One Wikipedia article near the sight, with its lead photograph.
    struct Page: Sendable {
        let title: String
        let location: CLLocation
        let thumbnail: URL
        let file: String
    }

    /// Your own picture of the place first: one you posted, then one from the library taken
    /// while you were there (a favourite if there is one). Newest visit first.
    @MainActor
    static func own(at stays: [Stay]) async -> SightPicture? {
        let visits = stays.sorted { $0.arrival > $1.arrival }
        if let photo = visits.lazy.compactMap({ ($0.photos ?? []).min { $0.takenAt < $1.takenAt } }).first {
            return .posted(photo)
        }
        let searches = visits.prefix(20).map { (DayPhotos.interval(of: $0), $0.location) }
        let asset = await Task.detached(priority: .userInitiated) { () -> PHAsset? in
            for (interval, place) in searches {
                let assets = DayPhotos.assets(in: interval, near: place)
                if let pick = assets.first(where: \.isFavorite) ?? assets.first { return pick }
            }
            return nil
        }.value
        return asset.map { .own($0) }
    }

    /// The best picture for a sight: yours, else Wikipedia's. Nothing is looked up for a place
    /// inside a privacy zone.
    @MainActor
    static func picture(for stays: [Stay], name: String) async -> SightPicture? {
        if let own = await own(at: stays) { return own }
        guard let place = stays.max(by: { $0.arrival < $1.arrival }),
              !PrivacyZones.shared.isHidden(place.coordinate) else { return nil }
        return await web(name: name, at: place.location).map { .web($0.0, $0.1) }
    }

    /// Wikipedia's photograph of a sight, for a card that has none of yours.
    @MainActor
    static func webPicture(for stay: Stay) async -> SightPicture? {
        guard stay.isLandmark, !PrivacyZones.shared.isHidden(stay.coordinate) else { return nil }
        return await web(name: stay.displayName, at: stay.location).map { .web($0.0, $0.1) }
    }

    // MARK: Wikipedia

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 8
        // Wikimedia asks every client to say what it is.
        configuration.httpAdditionalHeaders = ["User-Agent": "Waytrace/1.1 (https://waytrace.cn)"]
        return URLSession(configuration: configuration)
    }()

    nonisolated(unsafe) private static let memory = NSCache<NSString, UIImage>()

    private struct Saved: Codable {
        var credit: Credit?
        let checked: Date
    }

    /// Asked again after a month when nothing was found (a page may have been written since).
    private static let retryAfter: TimeInterval = 30 * 86_400

    private static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SightPictures", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func web(name: String, at place: CLLocation) async -> (UIImage, Credit)? {
        let key = SHA256.hash(data: Data("\(name)|\(String(format: "%.3f,%.3f", place.coordinate.latitude, place.coordinate.longitude))".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let metaURL = folder.appendingPathComponent("\(key).json"), imageURL = folder.appendingPathComponent("\(key).jpg")
        if let hit = memory.object(forKey: key as NSString),
           let saved = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: metaURL)), let credit = saved.credit {
            return (hit, credit)
        }
        if let saved = try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: metaURL)) {
            if let credit = saved.credit, let image = await decode(imageURL) {
                memory.setObject(image, forKey: key as NSString)
                return (image, credit)
            }
            if saved.credit == nil, Date().timeIntervalSince(saved.checked) < retryAfter { return nil }
        }

        var found: (Data, Credit)?
        for language in languages {
            // The article called by the sight's name, then one nearby whose title matches it.
            var candidates: [Page] = []
            if let page = await article(named: name, near: place, language: language) { candidates.append(page) }
            if let pages = await pages(near: place, language: language), let page = best(pages, name: name, at: place) {
                candidates.append(page)
            }
            for page in candidates {
                guard let (data, _) = try? await session.data(from: page.thumbnail),
                      let credit = await credit(for: page.file) else { continue }
                found = (data, credit)
                break
            }
            if found != nil { break }
        }
        let saved = Saved(credit: found?.1, checked: Date())
        try? JSONEncoder().encode(saved).write(to: metaURL)
        guard let (data, credit) = found else { return nil }
        try? data.write(to: imageURL)
        guard let image = await decode(imageURL) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return (image, credit)
    }

    private static func decode(_ url: URL) async -> UIImage? {
        await ImageDecoder.run { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }
    }

    /// The app's language first, then English, which has the most articles with places on them.
    private static var languages: [String] {
        let own: String = switch appLocalization {
        case "zh-Hans", "zh-Hant": "zh"
        case "ja": "ja"
        default: "en"
        }
        return own == "en" ? ["en"] : [own, "en"]
    }

    /// The article whose title is the sight's name (in either script), when it is about a place
    /// near here: one that says where it is must be within a few kilometres, and a page listing
    /// several places of that name is no answer. Where its own photograph is a logo, the English
    /// article's is tried.
    private static func article(named name: String, near place: CLLocation, language: String, followEnglish: Bool = true) async -> Page? {
        var components = URLComponents(string: "https://\(language).wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "formatversion", value: "2"),
            .init(name: "titles", value: name), .init(name: "redirects", value: "1"), .init(name: "converttitles", value: "1"),
            .init(name: "prop", value: "pageimages|coordinates|langlinks|pageprops"), .init(name: "piprop", value: "thumbnail|name"),
            .init(name: "pithumbsize", value: "1600"), .init(name: "pilicense", value: "any"),
            .init(name: "lllang", value: "en"), .init(name: "ppprop", value: "disambiguation"),
        ]
        guard let url = components.url, let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = ((json["query"] as? [String: Any])?["pages"] as? [[String: Any]])?.first,
              page["missing"] == nil, (page["pageprops"] as? [String: Any])?["disambiguation"] == nil else { return nil }
        var location = place
        if let spot = (page["coordinates"] as? [[String: Any]])?.first, let lat = spot["lat"] as? Double, let lon = spot["lon"] as? Double {
            location = CLLocation(latitude: lat, longitude: lon)
            guard location.distance(from: place) <= 5_000 else { return nil }
        }
        if let file = page["pageimage"] as? String, isPhotograph(file),
           let source = (page["thumbnail"] as? [String: Any])?["source"] as? String, let thumbnail = URL(string: source) {
            return Page(title: page["title"] as? String ?? name, location: location, thumbnail: thumbnail, file: file)
        }
        guard followEnglish, language != "en",
              let english = ((page["langlinks"] as? [[String: Any]])?.first)?["title"] as? String else { return nil }
        return await article(named: english, near: place, language: "en", followEnglish: false)
    }

    /// A lead image that is a photograph, not a logo, a map or a diagram.
    static func isPhotograph(_ file: String) -> Bool {
        let lower = file.lowercased()
        return ["jpg", "jpeg", "png", "webp", "tif", "tiff"].contains((lower as NSString).pathExtension)
            && !["logo", "map", "location", "emblem", "seal", "flag", "diagram", "plan"].contains { lower.contains($0) }
    }

    /// Articles within a kilometre of the place that have a freely licensed lead photograph.
    private static func pages(near place: CLLocation, language: String) async -> [Page]? {
        var components = URLComponents(string: "https://\(language).wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "formatversion", value: "2"),
            .init(name: "generator", value: "geosearch"),
            .init(name: "ggscoord", value: "\(place.coordinate.latitude)|\(place.coordinate.longitude)"),
            .init(name: "ggsradius", value: "1000"), .init(name: "ggslimit", value: "30"),
            .init(name: "prop", value: "pageimages|coordinates"), .init(name: "piprop", value: "thumbnail|name"),
            .init(name: "pithumbsize", value: "1600"), .init(name: "pilicense", value: "any"),
        ]
        if language == "zh" { components.queryItems?.append(.init(name: "variant", value: appLocalization == "zh-Hant" ? "zh-tw" : "zh-cn")) }
        guard let url = components.url, let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let raw = ((json["query"] as? [String: Any])?["pages"] as? [[String: Any]]) ?? []
        return raw.compactMap { page in
            guard let title = page["title"] as? String, let file = page["pageimage"] as? String, isPhotograph(file),
                  let source = (page["thumbnail"] as? [String: Any])?["source"] as? String, let thumbnail = URL(string: source),
                  let spot = (page["coordinates"] as? [[String: Any]])?.first,
                  let lat = spot["lat"] as? Double, let lon = spot["lon"] as? Double else { return nil }
            return Page(title: title, location: CLLocation(latitude: lat, longitude: lon), thumbnail: thumbnail, file: file)
        }
    }

    /// Who made the photograph and under which licence, from Commons.
    private static func credit(for file: String) async -> Credit? {
        var components = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "formatversion", value: "2"),
            .init(name: "titles", value: "File:\(file)"), .init(name: "prop", value: "imageinfo"),
            .init(name: "iiprop", value: "extmetadata"), .init(name: "iiextmetadatafilter", value: "Artist|LicenseShortName"),
        ]
        guard let url = components.url, let (data, _) = try? await session.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = ((json["query"] as? [String: Any])?["pages"] as? [[String: Any]])?.first,
              let meta = ((page["imageinfo"] as? [[String: Any]])?.first)?["extmetadata"] as? [String: Any] else { return nil }
        func value(_ field: String) -> String? {
            ((meta[field] as? [String: Any])?["value"] as? String).map(plain)
        }
        guard let license = value("LicenseShortName"), !license.isEmpty,
              let pageURL = URL(string: "https://commons.wikimedia.org/wiki/File:\(file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file)")
        else { return nil }
        let artist = value("Artist").flatMap { $0.isEmpty ? nil : $0 } ?? "Wikimedia Commons"
        return Credit(artist: artist, license: license, page: pageURL)
    }

    /// Commons gives the artist as HTML; only its words are kept.
    static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
            .split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Matching

    /// The article that is this sight: its title and the sight's name contain one another, and
    /// it is close by. A nearby article about something else (a street, the district) is not a
    /// picture of the place, so without a name in common there is no picture.
    static func best(_ pages: [Page], name: String, at place: CLLocation) -> Page? {
        let wanted = normalized(name)
        guard wanted.count >= 2 else { return nil }
        return pages
            .filter { $0.location.distance(from: place) <= 1_500 }
            .filter { page in
                let title = normalized(page.title)
                guard title.count >= 2 else { return false }
                if title == wanted { return true }
                let (short, long) = title.count < wanted.count ? (title, wanted) : (wanted, title)
                // Three characters at least, so "公园" or "Park" alone doesn't match every park.
                return short.count >= 3 && long.contains(short)
            }
            .min { $0.location.distance(from: place) < $1.location.distance(from: place) }
    }

    /// Lower case, without accents, spaces, brackets or punctuation.
    static func normalized(_ text: String) -> String {
        // An article's title can carry what it is in brackets: "Merlion (statue)".
        let bare = text.replacingOccurrences(of: "\\s*[(（][^)）]*[)）]", with: "", options: .regularExpression)
        return bare.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }
}

/// A sight's picture drawn to fill its frame.
struct SightPictureView: View {
    let picture: SightPicture
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            Group {
                switch picture {
                case let .posted(photo):
                    PhotoThumbnail(photo: photo, square: false)
                case let .web(image, _):
                    Image(uiImage: image).resizable().scaledToFill()
                case let .own(asset):
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.black }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .task(id: "\(Int(proxy.size.width))x\(Int(proxy.size.height))") {
                guard case let .own(asset) = picture, proxy.size.width > 0 else { return }
                let size = CGSize(width: proxy.size.width * scale, height: proxy.size.height * scale)
                for await next in AssetLoader.images(for: asset, size: size) { image = next.image }
            }
        }
        .accessibilityHidden(true)
    }
}
