import AppKit
import XCTest

/// Captures the README screenshots from the invented showcase data (DEV-115).
/// Opt-in: set AGENTDASH_README_CAPTURE=1 for the test runner. Each case keeps
/// the SPEC default window (1120×720) in dark appearance and attaches the
/// Sessions search, Token Usage and Projects pages under stable names.
@MainActor
final class ReadmeShowcaseTests: XCTestCase {
    private let app = XCUIApplication()
    private let size = CGSize(width: 1120, height: 720)

    override func setUpWithError() throws {
        continueAfterFailure = false
        #if AGENTDASH_SYNTHETIC_ONLY
        guard ProcessInfo.processInfo.environment["AGENTDASH_README_CAPTURE"] == "1" else {
            throw XCTSkip("README capture is opt-in: set AGENTDASH_README_CAPTURE=1 for the test runner.")
        }
        #else
        throw XCTSkip("UI testing requires the SyntheticQA build configuration.")
        #endif
    }
    override func tearDown() async throws { app.terminate() }

    func testCaptureEnglish() throws {
        try capture(language: "en", locale: "en_US", query: "webhook",
                    session: "Fix payment webhook signature verification", suffix: "en")
    }

    func testCaptureSimplifiedChinese() throws {
        try capture(language: "zh-Hans", locale: "zh_CN", query: "登录", session: "修复弱网下登录超时", suffix: "zh-Hans")
    }

    private func capture(language: String, locale: String, query: String, session: String, suffix: String) throws {
        app.launchArguments = ["--synthetic", "--synthetic-showcase",
                               "--window-size", "\(Int(size.width))x\(Int(size.height))", "--appearance", "dark",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        // The prefilled query sends no key events (see the input QA rules).
        app.launchEnvironment["AGENTDASH_SYNTHETIC_SEARCH_QUERY"] = query
        app.launchEnvironment["AGENTDASH_SYNTHETIC_TOPICS"] = "1"
        app.launch()
        app.activate()
        let window = app.windows["dashboardWindow"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertTrue(window.wait(for: \.frame.size, toEqual: size, timeout: 5),
                      "Expected outer size \(size); actual frame \(window.frame).")

        // Sessions: the top search hit opens at its first highlighted match.
        XCTAssertTrue(element("sessions.searchResults").waitForExistence(timeout: 10))
        let title = window.staticTexts.matching(identifier: "session.title.header")
            .matching(NSPredicate(format: "label == %@ OR value == %@", session, session)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The top search hit should be “\(session)”.")
        XCTAssertTrue(element("transcript.match.position").waitForExistence(timeout: 5))
        XCTAssertTrue(element("session.usage.cost").waitForExistence(timeout: 5))
        XCTAssertTrue(element("session.transcript.messages").waitForExistence(timeout: 5))
        attach(window, "readme-search-\(suffix)")

        // Token Usage: priced usage only, with a Codex limit reading.
        openLibrary("tokens")
        XCTAssertTrue(element("usage.presented").waitForExistence(timeout: 10))
        XCTAssertTrue(element("usage.chart").waitForExistence(timeout: 5))
        XCTAssertTrue(window.staticTexts["63.0%"].waitForExistence(timeout: 10), "Codex limit headroom should load.")
        XCTAssertFalse(element("usage.openPricing").exists, "Showcase usage should be fully priced.")
        attach(window, "readme-usage-\(suffix)")
        // When the breakdown table extends below the window, also keep a view
        // scrolled to its end. Try both wheel directions; the page starts at its top.
        let chart = element("usage.chart")
        let top = chart.frame.minY
        element("usage.presented").scroll(byDeltaX: 0, deltaY: -1_000)
        if chart.frame.minY >= top { element("usage.presented").scroll(byDeltaX: 0, deltaY: 1_000) }
        if chart.frame.minY < top { attach(window, "readme-usage-breakdown-\(suffix)") }

        // Projects: the most recent project, its topics and latest updates.
        openLibrary("projects")
        XCTAssertTrue(element("projects.detail").waitForExistence(timeout: 10))
        XCTAssertTrue(element("projects.timeline").waitForExistence(timeout: 10))
        XCTAssertTrue(element("projects.usage.summary").waitForExistence(timeout: 10))
        XCTAssertTrue(element("projects.topics").buttons["signature"].waitForExistence(timeout: 30),
                      "Project topics should appear after the topic pass.")
        attach(window, "readme-projects-\(suffix)")
    }

    private func openLibrary(_ page: String) {
        let row = element("sidebar.library.\(page)")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.click()
    }

    /// Rest the pointer on empty sidebar space so no hover state or tooltip
    /// shows, let asynchronous reads and chart layout settle, then keep the image.
    private func attach(_ window: XCUIElement, _ name: String) {
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.95)).hover()
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle \(name)")], timeout: 2)
        let shot = XCTAttachment(screenshot: window.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}
