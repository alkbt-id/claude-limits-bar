import Foundation

enum CodexPro: String, CaseIterable, Identifiable {
    case pro100, pro200, pro500

    var id: Self { self }
    var price: Int {
        switch self {
        case .pro100: return 100
        case .pro200: return 200
        case .pro500: return 500
        }
    }
    var title: String { "Pro \(price)" }

    // Estimated weekly allowance relative to Plus.
    // https://x.com/thsottiaux/status/2119296267545419987
    fileprivate var multiplier: Double {
        switch self {
        case .pro100: return 10
        case .pro200: return 20
        case .pro500: return 50
        }
    }

    /// - Parameter plan: Optional String identifying the subscription at poll time.
    /// - Returns: The corresponding Pro tier, or nil for an unknown plan.
    init?(plan: String?) {
        if plan == "pro" { self = .pro200; return }
        let name = plan?.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().filter { $0 != "-" && $0 != "_" }
        switch name {
        case "prolite", "pro100": self = .pro100
        case "pro", "pro200": self = .pro200
        case "promax", "pro500": self = .pro500
        default: return nil
        }
    }
}

struct CodexProReport {
    private let peakRelativeToPlus: Double?
    let peakSource: CodexPro?
    /// Whether any accepted poll reached its original weekly limit.
    let capped: Bool

    /// - Parameters:
    ///   - samples: Array of Sample polls in any order. Each poll supplies its
    ///     timestamp, Codex plan and optional weekly usage percentage.
    ///   - now: Date ending the inclusive 28-day observation interval.
    /// - Returns: A report based on valid Pro weekly percentages from 0 to 100.
    init(samples: [Sample], now: Date) {
        let start = now.addingTimeInterval(-28 * 86400)
        var maximum: Double?
        var source: CodexPro?
        var reachedLimit = false
        for sample in samples {
            guard sample.t >= start, sample.t <= now,
                  let plan = CodexPro(plan: sample.codexPlan),
                  let week = sample.week, (0...100).contains(week) else { continue }
            let scaled = week * plan.multiplier
            if scaled > (maximum ?? -1) {
                maximum = scaled
                source = plan
            }
            if week == 100 { reachedLimit = true }
        }
        peakSource = source
        peakRelativeToPlus = maximum
        capped = reachedLimit
    }

    /// - Parameter plan: CodexPro tier whose weekly allowance is the denominator.
    /// - Returns: Estimated peak percentage as a Double, possibly above 100,
    ///   or nil when no eligible polls exist.
    func peak(on plan: CodexPro) -> Double? {
        peakRelativeToPlus.map { $0 / plan.multiplier }
    }

    /// Lowest-priced tier with an estimated peak below 100%, or nil if
    /// usage was capped or no eligible polls exist.
    var cheapest: CodexPro? {
        guard !capped, let peakRelativeToPlus, peakRelativeToPlus > 0 else { return nil }
        return CodexPro.allCases
            .filter { peakRelativeToPlus < 100 * $0.multiplier }
            .min { $0.price < $1.price }
    }

    /// Fraction along the three equal segments. Hide the marker without a supported estimate.
    var position: Double? {
        guard let best = cheapest, let peak = peak(on: best), peak > 0,
              let index = CodexPro.allCases.firstIndex(of: best) else { return nil }
        return (Double(index) + peak / 100) / Double(CodexPro.allCases.count)
    }
}
