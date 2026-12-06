import ADCore
import Foundation
import Testing

private let a = SessionKey(agent: .codex, nativeID: "sample-a")
private let b = SessionKey(agent: .codex, nativeID: "sample-b")
private let ghost = IslandJumpTerminal.ghostty.rawValue
private let original = IslandProcessIdentity(pid:10,startedAtMicros:1_000_000)
private func hint(_ key: SessionKey = a, _ bundle: String = ghost, _ tty: String? = nil,
                  _ cwd: String = "/projects/demo", _ title: String = "Demo") -> IslandJumpHint {
    .init(session:key,bundleID:bundle,tty:tty,cwd:cwd,terminalTitle:title,process:original)
}
private func candidate(_ id: String, _ tty: String? = nil, _ cwd: String = "/projects/demo",
                       _ title: String = "Demo", split: Int = 1) -> IslandJumpCandidate {
    .init(id: id, tty: tty, cwd: cwd, title: title, tabTitle: "Tab", window: 1, tab: 2, split: split)
}
private func app(_ id: String = ghost, time: TimeInterval = 1, pid: Int32 = 10, version: String = "1.3.0") -> IslandJumpApp {
    .init(bundleID:id,pid:pid,launched:Date(timeIntervalSince1970:time),build:"test",version:version,
          process:.init(pid:pid,startedAtMicros:UInt64(time*1_000_000)))
}

@Test("ISL-52: a reused PTY cannot select a different iTerm2 GUID")
func iTermRequiresBothTheExactTTYAndStableGUID() throws {
    let guid = try #require(UUID(uuidString:"98DEAA60-09D0-4D76-9F44-0123456789AB"))
    let bundle = IslandJumpTerminal.iTerm.rawValue
    let target = IslandJumpHint(session:a,bundleID:bundle,tty:"/dev/ttys004",iTermSessionGUID:guid)
    let correct = candidate(guid.uuidString,"/dev/ttys004")
    let replacement = candidate(UUID().uuidString,"/dev/ttys004")
    #expect(IslandJumpMatcher.match(target,terminal:.iTerm,among:[replacement]) == .none)
    #expect(IslandJumpMatcher.match(target,terminal:.iTerm,among:[candidate(UUID().uuidString,"/dev/ttys4"),correct]) == .unique(correct))
    #expect(IslandJumpMatcher.match(target,terminal:.iTerm,among:[replacement,correct]) == .none)
    #expect(IslandJumpMatcher.match(target,terminal:.iTerm,among:[candidate(guid.uuidString,"/dev/ttys005")]) == .none)
    #expect(IslandJumpMatcher.match(target,terminal:.iTerm,among:[correct,candidate(guid.uuidString.lowercased(),"/dev/ttys005")]) == .none)
    let invalid = IslandJumpHint(session:a,bundleID:bundle,tty:"/dev/tty/../ttys004",iTermSessionGUID:guid)
    #expect(IslandJumpMatcher.match(invalid,terminal:.iTerm,among:[correct]) == .none)
}

@Test("ISL-52: old records and Apple Terminal TTY names stay at application level")
@MainActor func unsupportedTTYOnlyRequestsSkipThePreciseDriver() async {
    for terminal in [IslandJumpTerminal.terminal,.iTerm] {
        let ws = FakeWorkspace(), driver = FakeDriver()
        ws.current = app(terminal.rawValue)
        let router = IslandJumpRouter(workspace:ws,precise:driver)
        let old = hint(a,terminal.rawValue,"/dev/ttys004")
        #expect(await router.jump(old,preciseOptIn:true) == .activated)
        #expect(ws.activated == 1 && driver.consentChecks == 0 && driver.enumerations == 0 && driver.focused.isEmpty)
    }
}

@Test("ISL-52: same-name iTerm2 replacements fall back without precise focus")
@MainActor func iTermRouterKeepsOnlyTheRecordedSession() async {
    let guid = UUID(), bundle = IslandJumpTerminal.iTerm.rawValue
    let ws = FakeWorkspace(), driver = FakeDriver()
    ws.current = app(bundle)
    let router = IslandJumpRouter(workspace:ws,precise:driver)
    let target = IslandJumpHint(session:a,bundleID:bundle,tty:"/dev/ttys004",process:original,iTermSessionGUID:guid)
    let known = candidate(guid.uuidString,"/dev/ttys004")
    driver.rows = [known]
    #expect(await router.jump(target,preciseOptIn:true) == .focused(known))
    driver.rows = [candidate(UUID().uuidString,"/dev/ttys004")]
    #expect(await router.jump(target,preciseOptIn:true) == .activated)
    #expect(driver.focused == [known.id] && ws.activated == 2)
}

@Test func ghosttyUsesCwdThenTitleAndNeverGuessesFromAnOrdinal() {
    let one = candidate("a", nil, "/projects/demo", "Demo")
    let two = candidate("b", nil, "/projects/demo", "Other")
    let otherFolder = candidate("c", nil, "/different", "Demo")
    #expect(IslandJumpMatcher.match(hint(), terminal: .ghostty, among: [otherFolder,two,one]) == .unique(one))
    #expect(IslandJumpMatcher.match(hint(), terminal: .ghostty, among: [otherFolder]) == .none)
    #expect(IslandJumpMatcher.match(hint(a,ghost,nil,"/projects/demo","Old title"), terminal: .ghostty, among: [one,two]) == .ambiguous([one,two]))
    #expect(IslandJumpMatcher.match(hint(a,ghost,nil,"/caf\u{e9}"), terminal: .ghostty,
                                    among: [candidate("a",nil,"/cafe\u{301}")]) == .none)
}

@Test @MainActor func editorWithCwdOnlyActivatesTheCapturedProcess() async {
    let ws = FakeWorkspace(), driver = FakeDriver(), editor = "com.microsoft.VSCode"
    ws.current = app(editor)
    let router = IslandJumpRouter(workspace: ws, precise: driver)
    #expect(await router.jump(hint(a,editor,nil,"/projects/demo"), preciseOptIn: true) == .activated)
    #expect(ws.activated == 1 && driver.enumerations == 0)
    ws.reads = 0; ws.vanishOnSecondRead = true
    #expect(await router.jump(hint(a,editor), preciseOptIn: true) == .unavailable)
    #expect(ws.activated == 1)
}

@MainActor private final class FakeWorkspace: IslandJumpWorkspace {
    var current: IslandJumpApp? = app()
    var earlier: IslandJumpApp?
    var activated = 0, reads = 0, vanishOnSecondRead = false
    var liveTTY: [String:IslandPTYGeneration] = [:]
    var beforeActivationReturns: (() -> Void)?
    func livePTYGeneration(for path: String) -> IslandPTYGeneration? { liveTTY[path] }
    func runningApp(bundleID: String, matching process: IslandProcessIdentity) -> IslandJumpApp? {
        reads += 1
        if vanishOnSecondRead && reads >= 2 { return nil }
        return [current,earlier].compactMap { $0 }.first { $0.bundleID == bundleID && $0.process == process }
    }
    func activate(_ app: IslandJumpApp) async -> Bool { activated += 1; beforeActivationReturns?(); return true }
}

@Test @MainActor func anotherRunningInstanceDoesNotObscureTheRecordedProcess() async {
    let ws = FakeWorkspace(), router = IslandJumpRouter(workspace:ws)
    ws.earlier = ws.current
    ws.current = app(time:2,pid:20)
    #expect(await router.jump(hint(),preciseOptIn:false) == .activated)
    #expect(ws.activated == 1)
}
@MainActor private final class FakeDriver: IslandPreciseJumpDriver {
    var granted = true, revokeAfterEnumeration = false, failure = false
    var rows = [candidate("A"),candidate("B", split: 2)]
    var consentChecks = 0, enumerations = 0, focused: [String] = []
    var beforeEnumeratingReturns: (() -> Void)?
    var beforeDispatch: (() async -> Void)?
    var beforeFocusReturns: (() -> Void)?
    func verifiedAndConsented(_ app: IslandJumpApp, terminal: IslandJumpTerminal) -> Bool {
        consentChecks += 1
        return granted
    }
    func candidates(_ app: IslandJumpApp, terminal: IslandJumpTerminal) async throws -> [IslandJumpCandidate] {
        enumerations += 1
        if revokeAfterEnumeration { granted = false }
        beforeEnumeratingReturns?()
        return rows
    }
    func focus(_ candidate: IslandJumpCandidate, chosen: Bool, for hint: IslandJumpHint, in app: IslandJumpApp,
               terminal: IslandJumpTerminal, willFocus: @MainActor () -> Bool) async throws -> Bool {
        await beforeDispatch?()
        guard !failure, willFocus() else { return false }
        focused.append(candidate.id)
        beforeFocusReturns?()
        return true
    }
}

@Test @MainActor func closingTheRequestWhileListingDoesNotFocusOrActivate() async {
    let space = FakeWorkspace(), driver = FakeDriver()
    let router = IslandJumpRouter(workspace:space,precise:driver)
    var current = true
    driver.beforeEnumeratingReturns = { current = false }
    driver.rows = [candidate("sole")]
    #expect(await router.jump(hint(),preciseOptIn:true,isCurrent:{ current }) == .unavailable)
    #expect(driver.focused.isEmpty && space.activated == 0)
    driver.rows = [candidate("another")]
    #expect(await router.jump(hint(),preciseOptIn:false,isCurrent:{ current }) == .unavailable)
    #expect(driver.enumerations == 1 && space.activated == 0)
}

@Test @MainActor func closingOrCancellingDuringFocusPreparationPreventsDispatch() async throws {
    for cancelTask in [false, true] {
        let space = FakeWorkspace(), driver = FakeDriver(), query = hint()
        let router = IslandJumpRouter(workspace:space,precise:driver)
        var foregroundRequests: [IslandJumpApp] = []
        guard case let .choose(options) = await router.jump(query,preciseOptIn:true,
                 willChangeForeground:{ foregroundRequests.append($0) }) else {
            Issue.record("missing chooser"); return
        }
        let selected = try #require(options.first)
        let (entered, markEntered) = AsyncStream.makeStream(of: Void.self)
        let (release, resume) = AsyncStream.makeStream(of: Void.self)
        driver.beforeDispatch = {
            markEntered.yield()
            for await _ in release { break }
        }
        var current = true
        let jump = Task {
            await router.jump(query,preciseOptIn:true,choosing:selected,
                 willChangeForeground:{ foregroundRequests.append($0) },isCurrent:{ current })
        }
        for await _ in entered { break }
        #expect(foregroundRequests.isEmpty)
        if cancelTask { jump.cancel() } else { current = false }
        resume.yield()
        resume.finish(); markEntered.finish()
        #expect(await jump.value == .unavailable)
        #expect(driver.focused.isEmpty && space.activated == 0 && foregroundRequests.isEmpty)
        driver.beforeDispatch = nil
        guard case .choose = await router.jump(query,preciseOptIn:true) else {
            Issue.record("an invalidated request remembered its target"); return
        }
    }
}

@Test @MainActor func aFocusReplyAfterInvalidationCannotActivateOrRememberTheChoice() async throws {
    let space = FakeWorkspace(), driver = FakeDriver()
    let query = hint(), router = IslandJumpRouter(workspace:space,precise:driver)
    guard case let .choose(options) = await router.jump(query,preciseOptIn:true) else {
        Issue.record("missing chooser"); return
    }
    let selected = try #require(options.first)
    var current = true
    driver.beforeFocusReturns = { current = false }
    #expect(await router.jump(query,preciseOptIn:true,choosing:selected,isCurrent:{ current }) == .unavailable)
    #expect(space.activated == 0)
    // Nothing from the invalidated request can stand in for explicit choice.
    guard case .choose = await router.jump(query,preciseOptIn:true) else {
        Issue.record("a canceled request remembered its target"); return
    }
}

@Test @MainActor func chooserRemembersOnlyARevalidatedSessionAndProcess() async throws {
    let space = FakeWorkspace(), driver = FakeDriver()
    let router = IslandJumpRouter(workspace: space, precise: driver)
    guard case let .choose(options) = await router.jump(hint(), preciseOptIn: true) else { Issue.record("missing chooser"); return }
    let right = try #require(options.first { $0.id == "B" })
    driver.rows.reverse()
    #expect(await router.jump(hint(), preciseOptIn: true, choosing: right) == .focused(right.candidate))
    #expect(await router.jump(hint(), preciseOptIn: true) == .focused(right.candidate))
    if case .choose = await router.jump(hint(b), preciseOptIn: true) {} else { Issue.record("choice leaked to another session") }
    driver.rows = [candidate("replacement")]
    #expect(await router.jump(hint(), preciseOptIn: true, choosing: right) == .activated)
    space.current = app(time: 2)
    driver.rows = [right.candidate]
    #expect(await router.jump(hint(), preciseOptIn: true, choosing: right) == .unavailable)
    #expect(driver.focused == ["B","B"])
    router.forget(a)
}

@Test @MainActor func onlyTheProcessRecordedAtSessionStartMayBeActivated() async {
    let ws = FakeWorkspace(), router = IslandJumpRouter(workspace:ws)
    #expect(await router.jump(hint(),preciseOptIn:false) == .activated)
    // Both spontaneous app restart and PID reuse invalidate the record.
    ws.current = app(time:2,pid:20)
    #expect(await router.jump(hint(),preciseOptIn:false) == .unavailable)
    ws.current = app(time:2,pid:10)
    #expect(await router.jump(hint(),preciseOptIn:false) == .unavailable)
    ws.current = app()
    #expect(await router.jump(.init(session:a,bundleID:ghost),preciseOptIn:false) == .unavailable)
    #expect(ws.activated == 1)
}

@Test @MainActor func onlyVerifiedConsentedAndOptedInTargetsMayBeEnumerated() async {
    let space = FakeWorkspace(), driver = FakeDriver(), query = hint()
    let router = IslandJumpRouter(workspace: space, precise: driver)
    #expect(await router.jump(query, preciseOptIn: false) == .activated)
    driver.granted = false
    #expect(await router.jump(query, preciseOptIn: true) == .activated)
    space.current = app(version: "1.2.9"); driver.granted = true
    #expect(await router.jump(query, preciseOptIn: true) == .activated)
    #expect(driver.enumerations == 0)
    space.current = app(); driver.rows = [candidate("only")]; driver.revokeAfterEnumeration = true
    #expect(await router.jump(query, preciseOptIn: true) == .activated)
    #expect(driver.focused.isEmpty)
    space.current = nil
    #expect(await router.jump(query, preciseOptIn: true) == .unavailable)
}

@Test @MainActor func selectionFailureOrAnUnsupportedTerminalCannotBeReportedAsPrecise() async {
    let ws = FakeWorkspace(), driver = FakeDriver()
    let router = IslandJumpRouter(workspace: ws, precise: driver)
    driver.rows = [candidate("unique")]; driver.failure = true
    #expect(await router.jump(hint(), preciseOptIn: true) == .activated)
    ws.current = app("org.example.Terminal")
    #expect(await router.jump(hint(a,"org.example.Terminal"), preciseOptIn: true) == .activated)
    #expect(driver.enumerations == 1 && driver.focused.isEmpty)
}

@Test("ISL-52: a live exact Apple Terminal TTY can qualify, but two matching names cannot")
@MainActor func terminalJumpRequiresLiveUnambiguousPTY() async {
    let terminal = IslandJumpTerminal.terminal
    let tty = "/dev/ttys009"
    let recorded = IslandPTYGeneration(fileSystemDevice:27,terminalDevice:9,inode:106)
    let query = IslandJumpHint(session:a,bundleID:terminal.rawValue,tty:tty,process:original,ptyGeneration:recorded)
    let space = FakeWorkspace(), driver = FakeDriver()
    space.current = app(terminal.rawValue)
    space.liveTTY[tty] = recorded
    let match = candidate("tab",tty)
    driver.rows = [candidate("not-the-same","/dev/ttys09"),match]
    #expect(IslandJumpMatcher.match(query,terminal:terminal,among:[match]) == .none)
    #expect(IslandJumpMatcher.match(query,terminal:terminal,among:[match],livePTYGeneration:recorded) == .unique(match))
    let router = IslandJumpRouter(workspace:space,precise:driver)

    #expect(await router.jump(query,preciseOptIn:false) == .activated)
    #expect(driver.enumerations == 0)
    #expect(await router.jump(query,preciseOptIn:true) == .focused(match))
    driver.rows.append(candidate("another",tty))
    #expect(await router.jump(query,preciseOptIn:true) == .activated)
    #expect(driver.focused == [match.id])
}

@Test("ISL-52: same-name PTY replacement cannot authorize dispatch or a precise receipt")
@MainActor func terminalJumpDoesNotTrustARecycledPTY() async {
    let terminal = IslandJumpTerminal.terminal
    let tty = "/dev/ttys009"
    let older = IslandPTYGeneration(fileSystemDevice:27,terminalDevice:9,inode:100)
    let newer = IslandPTYGeneration(fileSystemDevice:27,terminalDevice:9,inode:101)
    let query = IslandJumpHint(session:a,bundleID:terminal.rawValue,tty:tty,process:original,ptyGeneration:older)
    let space = FakeWorkspace(), driver = FakeDriver()
    space.current = app(terminal.rawValue)
    driver.rows = [candidate("tab-now-using-this-name",tty)]
    let router = IslandJumpRouter(workspace:space,precise:driver)

    space.liveTTY[tty] = newer
    #expect(IslandJumpMatcher.match(query,terminal:terminal,among:driver.rows,livePTYGeneration:newer) == .none)
    #expect(await router.jump(query,preciseOptIn:true) == .activated)
    #expect(driver.consentChecks == 0 && driver.enumerations == 0 && driver.focused.isEmpty)

    space.liveTTY[tty] = older
    driver.beforeEnumeratingReturns = { space.liveTTY[tty] = newer }
    #expect(await router.jump(query,preciseOptIn:true) == .activated)
    #expect(driver.focused.isEmpty)
    driver.beforeEnumeratingReturns = nil

    space.liveTTY[tty] = older
    driver.beforeDispatch = { space.liveTTY[tty] = newer }
    #expect(await router.jump(query,preciseOptIn:true) == .activated)
    #expect(driver.focused.isEmpty)
    driver.beforeDispatch = nil

    space.liveTTY[tty] = older
    space.beforeActivationReturns = { space.liveTTY[tty] = newer }
    #expect(await router.jump(query,preciseOptIn:true) == .activated)
    #expect(driver.focused == ["tab-now-using-this-name"])
}

@Test("ISL-52: dispatch revalidates after a synchronous foreground notice")
@MainActor func terminalJumpRevalidatesAfterForegroundNotice() async {
    let tty = "/dev/ttys009"
    let prior = IslandPTYGeneration(fileSystemDevice:27,terminalDevice:9,inode:100)
    let reused = IslandPTYGeneration(fileSystemDevice:27,terminalDevice:9,inode:101)
    let terminal = IslandJumpTerminal.terminal
    let query = IslandJumpHint(session:a,bundleID:terminal.rawValue,tty:tty,process:original,ptyGeneration:prior)
    let space = FakeWorkspace(), driver = FakeDriver()
    space.current = app(terminal.rawValue)
    space.liveTTY[tty] = prior
    driver.rows = [candidate("target",tty)]
    let router = IslandJumpRouter(workspace:space,precise:driver)

    #expect(await router.jump(query,preciseOptIn:true,willChangeForeground:{ _ in
        space.liveTTY[tty] = reused
    }) == .activated)
    #expect(driver.focused.isEmpty && space.activated == 1)

    space.liveTTY[tty] = prior
    var current = true
    #expect(await router.jump(query,preciseOptIn:true,willChangeForeground:{ _ in current = false },
                              isCurrent:{ current }) == .unavailable)
    #expect(driver.focused.isEmpty && space.activated == 1)
}

/// DEV-162: a workspace that acts later (the App's NSWorkspace fallback)
/// receives the router's own current-intent check, not only cancellation.
@MainActor private final class CurrencyWorkspace: IslandJumpWorkspace {
    let base = FakeWorkspace()
    var observed: [Bool] = []
    var flip: (() -> Void)?
    func runningApp(bundleID: String, matching process: IslandProcessIdentity) -> IslandJumpApp? {
        base.runningApp(bundleID:bundleID,matching:process)
    }
    func activate(_ app: IslandJumpApp) async -> Bool { true }
    func activate(_ app: IslandJumpApp, whileCurrent: @MainActor () -> Bool) async -> Bool {
        observed.append(whileCurrent()); flip?(); observed.append(whileCurrent())
        return false
    }
}

@Test @MainActor func routerPassesItsCurrentIntentToTheWorkspace() async {
    let ws = CurrencyWorkspace(), router = IslandJumpRouter(workspace:ws)
    var current = true
    ws.flip = { current = false }
    #expect(await router.jump(hint(),preciseOptIn:false,isCurrent:{ current }) == .unavailable)
    #expect(ws.observed == [true,false])
}
