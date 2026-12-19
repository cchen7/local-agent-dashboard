import ADCore
import ADIsland
import ADStore
import AppKit
import AVFAudio
import Carbon.HIToolbox
import SwiftUI

enum IslandDisplay: String, CaseIterable, Codable { case main, builtIn, external, all }
enum IslandReadout: String, CaseIterable, Codable { case count, codex, cost }
struct IslandJumpConfirmation {
    let app: String
    let position: (tab: Int, split: Int)?
}

struct IslandPreferences: Codable, Equatable {
    #if AGENTDASH_SYNTHETIC_ONLY
    var enabled = ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND"] == "1"
    #else
    var enabled = true
    #endif
    var displays = IslandDisplay.main
    var readout = IslandReadout.count
    var hover = true, shortcut = true, compactEars = false, allowCapture = false
    // Older preferences have no full-screen override.
    var hideCollapsedInFullScreen: Bool?
    var sound = true, doneSound = true, failedSound = true, startSound = false
    var suppressFrontmostSound: Bool?
    // Absent in older saved preferences; keep their other settings intact.
    var preciseGhosttyJump: Bool?
    var volume = 0.45
}

@MainActor private final class OverlayPanel: NSPanel {
    var editingResponseText = false
    /// Uptimes of the latest primary-button press and release delivered to
    /// this panel. A click acts on release, so decisions date it from its press.
    private(set) var lastPrimaryPress: TimeInterval?
    private(set) var lastPrimaryRelease: TimeInterval?
    override var canBecomeKey: Bool { editingResponseText }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        // Date a rapid click series from its first press, so repeated clicks
        // cannot outlast the arming delay that a double-click cannot.
        if event.type == .leftMouseDown, event.clickCount <= 1 || lastPrimaryPress == nil {
            lastPrimaryPress = event.timestamp
        }
        if event.type == .leftMouseUp { lastPrimaryRelease = event.timestamp }
        super.sendEvent(event)
    }

    /// AppKit ordinarily constrains the top of an NSPanel to the visible frame,
    /// below the menu bar. Only this panel's validated IslandFit may occupy that strip.
    private struct Placement {
        let display: UInt32
        let bounds, visible, target: CGRect
    }
    private var placement: Placement?
    #if AGENTDASH_SYNTHETIC_ONLY
    private var reportedSystemConstraint = false
    #endif

    func place(_ fit: IslandFit, on screen: NSScreen) {
        let bounds = screen.frame, visible = screen.visibleFrame, target = fit.frame
        guard bounds.contains(target), target.maxY == bounds.maxY,
              target.minY >= visible.minY + 12, target.minX >= visible.minX,
              target.maxX <= visible.maxX else {
            placement = nil
            setFrame(super.constrainFrameRect(target, to: screen), display: true)
            return
        }
        placement = .init(display: IslandPanelController.number(screen), bounds: bounds, visible: visible, target: target)
        if frame != target { setFrame(target, display: true) }
    }

    override func constrainFrameRect(_ proposed: NSRect, to screen: NSScreen?) -> NSRect {
        guard let p = placement,
              let destination = screen ?? NSScreen.screens.first(where: { IslandPanelController.number($0) == p.display }),
              IslandPanelController.number(destination) == p.display, destination.frame == p.bounds,
              destination.visibleFrame == p.visible, abs(proposed.width-p.target.width) <= 1,
              abs(proposed.height-p.target.height) <= 1, abs(proposed.midX-p.target.midX) <= 1,
              abs(proposed.maxY-p.target.maxY) <= 1 || abs(proposed.maxY-p.visible.maxY) <= 1 else {
            return super.constrainFrameRect(proposed, to: screen)
        }
        #if AGENTDASH_SYNTHETIC_ONLY
        if !reportedSystemConstraint, ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_METRICS"] == "1",
           abs(proposed.maxY-p.target.maxY) <= 1 {
            let ordinary = super.constrainFrameRect(proposed, to: destination)
            if ordinary.maxY < p.target.maxY - 1 {
                reportedSystemConstraint = true
                FileHandle.standardOutput.write(Data("synthetic-island: AppKit proposed menu-bar clearance for the validated top frame\n".utf8))
            }
        }
        #endif
        return p.target
    }
}

@MainActor private final class TrackedIslandView: NSHostingView<IslandSurface> {
    var pointer: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); pointer?(true) }
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); pointer?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct IslandQualificationPresentation: Equatable {
    let request: IslandPermissionQualification.Request
    let screen: UInt32
    let epoch = UUID()
}

struct IslandWriteDenialEditor: Equatable {
    let presentation: IslandQualificationPresentation
    let epoch = UUID()
}

@MainActor @Observable final class IslandPanelController: NSObject {
    let model: DashboardModel
    private(set) var monitor = IslandMonitor()
    private(set) var usage: MenuUsageSnapshot?
    private(set) var expanded: UInt32?
    private(set) var jumpUnavailable = false
    private(set) var unavailableBannerJump: UUID?
    @ObservationIgnored private var pendingBannerJump: (nonce: UUID, banner: UUID, screen: UInt32)?
    private(set) var jumpChoices: [IslandJumpChoice] = []
    private var jump: IslandJumpService { model.islandJump }
    private struct JumpIntent: Equatable, Sendable {
        let screen: UInt32
        let scope: IslandConnectionScope
        let terminal: IslandTerminalRecord
        let hint: IslandJumpHint
        let precise: Bool
        let waiting: IslandPermissionQualification.Request?
    }
    @ObservationIgnored private var armedWaitingJump: JumpIntent?
    @ObservationIgnored private var jumpIntent: JumpIntent?
    @ObservationIgnored private var jumpID: UUID?
    @ObservationIgnored private var jumpTask: Task<Void,Never>?
    @ObservationIgnored private var confirmationExpiry: Task<Void,Never>?
    private var jumpConfirmation: (screen: UInt32, value: IslandJumpConfirmation)?
    @ObservationIgnored private var expectedJumpForeground: IslandJumpApp?
    @ObservationIgnored private var sawJumpTargetNotice = false
    @ObservationIgnored private var sawJumpTargetFrontmost = false
    private var leftKeyboardOrigin: Bool { sawJumpTargetNotice || sawJumpTargetFrontmost }
    private var handingOffKeyboard: Bool {
        guard let keyboardOrigin, let expectedJumpForeground else { return false }
        return keyboardOrigin != expectedJumpForeground.pid
    }
    @ObservationIgnored private var observedConnections: [SessionKey:IslandConnectionScope] = [:]
    private(set) var keyboardOrigin: pid_t?
    @ObservationIgnored private var panels: [UInt32: OverlayPanel] = [:]
    @ObservationIgnored private var observing: Task<Void, Never>?
    @ObservationIgnored private var usageTask: Task<Void, Never>?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var hoverID: UInt32?
    @ObservationIgnored private var expiryAt: ContinuousClock.Instant?
    @ObservationIgnored private var remaining: Duration = .seconds(6)
    @ObservationIgnored private var store: AgentStore?
    private let keys = IslandHotKeys()
    private let tones = IslandTones()
    private let outsideClicks = IslandOutsideClicks()
    @ObservationIgnored private var lastPresentedQualification: UUID?
    @ObservationIgnored private var approvalSounds = IslandApprovalSoundHistory()
    /// Connected permission notices already announced (session and notice
    /// time), kept briefly so a card that drops out and returns stays silent.
    @ObservationIgnored private var soundedNotices: [String:Date] = [:]
    @ObservationIgnored private var codexNoticeOpenedPanel = false
    @ObservationIgnored private var qualificationPresentation: IslandQualificationPresentation?
    @ObservationIgnored private var decisionGate = IslandDecisionGate()
    @ObservationIgnored private var decisionArmingTask: Task<Void,Never>?
    /// Set while the visible decision controls wait out their arming delay.
    private(set) var armingDecision: IslandDecisionGate.Surface?
    @ObservationIgnored private var approvalSource: IslandPermissionQualification.Request?
    #if AGENTDASH_SYNTHETIC_ONLY
    @ObservationIgnored private var reportedInitialSnapshot = false
    #endif
    private(set) var questionDraft = IslandPanelController.qaQuestion
    private enum ResponseEditor: Equatable {
        case question(UInt32)
        case planFeedback(IslandQualificationPresentation)
        case writeDenial(IslandWriteDenialEditor)

        var screen: UInt32 {
            switch self {
            case .question(let screen): screen
            case .planFeedback(let presentation): presentation.screen
            case .writeDenial(let editor): editor.presentation.screen
            }
        }
    }
    private var responseEditor: ResponseEditor?
    private(set) var questionInputUnavailable = false
    private(set) var planInputUnavailable = false
    private(set) var writeDenialInputUnavailable = false
    private(set) var fullPlanReview: IslandQualificationPresentation?
    @ObservationIgnored private var currentPlan: IslandPlan?
    var questionEditor: UInt32? {
        if case .question(let screen) = responseEditor { return screen }
        return nil
    }
    @ObservationIgnored private weak var responsePriorWindow: NSWindow?
    @ObservationIgnored private weak var questionKeyboardWindow: NSWindow?
    @ObservationIgnored private var questionKeyMonitor: Any?
    private static let qaQuestion: IslandQuestionDraft? = {
        #if AGENTDASH_SYNTHETIC_ONLY
        guard ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_QUESTION"] == "1",
              let standard = IslandQuestionDraft.Option(title:"Standard format",detail:"Keep the fixture concise."),
              let detailed = IslandQuestionDraft.Option(title:"Detailed format",detail:"Include a fixture explanation."),
              let local = IslandQuestionDraft.Option(title:"Local checks",detail:"Show the offline examples."),
              let notes = IslandQuestionDraft.Option(title:"Review notes",detail:"Show the synthetic notes."),
              let first = IslandQuestionDraft.Question(prompt:"Choose a fixture format.",options:[standard,detailed],multiple:false),
              let second = IslandQuestionDraft.Question(prompt:"Choose the fixture sections.",options:[local,notes],multiple:true)
        else { return nil }
        return IslandQuestionDraft([first,second])
        #else
        return nil
        #endif
    }()
    #if AGENTDASH_SYNTHETIC_ONLY
    // Constrain the real Monitor view for QA without moving or reconfiguring a display.
    private static let qaMonitorLimit: CGSize? = {
        guard let value = ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_LAYOUT_LIMIT"] else { return nil }
        let parts = value.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              (320...660).contains(width), (148...490).contains(height) else { return nil }
        return CGSize(width: width, height: height)
    }()
    private static let qaPlan: IslandPlan? = {
        guard ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_PLAN"] == "1" else { return nil }
        var lines = [
            "# Plan QA first anchor", "", "Check the **native** plan and `inline code`.", "",
            "1. Verify the isolated fixture", "   - 二级检查", "2. Read the plan", "",
            "```swift", "let sample = 42", "```", "",
            "| Task | Count |", "| :--- | ---: |", "| Preview | 300 |", ""
        ]
        while lines.count < 299 {
            lines.append(contentsOf:["## QA section \(lines.count)", "", "Review the next synthetic plan item.", ""])
        }
        lines = Array(lines.prefix(298))
        lines.append(contentsOf:["", "## Plan QA final anchor"])
        return IslandPlan(lines.joined(separator:"\n"))
    }()
    private static let qaApproval: IslandApprovalDetails? = {
        switch ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_APPROVAL"] {
        case "diff":
            let lines = ["@@ -12,210 +20,210 @@ API_TOKEN=qa-heading", "-API_KEY=qa-diff-old", "+API_KEY=qa-diff-new"] +
                (1...209).map { i in i == 197 ? " QA diff last visible row" : " QA context \(i)" } +
                [#"\ No newline at end of file"#]
            return .unifiedDiff(lines.joined(separator:"\n"))
        case "command":
            return .command("QA_TOOL_TOKEN=qa-command-secret\nSECOND COMMAND LINE",
                            directory:"/example/qa workspace")
        case "mcp":
            var fields: [String:Any] = [
                "authorization":"qa-mcp-secret",
                "encoded":#"{"authorization":"Bearer qa-mcp-encoded"}"#,
                "headers":[["Name":"Authorization","Value":"Bearer qa-mcp-record"]]
            ]
            for i in 0..<45 { fields[String(format:"row%02d",i)] = "qa-value-\(i)" }
            guard let data=try? JSONSerialization.data(withJSONObject:fields) else { return nil }
            return .mcp(server:"Fixture MCP",tool:"Inspector QA",argumentsJSON:String(decoding:data,as:UTF8.self))
        default: return nil
        }
    }()
    private static let qaApprovalQueue: IslandApprovalQueue? = {
        guard ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_APPROVAL"] == "queue" else { return nil }
        let requests = (1...10).reversed().map { n in
            let text = n == 1
                ? (1...34).map { "QUEUE-DETAIL-\($0)" }.joined(separator:"\n")
                : "QUEUED-DETAIL-NOT-SHOWN"
            return IslandApprovalQueue.Request(
                id:UUID(),agent:n.isMultiple(of:2) ? .codex : .claudeCode,
                project:n == 10 ? #"{"Authorization":"Bearer qa-queue-metadata"}"# : "Queue fixture \(n)",
                tool:"QueueTool\(n)",
                received:Date(timeIntervalSince1970:Double(n)),
                details:.command(text,directory:"/example/approval-queue")
            )
        }
        return IslandApprovalQueue(requests)
    }()
    #endif
    init(model: DashboardModel) { self.model = model }

    func start() {
        model.islandPreferencesChanged = { [weak self] in self?.configure() }
        model.islandIntegration.changed = { [weak self] in self?.configure() }
        keys.action = { [weak self] id in self?.key(id) }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeAppChanged(_:)),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
        questionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            if self?.handleQuestionKey(event) == true { return nil }
            return event
        }
        configure()
    }

    isolated deinit {
        if let questionKeyMonitor { NSEvent.removeMonitor(questionKeyMonitor) }
    }

    private func configure() {
        let p = model.islandPreferences
        if !p.enabled || !p.sound || p.volume <= 0 { tones.stop() }
        let next = p.enabled && !model.changingPrivacy && !model.clearingIndex ? model.store : nil
        let integration = model.islandIntegration
        integration.configure(hostPath:model.projectPathHome,active:next != nil)
        let scopes = integration.connections.scopes(registrations:integration.registrations)
        if next !== store || observedConnections != scopes {
            pendingBannerJump = nil
            observing?.cancel()
            if next !== store {
                usageTask?.cancel(); usageTask = nil; usage = nil
                expiry?.cancel(); hoverTask?.cancel(); hoverID = nil; expanded = nil
                cancelJump()
                clearJumpConfirmation()
                monitor = IslandMonitor(); store = next; jump.forgetAll()
            }
            for (key,scope) in observedConnections where scopes[key] != scope { jump.forget(key) }
            observedConnections = scopes
            if let next {
                observing = Task { [weak self] in
                    do {
                        for try await snapshot in next.islandUpdates(including:Set(scopes.keys)) {
                            guard let self, !Task.isCancelled, self.store === next, self.observedConnections == scopes else { return }
                            let hadSnapshot = self.monitor.seeded
                            let prior = Set(self.monitor.live.map(\.id))
                            let isEvent = self.monitor.ingest(snapshot)
                            #if AGENTDASH_SYNTHETIC_ONLY
                            if !self.reportedInitialSnapshot, ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_METRICS"] == "1" {
                                self.reportedInitialSnapshot = true
                                FileHandle.standardOutput.write(Data("synthetic-island: observer ready (live count: \(self.monitor.live.count))\n".utf8))
                            }
                            #endif
                            if isEvent, let event = self.monitor.banner {
                                self.announce(event)
                            } else if hadSnapshot, let started = self.monitor.live.first(where: { !prior.contains($0.id) }) {
                                self.play(.started, for:started.id)
                            }
                            self.soundNewNotices()
                            self.render()
                        }
                    } catch {
                        guard let self, !Task.isCancelled else { return }
                        self.monitor = IslandMonitor(); self.render()
                    }
                }
            }
        }
        if monitor.useConnections(integration.connections, registrations:integration.registrations,
                                  exclusions:model.sessionExclusions,home:model.projectPathHome),
           let event = monitor.banner {
            announce(event)
        }
        soundNewNotices()
        if !p.enabled { expanded = nil; keyboardOrigin = nil; hoverTask?.cancel(); expiry?.cancel() }
        keys.toggle(1, key: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), enable: p.enabled && p.shortcut)
        // A collapsed request stays pending. Refreshing the same head does
        // not reopen it; if it later returns to the head, its sound stays used.
        let approval = next == nil ? nil : integration.qualificationApprovals.first
        if approvalSource != approval {
            approvalSource = approval
            if let responseEditor { finishResponseText(on:responseEditor.screen) }
            questionKeyboardWindow = nil
            questionInputUnavailable = false
            planInputUnavailable = false
            writeDenialInputUnavailable = false
            fullPlanReview = nil
            questionDraft = approval == nil ? Self.qaQuestion : approval?.questionDraft
            currentPlan = approval?.plan
        }
        let arrival = approval?.id != lastPresentedQualification
        lastPresentedQualification = approval?.id
        if codexNoticeOpenedPanel && approval == nil {
            close()
            return
        }
        if arrival, let approval {
            let shouldSound = approvalSounds.recordPresentation(approval.id,expires:approval.expires)
            guard let screen = screens.first else { render(); return }
            if shouldSound, p.sound, p.volume > 0,
               p.suppressFrontmostSound == false || !isRequestTerminalFrontmost(approval) {
                let tone: IslandSoundEvent = approval.isQuestion ? .question : approval.isPlan ? .planReady : .approval
                tones.play(tone,prefs:p,imported:model.islandSounds.pack?.audio(for:tone))
            }
            if !approval.isCodexShellNotice || expanded == nil {
                open(Self.number(screen), codexNotice:approval.isCodexShellNotice)
            } else {
                render()
            }
            return
        }
        render()
    }

    private func syncUsage() {
        guard model.islandPreferences.enabled, let store,
              expanded != nil || (monitor.mode != .idle && model.islandPreferences.readout != .count) else {
            usageTask?.cancel(); usageTask = nil; usage = nil; return
        }
        if usageTask != nil { return }
        usageTask = Task { [weak self] in
            await UsageRefresh.follow(store.menuUsageChanges(), refresh: { [weak self] in
                guard let self, self.store === store, !Task.isCancelled else { return nil }
                let base = self.usage?.chart
                let now = UsageRefresh.now
                let result = try? await Task.detached(priority: .utility) {
                    try store.menuUsage(now: now, timeZone: .current, reusing: base)
                }.value
                guard !Task.isCancelled, self.store === store else { return nil }
                self.usage = result
                return result?.nextChangeAt
            }, unavailable: { [weak self] in self?.usage = nil })
        }
    }
    private func isRequestTerminalFrontmost(_ request: IslandPermissionQualification.Request) -> Bool {
        let bridge = model.islandIntegration
        // A reused session ID cannot identify the terminal that issued an approval.
        guard bridge.state == .connected, bridge.enabledAgents.contains(request.session.agent),
              let source = request.sourceProcess, IslandJumpService.isSameProcess(source),
              let terminal = bridge.connections.waitingTerminal(for:request.session,source:source,
                                                                issued:request.issued,now:.now) else { return false }
        return IslandJumpService.isFrontmost(terminal)
    }

    private func announce(_ event: IslandCard) {
        pendingBannerJump = nil
        clearJumpConfirmation()
        play(event.status == .failed ? .failed : .done, for:event.id)
        remaining = .seconds(6); scheduleExpiry()
    }

    /// One approval tone per new Connected permission notice (EXP-I1). The CLI
    /// keeps its own prompt; a notice replayed at launch or later is silent.
    private func soundNewNotices() {
        let date = Date(), now = Int64(date.timeIntervalSince1970 * 1000)
        let current = Set(monitor.needsYou.map(Self.noticeKey))
        soundedNotices = soundedNotices.filter { current.contains($0.key) || date.timeIntervalSince($0.value) < 120 }
        let fresh = monitor.needsYou.filter { card in
            soundedNotices[Self.noticeKey(card)] == nil && card.activity.map { now - $0 <= 15_000 } == true
        }
        for key in current where soundedNotices[key] == nil { soundedNotices[key] = date }
        if let card = fresh.first { play(.approval, for:card.id) }
    }
    private static func noticeKey(_ card: IslandCard) -> String {
        card.id.agent.rawValue + "/" + card.id.nativeID + "@" + String(card.activity ?? 0)
    }

    private func play(_ event: IslandSoundEvent, for id: SessionKey) {
        let bridge = model.islandIntegration
        if model.islandPreferences.suppressFrontmostSound != false, bridge.enabledAgents.contains(id.agent),
           let terminal = bridge.connections.terminal(for:id,now:.now),
           IslandJumpService.isFrontmost(terminal) { return }
        tones.play(event,prefs:model.islandPreferences,imported:model.islandSounds.pack?.audio(for:event))
    }

    @objc private func screensChanged() { render() }
    @objc private func activeAppChanged(_ notification: Notification) {
        // The notice may arrive before the foreground snapshot.
        let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if responseEditor != nil, activated?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            close()
            return
        }
        guard let keyboardOrigin else { return }
        guard permitsJumpForeground(activated,reportedByNotification:true) else { close(); return }
        if !sawJumpTargetNotice && activated?.processIdentifier != keyboardOrigin {
            sawJumpTargetNotice = true
            IslandJumpService.trace("keyboard Jump foreground handoff")
            render()
        }
    }

    private func permitsJumpForeground(_ app: NSRunningApplication?, reportedByNotification: Bool = false) -> Bool {
        guard let keyboardOrigin else { return true }
        // A target notice can precede the frontmost snapshot, which then
        // still reads as the origin. Once the target has actually appeared
        // in a snapshot, either source can report a switch back and cancel.
        if app?.processIdentifier == keyboardOrigin {
            return !sawJumpTargetFrontmost && (!reportedByNotification || !sawJumpTargetNotice)
        }
        guard let expectedJumpForeground,
              IslandJumpService.matches(app,bundleID:expectedJumpForeground.bundleID,
                                        process:expectedJumpForeground.process) else { return false }
        if !reportedByNotification && !sawJumpTargetFrontmost {
            sawJumpTargetFrontmost = true
            // The snapshot can also precede the notice. Disable the
            // origin's keyboard shortcuts as soon as either source changes.
            setPanelKeyboard(false)
        }
        return true
    }
    private var screens: [NSScreen] {
        let all = NSScreen.screens
        switch model.islandPreferences.displays {
        case .main: return Array(all.prefix(1))
        case .builtIn: return all.filter { CGDisplayIsBuiltin(Self.number($0)) != 0 }
        case .external: return all.filter { CGDisplayIsBuiltin(Self.number($0)) == 0 }
        case .all: return all
        }
    }
    static func number(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    private var liveQualificationQueue: IslandApprovalQueue? {
        guard let queue = model.islandIntegration.qualificationQueue,
              queue.oldest.summary.id == approvalSource?.id else { return nil }
        return queue
    }

    private func render() {
        let active = model.islandPreferences.enabled ? screens : []
        let ids = Set(active.map(Self.number))
        if let pending = pendingBannerJump, !ids.contains(pending.screen) { pendingBannerJump = nil }
        if let receipt = jumpConfirmation, !ids.contains(receipt.screen) { clearJumpConfirmation() }
        let receiptScreen = jumpConfirmation?.screen
        if let expanded, !ids.contains(expanded) { self.expanded = nil; keyboardOrigin = nil }
        if qualificationPresentation?.screen != expanded { qualificationPresentation = nil }
        if let intent = jumpIntent, !isCurrent(intent) { cancelJump() }
        let hasActivity = monitor.mode != .idle || liveQualificationQueue != nil
        for id in Array(panels.keys) where !ids.contains(id) || (!hasActivity && expanded != id && receiptScreen != id) {
            removePanel(id)
        }
        for screen in active where hasActivity || expanded == Self.number(screen) || receiptScreen == Self.number(screen) {
            position(screen)
        }
        outsideClicks.observe(expanded.flatMap { panels[$0] }) { [weak self] in self?.close() }
        refreshPanelKeyboard()
        syncUsage()
        syncDecisionArming()
        // A panel that shrinks or moves away from a still pointer receives no
        // exit event. Treat the pointer as gone so a result banner can expire.
        if let id = hoverID, !(panels[id].map { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) } ?? false) {
            hoverID = nil; hoverTask?.cancel(); hoverTask = nil
            if monitor.banner != nil && expiryAt == nil { scheduleExpiry() }
        }
    }

    private func refreshPanelKeyboard() {
        // Merely hovering (or clicking the island to inspect it) must not
        // reinterpret panel shortcuts typed into the foreground terminal.
        guard responseEditor == nil else { setPanelKeyboard(false); return }
        setPanelKeyboard(expanded != nil && keyboardOrigin != nil && !leftKeyboardOrigin && !handingOffKeyboard &&
                         keyboardOrigin == NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    private func setPanelKeyboard(_ enabled: Bool) {
        keys.toggle(2,key:UInt32(kVK_Escape),modifiers:0,enable:enabled)
        keys.toggle(3,key:UInt32(kVK_ANSI_D),modifiers:UInt32(cmdKey),enable:enabled)
        keys.toggle(IslandHotKeys.muteID,key:UInt32(kVK_ANSI_M),modifiers:UInt32(shiftKey | cmdKey),enable:enabled)
        let waiting = enabled && model.islandPreferences.shortcut
            ? expanded.flatMap { waitingJumpIntent(on:$0) } : nil
        if armedWaitingJump != waiting {
            // A release from the old head must not act on a different row.
            let keepUntilRelease = waiting != nil && keys.cancelHeldWaitingJump()
            if !keepUntilRelease {
                keys.toggle(IslandHotKeys.waitingJumpID,key:UInt32(kVK_ANSI_J),modifiers:UInt32(shiftKey | cmdKey),enable:false)
            }
            armedWaitingJump = waiting
        }
        keys.toggle(IslandHotKeys.waitingJumpID,key:UInt32(kVK_ANSI_J),modifiers:UInt32(shiftKey | cmdKey),enable:waiting != nil)
    }

    @discardableResult private func removePanel(_ id: UInt32) -> Bool {
        if responseEditor?.screen == id { finishResponseText(on:id) }
        guard let old = panels.removeValue(forKey: id) else { return false }
        (old.contentView as? TrackedIslandView)?.pointer = nil
        let hovered = hoverID == id
        if hovered {
            hoverID = nil; hoverTask?.cancel(); hoverTask = nil
            if monitor.banner != nil { scheduleExpiry() }
        }
        old.orderOut(nil)
        return hovered
    }

    private func position(_ screen: NSScreen) {
        let id = Self.number(screen), open = expanded == id
        let left = screen.auxiliaryTopLeftArea, right = screen.auxiliaryTopRightArea
        let notch = left.flatMap { l in right.map { r in (l.maxX, r.minX) } }
        let gap = notch.map { max(0,$0.1-$0.0) } ?? 0
        let center = notch.map { ($0.0+$0.1)/2 } ?? screen.frame.midX
        let ear: CGFloat = model.islandPreferences.compactEars ? 36 : 112
        let top = max(24,screen.safeAreaInsets.top)
        let receipt = !open && jumpConfirmation?.screen == id ? jumpConfirmation?.value : nil
        let liveQueue = liveQualificationQueue
        let banner = monitor.banner != nil && !open && receipt == nil && liveQueue == nil
        let qaLimit: CGSize?
        let planPreview: IslandPlan?
        let approvalPreview: IslandApprovalDetails?
        let approvalQueue: IslandApprovalQueue?
        let showsQuestion: Bool
        #if AGENTDASH_SYNTHETIC_ONLY
        qaLimit = open ? Self.qaMonitorLimit : nil
        let approval = model.islandIntegration.qualificationApprovals.first
        showsQuestion = open && questionDraft != nil
        if open && !showsQuestion {
            planPreview = approval == nil ? Self.qaPlan : currentPlan
        } else {
            planPreview = nil
        }
        let showApproval = open && planPreview == nil && !showsQuestion
        approvalQueue = open ? liveQueue ?? (showApproval && approval == nil ? Self.qaApprovalQueue : nil) : nil
        if showApproval && (approval?.isWriteFixture == true || approval?.isRespondWrite == true) {
            approvalPreview = liveQueue?.oldest.details ?? .unavailable
        } else {
            approvalPreview = showApproval ? (approvalQueue?.oldest.details ?? Self.qaApproval) : nil
        }
        #else
        qaLimit = nil
        planPreview = open ? currentPlan : nil
        approvalQueue = open ? liveQueue : nil
        showsQuestion = open && questionDraft != nil
        approvalPreview = showsQuestion || planPreview != nil ? nil : approvalQueue?.oldest.details
        #endif
        let available = min(IslandFit.heightLimit(display:screen.frame,visible:screen.visibleFrame),qaLimit?.height ?? .infinity)
        let monitorWidth = min(planPreview == nil ? 660 : 700,qaLimit?.width ?? .infinity)
        let compact = IslandMonitorLayout.prefersCompact(displayHeight:screen.frame.height,heightBelowEars:available-top)
        let openHeight: CGFloat
        if approvalSource?.isCodexShellNotice == true {
            openHeight = top + 92
        } else {
            openHeight = planPreview == nil && approvalPreview == nil && !showsQuestion
                ? top+IslandMonitorLayout.height(cardCount:max(monitor.live.count,jumpChoices.count),compact:compact)
                : 460
        }
        let ideal = CGSize(width: open ? monitorWidth : receipt != nil ? 380 : banner ? 600 : 2*ear+gap,
                           height: open ? min(available,openHeight)
                                        : receipt != nil ? top+30 : banner ? top+124 : top)
        let fit = IslandFit(display: screen.frame, visible: screen.visibleFrame, center: center, desired: ideal)
        if let responseEditor, responseEditor.screen == id {
            let height = fit.frame.height-top
            let fits = switch responseEditor {
            case .question: IslandQuestionPreview.fitsChoices(height:height)
            case .planFeedback: IslandPlanPreview.fitsPlan(height:height,hasActions:true)
            case .writeDenial: IslandSurface.canEditWriteDenial(height:height,hasQueue:approvalQueue != nil)
            }
            if !fits { finishResponseText(on:id) }
        }
        // AppKit selects the eligible Space independently for each display.
        // A waiting request is Needs you: it stays visible in full screen (ISL-86).
        let allowFullScreen = open || liveQualificationQueue != nil || !monitor.needsYou.isEmpty
            || model.islandPreferences.hideCollapsedInFullScreen != true
        let mode: NSWindow.CollectionBehavior = allowFullScreen ? .fullScreenAuxiliary : .fullScreenPrimary
        let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, mode]
        let qualification = bindQualification(on:id,reusingPanel:panels[id]?.collectionBehavior == behavior)
        let surface = IslandSurface(controller:self,screenID:id,gap:gap,top:top,
                                    compact:compact,open:open,banner:banner,confirmation:receipt,
                                    planPreview:planPreview,approvalPreview:approvalPreview,
                                    approvalQueue:approvalQueue,pendingQualificationCount:approvalSource?.isCodexShellNotice == true
                                        ? 0 : liveQueue.map { $0.waitingCount + 1 } ?? 0,
                                    codexReminder:approvalSource?.isCodexShellNotice == true,
                                    qualificationPresentation:qualification)
        let panel: OverlayPanel
        var replacedHoveredPanel = false
        if let old = panels[id], old.collectionBehavior == behavior {
            panel = old
            if let host = old.contentView as? TrackedIslandView { host.rootView = surface }
        } else {
            // Changing the flags of an ordered window does not always
            // remove it from the Space it already joined.
            replacedHoveredPanel = removePanel(id)
            let localFrame = fit.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
            panel = OverlayPanel(contentRect: localFrame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: true, screen: screen)
            panel.collectionBehavior = behavior
            panel.identifier = .init("island.panel"); panel.setAccessibilityIdentifier("island.panel")
            panel.title = String(localized: "Island"); panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
            // Enabling floating behavior resets the level below the menu bar.
            panel.level = .statusBar
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.becomesKeyOnlyIfNeeded = true; panel.isMovable = false
            let host = TrackedIslandView(rootView: surface)
            host.sizingOptions = []; host.pointer = { [weak self] inside in self?.pointer(inside, id: id) }
            panel.contentView = host; panels[id] = panel
        }
        // Best-effort macOS window sharing setting, not proof of a recorder's behavior.
        panel.sharingType = model.islandPreferences.allowCapture ? .readOnly : .none
        let clickThrough = receipt != nil
        if panel.ignoresMouseEvents != clickThrough { panel.ignoresMouseEvents = clickThrough }
        panel.place(fit,on:screen)
        if !panel.isVisible { panel.orderFrontRegardless() }
        if replacedHoveredPanel && open && panel.isOnActiveSpace && NSMouseInRect(NSEvent.mouseLocation,panel.frame,false) {
            // An expanded replacement can receive mouse exit without a new
            // arrival when its tracking area is created under the pointer.
            hoverID = id
            if let deadline = expiryAt {
                remaining = max(.zero, ContinuousClock.now.duration(to:deadline)); expiryAt = nil; expiry?.cancel()
            }
        }
    }
    func open(_ id: UInt32, keyboard: Bool = false, codexNotice: Bool = false) {
        codexNoticeOpenedPanel = codexNotice
        if let responseEditor { finishResponseText(on:responseEditor.screen) }
        questionInputUnavailable = false
        planInputUnavailable = false
        writeDenialInputUnavailable = false
        fullPlanReview = nil
        jumpUnavailable = false
        questionKeyboardWindow = keyboard && questionDraft != nil && NSApp.keyWindow?.accessibilityIdentifier() == "dashboardWindow"
            ? NSApp.keyWindow : nil
        pendingBannerJump = nil
        clearJumpConfirmation()
        hoverTask?.cancel()
        if expanded != id { cancelJump() }
        sawJumpTargetNotice = false; sawJumpTargetFrontmost = false
        keyboardOrigin = keyboard ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
        expanded = id; render()
    }
    func close() {
        codexNoticeOpenedPanel = false
        jumpUnavailable = false
        qualificationPresentation = nil
        fullPlanReview = nil
        if let responseEditor { finishResponseText(on:responseEditor.screen) }
        questionKeyboardWindow = nil
        pendingBannerJump = nil
        hoverTask?.cancel(); cancelJump(); expanded = nil; keyboardOrigin = nil; render()
    }
    func dashboard(_ id: SessionKey? = nil) {
        if let id { model.openProjectSession(id) }
        close(); model.openIslandDashboard?()
    }
    func settings() { close(); model.openIslandSettings?() }
    func toggleSound() { model.updateIsland { $0.sound.toggle() } }

    private func bindQualification(on screen: UInt32, reusingPanel: Bool) -> IslandQualificationPresentation? {
        guard expanded == screen else { return nil }
        guard let request = model.islandIntegration.qualificationApprovals.first else {
            qualificationPresentation = nil; return nil
        }
        if reusingPanel, let current = qualificationPresentation, current.screen == screen, current.request == request {
            return current
        }
        let next = IslandQualificationPresentation(request:request,screen:screen)
        qualificationPresentation = next
        return next
    }

    private func isCurrentQualification(_ presented: IslandQualificationPresentation) -> Bool {
        guard qualificationPresentation == presented, expanded == presented.screen,
              model.islandPreferences.enabled, !model.changingPrivacy, !model.clearingIndex,
              model.islandIntegration.qualificationApprovals.first == presented.request,
              presented.request.expires > .now,
              let panel = panels[presented.screen], panel.isVisible, panel.isOnActiveSpace
        else { return false }
        return true
    }

    /// What the visible decision controls belong to. A control that replaces
    /// another in the same place is a separate surface.
    private func decisionSurface() -> IslandDecisionGate.Surface? {
        guard let presented = qualificationPresentation else { return nil }
        let stage: IslandDecisionGate.Surface.Stage =
            presented.request.isPlan && fullPlanReview == presented ? .fullPlan
            : presented.request.isQuestion && questionDraft?.ready == true ? .preparedAnswers
            : .request
        return .init(presentation:presented.epoch,stage:stage,controlsShown:decisionControlsShown(presented))
    }

    private func decisionControlsShown(_ presented: IslandQualificationPresentation) -> Bool {
        guard let panel = panels[presented.screen], let screen = panel.screen else { return false }
        let height = panel.frame.height-max(24,screen.safeAreaInsets.top)
        if presented.request.isPlan {
            return currentPlan?.blocks.isEmpty == false && IslandPlanPreview.fitsPlan(height:height,hasActions:true)
        }
        if presented.request.isQuestion { return IslandQuestionPreview.fitsChoices(height:height) }
        if presented.request.isRespondWrite {
            return liveQualificationQueue.map { IslandSurface.canReviewWrite(height:height,queue:$0) } ?? false
        }
        return true
    }

    private func syncDecisionArming() {
        let surface = decisionSurface()
        let delay = IslandDecisionGate.delay(doubleClickInterval:NSEvent.doubleClickInterval)
        guard decisionGate.present(surface,at:ProcessInfo.processInfo.systemUptime,delay:delay) else { return }
        decisionArmingTask?.cancel()
        armingDecision = surface
        guard let surface else { return }
        decisionArmingTask = Task { [weak self] in
            // Uptime, like the gate, does not advance while the Mac sleeps.
            try? await Task.sleep(for:.seconds(delay),clock:.suspending)
            guard let self, !Task.isCancelled, self.armingDecision == surface else { return }
            self.armingDecision = nil
        }
    }

    func isArmingDecision(_ presented: IslandQualificationPresentation) -> Bool {
        armingDecision?.presentation == presented.epoch
    }

    /// When the input that triggered the current action began: the press for a
    /// click in this panel, the event itself for a key or a menu item, and now
    /// for an action without a recent event (for example an accessibility press).
    private func decisionInputBegan(on screen: UInt32) -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        let panel = panels[screen]
        if let event = NSApp.currentEvent, now - event.timestamp < 2 {
            switch event.type {
            case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
                if let panel, event.window === panel { return panel.lastPrimaryPress ?? event.timestamp }
                return event.timestamp
            case .keyDown, .keyUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
                return event.timestamp
            default: break
            }
        }
        // A control may run its action after the event has been handled:
        // a release in this panel just now still dates the input from its press.
        if let panel, let release = panel.lastPrimaryRelease, let press = panel.lastPrimaryPress,
           press <= release, now - release < 0.5 {
            return press
        }
        return now
    }

    /// Only input that began after the presented controls finished arming may
    /// decide. A surface that changed without being recorded re-arms instead.
    private func acceptsDecisionInput(for presented: IslandQualificationPresentation) -> Bool {
        guard let surface = decisionSurface(), surface.presentation == presented.epoch else { return false }
        if decisionGate.surface != surface { syncDecisionArming(); return false }
        return decisionGate.accepts(surface,inputBegan:decisionInputBegan(on:presented.screen))
    }

    func answerQualification(_ presented: IslandQualificationPresentation, _ choice: IslandPermissionQualification.Choice) {
        guard isCurrentQualification(presented) else { return }
        if case .denyWithReason = choice { return } // Only the current editor may submit a reason.
        // Returning a request to the terminal is never delayed; every answer is.
        if case .release = choice {} else if !acceptsDecisionInput(for:presented) { return }
        if presented.request.isRespondWrite, responseEditor != nil { return }
        if presented.request.isRespondWrite, case .allowOnce = choice {
            guard presented.request.canAllowOnce, let queue = liveQualificationQueue,
                  let panel = panels[presented.screen], let screen = panel.screen,
                  IslandSurface.canReviewWrite(height:panel.frame.height-max(24,screen.safeAreaInsets.top),queue:queue)
            else { return }
        }
        model.islandIntegration.answerQualification(presented.request,choice)
    }

    func writeDenialEditor(for presented: IslandQualificationPresentation) -> IslandWriteDenialEditor? {
        guard case .writeDenial(let editor) = responseEditor, editor.presentation == presented else { return nil }
        return editor
    }

    private func canEditWriteDenial(_ presented: IslandQualificationPresentation) -> Bool {
        guard presented.request.isRespondWrite, isCurrentQualification(presented), liveQualificationQueue != nil,
              model.islandIntegration.qualificationInFlight == nil, NSApp.modalWindow == nil,
              let panel = panels[presented.screen], let screen = panel.screen else { return false }
        return IslandSurface.canEditWriteDenial(height:panel.frame.height-max(24,screen.safeAreaInsets.top),hasQueue:true)
    }

    func beginWriteDenial(_ presented: IslandQualificationPresentation) {
        guard canEditWriteDenial(presented) else { return }
        beginResponseText(.writeDenial(.init(presentation:presented)))
    }

    func cancelWriteDenial(_ editor: IslandWriteDenialEditor) {
        guard responseEditor == .writeDenial(editor) else { return }
        finishResponseText(on:editor.presentation.screen)
    }

    func sendWriteDenial(_ editor: IslandWriteDenialEditor, text: String) {
        let presented = editor.presentation
        guard responseEditor == .writeDenial(editor), canEditWriteDenial(presented),
              presented.request.acceptsWriteDenialReason(text),
              let panel = panels[presented.screen], panel.isKeyWindow,
              (panel.firstResponder as? NSTextView)?.hasMarkedText() != true,
              acceptsDecisionInput(for:presented)
        else { return }
        model.islandIntegration.answerQualification(presented.request,.denyWithReason(text))
        finishResponseText(on:presented.screen)
    }

    func isCurrentQuestionView(_ presented: IslandQualificationPresentation?) -> Bool {
        guard let presented else { return approvalSource == nil && Self.qaQuestion != nil }
        return presented.request.isQuestion && approvalSource == presented.request && isCurrentQualification(presented)
    }

    func sendQuestion(_ presented: IslandQualificationPresentation, draft: IslandQuestionDraft) {
        guard isCurrentQuestionView(presented), responseEditor == nil, questionDraft == draft,
              let panel = panels[presented.screen], let screen = panel.screen,
              IslandQuestionPreview.fitsChoices(height:panel.frame.height-max(24,screen.safeAreaInsets.top)),
              IslandPermissionQualification.canSend(draft,for:presented.request) else { return }
        answerQualification(presented,.answerQuestion(draft))
    }

    func releaseQuestion(_ presented: IslandQualificationPresentation) {
        guard isCurrentQuestionView(presented) else { return }
        answerQualification(presented,.release)
        close()
    }

    func isEditingPlanFeedback(_ presented: IslandQualificationPresentation) -> Bool {
        responseEditor == .planFeedback(presented)
    }

    private func isCurrentPlanView(_ presented: IslandQualificationPresentation) -> Bool {
        presented.request.isPlan && isCurrentQualification(presented)
    }

    private func canReadPlan(_ presented: IslandQualificationPresentation) -> Bool {
        guard isCurrentPlanView(presented), currentPlan?.blocks.isEmpty == false,
              let panel = panels[presented.screen], let screen = panel.screen else { return false }
        return IslandPlanPreview.fitsPlan(height:panel.frame.height-max(24,screen.safeAreaInsets.top),hasActions:true)
    }

    func showFullPlanReview(_ presented: IslandQualificationPresentation) {
        guard presented.request.protectedPlanSource != nil, canReadPlan(presented), responseEditor == nil else { return }
        fullPlanReview = presented
        syncDecisionArming()
    }

    func showFormattedPlanReview(_ presented: IslandQualificationPresentation) {
        if fullPlanReview == presented { fullPlanReview = nil }
        syncDecisionArming()
    }

    func approvePlan(_ presented: IslandQualificationPresentation, mode: IslandPermissionQualification.PlanApprovalMode) {
        guard canReadPlan(presented), responseEditor == nil, mode == .manual || presented.request.isPlanFixture,
              !presented.request.isRespondPlan || fullPlanReview == presented else { return }
        answerQualification(presented,.approvePlan(mode))
    }

    func releasePlan(_ presented: IslandQualificationPresentation) {
        guard isCurrentPlanView(presented) else { return }
        answerQualification(presented,.release)
        close()
    }

    func beginPlanFeedback(_ presented: IslandQualificationPresentation) {
        guard canReadPlan(presented) else { return }
        beginResponseText(.planFeedback(presented))
    }

    func cancelPlanFeedback(_ presented: IslandQualificationPresentation) {
        guard isEditingPlanFeedback(presented) else { return }
        finishResponseText(on:presented.screen)
    }

    func sendPlanFeedback(_ presented: IslandQualificationPresentation, text: String) {
        guard canReadPlan(presented), isEditingPlanFeedback(presented),
              presented.request.acceptsFeedback(text),
              let panel = panels[presented.screen], panel.isKeyWindow,
              (panel.firstResponder as? NSTextView)?.hasMarkedText() != true
        else { return }
        answerQualification(presented,.planFeedback(text))
        finishResponseText(on:presented.screen)
    }

    func beginQuestionText(on id: UInt32) {
        guard questionDraft?.ready == false else { return }
        beginResponseText(.question(id))
    }

    private func beginResponseText(_ editor: ResponseEditor) {
        let id = editor.screen
        guard responseEditor == nil, expanded == id, NSApp.modalWindow == nil,
              let panel = panels[id], panel.isVisible, panel.isOnActiveSpace else { return }
        let origin = NSApp.isActive ? NSApp.keyWindow : nil
        switch editor {
        case .question:
            questionInputUnavailable = false
        case .planFeedback(let request):
            if request.request.isPlanFixture, origin?.accessibilityIdentifier() != "dashboardWindow" { return }
            planInputUnavailable = false
        case .writeDenial:
            writeDenialInputUnavailable = false
        }
        hoverTask?.cancel()
        responsePriorWindow = origin
        responseEditor = editor
        refreshPanelKeyboard()
        // The non-activating panel takes key focus only for this explicit
        // action. Another app can remain the foreground application.
        panel.editingResponseText = true
        panel.makeKey()
        if !panel.isKeyWindow {
            finishResponseText(on:id)
            switch editor {
            case .question: questionInputUnavailable = true
            case .planFeedback: planInputUnavailable = true
            case .writeDenial: writeDenialInputUnavailable = true
            }
        } else if case .writeDenial = editor {
            NotificationCenter.default.addObserver(self,selector:#selector(writeDenialLostFocus(_:)),
                                                   name:NSWindow.didResignKeyNotification,object:panel)
        }
    }

    @objc private func writeDenialLostFocus(_ notification: Notification) {
        guard case .writeDenial(let editor) = responseEditor,
              let window = notification.object as? NSWindow, window === panels[editor.presentation.screen]
        else { return }
        finishResponseText(on:editor.presentation.screen,restoreFocus:false)
    }

    func finishQuestionText(on id: UInt32) {
        if questionEditor == id { finishResponseText(on:id) }
    }

    private func finishResponseText(on id: UInt32, restoreFocus: Bool = true) {
        guard let editor = responseEditor, editor.screen == id else { return }
        responseEditor = nil
        let origin = responsePriorWindow
        responsePriorWindow = nil
        if case .writeDenial = editor {
            NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:panels[id])
        }
        if let panel = panels[id] {
            _ = panel.makeFirstResponder(nil)
            let wasKey = panel.isKeyWindow
            panel.editingResponseText = false
            if wasKey {
                panel.resignKey()
                if restoreFocus, NSApp.isActive, origin?.isVisible == true, origin?.isOnActiveSpace == true {
                    origin?.makeKey()
                }
            }
        }
        refreshPanelKeyboard()
    }

    func acceptsQuestionOther(_ text: String) -> Bool {
        guard let draft = questionDraft else { return false }
        return approvalSource?.acceptsOther(text,at:draft.step) ?? IslandQuestionDraft.acceptsOther(text)
    }

    func saveQuestionOther(_ text: String, on id: UInt32) {
        guard questionEditor == id, acceptsQuestionOther(text), let panel = panels[id], panel.isKeyWindow,
              (panel.firstResponder as? NSTextView)?.hasMarkedText() != true,
              questionDraft?.saveOther(text) == true else { return }
        finishQuestionText(on:id)
    }

    func chooseQuestionOption(_ index: Int) { if responseEditor == nil { questionDraft?.choose(index) } }
    func removeQuestionOther() { if responseEditor == nil { questionDraft?.removeOther() } }
    func advanceQuestion() { if responseEditor == nil { questionDraft?.advance(); syncDecisionArming() } }
    func previousQuestion() { if responseEditor == nil { questionDraft?.previous(); syncDecisionArming() } }

    private func handleQuestionKey(_ event: NSEvent) -> Bool {
        guard let id = expanded, let panel = panels[id], responseEditor == nil,
              questionDraft != nil, let origin = questionKeyboardWindow,
              event.window === origin, NSApp.keyWindow === origin, NSApp.modalWindow == nil,
              NSApp.isActive, panel.isVisible, panel.isOnActiveSpace,
              event.modifierFlags.intersection([.command,.control,.option,.shift,.function]).isEmpty,
              let screen = panel.screen,
              IslandQuestionPreview.fitsChoices(height:panel.frame.height-max(24,screen.safeAreaInsets.top))
        else { return false }
        let codes = [kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_ANSI_5,
                     kVK_ANSI_6,kVK_ANSI_7,kVK_ANSI_8,kVK_ANSI_9]
        // The keyboard preview owns these keys even when there is no
        // matching choice or action. Repeat cannot modify the draft or
        // leak into the Dashboard field that still has key focus.
        if let index = codes.firstIndex(of:Int(event.keyCode)) {
            if !event.isARepeat { chooseQuestionOption(index) }
            return true
        }
        if event.keyCode == UInt16(kVK_Return) {
            if !event.isARepeat { advanceQuestion() }
            return true
        }
        return false
    }

    func bannerJump(on screen: UInt32) -> IslandBannerJump? {
        let bridge = model.islandIntegration
        guard let target = monitor.bannerJump, expanded == nil, jumpConfirmation?.screen != screen,
              model.islandPreferences.enabled,
              screens.contains(where:{ Self.number($0) == screen }), !model.changingPrivacy, !model.clearingIndex,
              bridge.state == .connected, bridge.enabledAgents.contains(target.session.agent),
              observedConnections[target.session] == target.scope,
              bridge.connections.terminal(for:target.session,now:.now) == target.terminal else { return nil }
        return target
    }

    func jumpFromBanner(_ target: IslandBannerJump, on screen: UInt32) {
        guard bannerJump(on:screen) == target, pendingBannerJump?.banner != target.id else { return }
        let nonce = UUID()
        pendingBannerJump = (nonce,target.id,screen); unavailableBannerJump = nil
        Task { [weak self] in
            guard let self else { return }
            defer { if self.pendingBannerJump?.nonce == nonce { self.pendingBannerJump = nil } }
            let current: @MainActor () -> Bool = {
                self.pendingBannerJump?.nonce == nonce && self.panels[screen]?.isVisible == true
                    && self.bannerJump(on:screen) == target
            }
            guard current() else { return }
            let focused = await self.jump.activateBannerTerminal(target.terminal,whileCurrent:current)
            guard current() else { return }
            if focused, let bundle = target.terminal.bundleID {
                self.expiry?.cancel(); self.expiryAt = nil; self.monitor.dismissBanner()
                self.finishJump(to:bundle,on:screen)
            } else {
                self.unavailableBannerJump = target.id
            }
        }
    }

    func openCard(_ card: IslandCard, on screen: UInt32, dashboardOnly: Bool) {
        guard expanded == screen else { return }
        cancelJump()
        guard expanded == screen else { render(); return }
        guard let current = monitor.live.first(where:{ $0.id == card.id }) ?? (monitor.banner?.id == card.id ? monitor.banner : nil) else { return }
        jumpUnavailable = false
        let bridge = model.islandIntegration
        let terminal = bridge.state == .connected && bridge.enabledAgents.contains(current.id.agent)
            ? bridge.connections.terminal(for:current.id,now:.now) : nil
        guard !dashboardOnly, let terminal, let bundle = terminal.bundleID,
              let process = terminal.process, current.terminal == terminal,
              let scope = observedConnections[current.id] else {
            IslandJumpService.trace("no current jump target")
            // An unindexed card has no Dashboard session; ⌘-click on it does nothing.
            if current.indexed { dashboard(current.id) } else if !dashboardOnly { jumpUnavailable = true }
            return
        }
        performJump(makeJumpIntent(session:current.id,bundle:bundle,process:process,terminal:terminal,
                                   scope:scope,screen:screen,waiting:nil))
    }

    private func waitingJumpIntent(on screen: UInt32) -> JumpIntent? {
        let bridge = model.islandIntegration
        let now = Date.now
        guard expanded == screen, let panel = panels[screen], panel.isVisible, panel.isOnActiveSpace,
              bridge.state == .connected, responseEditor == nil, NSApp.modalWindow == nil,
              model.islandPreferences.shortcut,
              let request = bridge.qualificationApprovals.first, approvalSource == request,
              !request.isCodexShellNotice,
              liveQualificationQueue != nil,
              bridge.qualificationInFlight == nil, request.expires > now,
              bridge.enabledAgents.contains(request.session.agent),
              let source = request.sourceProcess, IslandJumpService.isSameProcess(source),
              let terminal = bridge.connections.waitingTerminal(for:request.session,source:source,issued:request.issued,now:now),
              let bundle = terminal.bundleID, let process = terminal.process,
              let scope = observedConnections[request.session],
              monitor.live.contains(where:{ $0.id == request.session && $0.terminal == terminal })
        else { return nil }
        return makeJumpIntent(session:request.session,bundle:bundle,process:process,terminal:terminal,
                              scope:scope,screen:screen,waiting:request)
    }

    private func makeJumpIntent(session: SessionKey, bundle: String, process: IslandProcessIdentity,
                                terminal: IslandTerminalRecord, scope: IslandConnectionScope, screen: UInt32,
                                waiting: IslandPermissionQualification.Request?) -> JumpIntent {
        let hint = IslandJumpHint(session:session,bundleID:bundle,tty:terminal.tty,cwd:terminal.directory,process:process,
                                  iTermSessionGUID:terminal.iTermSessionGUID,ptyGeneration:terminal.ptyGeneration)
        let precise = bundle == IslandJumpTerminal.ghostty.rawValue && jump.offersPreciseGhostty
            && model.islandPreferences.preciseGhosttyJump == true
        return .init(screen:screen,scope:scope,terminal:terminal,hint:hint,precise:precise,waiting:waiting)
    }

    func chooseJump(_ choice: IslandJumpChoice) {
        guard let intent = jumpIntent, jumpChoices.contains(choice), isCurrent(intent) else {
            dismissJumpChoices()
            return
        }
        performJump(intent,choosing:choice)
    }

    func dismissJumpChoices() {
        cancelJump()
        render()
    }

    private func cancelJump() {
        let closeKeyboardPanel = handingOffKeyboard || leftKeyboardOrigin
        jumpTask?.cancel()
        jumpTask = nil; jumpID = nil; jumpIntent = nil; jumpChoices = []; expectedJumpForeground = nil
        if closeKeyboardPanel {
            // Canceling cannot recall an activation already sent. Do not
            // register again against an origin snapshot that may be stale.
            hoverTask?.cancel(); expanded = nil; keyboardOrigin = nil
        }
        sawJumpTargetNotice = false; sawJumpTargetFrontmost = false
    }

    private func prepareJumpForeground(_ target: IslandJumpApp) {
        expectedJumpForeground = target
        // The target may take keyboard input before its activation notice.
        // Release the panel shortcuts while we still own the origin.
        if handingOffKeyboard { setPanelKeyboard(false) }
    }

    private func isCurrent(_ intent: JumpIntent) -> Bool {
        let bridge = model.islandIntegration
        let id = intent.hint.session
        guard expanded == intent.screen, model.islandPreferences.enabled, bridge.state == .connected,
              permitsJumpForeground(NSWorkspace.shared.frontmostApplication),
              observedConnections[id] == intent.scope,
              !intent.precise || model.islandPreferences.preciseGhosttyJump == true else { return false }
        if intent.waiting != nil { return waitingJumpIntent(on:intent.screen) == intent }
        return bridge.connections.terminal(for:id,now:.now) == intent.terminal
            && monitor.live.contains { $0.id == id && $0.terminal == intent.terminal }
    }

    private func performJump(_ intent: JumpIntent, choosing choice: IslandJumpChoice? = nil) {
        cancelJump()
        let id = UUID()
        jumpIntent = intent; jumpID = id
        jumpTask = Task { [weak self] in
            guard let self else { return }
            let current: @MainActor @Sendable () -> Bool = { self.jumpID == id && self.isCurrent(intent) }
            let result = await self.jump.jump(intent.hint,preciseOptIn:intent.precise,choosing:choice,
                                              willChangeForeground:self.prepareJumpForeground,
                                              isCurrent:current)
            guard current(), !Task.isCancelled else {
                if self.jumpID == id { self.cancelJump(); self.render() }
                return
            }
            self.jumpTask = nil
            switch result {
            case .activated: self.finishJump(to:intent.hint.bundleID,on:intent.screen)
            case .focused(let selected): self.finishJump(to:intent.hint.bundleID,on:intent.screen,selected:selected)
            case .unavailable:
                self.cancelJump()
                self.jumpUnavailable = true
                self.render()
            case .choose(let choices):
                self.jumpChoices = choices
                self.render()
            }
        }
    }
    private func clearJumpConfirmation() {
        confirmationExpiry?.cancel(); confirmationExpiry = nil
        jumpConfirmation = nil
    }

    private func finishJump(to bundle: String?, on screen: UInt32, selected: IslandJumpCandidate? = nil) {
        guard let bundle else { close(); return }
        pendingBannerJump = nil
        hoverTask?.cancel(); cancelJump()
        expanded = nil; keyboardOrigin = nil
        // The confirmation is click-through, so a pointer over it must not
        // keep the preceding result banner's timer paused.
        if hoverID == screen {
            hoverID = nil
            if monitor.banner != nil && expiryAt == nil { scheduleExpiry() }
        }
        clearJumpConfirmation()
        let position = selected.flatMap { $0.tab > 0 && $0.split > 0 ? ($0.tab,$0.split) : nil }
        jumpConfirmation = (screen,.init(app:IslandIntegration.terminalName(bundle),position:position))
        confirmationExpiry = Task { [weak self] in
            try? await Task.sleep(for:.seconds(2))
            guard let self, !Task.isCancelled else { return }
            self.confirmationExpiry = nil; self.jumpConfirmation = nil
            self.render()
        }
        render()
    }

    private func key(_ id: UInt32) {
        IslandJumpService.trace("scoped keyboard action \(id)")
        switch id {
        case 1:
            if expanded != nil { close(); return }
            let screen = screens.first { NSMouseInRect(NSEvent.mouseLocation,$0.frame,false) } ?? screens.first
            if let screen { open(Self.number(screen), keyboard:true) }
        case 2,3,IslandHotKeys.muteID,IslandHotKeys.waitingJumpID:
            guard !handingOffKeyboard else { return }
            guard expanded != nil, let owner = keyboardOrigin, !leftKeyboardOrigin,
                  owner == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                close(); return
            }
            if id == IslandHotKeys.muteID { toggleSound() }
            else if id == IslandHotKeys.waitingJumpID {
                guard let target = armedWaitingJump, waitingJumpIntent(on:target.screen) == target else { return }
                performJump(target)
            } else if id == 2 { close() } else { dashboard() }
        default: break
        }
    }
    private func pointer(_ inside: Bool, id: UInt32) {
        guard let panel = panels[id], jumpConfirmation?.screen != id else { return }
        if !inside && hoverID != id { return }
        hoverTask?.cancel(); hoverID = inside ? id : nil
        if responseEditor?.screen == id { return }
        if inside {
            if let deadline = expiryAt {
                remaining = max(.zero, ContinuousClock.now.duration(to:deadline)); expiryAt = nil; expiry?.cancel()
            }
            guard model.islandPreferences.hover, expanded != id,
                  monitor.banner == nil || liveQualificationQueue != nil else { return }
        } else {
            if monitor.banner != nil { scheduleExpiry() }
            guard expanded == id else { return }
        }
        hoverTask = Task { [weak self, weak panel] in
            try? await Task.sleep(for: .milliseconds(inside ? 300 : 400))
            guard let self, let panel, !Task.isCancelled, self.panels[id] === panel,
                  self.model.islandPreferences.enabled else { return }
            if inside {
                guard panel.isOnActiveSpace else { return }
                self.open(id)
            } else {
                self.close()
            }
        }
    }
    private func scheduleExpiry() {
        expiry?.cancel(); expiryAt = nil
        guard hoverID == nil else { return }
        let delay = remaining; expiryAt = .now + delay
        expiry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self,!Task.isCancelled else { return }
            self.expiryAt = nil; self.monitor.dismissBanner(); self.render()
        }
    }
}

@MainActor private final class IslandOutsideClicks {
    private var window: NSWindow?
    private var local: Any?
    private var global: Any?
    private var generation: UInt64 = 0

    func observe(_ expanded: NSWindow?, dismiss: @escaping @MainActor () -> Void) {
        guard window !== expanded else { return }
        stop()
        guard let expanded else { return }
        window = expanded
        let current = generation
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        // Local and global monitors receive disjoint events. Preserve the
        // local click unchanged; the global monitor never consumes input.
        local = NSEvent.addLocalMonitorForEvents(matching:buttons) { [weak self,weak expanded] event in
            if self?.generation == current, let expanded, event.window !== expanded { dismiss() }
            return event
        }
        global = NSEvent.addGlobalMonitorForEvents(matching:buttons) { [weak self] _ in
            // A delayed callback from an older expansion cannot close a new one.
            if self?.generation == current { dismiss() }
        }
    }

    private func stop() {
        generation &+= 1
        if let local { NSEvent.removeMonitor(local); self.local = nil }
        if let global { NSEvent.removeMonitor(global); self.global = nil }
        window = nil
    }

    isolated deinit { stop() }
}

@MainActor private final class IslandHotKeys {
    static let muteID: UInt32 = 4
    static let waitingJumpID: UInt32 = 5
    var action: ((UInt32)->Void)?
    private var handler: EventHandlerRef?
    private var refs: [UInt32:EventHotKeyRef] = [:]
    private var releaseIDs: [UInt32:UInt32] = [:]
    private var pressedReleaseIDs: Set<UInt32> = []
    private var nextReleaseID: UInt32 = 16
    private var cancelledWaitingPress = false

    /// A repeat from the same held chord must not become a fresh press on
    /// a younger waiting row. Keep its registration only while the panel
    /// still has a safe waiting target; consume its release without acting.
    func cancelHeldWaitingJump() -> Bool {
        guard let generation = releaseIDs[Self.waitingJumpID], pressedReleaseIDs.contains(generation) else { return false }
        cancelledWaitingPress = true
        return true
    }
    private static let signature: OSType = 0x4144494c // ADIL
    func toggle(_ id: UInt32, key: UInt32, modifiers: UInt32, enable: Bool) {
        guard enable else {
            if let generation = releaseIDs.removeValue(forKey:id),
               pressedReleaseIDs.remove(generation) != nil, id == Self.waitingJumpID {
                // Leaving the scope unregisters immediately. The next
                // observed release clears the interrupted gesture only.
                cancelledWaitingPress = true
            }
            if let r = refs.removeValue(forKey:id) { UnregisterEventHotKey(r) }
            return
        }
        guard refs[id] == nil else { return }
        if handler == nil {
            let events = [kEventHotKeyPressed,kEventHotKeyReleased].map {
                EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
            }
            let status = events.withUnsafeBufferPointer { types in
                InstallEventHandler(GetApplicationEventTarget(),{ _, event, context in
                    guard let event,let context else { return OSStatus(eventNotHandledErr) }
                    var key = EventHotKeyID()
                    guard GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,
                                            MemoryLayout<EventHotKeyID>.size,nil,&key) == noErr,
                          key.signature == 0x4144494c else { return OSStatus(eventNotHandledErr) }
                    let id = key.id, pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                    MainActor.assumeIsolated {
                        Unmanaged<IslandHotKeys>.fromOpaque(context).takeUnretainedValue().receive(id,pressed:pressed)
                    }
                    return noErr
                },types.count,types.baseAddress,Unmanaged.passUnretained(self).toOpaque(),&handler)
            }
            guard status == noErr else { return }
        }
        var ref: EventHotKeyRef?
        let onRelease = id == Self.muteID || id == Self.waitingJumpID
        let eventID = onRelease ? nextReleaseID : id
        let result = RegisterEventHotKey(key,modifiers,EventHotKeyID(signature:Self.signature,id:eventID),GetApplicationEventTarget(),0,&ref)
        IslandJumpService.trace("keyboard registration \(id) status \(result)")
        if result == noErr, let ref {
            refs[id] = ref
            if onRelease {
                releaseIDs[id] = eventID
                repeat {
                    nextReleaseID = nextReleaseID == UInt32.max ? 16 : nextReleaseID + 1
                } while releaseIDs.values.contains(nextReleaseID)
            }
        }
    }

    private func receive(_ eventID: UInt32, pressed: Bool) {
        if let id = releaseIDs.first(where:{ $0.value == eventID })?.key {
            // A held chord cannot repeat an action or carry a release over
            // to a different registration or waiting request.
            if pressed { pressedReleaseIDs.insert(eventID); return }
            let beganHere = pressedReleaseIDs.remove(eventID) != nil
            if id == Self.waitingJumpID, cancelledWaitingPress {
                cancelledWaitingPress = false
                return
            }
            guard beganHere else { return }
            action?(id)
        } else if eventID < Self.muteID && pressed && refs[eventID] != nil {
            action?(eventID)
        }
    }
}

/// Starting and stopping audio output can block for tens of milliseconds
/// (DEV-172), so tones play on a private serial queue, in the order the Island
/// asks for them. Mutable state is confined to `queue`.
private final class IslandTones: @unchecked Sendable {
    private let queue = DispatchQueue(label:"com.agentdashboard.island.tones",qos:.userInitiated)
    private var playback: (AVAudioEngine,AVAudioPlayerNode)?
    private var importedPlayback: AVAudioPlayer?
    /// Each stop or tone starts a new generation; a delayed cleanup ends only its own.
    private var generation = 0

    func stop() { queue.async { self.halt() } }

    func play(_ event: IslandSoundEvent, prefs: IslandPreferences, imported: Data?) {
        let enabled = switch event {
        case .done: prefs.doneSound
        case .failed: prefs.failedSound
        case .started: prefs.startSound
        case .approval,.question,.planReady: true
        }
        guard prefs.sound,prefs.volume > 0,enabled else { return }
        let notes: [Double] = switch event {
        case .done: [523.25,783.99]
        case .failed: [392,246.94]
        case .started: [440,523.25]
        case .approval: [659.25,523.25]
        case .question: [440,659.25]
        case .planReady: [587.33,783.99]
        }
        let volume = prefs.volume
        queue.async { self.start(notes:notes,volume:volume,imported:imported) }
    }

    private func halt() {
        generation &+= 1
        playback?.0.stop(); playback = nil
        importedPlayback?.stop(); importedPlayback = nil
    }

    private func start(notes: [Double], volume: Double, imported: Data?) {
        halt()
        let current = generation
        if let imported, let player = try? AVAudioPlayer(data:imported) {
            player.volume = Float(min(volume,1))
            if player.play() {
                importedPlayback = player
                #if AGENTDASH_SYNTHETIC_ONLY
                if ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_METRICS"] == "1" {
                    FileHandle.standardOutput.write(Data("synthetic-island: imported sound playing\n".utf8))
                }
                #endif
                queue.asyncAfter(deadline:.now() + .milliseconds(2100)) {
                    guard self.generation == current else { return }
                    self.importedPlayback?.stop(); self.importedPlayback = nil
                }
                return
            }
        }
        let rate = 22_050.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
              let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4410), let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for n in 0..<Int(buffer.frameLength) {
            let t = Double(n)/rate
            let envelope = min(1,t*120) * min(1,(0.2-t)*35)
            let wave = sin(2 * .pi * notes[n<2205 ? 0 : 1] * t) >= 0 ? 1.0 : -1.0
            samples[n] = Float(wave*envelope*0.06*volume)
        }
        // A new engine for each tone follows the current output device.
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        engine.attach(node)
        do {
            try engine.connectNode(node,to:engine.mainMixerNode,format:format)
            try engine.start()
            node.scheduleBuffer(buffer)
            try node.playAudio()
        } catch { engine.stop(); return }
        playback = (engine,node)
        queue.asyncAfter(deadline:.now() + .milliseconds(300)) {
            guard self.generation == current else { return }
            self.playback?.0.stop(); self.playback = nil
        }
    }
}
