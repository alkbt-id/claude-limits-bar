import XCTest
@testable import ClaudeLimits

final class PlanCacheTests: XCTestCase {
    func testForceRefreshesUltraToPro() async {
        let cache = PlanCache()
        let initial = await cache.resolve(token: "test-a", force: false) { .ultra }
        XCTAssertEqual(initial, .ultra)

        let refreshed = await cache.resolve(token: "test-a", force: true) { .pro }
        XCTAssertEqual(refreshed, .pro)
    }

    func testRegularPollUsesCachedPlan() async {
        let cache = PlanCache()
        _ = await cache.resolve(token: "test-a", force: false) { .ultra }

        let cached = await cache.resolve(token: "test-a", force: false) {
            XCTFail("Unexpected profile request")
            return .pro
        }
        XCTAssertEqual(cached, .ultra)
    }

    func testFailedRefreshKeepsLatestConfirmedPlan() async {
        let cache = PlanCache()
        _ = await cache.resolve(token: "test-a", force: false) { .ultra }
        _ = await cache.resolve(token: "test-a", force: true) { .pro }

        let failed = await cache.resolve(token: "test-a", force: true) { nil }
        XCTAssertEqual(failed, .pro)
        let cached = await cache.resolve(token: "test-a", force: false) { .ultra }
        XCTAssertEqual(cached, .pro)
    }

    func testDifferentTokenDoesNotInheritPlan() async {
        let cache = PlanCache()
        _ = await cache.resolve(token: "test-a", force: false) { .ultra }

        let other = await cache.resolve(token: "test-b", force: false) { nil }
        XCTAssertNil(other)
    }
}

final class ProfilePlanTests: XCTestCase {
    func testPersonalPlans() {
        let pro = #"{"organization":{"organization_type":"claude_pro","rate_limit_tier":"default_claude_ai"}}"#
        let max = #"{"organization":{"organization_type":"claude_max","rate_limit_tier":"default_claude_max_5x"}}"#
        let ultra = #"{"organization":{"organization_type":"claude_max","rate_limit_tier":"default_claude_max_20x"}}"#
        XCTAssertEqual(Plan(profile: Data(pro.utf8)), .pro)
        XCTAssertEqual(Plan(profile: Data(max.utf8)), .max)
        XCTAssertEqual(Plan(profile: Data(ultra.utf8)), .ultra)
    }

    func testUnknownProfileDoesNotInventAPlan() {
        for body in ["", "{}", #"{"organization":{"organization_type":"claude_max"}}"#,
                     #"{"organization":{"organization_type":"unknown","rate_limit_tier":"default_claude_ai"}}"#] {
            XCTAssertNil(Plan(profile: Data(body.utf8)))
        }
    }
}
