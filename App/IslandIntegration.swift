import ADBridgeKit
import ADCore
import ADIsland
import AppKit
import Foundation
import Observation

@MainActor @Observable final class IslandIntegration {
    enum State { case observe, connecting, connected, unavailable }
    struct ConnectedFolder: Equatable, Sendable {
        let url: URL
        fileprivate let generation: Int
    }
    private(set) var state = State.observe
    private(set) var selectionFailed = false
    private(set) var hasSelection = false
    private(set) var statuses: [BridgeAgent:BridgeInstallState] = [:]
    /// Installed by an earlier installer; installing again adds newer callbacks.
    private(set) var updatesAvailable: Set<BridgeAgent> = []
    private(set) var registrations: [AgentKind:UUID] = [:]
    private(set) var connections = IslandConnections()
    private(set) var lastEvent: Date?
    private(set) var installerReport: Date?
    private(set) var rejected = 0
    private(set) var unknownVersion = 0
    private(set) var connectedFolder: ConnectedFolder?
    @ObservationIgnored var changed: (() -> Void)?
    /// `parent`: the bookmark is `~/.agent-dashboard` (granted for the
    /// in-App installer, DEV-161) and the spool is its `island` child.
    private struct Grant: Codable { let bookmark: Data; let identity: BridgeSpoolIdentity; let parent: Bool? }
    private nonisolated static func spool(in root: URL, _ grant: Grant) -> URL {
        grant.parent == true ? root.appendingPathComponent("island",isDirectory:true) : root
    }
    var hostHome: URL? { host }
    @ObservationIgnored private var grant: Grant?
    @ObservationIgnored private var worker: Task<Void,Never>?
    @ObservationIgnored private var generation = 0
    /// Observed so Settings refreshes hook status when the home becomes known.
    private var host: URL?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var shuttingDown = false
    private let preference: String?
    private let timeoutPreference: String?
    private(set) var respondEnabled = false
    private(set) var codexShellEnabled = false
    private(set) var respondReviewTimeout = RespondReviewTimeout.standard
    private(set) var qualificationApprovals: [IslandPermissionQualification.Request] = []
    private(set) var qualificationQueue: IslandApprovalQueue?
    private(set) var qualificationInFlight: UUID?
    @ObservationIgnored private var qualificationChannel: AsyncStream<IslandPermissionQualification.Intent>.Continuation?
    private static var qualifyPermission: Bool {
        #if AGENTDASH_SYNTHETIC_ONLY
        ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_APPROVAL"] == "mailbox"
        #else
        false
        #endif
    }

    var canEnableRespond: Bool { !Self.qualifyPermission && active && state == .connected && !shuttingDown }

    func setRespondEnabled(_ value: Bool) {
        guard respondEnabled != value, !value || canEnableRespond else { return }
        respondEnabled = value
        if value { codexShellEnabled = false }
        restart()
    }

    func setCodexShellEnabled(_ value: Bool) {
        guard codexShellEnabled != value, !value || canEnableRespond else { return }
        codexShellEnabled = value
        if value { respondEnabled = false }
        restart()
    }

    func copyCodexShellCommand() {
        guard codexShellEnabled, canEnableRespond, let folder = connectedFolder else { return }
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers",isDirectory:true)
        if let command = CodexShellLaunch.terminalCommand(helpers:helpers,spool:folder.url) {
            _ = SessionActionFooter.copy(command)
        }
    }

    func setRespondReviewTimeout(_ timeout: RespondReviewTimeout) {
        guard timeout != respondReviewTimeout else { return }
        respondReviewTimeout = timeout
        if let timeoutPreference { UserDefaults.standard.set(timeout.rawValue,forKey:timeoutPreference) }
    }

    enum RespondLaunch { case write, question, plan }

    func copyRespondLaunchCommand(_ selection: RespondLaunch = .write) {
        guard respondEnabled, canEnableRespond, let folder = connectedFolder, let host else { return }
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers",isDirectory:true)
        let command = switch selection {
        case .write: RespondWriteLaunch.terminalCommand(helpers:helpers,spool:folder.url,hostHome:host,
                                                       reviewTimeout:respondReviewTimeout)
        case .question: RespondWriteLaunch.questionCommand(helpers:helpers,spool:folder.url,hostHome:host,
                                                           reviewTimeout:respondReviewTimeout)
        case .plan: RespondWriteLaunch.planCommand(helpers:helpers,spool:folder.url,hostHome:host,
                                                   reviewTimeout:respondReviewTimeout)
        }
        if let command { _ = SessionActionFooter.copy(command) }
    }

    func answerQualification(_ request: IslandPermissionQualification.Request, _ choice: IslandPermissionQualification.Choice) {
        guard active, !shuttingDown, state == .connected, !request.isCodexShellNotice, qualificationApprovals.first == request,
              request.expires > .now, qualificationInFlight == nil,
              let qualificationChannel else { return }
        guard case .enqueued = qualificationChannel.yield(.init(request:request,choice:choice)) else { return }
        qualificationInFlight = request.id
        changed?()
    }

    private func endQualification() {
        qualificationChannel?.finish()
        qualificationChannel = nil
    }

    init(prefix: String?) {
        preference = prefix.map { $0 + "island.spoolGrant" }
        timeoutPreference = prefix.map { $0 + "island.respondReviewSeconds" }
        if let preference, let bytes = UserDefaults.standard.data(forKey:preference) {
            grant = try? JSONDecoder().decode(Grant.self,from:bytes); hasSelection = grant != nil
        }
        if let timeoutPreference, let seconds = UserDefaults.standard.object(forKey:timeoutPreference) as? Int,
           let timeout = RespondReviewTimeout(rawValue:seconds) {
            respondReviewTimeout = timeout
        }
    }
    func configure(hostPath: String?, active: Bool) {
        guard !shuttingDown else { return }
        let host: URL?
        #if AGENTDASH_SYNTHETIC_ONLY
        let environment = ProcessInfo.processInfo.environment
        // Foundation can shorten /private/tmp to the /tmp symlink for an
        // external helper's home. Use a fixed canonical root for that QA run.
        let fixtureRoot = environment["AGENTDASH_SYNTHETIC_ISLAND_SHARED_FIXTURE"] == "1"
            ? "/Users/Shared" : "/private/tmp"
        host = environment["AGENTDASH_SYNTHETIC_ISLAND_ID"].flatMap(UUID.init(uuidString:))
            .map { URL(fileURLWithPath:fixtureRoot + "/AgentDashboard-IslandQA-" + $0.uuidString + "/home", isDirectory:true) }
        #else
        host = hostPath.map { URL(fileURLWithPath:$0,isDirectory:true) }
        #endif
        guard host != self.host || active != self.active else { return }
        respondEnabled = false; codexShellEnabled = false
        self.host = host; self.active = active; restart()
    }
    func choose() {
        guard let host else { selectionFailed = true; return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false; panel.resolvesAliases = false; panel.showsHiddenFiles = true
        // Let Open confirm the expected folder directly. The resulting URL
        // still needs a scoped grant and must pass the spool's identity checks.
        panel.directoryURL = host.appendingPathComponent(".agent-dashboard/island",isDirectory:true)
        panel.message = String(localized:"Choose the island folder created by the hooks installer.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard url.startAccessingSecurityScopedResource() else { throw BridgeFailure.unsafeFile }
            defer { url.stopAccessingSecurityScopedResource() }
            let spool = try IslandSpool(selectedDirectory:url,hostHome:host)
            let new = try Grant(bookmark:url.bookmarkData(options:.withSecurityScope,
                                                          includingResourceValuesForKeys:nil,relativeTo:nil),
                                identity:spool.selectedIdentity(),parent:nil)
            if let preference { UserDefaults.standard.set(try JSONEncoder().encode(new),forKey:preference) }
            respondEnabled = false; codexShellEnabled = false
            grant = new; hasSelection = true; selectionFailed = false; restart()
        } catch { selectionFailed = true }
    }
    /// After an in-App install: connect through the `~/.agent-dashboard`
    /// grant, so the user does not also have to choose the island folder.
    func connectThroughDashboard(_ bookmark: Data) {
        guard let host, !shuttingDown else { return }
        do {
            let root = try Self.resolveBookmark(bookmark)
            guard root.startAccessingSecurityScopedResource() else { throw BridgeFailure.denied }
            defer { root.stopAccessingSecurityScopedResource() }
            let spool = try IslandSpool(selectedDirectory:root.appendingPathComponent("island",isDirectory:true),hostHome:host)
            let new = Grant(bookmark:bookmark,identity:try spool.selectedIdentity(),parent:true)
            if let preference { UserDefaults.standard.set(try JSONEncoder().encode(new),forKey:preference) }
            respondEnabled = false; codexShellEnabled = false
            grant = new; hasSelection = true; selectionFailed = false; restart()
        } catch { selectionFailed = true }
    }
    func disconnect() {
        if let preference { UserDefaults.standard.removeObject(forKey:preference) }
        respondEnabled = false; codexShellEnabled = false
        grant = nil; hasSelection = false; selectionFailed = false; restart()
    }

    func revealHookFolder(_ shownFolder: ConnectedFolder) {
        // The same name can be disconnected and explicitly reauthorized.
        // A button rendered for the old grant cannot use the new one.
        guard active, !shuttingDown, state == .connected, connectedFolder == shownFolder,
              generation == shownFolder.generation,
              let grant, let host else { return }
        do {
            let root = try Self.resolveBookmark(grant.bookmark), folder = Self.spool(in:root,grant)
            guard folder.standardizedFileURL == shownFolder.url.standardizedFileURL,
                  root.startAccessingSecurityScopedResource() else { throw BridgeFailure.changed }
            defer { root.stopAccessingSecurityScopedResource() }
            let spool = try IslandSpool(selectedDirectory:folder,hostHome:host,identity:grant.identity)
            // Validate again just before passing the scoped path to Finder.
            guard try spool.selectedIdentity() == grant.identity else { throw BridgeFailure.changed }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            // Drop this published directory immediately. A replacement must
            // not inherit the previous bookmark's grant or the old reader.
            restart()
        }
    }

    private nonisolated static func resolveBookmark(_ bookmark: Data) throws -> URL {
        var stale = false
        let root = try URL(resolvingBookmarkData:bookmark,
                           options:[.withSecurityScope,.withoutUI,.withoutMounting],relativeTo:nil,
                           bookmarkDataIsStale:&stale)
        guard !stale else { throw BridgeFailure.unsafeFile }
        return root
    }

    /// Retain the bookmark for next launch, but stop the reader and remove
    /// only this process's heartbeat before the ordinary Quit path completes.
    func finishForTermination() async {
        shuttingDown = true; generation += 1
        endQualification()
        let current = worker; current?.cancel()
        if let current { await current.value }
        clear(.observe)
    }
    private func clear(_ next: State) {
        state = next; connectedFolder = nil; connections = .init(); statuses = [:]; updatesAvailable = []; registrations = [:]
        qualificationApprovals = []; qualificationQueue = nil; qualificationInFlight = nil
        lastEvent = nil; installerReport = nil; rejected = 0; unknownVersion = 0; changed?()
    }
    private func restart() {
        generation += 1; let stamp = generation
        let old = worker; old?.cancel()
        endQualification()
        clear(.observe)
        guard active, let grant, let host else { return }
        state = .connecting
        let respond = respondEnabled, codexShell = codexShellEnabled
        let qualification = Self.qualifyPermission || respond || codexShell
            ? AsyncStream<IslandPermissionQualification.Intent>.makeStream(bufferingPolicy:.bufferingOldest(1))
            : nil
        qualificationChannel = qualification?.continuation
        let completed: @MainActor @Sendable (UUID, Bool) -> Void = { [weak self] id, written in
            guard let self, self.generation == stamp, self.qualificationInFlight == id, !written else { return }
            self.qualificationInFlight = nil; self.changed?()
        }
        let receive: @MainActor @Sendable (URL, IslandBridgeUpdate) -> Void = { [weak self] url, update in
            guard let self,self.generation == stamp else { return }
            self.state = .connected; self.connectedFolder = .init(url:url,generation:stamp)
            self.connections = update.connections; self.lastEvent = update.lastEvent
            self.installerReport = update.status.updatedAt
            // A status without a Codex row means Codex is not installed.
            self.statuses = Dictionary(uniqueKeysWithValues:BridgeAgent.allCases.map { ($0,BridgeInstallState.notInstalled) })
                .merging(update.status.agents.map { ($0.agent,$0.state) }) { $1 }
            self.updatesAvailable = Set(update.status.agents.filter { $0.state == .installed && $0.updateAvailable == true }.map(\.agent))
            self.registrations = Dictionary(uniqueKeysWithValues:update.status.installations.map { agent,id in
                (Self.agentKind(agent),id)
            })
            self.rejected = update.rejected; self.unknownVersion = update.unknownVersion
            let approvals = update.qualificationApprovals.sorted {
                if $0.issued != $1.issued { return $0.issued < $1.issued }
                return $0.id.uuidString < $1.id.uuidString
            }
            if self.qualificationApprovals != approvals {
                self.qualificationApprovals = approvals
                self.qualificationQueue = IslandPermissionQualification.queue(for:approvals)
            }
            if let id = self.qualificationInFlight, !self.qualificationApprovals.contains(where:{$0.id == id}) {
                self.qualificationInFlight = nil
            }
            self.changed?()
        }
        let failed: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self,self.generation == stamp else { return }
            self.respondEnabled = false
            self.codexShellEnabled = false
            self.endQualification()
            self.clear(.unavailable)
        }
        worker = Task.detached(priority:.utility) {
            if let old { await old.value }
            guard !Task.isCancelled else { return }
            do {
                let scope = try Self.resolveBookmark(grant.bookmark), root = Self.spool(in:scope,grant)
                guard scope.startAccessingSecurityScopedResource() else { throw BridgeFailure.unsafeFile }
                defer { scope.stopAccessingSecurityScopedResource() }
                let spool = try IslandSpool(selectedDirectory:root,hostHome:host,identity:grant.identity)
                if let qualification {
                    if respond {
                        try await IslandBridgeFeed.runRespond(spool,intents:qualification.stream,
                            completed:{ id, written in await completed(id,written) }) { update in await receive(root,update) }
                    } else if codexShell {
                        try await IslandBridgeFeed.runCodexShell(spool,intents:qualification.stream,
                            completed:{ id, written in await completed(id,written) }) { update in await receive(root,update) }
                    } else {
                        try await IslandBridgeFeed.runPermissionQualification(spool,intents:qualification.stream,
                            completed:{ id, written in await completed(id,written) }) { update in await receive(root,update) }
                    }
                    return
                }
                try await IslandBridgeFeed.run(spool) { update in await receive(root,update) }
            } catch {
                if !Task.isCancelled { await failed() }
            }
        }
    }
    var enabledAgents: Set<AgentKind> {
        Set(registrations.keys)
    }
    static func terminalName(_ bundle: String) -> String {
        switch bundle {
        case "com.apple.Terminal": "Terminal"
        case "com.googlecode.iterm2": "iTerm2"
        case "com.mitchellh.ghostty": "Ghostty"
        case "com.microsoft.VSCode": "Visual Studio Code"
        case "com.openai.codex": "Codex"
        case "com.github.githubapp": "GitHub Copilot"
        default: bundle
        }
    }
    private static func agentKind(_ agent: BridgeAgent) -> AgentKind {
        switch agent { case .claude: .claudeCode; case .copilot: .copilot; case .codex: .codex }
    }
    func copyCommand(_ agent: BridgeAgent, install: Bool? = nil) {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/adb-hooks").path
        let quoted = "'" + helper.replacingOccurrences(of:"'",with:"'\\''") + "'"
        let action = install ?? (statuses[agent] != .installed) ? "install" : "uninstall"
        _ = SessionActionFooter.copy(quoted + " " + action + " --agent " + agent.rawValue)
    }
}
