import SwiftUI
import SwiftData
import MapKit

/// A visit put in by hand: somewhere you went that was never recorded.
enum ManualVisit {
    /// `Stay.sourceRaw` for these.
    static let source = "manual"

    /// Midday on `day` by the place's own clock, for an hour: a day there, at no particular time.
    @MainActor
    @discardableResult
    static func add(name: String?, at mapCoordinate: CLLocationCoordinate2D, timeZone: TimeZone?, on day: Date, in context: ModelContext) -> Stay {
        let stay = Stay(arrival: midday(of: day, in: timeZone), coordinate: ChinaCoordinates.gps(fromMap: mapCoordinate))
        stay.departure = stay.arrival.addingTimeInterval(3_600)
        stay.customName = name
        stay.timeZoneID = timeZone?.identifier
        stay.sourceRaw = source
        context.insert(stay)
        try? context.save()
        return stay
    }

    /// The calendar day picked on this device, at noon where the place is.
    static func midday(of day: Date, in zone: TimeZone?) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        parts.hour = 12
        var there = Calendar(identifier: .gregorian)
        there.timeZone = zone ?? .current
        return there.date(from: parts) ?? day
    }
}

/// Find the place as you would in Maps, say which day, and it's a visit like any other:
/// its city, province and country light up.
struct AddVisitSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.placeTagger) private var tagger
    @State private var query: String
    @State private var completer = WishPlaceSearch.Completer()
    @State private var resolving: MKLocalSearchCompletion?
    @State private var failed = false
    @State private var picked: MKMapItem?
    @State private var day = Date()

    /// Starting from a name, when it is already known where.
    init(query: String = "") {
        _query = State(initialValue: query)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(completer.results, id: \.self) { result in
                    Button { pick(result) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill").font(.title2).foregroundStyle(FootprintNight.glow)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: result.title).foregroundStyle(.primary)
                                if !result.subtitle.isEmpty {
                                    Text(verbatim: result.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if resolving == result { ProgressView() }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(resolving != nil)
                }
            }
            .listStyle(.plain)
            .overlay {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("去过哪儿？", systemImage: "mappin.and.ellipse")
                } else if completer.results.isEmpty, completer.isDone {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("城市、景点、地名"))
            .onChange(of: query, initial: true) { _, text in completer.search(text) }
            .navigationTitle("添加去过的地方")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
            .navigationDestination(item: $picked) { item in
                CardForm {
                    CardSection {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: name(of: item)).font(.headline)
                            if let detail = detail(of: item) {
                                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        DatePicker("到访日期", selection: $day, in: ...Date(), displayedComponents: .date)
                    }
                    CardSection {
                        Button("添加", systemImage: "plus.circle.fill") { add(item) }
                    }
                }
                .navigationTitle("添加去过的地方")
                .solidSheetBarWhenScrolled()
                .navigationBarTitleDisplayMode(.inline)
            }
            .alert("没能找到这个地方", isPresented: $failed) {
                Button("好") {}
            } message: {
                Text("检查一下网络，或者换个名字再试。")
            }
        }
    }

    private func name(of item: MKMapItem) -> String {
        item.name ?? item.address?.shortAddress ?? String(localized: "未知地点", bundle: .appLanguage)
    }

    private func detail(of item: MKMapItem) -> String? {
        let detail = item.addressRepresentations?.cityWithContext ?? item.address?.shortAddress
        return detail == name(of: item) ? nil : detail
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        resolving = result
        Task {
            defer { resolving = nil }
            guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: result)).start().mapItems.first else {
                failed = true
                return
            }
            picked = item
        }
    }

    private func add(_ item: MKMapItem) {
        ManualVisit.add(name: item.name, at: item.location.coordinate, timeZone: item.timeZone, on: day, in: context)
        PlaceSummaries.shared.setNeedsRefresh()
        tagger?.enqueue()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}
