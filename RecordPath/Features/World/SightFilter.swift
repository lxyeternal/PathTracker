import SwiftUI

/// What the sights can be narrowed to: the places worth a lifetime, or one country's.
enum SightFilter: Hashable {
    case all, mustSee, country(String)

    struct Option: Identifiable {
        let filter: SightFilter
        let count: Int
        var id: SightFilter { filter }
    }

    var title: String {
        switch self {
        case .all: String(localized: "route.span.all", defaultValue: "全部", bundle: .appLanguage)
        case .mustSee: String(localized: "此生必去", bundle: .appLanguage)
        case .country(let code): "\(String.flag(for: code)) \(WorldInsights.countryName(code: code, fallback: nil))"
        }
    }

    /// The countries come with the most sights first. Empty when there is no choice to make.
    @MainActor
    static func options(_ sights: [Stay]) -> [Option] {
        var options: [Option] = []
        let mustSee = sights.count { MustSee.place(for: $0) != nil }
        if mustSee > 0 { options.append(Option(filter: .mustSee, count: mustSee)) }
        let byCountry = Dictionary(grouping: sights.compactMap(\.countryCode), by: { $0 }).mapValues(\.count)
        if byCountry.count > 1 {
            options += byCountry.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map { Option(filter: .country($0.key), count: $0.value) }
        }
        return options.isEmpty ? [] : [Option(filter: .all, count: sights.count)] + options
    }

    @MainActor
    func narrowing(_ sights: [Stay]) -> [Stay] {
        switch self {
        case .all: sights
        case .mustSee: sights.filter { MustSee.place(for: $0) != nil }
        case .country(let code): sights.filter { $0.countryCode == code }
        }
    }
}

/// The filters in a row of words, the one chosen lit and underlined in gold: a quiet choice
/// that leaves the pictures below to speak.
struct SightFilterBar: View {
    let options: [SightFilter.Option]
    @Binding var selection: SightFilter
    var showsCounts = false

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                ForEach(options) { option in
                    let on = selection == option.filter
                    Button {
                        withAnimation(Theme.quick) { selection = option.filter }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(verbatim: option.filter.title)
                                .font(.subheadline.weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? Color.white : FootprintNight.secondary)
                            if showsCounts {
                                Text(verbatim: "\(option.count)")
                                    .font(.caption).monospacedDigit()
                                    .foregroundStyle(FootprintNight.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(FootprintNight.glow)
                                .frame(height: 2)
                                .opacity(on ? 1 : 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .sensoryFeedback(.selection, trigger: selection)
    }
}
