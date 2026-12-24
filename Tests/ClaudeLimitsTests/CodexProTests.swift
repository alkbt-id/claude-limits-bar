import XCTest
@testable import ClaudeLimits

final class CodexProTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 3_000_000)

    /// - Parameters:
    ///   - week: Optional Double weekly usage percentage.
    ///   - plan: Optional String subscription identifier.
    ///   - age: TimeInterval in seconds before now, negative for future polls.
    /// - Returns: One Sample with a fixed five-hour percentage.
    private func sample(_ week: Double?, plan: String? = "pro", age: TimeInterval = 0) -> Sample {
        Sample(t: now.addingTimeInterval(-age), five: 100, week: week, codexPlan: plan)
    }

    func testPlanNames() {
        XCTAssertEqual(CodexPro(plan: "PRO-Lite"), .pro100)
        XCTAssertEqual(CodexPro(plan: "pro"), .pro200)
        XCTAssertEqual(CodexPro(plan: "Pro_Max"), .pro500)
        for tier in CodexPro.allCases {
            XCTAssertEqual(CodexPro(plan: tier.rawValue), tier)
            XCTAssertEqual(tier.title, "Pro \(tier.price)")
        }
    }

    func testProPeak() {
        let report = CodexProReport(samples: [sample(45)], now: now)
        XCTAssertEqual(report.peak(on: .pro100), 90)
        XCTAssertEqual(report.peak(on: .pro200), 45)
        XCTAssertEqual(report.peak(on: .pro500), 18)
        XCTAssertEqual(report.cheapest, .pro100)
        XCTAssertEqual(report.peakSource, .pro200)
        XCTAssertEqual(report.position ?? -1, 0.3, accuracy: 0.0001)
        XCTAssertFalse(report.capped)
    }

    func testMixedPlansAndExactThreshold() {
        let report = CodexProReport(samples: [
            sample(90, plan: "prolite"), sample(20, plan: "promax", age: 28 * 86400)
        ], now: now)
        XCTAssertEqual(report.peak(on: .pro100), 100)
        XCTAssertEqual(report.cheapest, .pro200)
        XCTAssertFalse(report.capped)
    }

    func testOriginalCapPreventsRecommendation() {
        let report = CodexProReport(samples: [sample(100, plan: "prolite"), sample(80)], now: now)
        XCTAssertTrue(report.capped)
        XCTAssertNil(report.cheapest)
        XCTAssertEqual(report.peak(on: .pro100), 160)
    }

    func testZeroUsageDoesNotRecommendADowngrade() {
        let report = CodexProReport(samples: [sample(0)], now: now)
        XCTAssertNil(report.cheapest)
        XCTAssertNil(report.position)
    }

    func testExcludedPolls() {
        let report = CodexProReport(samples: [
            sample(100, age: -1), sample(100, age: 28 * 86400 + 1),
            sample(100, plan: nil), sample(100, plan: "plus"),
            sample(nil), sample(-1), sample(101), sample(.nan), sample(.infinity)
        ], now: now)
        XCTAssertNil(report.peak(on: .pro200))
        XCTAssertNil(report.cheapest)
        XCTAssertFalse(report.capped)
    }
}
