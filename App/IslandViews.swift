import ADCore
import ADBridgeKit
import ADHooksKit
import ADIsland
import ADIngest
import ADStore
import AppKit
import QuartzCore
import SwiftUI

struct IslandSettingsPane: View {
    let model: DashboardModel
    @Environment(\.locale) private var locale
    /// A drag changes only this draft, and the volume is saved when it ends,
    /// so the Island isn't reconfigured for every step of the drag.
    @State private var volumeDraft: Double?
    @State private var draggingVolume = false
    private func binding<T>(_ key: WritableKeyPath<IslandPreferences,T>) -> Binding<T> {
        .init(get: { model.islandPreferences[keyPath:key] }, set: { value in model.updateIsland { $0[keyPath:key] = value } })
    }
    var body: some View {
        Form {
            Section("Monitor") {
                Toggle("Show Dynamic Island",isOn:binding(\.enabled)).accessibilityIdentifier("island.settings.enabled")
                Picker("Display",selection:binding(\.displays)) {
                    Text("Primary display").tag(IslandDisplay.main)
                    Text("Built-in display").tag(IslandDisplay.builtIn)
                    Text("External displays").tag(IslandDisplay.external)
                    Text("All displays").tag(IslandDisplay.all)
                }
                Toggle("Expand on hover",isOn:binding(\.hover))
                Toggle("Toggle with ⌃⌥Space",isOn:binding(\.shortcut))
                Toggle("Hide collapsed Island in full screen", isOn: .init(
                    get: { model.islandPreferences.hideCollapsedInFullScreen == true },
                    set: { enabled in model.updateIsland { $0.hideCollapsedInFullScreen = enabled } }))
                    .accessibilityIdentifier("island.settings.hideCollapsedInFullScreen")
                Toggle("Compact ears",isOn:binding(\.compactEars))
                    .help("Compact ears show the session count.")
                Picker("Right side",selection:binding(\.readout)) {
                    Text("Session count").tag(IslandReadout.count)
                    Text("Codex 5h used").tag(IslandReadout.codex)
                    Text("Today's estimated cost").tag(IslandReadout.cost)
                }
                Toggle("Include Island in window sharing", isOn:binding(\.allowCapture))
                    .accessibilityIdentifier("island.settings.sharing")
                Text("Turning this off may not hide the Island in some recordings or screen shares. To hide it, turn off Show Dynamic Island.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("island.settings.sharingHelp")
            }
            if model.islandJump.offersPreciseGhostty {
                Section("Terminal jump") {
                    Toggle("Choose Ghostty tabs and splits",isOn:.init(
                        get:{ model.islandPreferences.preciseGhosttyJump == true },
                        set:{ enabled in model.updateIsland { $0.preciseGhosttyJump = enabled } }))
                        .accessibilityIdentifier("island.settings.preciseGhostty")
                    Text("If a tab or split cannot be verified, the Island only activates the running Ghostty app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Island sounds") {
                Toggle("Play island sounds",isOn:binding(\.sound))
                Toggle("Session started",isOn:binding(\.startSound))
                Toggle("Turn complete",isOn:binding(\.doneSound))
                Toggle("Turn failed",isOn:binding(\.failedSound))
                Toggle("Mute while the session’s terminal is frontmost",isOn:.init(
                    get:{model.islandPreferences.suppressFrontmostSound != false},
                    set:{flag in model.updateIsland { $0.suppressFrontmostSound = flag }}))
                    .accessibilityIdentifier("island.settings.suppressFrontmostSound")
                Slider(value:.init(get:{ volumeDraft ?? model.islandPreferences.volume }, set:{ value in
                    if draggingVolume { volumeDraft = value } else { model.updateIsland { $0.volume = value } }
                }),in:0...1) { Text("Volume") } onEditingChanged: { editing in
                    draggingVolume = editing
                    guard !editing, let value = volumeDraft else { return }
                    volumeDraft = nil
                    model.updateIsland { $0.volume = value }
                }
                IslandSoundPackControls(model:model.islandSounds)
            }
            Section("Agent integration") {
                integration
            }
        }.formStyle(.grouped)
        .sheet(item:Bindable(model.islandHookSetup).sheet) { sheet in
            IslandHookSetupSheet(setup:model.islandHookSetup,sheet:sheet)
        }
        .onAppear { model.islandHookSetup.refresh() }
        .onChange(of:model.islandIntegration.installerReport) { model.islandHookSetup.refresh() }
        .onChange(of:model.islandIntegration.state) { model.islandHookSetup.refresh() }
        .onChange(of:model.islandIntegration.hostHome) { model.islandHookSetup.refresh() }
    }
    @ViewBuilder private var integration: some View {
        let bridge = model.islandIntegration
        switch bridge.state {
        case .connected: Text("Connected to the private hook folder").accessibilityIdentifier("island.bridge.state")
        case .connecting: Text("Connecting to the hook folder…").accessibilityIdentifier("island.bridge.state")
        case .observe: Text("Observe: using the local index").accessibilityIdentifier("island.bridge.state")
        case .unavailable: Text("Hook folder unavailable. Using Observe.").accessibilityIdentifier("island.bridge.state")
        }
        HStack {
            Button("Choose hook folder…") { bridge.choose() }.accessibilityIdentifier("island.bridge.choose")
            if bridge.hasSelection {
                Button("Disconnect folder") { bridge.disconnect() }.accessibilityIdentifier("island.bridge.disconnect")
            }
        }
        if bridge.state == .connected, let folder = bridge.connectedFolder {
            LabeledContent("Connected hook folder") {
                Text(verbatim:folder.url.path(percentEncoded:false))
                    .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("island.bridge.directory")
            }
            Button("Show Hook Folder in Finder") { bridge.revealHookFolder(folder) }
                .accessibilityIdentifier("island.bridge.reveal")
        }
        if bridge.selectionFailed { Text("Choose the private island folder created by the installer.").foregroundStyle(.secondary) }
        let setup = model.islandHookSetup
        // Live installer status once ~/.agent-dashboard is granted; otherwise
        // the status the connected folder reports.
        let status: (BridgeAgent) -> BridgeInstallState? = { agent in
            if let rows = setup.rows { return rows[agent]?.state ?? .notInstalled }
            return bridge.statuses[agent]
        }
        let update: (BridgeAgent) -> Bool = { agent in
            if let rows = setup.rows { return rows[agent]?.updateAvailable == true }
            return bridge.updatesAvailable.contains(agent)
        }
        let installable = BridgeAgent.allCases.filter { setup.found.contains($0) && (status($0) != .installed || update($0)) }
        if installable.count > 1 {
            Button("Install for All Found Agents…") { setup.start(.install,agents:installable) }
                .disabled(setup.working).accessibilityIdentifier("island.hooks.installAll")
        }
        if setup.working { ProgressView().controlSize(.small).accessibilityIdentifier("island.hooks.working") }
        ForEach(BridgeAgent.allCases, id:\.self) { agent in
            let state = status(agent), found = setup.found.contains(agent) || state == .installed
            HStack {
                VStack(alignment:.leading) {
                    Text(verbatim:agent == .copilot ? "GitHub Copilot CLI" : agent.displayName)
                    Text(verbatim:agent.configPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                    if state == .installed && update(agent) {
                        Text("Update to add permission and turn-end signals.").font(.caption).foregroundStyle(.orange)
                            .accessibilityIdentifier("island.bridge.update."+agent.rawValue)
                    }
                }
                Spacer()
                Group {
                    switch state {
                    case _ where !found: Text("Not found")
                    case .installed: Text("Installed")
                    case .notInstalled: Text("Not installed")
                    case .error: Text("Installation error")
                    case nil: Text("Not checked")
                    }
                }.accessibilityIdentifier("island.bridge.row."+agent.rawValue)
                if found {
                    switch state {
                    case .installed:
                        if update(agent) {
                            Button("Update…") { setup.start(.install,agents:[agent]) }
                                .accessibilityIdentifier("island.hooks.update."+agent.rawValue)
                        }
                        Button("Uninstall…") { setup.start(.uninstall,agents:[agent]) }
                            .accessibilityIdentifier("island.hooks.uninstall."+agent.rawValue)
                    case .error:
                        Button("Repair…") { setup.start(.install,agents:[agent]) }
                            .accessibilityIdentifier("island.hooks.repair."+agent.rawValue)
                        Button("Uninstall…") { setup.start(.uninstall,agents:[agent]) }
                            .accessibilityIdentifier("island.hooks.uninstall."+agent.rawValue)
                    default:
                        Button("Install…") { setup.start(.install,agents:[agent]) }
                            .accessibilityIdentifier("island.hooks.install."+agent.rawValue)
                    }
                }
                Menu("Use Terminal") {
                    Button("Copy install command") { bridge.copyCommand(agent,install:true) }
                        .accessibilityIdentifier("island.bridge.copy."+agent.rawValue)
                    Button("Copy uninstall command") { bridge.copyCommand(agent,install:false) }
                        .accessibilityIdentifier("island.bridge.copyUninstall."+agent.rawValue)
                }.menuStyle(.borderlessButton).fixedSize()
            }.disabled(setup.working)
        }
        if bridge.canEnableRespond || bridge.respondEnabled || bridge.codexShellEnabled {
            Toggle("Review Claude requests",isOn:.init(get:{ bridge.respondEnabled },
                                                              set:{ bridge.setRespondEnabled($0) }))
                .accessibilityIdentifier("island.respond.enabled")
            Toggle("Show Codex terminal reminders",isOn:.init(get:{ bridge.codexShellEnabled },
                                                               set:{ bridge.setCodexShellEnabled($0) }))
                .accessibilityIdentifier("island.codexShell.enabled")
        }
        if bridge.respondEnabled {
            Text("Choose what to review in one Claude Code 2.1.337 session. Reviews turn off when you disconnect or quit.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Time to respond",selection:.init(get:{ bridge.respondReviewTimeout },
                                                     set:{ bridge.setRespondReviewTimeout($0) })) {
                ForEach(RespondReviewTimeout.allCases,id:\.self) { timeout in
                    Text("\(timeout.rawValue) seconds").tag(timeout)
                }
            }
            .accessibilityIdentifier("island.respond.timeout")
            Text("Applies to newly copied commands. When time runs out, answer in the terminal.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Copy Write launch command") { bridge.copyRespondLaunchCommand() }
                .disabled(!bridge.canEnableRespond).accessibilityIdentifier("island.respond.copyLaunch")
            Button("Copy question launch command") { bridge.copyRespondLaunchCommand(.question) }
                .disabled(!bridge.canEnableRespond).accessibilityIdentifier("island.respond.copyQuestion")
            Button("Copy plan launch command") { bridge.copyRespondLaunchCommand(.plan) }
                .disabled(!bridge.canEnableRespond).accessibilityIdentifier("island.respond.copyPlan")
        } else if bridge.codexShellEnabled {
            Text("Show brief reminders in one Homebrew Codex CLI session (verified: \(CodexShellLaunch.verifiedVersions); other builds start without reminders). Review and answer requests in its terminal.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Copy Codex reminder launch command") { bridge.copyCodexShellCommand() }
                .disabled(!bridge.canEnableRespond).accessibilityIdentifier("island.codexShell.copyLaunch")
        } else {
            Text("Approvals stay in the terminal.").font(.caption).foregroundStyle(.secondary)
        }
        // Settings can stay mounted after closing. Fixed timestamps need no timer.
        let timestamp = Date.FormatStyle(date: .abbreviated, time: .standard).locale(locale)
        if let date = bridge.installerReport {
            LabeledContent("Installer report") { Text(verbatim: date.formatted(timestamp)) }
        }
        if let date = bridge.lastEvent {
            LabeledContent("Last hook event") { Text(verbatim: date.formatted(timestamp)) }
        }
        if bridge.rejected + bridge.unknownVersion > 0 {
            LabeledContent("Skipped hook records") { Text(verbatim:(bridge.rejected + bridge.unknownVersion).formatted()) }
        }
    }
}

@MainActor @Observable final class IslandSoundPacks {
    private let storage: IslandSoundPackStorage?
    private(set) var pack: IslandSoundPack?
    private(set) var busy = false
    private(set) var error: IslandSoundPackError?

    init(presentationPrefix: String?) {
        let directory: URL?
        #if AGENTDASH_SYNTHETIC_ONLY
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentDashboard-IslandSounds-" + (presentationPrefix ?? UUID().uuidString),isDirectory:true)
        #else
        directory = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
            .appendingPathComponent("AgentDashboard-IslandSounds",isDirectory:true)
        #endif
        storage = directory.map(IslandSoundPackStorage.init(directory:))
        if let storage { perform { try storage.load() } }
    }

    func choose() {
        guard !busy else { return }
        guard let storage else { error = .storage; return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false; panel.resolvesAliases = false
        panel.message = String(localized:"Choose a folder containing a sound pack manifest and audio files.")
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        perform {
            let pack = try {
                guard selected.startAccessingSecurityScopedResource() else { throw IslandSoundPackError.invalidFile }
                defer { selected.stopAccessingSecurityScopedResource() }
                return try IslandSoundPack.importFolder(selected)
            }()
            try storage.install(pack)
            return pack
        }
    }

    func restore() {
        guard !busy else { return }
        guard let storage else { error = .storage; return }
        perform { try storage.restoreBuiltIn(); return nil }
    }

    private func perform(_ operation: @escaping @Sendable () throws -> IslandSoundPack?) {
        busy = true; error = nil
        Task { [weak self] in
            let result = await Task.detached(priority:.utility) {
                Result { try operation() }
            }.value
            guard let self else { return }
            switch result {
            case .success(let pack): self.pack = pack
            case .failure(let error): self.error = (error as? IslandSoundPackError) ?? .storage
            }
            self.busy = false
        }
    }
}

private struct IslandSoundPackControls: View {
    let model: IslandSoundPacks

    var body: some View {
        LabeledContent("Sound pack") {
            if let pack = model.pack { Text(verbatim:pack.name) } else { Text("Built-in sounds") }
        }.accessibilityIdentifier("island.soundPack.name")
        HStack {
            Button("Import Sound Pack…") { model.choose() }.accessibilityIdentifier("island.soundPack.import")
            if model.pack != nil || model.error == .storage {
                Button("Restore Built-in Sounds") { model.restore() }.accessibilityIdentifier("island.soundPack.restore")
            }
            if model.busy { ProgressView().controlSize(.small) }
        }.disabled(model.busy)
        if let error = model.error {
            Text(message(error)).font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("island.soundPack.error")
        }
    }

    private func message(_ error: IslandSoundPackError) -> LocalizedStringResource {
        switch error {
        case .manifest: "The sound pack needs a valid manifest.json."
        case .invalidFile: "Use readable WAV or AIFF files in the chosen local folder."
        case .duration: "Each sound must be no longer than two seconds."
        case .size: "The sound pack is too large."
        case .storage: "The sound pack could not be saved or loaded."
        }
    }
}

struct IslandSurface: View {
    @Bindable var controller: IslandPanelController
    let screenID: UInt32
    let gap: CGFloat, top: CGFloat
    let compact: Bool, open: Bool, banner: Bool
    let confirmation: IslandJumpConfirmation?
    let planPreview: IslandPlan?
    let approvalPreview: IslandApprovalDetails?
    let approvalQueue: IslandApprovalQueue?
    let pendingQualificationCount: Int
    /// A read-only Codex reminder is waiting for the user in its terminal.
    let codexReminder: Bool
    let qualificationPresentation: IslandQualificationPresentation?
    @State private var filter = IslandFilter.all
    @State private var resume: String?
    @State private var turn: (card: IslandCard, readout: IslandTurnReadout)?
    private var monitor: IslandMonitor { controller.monitor }
    private var rows: [IslandCard] {
        switch filter { case .all: monitor.live; case .running: monitor.running; case .needs: monitor.needsYou }
    }
    /// Requests and terminal permission prompts waiting for the user.
    private var attentionCount: Int { pendingQualificationCount + monitor.needsYou.count }
    private var fiveHours: UsageHeadroom? { controller.usage?.limits.codex.first { $0.windowMinutes == 300 } }
    private var todayCost: String? {
        guard let total = controller.usage?.today, total.hasPricedUsage || total.unpricedTokens == 0 else { return nil }
        let amount = controller.model.pricing.currency.formattedMicroUSD(Decimal(total.costMicroUSD))
        return total.unpricedTokens > 0 ? amount + " · " + String(localized:"Partial estimate") : amount
    }
    var body: some View {
        GeometryReader { geometry in
            let questionDraft = controller.questionDraft
            let available = geometry.size.height-top
            VStack(spacing:0) {
                if open, let questionDraft {
                    let question = qualificationPresentation.flatMap { $0.request.isQuestion ? $0 : nil }
                    let waiting = approvalQueue?.waitingCount ?? 0
                    let showsWaiting = controller.questionEditor != screenID
                        && IslandQuestionPreview.fitsWaiting(height:available,count:waiting)
                    openEars(foldedQueue:waiting > 0 && !showsWaiting ? waiting : nil)
                    IslandQuestionPreview(controller:controller,screen:screenID,draft:questionDraft,
                                          available:available,presentation:question,queue:approvalQueue,showsWaiting:showsWaiting)
                        .id(question?.epoch)
                } else if open, let planPreview {
                    let planRequest = qualificationPresentation.flatMap { $0.request.isPlan ? $0 : nil }
                    let waiting = approvalQueue?.waitingCount ?? 0
                    let editingFeedback = planRequest.map { controller.isEditingPlanFeedback($0) } ?? false
                    let showsWaiting = !editingFeedback && IslandPlanPreview.fitsWaiting(height:available,count:waiting)
                    openEars(foldedQueue:waiting > 0 && !showsWaiting ? waiting : nil)
                    IslandPlanPreview(plan:planPreview,available:available,controller:controller,
                                      presentation:planRequest,queue:approvalQueue,showsWaiting:showsWaiting)
                        .id(planRequest?.epoch)
                } else if open, qualificationPresentation?.request.isCodexShellNotice == true {
                    openEars()
                    VStack(alignment:.leading,spacing:4) {
                        Text("Check Codex in Terminal").font(.headline)
                            .accessibilityIdentifier("island.codexShell.notice")
                        Text("Review this request in the Codex terminal.").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Spacer()
                            Button("Collapse",action:controller.close)
                                .buttonStyle(.borderless).accessibilityIdentifier("island.codexShell.notice.close")
                        }
                    }.padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                } else if open, let approvalPreview {
                    let editor = qualificationPresentation.flatMap { controller.writeDenialEditor(for:$0) }
                    let layout = IslandApprovalPreview.Layout(details:approvalPreview,available:available,queue:approvalQueue,
                                                              editingDenial:editor != nil)
                    let bridge = controller.model.islandIntegration
                    let qualification = qualificationPresentation.map { presented in
                        ApprovalQualification(presentation:presented,total:bridge.qualificationApprovals.count,
                                              waitingForWrite:bridge.qualificationInFlight == presented.request.id,
                                              answer:{ controller.answerQualification(presented,$0) })
                    }
                    openEars(foldedQueue:layout.foldedCount)
                    IslandApprovalPreview(details:approvalPreview,queue:approvalQueue,layout:layout,qualification:qualification,
                                          controller:controller,denialEditor:editor,
                                          close:controller.close,openDashboard:{ controller.dashboard() })
                        .id(qualification?.presentation.epoch)
                } else if open {
                    let narrow = geometry.size.width<560
                    let choices = controller.jumpChoices
                    let showKeyHint = !narrow && available >= IslandMonitorLayout.height(cardCount:rows.count,compact:compact)
                    openEars()
                    if choices.isEmpty {
                        filters(showKeyHint:showKeyHint).padding(.horizontal,12).frame(height:IslandMonitorLayout.filters)
                    } else {
                        jumpChooserHeader.padding(.horizontal,12).frame(height:IslandMonitorLayout.filters)
                    }
                    if !choices.isEmpty {
                        if available < IslandMonitorLayout.height(cardCount:1,compact:compact) {
                            monitorSummary(Text("Open Dashboard to see all sessions"))
                        } else {
                            ScrollView {
                                LazyVStack(spacing:IslandMonitorLayout.rowSpacing) {
                                    ForEach(choices) { choice in jumpChoiceRow(choice) }
                                }.padding(.horizontal,12)
                            }
                        }
                    } else if rows.isEmpty {
                        Text(filter != .needs ? "No active sessions"
                             : controller.model.islandIntegration.state == .connected ? "No pending requests" : "No requests in Observe")
                            .foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                    } else if !IslandMonitorLayout.showsSessionRows(cardCount:rows.count,heightBelowEars:available,compact:compact) {
                        monitorSummary(Text("Active sessions: \(rows.count)"))
                    } else {
                        ScrollView {
                            LazyVStack(spacing:IslandMonitorLayout.rowSpacing) {
                                ForEach(rows) { card in cardRow(card,narrow:narrow) }
                            }.padding(.horizontal,12)
                        }
                    }
                    footer.frame(height:IslandMonitorLayout.footer)
                } else if let confirmation {
                    Color.clear.frame(height:top).accessibilityHidden(true)
                    HStack(spacing:6) {
                        Image(systemName:"checkmark").foregroundStyle(.green).accessibilityHidden(true)
                        if let position = confirmation.position {
                            Text("Jumped · \(confirmation.app) · tab \(position.tab) · split \(position.split)")
                        } else {
                            Text("Jumped · \(confirmation.app)")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal,12)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .accessibilityElement(children:.combine).accessibilityIdentifier("island.jump.confirmation")
                } else if banner, let card = monitor.banner {
                    let target = controller.bannerJump(on:screenID)
                    let doneTerminal = card.status == .failed ? nil : target?.terminal.bundleID
                    ears().frame(height:top)
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Image(systemName: card.status == .failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(card.status == .failed ? .red : .green)
                            Text(verbatim:card.title ?? card.id.agent.sessionName).font(.headline)
                            Spacer()
                            Text(card.status == .failed ? "Failed" : "Done").font(.caption)
                        }
                        if card.project != nil || doneTerminal != nil {
                            HStack(spacing:6) {
                                if let project = card.project { Text(verbatim:project).truncationMode(.middle) }
                                if let doneTerminal {
                                    Text(verbatim:IslandIntegration.terminalName(doneTerminal)).fixedSize(horizontal:true,vertical:false)
                                }
                            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let evidence = turn, evidence.card == card {
                            let turn = evidence.readout
                            HStack(spacing:6) {
                                Text(Duration.seconds(turn.elapsed).formatted(.units(allowed:[.hours,.minutes,.seconds],maximumUnitCount:2)))
                                if let tokens = turn.tokens { Text(verbatim:tokens.formatted(.number.notation(.compactName)) + " tok") }
                                if let cost = turn.estimatedMicroUSD { Text(verbatim:controller.model.pricing.currency.formattedMicroUSD(Decimal(cost))) }
                                if let files = turn.editedFiles { Text("\(files) file edits") }
                                if let added = turn.addedLines, let removed = turn.removedLines { Text(verbatim:"+\(added) / −\(removed)") }
                            }.font(.caption2).foregroundStyle(.secondary).help("Since the last indexed prompt")
                        }
                        if let reply = card.reply {
                            Text(verbatim:reply).font(.caption).lineLimit(2)
                        } else if card.status == .failed {
                            Text("No error details were indexed.").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button("Open in Dashboard") { controller.dashboard(card.id) }
                            if let target {
                                Button("Jump to Terminal") { controller.jumpFromBanner(target,on:screenID) }
                                    .accessibilityIdentifier("island.banner.jump")
                                if controller.unavailableBannerJump == target.id {
                                    Text("Terminal unavailable").lineLimit(1).foregroundStyle(.secondary)
                                        .accessibilityIdentifier("island.banner.terminalUnavailable")
                                }
                            }
                            if card.status == .failed, resume != nil {
                                Button("Copy Resume Command") { copyResume(card.id) }
                            }
                        }.font(.caption).buttonStyle(.borderless)
                    }.padding(.horizontal,16).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    .task(id:card) {
                        turn = nil
                        if let start = card.promptTime, let end = card.activity, let prompt = card.promptReference,
                           let store = controller.model.store {
                            let readout = try? await Task.detached(priority:.utility) {
                                try store.islandTurnReadout(card.id,from:start,through:end,promptEventID:prompt.eventID)
                            }.value
                            if !Task.isCancelled { turn = readout.map { (card,$0) } }
                        }
                        await checkResume(card.id)
                    }
                } else {
                    let opener = Button { controller.open(screenID) } label: { ears().contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                    if attentionCount > 0 {
                        opener.accessibilityLabel("Pending requests")
                            .accessibilityValue(Text(verbatim:attentionCount.formatted()))
                            .accessibilityIdentifier("island.collapsed")
                    } else {
                        opener.accessibilityIdentifier("island.collapsed")
                    }
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(.black)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius:gap == 0 ? 14 : 0,bottomLeadingRadius:open || banner ? 26 : 13,
                                              bottomTrailingRadius:open || banner ? 26 : 13,topTrailingRadius:gap == 0 ? 14 : 0))
            .environment(\.colorScheme,.dark)
            .accessibilityElement(children:.contain)
            .accessibilityIdentifier(open ? "island.monitor" : banner ? "island.banner" : "island.surface")
        }
    }

    static func canReviewWrite(height: CGFloat, queue: IslandApprovalQueue) -> Bool {
        guard case .write(_,_,false) = queue.oldest.details else { return false }
        return IslandApprovalPreview.Layout(details:queue.oldest.details,available:height,queue:queue).showsBody
    }

    static func canEditWriteDenial(height: CGFloat, hasQueue: Bool) -> Bool {
        IslandApprovalPreview.Layout.canEditDenial(height:height,hasQueue:hasQueue)
    }

    /// The ears above an open Island's content.
    private func openEars(foldedQueue: Int? = nil) -> some View {
        ears(foldedQueue:foldedQueue).foregroundStyle(.white).frame(height:top)
    }

    private func ears(foldedQueue: Int? = nil) -> some View {
        let preferences = controller.model.islandPreferences
        let compactEars = preferences.compactEars && !open && !banner
        return HStack(spacing:0) {
            HStack(spacing:4) {
                if !open && (attentionCount > 0 || codexReminder) {
                    Image(systemName:"exclamationmark.circle.fill").font(.caption2).foregroundStyle(.orange)
                        .accessibilityHidden(true)
                } else if monitor.mode == .working && !open {
                    IslandSpinner().frame(width:9,height:9).accessibilityHidden(true)
                } else {
                    Image(systemName: monitor.mode == .failed ? "exclamationmark.circle.fill" : monitor.mode == .done ? "checkmark.circle.fill" : "square.grid.2x2.fill")
                        .font(.caption2).foregroundStyle(monitor.mode == .failed ? .red : .green)
                }
                if open {
                    let needs = monitor.needsYou.count
                    Group {
                        if needs > 0 { Text("\(monitor.running.count) running · \(needs) need you") }
                        else { Text("\(monitor.running.count) running") }
                    }.lineLimit(1).minimumScaleFactor(0.8)
                }
                else if !compactEars {
                    ForEach(AgentKind.allCases.filter { kind in monitor.working.contains { $0.id.agent == kind } }.prefix(4),id:\.self) { kind in
                        Circle().fill(kind.sessionColor).frame(width:5,height:5)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:open ? .leading : .center)
            Color.clear.frame(width:gap)
            Group {
                if let foldedQueue {
                    Text("+\(foldedQueue) queued").lineLimit(1).minimumScaleFactor(0.75)
                        .accessibilityIdentifier("island.approval.queue.folded")
                } else if open {
                    if let v = fiveHours { Text("Codex 5h \((v.usedPercent/100).formatted(.percent.precision(.fractionLength(0))))") }
                    else { Text(controller.model.islandIntegration.state == .connected ? "Connected" : "Observe").foregroundStyle(.secondary) }
                } else if attentionCount > 0 || codexReminder {
                    Text(verbatim:max(attentionCount,1).formatted()).lineLimit(1).minimumScaleFactor(0.65)
                        .accessibilityHidden(true)
                } else {
                    switch compactEars ? .count : preferences.readout {
                    case .count: Text(verbatim:monitor.working.count.formatted()).lineLimit(1).minimumScaleFactor(0.65)
                    case .codex: Text(verbatim:fiveHours.map { ($0.usedPercent/100).formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    case .cost: Text(verbatim:todayCost ?? "—")
                    }
                }
            }.frame(maxWidth:.infinity,alignment:open ? .trailing : .center)
        }.padding(.horizontal,open ? 16 : 0).frame(maxWidth:.infinity).frame(height:top)
        .font(.caption.weight(.semibold)).monospacedDigit()
    }
    private func monitorSummary(_ summary: Text) -> some View {
        summary.font(.caption).lineLimit(1)
            .padding(.horizontal,12).frame(maxHeight:.infinity)
            .accessibilityIdentifier("island.monitor.summary")
    }
    private func filters(showKeyHint: Bool) -> some View {
        HStack(spacing:6) {
            ForEach(IslandFilter.allCases,id:\.self) { f in
                Button {
                    filter = f
                } label: {
                    Text(f.label).font(.caption.weight(.medium)).padding(.horizontal,9).padding(.vertical,3)
                        .background(filter == f ? Color.white.opacity(0.17) : .clear,in:Capsule())
                }.buttonStyle(.plain).accessibilityIdentifier("island.filter."+f.rawValue)
            }
            Spacer()
            if controller.keyboardOrigin != nil && showKeyHint {
                Text("Keyboard mode · Esc to close").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Button { controller.close() } label: { Image(systemName:"chevron.up") }
                .help(controller.keyboardOrigin == nil ? Text("Collapse") : Text("Keyboard mode · Esc to close"))
                .buttonStyle(.plain).accessibilityIdentifier("island.close")
        }
    }
    private var jumpChooserHeader: some View {
        HStack {
            Text("Choose a terminal surface").font(.caption.weight(.semibold))
            Spacer()
            Button("Cancel") { controller.dismissJumpChoices() }
                .buttonStyle(.plain)
                .accessibilityIdentifier("island.jump.cancel")
        }
        .accessibilityElement(children:.contain)
        .accessibilityIdentifier("island.jump.chooser")
    }

    private func jumpChoiceRow(_ choice: IslandJumpChoice) -> some View {
        let surface = choice.candidate
        let safeTitle = IslandJumpService.displayTitle(surface)
        return Button { controller.chooseJump(choice) } label: {
            VStack(alignment:.leading,spacing:3) {
                if let safeTitle, !safeTitle.isEmpty {
                    Text(verbatim:safeTitle).font(.callout.weight(.medium)).lineLimit(1)
                }
                Text("Window \(surface.window), tab \(surface.tab), split \(surface.split)")
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal,10)
            .frame(maxWidth:.infinity,alignment:.leading)
            .frame(height:IslandMonitorLayout.rowHeight(compact:compact))
            .background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("island.jump.candidate")
    }

    private func cardRow(_ card: IslandCard, narrow: Bool) -> some View {
        Button { controller.openCard(card,on:screenID,dashboardOnly:NSApp.currentEvent?.modifierFlags.contains(.command) == true) } label: {
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:7) {
                    Text(verbatim:card.id.agent.sessionInitials)
                        .font(.caption2.weight(.bold)).foregroundStyle(card.id.agent.sessionColor)
                        .frame(width:26,height:24).background(card.id.agent.sessionColor.opacity(0.18),in:RoundedRectangle(cornerRadius:7))
                    VStack(alignment:.leading,spacing:1) {
                        Text(verbatim:card.title ?? (card.indexed ? card.id.agent.sessionName : String(localized:"Live, not indexed yet")))
                            .font(.callout.weight(.semibold)).lineLimit(1).truncationMode(narrow ? .middle : .tail)
                        if compact {
                            if let activity = card.tool ?? card.prompt {
                                Text(verbatim:activity).font(card.tool == nil ? .caption2 : .caption2.monospaced())
                                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                    .accessibilityIdentifier("island.card.activity")
                            }
                        } else {
                            HStack(spacing:5) {
                                if let path = card.project { Text(verbatim:path).truncationMode(.middle) }
                                Text(verbatim:card.id.agent.sessionName)
                                if let name = card.terminal?.bundleID {
                                    Text(verbatim:IslandIntegration.terminalName(name))
                                }
                                if let start = card.started, start <= UsageRefresh.now {
                                    Text(Date(timeIntervalSince1970:Double(start)/1000),style:.relative)
                                }
                            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength:4)
                    if card.needsYou {
                        if narrow {
                            Circle().fill(.orange).frame(width:6,height:6).accessibilityLabel(Text("Needs you"))
                        } else { Text("Needs you").font(.caption2).foregroundStyle(.orange) }
                    } else if narrow {
                        Circle().fill(card.status.color).frame(width:6,height:6)
                            .accessibilityLabel(Text(card.status.label))
                    }
                    else { Text(card.status.label).font(.caption2).foregroundStyle(card.status.color) }
                }
                if !compact {
                    if let prompt = card.prompt { Text(verbatim:prompt).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    if let tool = card.tool { Text(verbatim:tool).font(.caption.monospaced()).lineLimit(1) }
                }
            }.padding(.horizontal,10).padding(.vertical,5)
            .frame(maxWidth:.infinity,alignment:.leading).frame(height:IslandMonitorLayout.rowHeight(compact:compact),alignment:.leading)
            .background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("island.card."+card.id.nativeID)
    }
    private var footer: some View {
        HStack(spacing:10) {
            Button("Open Dashboard") { controller.dashboard() }
                .lineLimit(1).layoutPriority(1).accessibilityIdentifier("island.openDashboard")
            if controller.jumpUnavailable { Text("Terminal unavailable").foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength:2)
            if let reading = controller.usage {
                Text(verbatim:reading.today.counts.total.formatted(.number.notation(.compactName)) + " tok" + (todayCost.map { " · " + $0 } ?? ""))
                    .lineLimit(1).foregroundStyle(.secondary)
            }
            Button { controller.toggleSound() } label: {
                Image(systemName:controller.model.islandPreferences.sound ? "speaker.wave.2" : "speaker.slash")
            }.help(controller.keyboardOrigin == nil ? Text("Island sounds") : Text("Toggle Island sounds (⇧⌘M)"))
                .accessibilityIdentifier("island.mute")
            Button { controller.settings() } label: { Image(systemName:"gearshape") }.help("Settings").accessibilityIdentifier("island.settings")
        }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14)
    }
    private func checkResume(_ id: SessionKey) async {
        resume = nil
        guard let store = controller.model.store, monitor.banner?.status == .failed else { return }
        let home = controller.model.projectPathHome
        let value = try? await Task.detached(priority:.utility) { try store.indexedSessionActions(id).flatMap { SessionLocalActions.resumeCommand($0, hostHome:home) } }.value
        guard !Task.isCancelled,monitor.banner?.id == id else { return }
        resume = value
    }
    private func copyResume(_ id: SessionKey) {
        Task {
            await checkResume(id)
            if monitor.banner?.id == id,let resume { _ = SessionActionFooter.copy(resume) }
        }
    }
}

private enum IslandQueueLayout {
    static let rowHeight: CGFloat = 24

    static func fits(count: Int, room: CGFloat) -> Bool {
        count > 0 && room >= CGFloat(1+min(count,3))*rowHeight
    }
}

private struct IslandQueuePosition: View {
    let total: Int

    var body: some View {
        Text("1 of \(total)").monospacedDigit().foregroundStyle(.secondary)
            .lineLimit(1).fixedSize(horizontal:true,vertical:false)
            .accessibilityIdentifier("island.approval.queue.count")
    }
}

private struct IslandQueueLabel: View {
    let summary: IslandApprovalQueue.Summary

    var body: some View {
        HStack(spacing:8) {
            Text(summary.agent.title).foregroundStyle(summary.agent.sessionColor)
            if let project = summary.project { Text(verbatim:project).foregroundStyle(.secondary) }
            if let tool = summary.tool { Text(verbatim:tool).monospaced() }
        }.font(.caption2).lineLimit(1).truncationMode(.middle).accessibilityElement(children:.combine)
    }
}

private struct IslandQueueWaitingRows: View {
    let queue: IslandApprovalQueue

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            Text("Waiting requests").font(.caption.weight(.semibold)).frame(height:IslandQueueLayout.rowHeight)
            ForEach(queue.waiting) { item in
                IslandQueueLabel(summary:item).frame(height:IslandQueueLayout.rowHeight)
                    .accessibilityIdentifier("island.approval.queue.waiting")
            }
        }.accessibilityElement(children:.contain).accessibilityIdentifier("island.approval.queue.rows")
    }
}

struct IslandPlanPreview: View {
    let plan: IslandPlan
    let available: CGFloat
    let controller: IslandPanelController
    let presentation: IslandQualificationPresentation?
    let queue: IslandApprovalQueue?
    let showsWaiting: Bool

    @State private var feedback = ""

    static func fitsPlan(height: CGFloat, hasActions: Bool) -> Bool {
        height-IslandMonitorLayout.filters-IslandMonitorLayout.footer*(hasActions ? 2 : 1) >= 120
    }

    static func fitsWaiting(height: CGFloat, count: Int) -> Bool {
        IslandQueueLayout.fits(count:count,room:height-IslandMonitorLayout.filters-2*IslandMonitorLayout.footer-120)
    }

    private var showsPlan: Bool {
        !plan.blocks.isEmpty && Self.fitsPlan(height:available,hasActions:presentation != nil)
    }

    private var fullText: String? {
        guard let presentation, controller.fullPlanReview == presentation else { return nil }
        return presentation.request.protectedPlanSource
    }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(presentation?.request.isRespondPlan == true ? LocalizedStringKey("Claude plan")
                     : presentation == nil ? "Plan preview" : "Test plan")
                    .accessibilityIdentifier("island.plan.heading")
                Spacer(minLength:6)
                if let queue { IslandQueuePosition(total:queue.waitingCount+1) }
                if let presentation, fullText != nil {
                    Button("Formatted view") { controller.showFormattedPlanReview(presentation) }
                        .buttonStyle(.borderless).accessibilityIdentifier("island.plan.formatted")
                }
            }.font(.caption.weight(.semibold)).padding(.horizontal,14)
                .frame(height:IslandMonitorLayout.filters)
            planContent
            if let presentation {
                planActions(presentation)
            } else {
                HStack {
                    if !showsPlan {
                        Button("Open Dashboard") { controller.dashboard() }
                            .accessibilityIdentifier("island.plan.dashboard")
                    }
                    Spacer()
                    Button("Collapse",action:controller.close).accessibilityIdentifier("island.plan.close")
                }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14).frame(height:IslandMonitorLayout.footer)
            }
        }.accessibilityElement(children:.contain).accessibilityIdentifier("island.plan.preview")
    }

    @ViewBuilder private var planContent: some View {
        if showsPlan, let presentation, controller.isEditingPlanFeedback(presentation) {
            VStack(alignment:.leading,spacing:8) {
                IslandResponseTextField(text:$feedback,submit:nil,label:String(localized:"Plan feedback"),
                                        identifier:"island.plan.feedback.field").frame(height:24)
                if !feedback.isEmpty && !presentation.request.acceptsFeedback(feedback) {
                    Text(presentation.request.isRespondPlan
                         ? LocalizedStringKey("Use plain text up to 1 KB, or answer in terminal.")
                         : "Only the fixed test feedback can be sent.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        } else {
            previewBody
        }
    }

    @ViewBuilder private var previewBody: some View {
        if showsPlan {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9) {
                    if let fullText {
                        Text(verbatim:fullText).font(.caption.monospaced())
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            .accessibilityIdentifier("island.plan.fullText")
                    } else {
                        ForEach(plan.blocks.indices,id:\.self) { i in block(plan.blocks[i]) }
                    }
                    if presentation?.request.isRespondPlan == true {
                        Text("Use the terminal for other approval choices.").font(.caption).foregroundStyle(.secondary)
                        if controller.planInputUnavailable {
                            Button("Open Dashboard") { controller.dashboard() }.font(.caption)
                        }
                    }
                    if let queue, showsWaiting { IslandQueueWaitingRows(queue:queue) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14)
            }.accessibilityIdentifier("island.plan.body").id(fullText != nil)
        } else {
            Text(plan.isOversized ? "Plan is too large to preview." : "Plan preview unavailable here.")
                .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,maxHeight:.infinity).padding(.horizontal,14)
                .accessibilityIdentifier("island.plan.summary")
        }
    }

    private func planActions(_ presented: IslandQualificationPresentation) -> some View {
        let waiting = controller.model.islandIntegration.qualificationInFlight == presented.request.id
        return VStack(spacing:0) {
            if showsPlan {
                if controller.isEditingPlanFeedback(presented) {
                    HStack {
                        Spacer()
                        Button("Cancel") { controller.cancelPlanFeedback(presented) }
                            .accessibilityIdentifier("island.plan.feedback.cancel")
                        Button("Send feedback") { controller.sendPlanFeedback(presented,text:feedback) }
                            .disabled(!presented.request.acceptsFeedback(feedback) || controller.isArmingDecision(presented))
                            .accessibilityIdentifier("island.plan.feedback.send")
                    }.frame(height:IslandMonitorLayout.footer)
                } else {
                    ViewThatFits(in:.horizontal) {
                        HStack {
                            planChoices(presented)
                            Spacer()
                        }.fixedSize(horizontal:true,vertical:false)
                        Menu("Plan choices") { planChoices(presented) }
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                        .frame(height:IslandMonitorLayout.footer)
                }
            }
            HStack {
                if !showsPlan {
                    Button("Open Dashboard") { controller.dashboard() }
                        .accessibilityIdentifier("island.plan.dashboard")
                }
                Button("Answer in terminal") { controller.releasePlan(presented) }
                    .accessibilityIdentifier("island.plan.terminal")
                Spacer()
                Button("Collapse",action:controller.close).accessibilityIdentifier("island.plan.close")
            }.frame(height:IslandMonitorLayout.footer)
        }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14).disabled(waiting)
    }

    @ViewBuilder private func planChoices(_ presented: IslandQualificationPresentation) -> some View {
        if presented.request.isPlanFixture {
            Button("Approve and use Auto mode") { controller.approvePlan(presented,mode:.auto) }
                .disabled(controller.isArmingDecision(presented))
                .accessibilityIdentifier("island.plan.approve.auto")
        }
        if presented.request.isRespondPlan && fullText == nil {
            Button("Review full plan to approve") { controller.showFullPlanReview(presented) }
                .accessibilityIdentifier("island.plan.source")
        } else {
            Button("Approve and review edits") { controller.approvePlan(presented,mode:.manual) }
                .disabled(controller.isArmingDecision(presented))
                .accessibilityIdentifier("island.plan.approve.manual")
        }
        Button("Tell Claude what to change") {
            feedback = ""
            controller.beginPlanFeedback(presented)
        }.accessibilityIdentifier("island.plan.feedback.open")
    }
    @ViewBuilder private func block(_ block: IslandPlan.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(text).font(level == 1 ? .title3.weight(.semibold) : .headline)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text, let depth, let marker):
            HStack(alignment:.firstTextBaseline,spacing:6) {
                if depth > 0 {
                    Text(verbatim:marker ?? " ").monospacedDigit().frame(minWidth:18,alignment:.trailing)
                }
                Text(text).frame(maxWidth:.infinity,alignment:.leading)
            }.font(.callout).padding(.leading,CGFloat(min(max(0,depth-1),4))*12)
        case .code(let source):
            ScrollView(.horizontal) {
                Text(verbatim:source).font(.callout.monospaced()).fixedSize().padding(8)
            }.background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
                .accessibilityIdentifier("island.plan.code")
        case .table(let columns, let rows):
            ScrollView(.horizontal) {
                Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:6) {
                    ForEach(rows.indices,id:\.self) { i in
                        let row=rows[i]
                        GridRow {
                            ForEach(columns.indices,id:\.self) { j in
                                let alignment: HorizontalAlignment = switch columns[j] {
                                case .leading: .leading; case .center: .center; case .trailing: .trailing
                                }
                                Text(row.cells[j]).font(row.header ? .caption.weight(.semibold) : .caption)
                                    .gridColumnAlignment(alignment)
                            }
                        }
                    }
                }.padding(8)
            }.background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:6))
                .accessibilityIdentifier("island.plan.table")
        }
    }
}

private struct ApprovalQualification {
    let presentation: IslandQualificationPresentation
    var request: IslandPermissionQualification.Request { presentation.request }
    let total: Int
    let waitingForWrite: Bool
    let answer: (IslandPermissionQualification.Choice) -> Void
}

private struct IslandApprovalPreview: View {
    let details: IslandApprovalDetails
    let queue: IslandApprovalQueue?
    let layout: Layout
    let qualification: ApprovalQualification?
    let controller: IslandPanelController
    let denialEditor: IslandWriteDenialEditor?
    let close, openDashboard: () -> Void
    nonisolated private static let rowHeight: CGFloat = 20

    struct Layout {
        let headerHeight: CGFloat
        let showsBody: Bool
        let showsQueue: Bool
        let foldedCount: Int?
        let canEditDenial: Bool

        private static func headerHeight(hasQueue: Bool) -> CGFloat {
            IslandMonitorLayout.filters + (hasQueue ? 20 : 0)
        }

        static func canEditDenial(height: CGFloat, hasQueue: Bool) -> Bool {
            height - headerHeight(hasQueue:hasQueue) - IslandMonitorLayout.footer >= 52
        }

        init(details: IslandApprovalDetails, available: CGFloat, queue: IslandApprovalQueue?, editingDenial: Bool = false) {
            headerHeight = Self.headerHeight(hasQueue:queue != nil)
            let bodyHeight = available-headerHeight-IslandMonitorLayout.footer
            let minimumDetail: CGFloat
            switch details {
            case .unavailable: minimumDetail = 32
            case .diff: minimumDetail = 4*IslandApprovalPreview.rowHeight
            case .command,.mcp,.write: minimumDetail = 64
            }
            showsBody = details != .unavailable && bodyHeight >= minimumDetail
            let waitingCount = queue?.waitingCount ?? 0
            canEditDenial = Self.canEditDenial(height:available,hasQueue:queue != nil)
            showsQueue = !editingDenial && IslandQueueLayout.fits(count:waitingCount,room:bodyHeight-minimumDetail)
            foldedCount = waitingCount > 0 && !showsQueue ? waitingCount : nil
        }
    }

    private var hasMore: Bool {
        switch details {
        case .diff(_,let more),.mcp(_,_,_,let more),.write(_,_,let more): more
        default: false
        }
    }

    private var heading: LocalizedStringKey {
        if qualification?.request.isRespondWrite == true { return "Claude Write request" }
        return qualification == nil ? "Approval details preview" : "Fixture permission request"
    }

    var body: some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(heading).lineLimit(1)
                        .accessibilityIdentifier("island.approval.heading")
                    Spacer(minLength:6)
                    if let queue {
                        IslandQueuePosition(total:queue.waitingCount+1)
                    } else if let qualification {
                        IslandQueuePosition(total:qualification.total)
                    }
                    if let qualification {
                        TimelineView(.periodic(from:.now,by:1)) { context in
                            Text("\(max(0,Int(ceil(qualification.request.expires.timeIntervalSince(context.date))))) s")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }.accessibilityIdentifier("island.approval.countdown")
                    }
                }.font(.caption.weight(.semibold))
                if let queue {
                    HStack(spacing:8) {
                        IslandQueueLabel(summary:queue.oldest.summary)
                            .accessibilityIdentifier("island.approval.queue.current")
                        if denialEditor == nil, layout.canEditDenial, let qualification, qualification.request.isRespondWrite {
                            Spacer(minLength:0)
                            TimelineView(.periodic(from:.now,by:1)) { context in
                                Button("Deny with reason…") { controller.beginWriteDenial(qualification.presentation) }
                                    .accessibilityIdentifier("island.approval.reason.open")
                                    .disabled(qualification.waitingForWrite || qualification.request.expires <= context.date)
                            }.buttonStyle(.borderless).font(.caption).fixedSize()
                        }
                    }
                }
            }.padding(.horizontal,14).frame(height:layout.headerHeight)
            if let denialEditor, let qualification {
                IslandWriteDenialView(editor:denialEditor,controller:controller,waiting:qualification.waitingForWrite)
                    .id(denialEditor.epoch)
            } else {
                reviewBody
                reviewFooter
            }
        }.accessibilityElement(children:.contain).accessibilityIdentifier("island.approval.preview")
    }

    @ViewBuilder private var reviewBody: some View {
        if layout.showsBody || layout.showsQueue || controller.writeDenialInputUnavailable {
            ScrollView {
                VStack(alignment:.leading,spacing:8) {
                    if layout.showsBody { detailsView } else { summary.frame(height:24) }
                    if controller.writeDenialInputUnavailable {
                        Text("The reason field could not take focus.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let queue, layout.showsQueue { IslandQueueWaitingRows(queue:queue) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14)
            }.accessibilityIdentifier("island.approval.body")
        } else {
            summary.frame(maxHeight:.infinity).padding(.horizontal,14)
        }
    }

    @ViewBuilder private var reviewFooter: some View {
        if let qualification {
            TimelineView(.periodic(from:.now,by:1)) { context in
                HStack(spacing:8) {
                    Button("Collapse",action:close).accessibilityIdentifier("island.approval.close")
                    Spacer(minLength:4)
                    Group {
                        Button("Deny") { qualification.answer(.deny) }
                            .disabled(controller.isArmingDecision(qualification.presentation))
                            .accessibilityIdentifier("island.approval.deny")
                        Button("Answer in terminal") { qualification.answer(.release) }
                            .accessibilityIdentifier("island.approval.release")
                        if qualification.request.isRespondWrite && !layout.showsBody {
                            Button("Open Dashboard",action:openDashboard)
                                .accessibilityIdentifier("island.approval.dashboard")
                        } else {
                            Button("Allow once") { qualification.answer(.allowOnce) }
                                .disabled(qualification.request.isRespondWrite && !qualification.request.canAllowOnce
                                          || controller.isArmingDecision(qualification.presentation))
                                .accessibilityIdentifier("island.approval.allow")
                        }
                    }.disabled(qualification.waitingForWrite || qualification.request.expires <= context.date)
                }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14)
                    .frame(height:IslandMonitorLayout.footer)
            }
        } else {
            HStack {
                if hasMore || !layout.showsBody || queue.map({ $0.waitingCount > $0.waiting.count }) == true {
                    Button("Open Dashboard",action:openDashboard)
                        .accessibilityIdentifier("island.approval.dashboard")
                }
                Spacer()
                Button("Collapse",action:close).accessibilityIdentifier("island.approval.close")
            }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14).frame(height:IslandMonitorLayout.footer)
        }
    }

    private var summary: some View {
        Text("Approval details unavailable here.")
            .font(.caption).lineLimit(1).foregroundStyle(.secondary)
            .frame(maxWidth:.infinity)
            .accessibilityIdentifier("island.approval.summary")
    }

    @ViewBuilder private var detailsView: some View {
        switch details {
        case .diff(let rows, _):
            ScrollView(.horizontal) {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(rows.indices,id:\.self) { i in
                        let row = rows[i]
                        let marker = row.kind == .addition ? "+" : row.kind == .removal ? "-" : " "
                        HStack(spacing:6) {
                            number(row.oldNumber)
                            number(row.newNumber)
                            Text(verbatim:marker)
                            Text(verbatim:row.text)
                        }.font(.caption.monospaced()).fixedSize(horizontal:true,vertical:false).frame(height:Self.rowHeight)
                    }
                }
            }.accessibilityIdentifier("island.approval.diff")
        case .command(let text, let directory):
            VStack(alignment:.leading,spacing:8) {
                if let directory {
                    LabeledContent("Working directory") { Text(verbatim:directory) }
                        .accessibilityIdentifier("island.approval.directory")
                }
                Text(verbatim:text).font(.callout.monospaced()).accessibilityIdentifier("island.approval.command")
            }
        case .mcp(let server, let tool, let arguments, _):
            VStack(alignment:.leading,spacing:8) {
                LabeledContent("MCP server") { Text(verbatim:server) }
                LabeledContent("Tool") { Text(verbatim:tool) }
                Text(verbatim:arguments).font(.callout.monospaced()).accessibilityIdentifier("island.approval.arguments")
            }
        case .write(let target, let contents, let truncated):
            VStack(alignment:.leading,spacing:8) {
                LabeledContent("File to write") { Text(verbatim:target).textSelection(.enabled) }
                    .accessibilityIdentifier("island.approval.write.target")
                if contents.isEmpty {
                    Text("Empty proposed file").font(.caption)
                } else {
                    Text("Proposed contents (credentials masked)").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim:contents).font(.caption.monospaced()).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityIdentifier("island.approval.write.contents")
                }
                if truncated {
                    Text("Open the terminal to review the complete write.").font(.caption).foregroundStyle(.secondary)
                }
            }
        case .unavailable: EmptyView()
        }
    }

    private func number(_ number: Int?) -> some View {
        Text(verbatim:number.map(String.init) ?? "")
            .foregroundStyle(.secondary).frame(width:64,alignment:.trailing)
    }
}

private struct IslandWriteDenialView: View {
    let editor: IslandWriteDenialEditor
    let controller: IslandPanelController
    let waiting: Bool
    @State private var reason = ""
    private var valid: Bool { editor.presentation.request.acceptsWriteDenialReason(reason) }

    var body: some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                IslandResponseTextField(text:$reason,submit:nil,label:String(localized:"Reason for denial"),
                                        identifier:"island.approval.reason.field").frame(height:24)
                Text(!reason.isEmpty && !valid
                     ? LocalizedStringKey("Enter one line of plain text, up to 1 KB.")
                     : "Recognized secrets are masked.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            TimelineView(.periodic(from:.now,by:1)) { context in
                HStack {
                    Button("Cancel") { controller.cancelWriteDenial(editor) }
                        .accessibilityIdentifier("island.approval.reason.cancel")
                    Spacer()
                    Button("Deny and send reason") { controller.sendWriteDenial(editor,text:reason) }
                        .disabled(!valid || waiting || editor.presentation.request.expires <= context.date
                                  || controller.isArmingDecision(editor.presentation))
                        .accessibilityIdentifier("island.approval.reason.send")
                }.buttonStyle(.borderless).font(.caption).padding(.horizontal,14)
                    .frame(height:IslandMonitorLayout.footer)
            }
        }
    }
}

struct IslandQuestionPreview: View {
    let controller: IslandPanelController
    let screen: UInt32
    let draft: IslandQuestionDraft
    let available: CGFloat
    let presentation: IslandQualificationPresentation?
    let queue: IslandApprovalQueue?
    let showsWaiting: Bool
    @State private var other = ""
    private static let header: CGFloat = 56
    private static let row: CGFloat = 44

    static func fitsChoices(height: CGFloat) -> Bool {
        height >= header+IslandMonitorLayout.footer+2*row+IslandMonitorLayout.rowSpacing
    }

    static func fitsWaiting(height: CGFloat, count: Int) -> Bool {
        IslandQueueLayout.fits(count:count,room:height-header-IslandMonitorLayout.footer-2*row-IslandMonitorLayout.rowSpacing)
    }

    private var editing: Bool { controller.questionEditor == screen }
    private var fitsChoices: Bool { Self.fitsChoices(height:available) }
    private var waitingForWrite: Bool {
        guard let presentation else { return false }
        return controller.model.islandIntegration.qualificationInFlight == presentation.request.id
    }
    private var live: Bool { presentation?.request.isRespondQuestion == true }
    private var validDraft: Bool {
        presentation.map { IslandPermissionQualification.canSend(draft,for:$0.request) } ?? false
    }
    private var canSend: Bool { fitsChoices && !waitingForWrite && validDraft }

    private func edit(_ action: () -> Void) {
        if controller.isCurrentQuestionView(presentation), !waitingForWrite { action() }
    }

    var body: some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(live ? LocalizedStringKey("Claude question") : presentation == nil ? "Question preview" : "Test question")
                        .accessibilityIdentifier("island.question.heading")
                    Spacer(minLength:6)
                    if let queue { IslandQueuePosition(total:queue.waitingCount+1) }
                    Text("\(draft.step+1) of \(draft.questions.count)").monospacedDigit()
                        .accessibilityIdentifier("island.question.step")
                }.font(.caption.weight(.semibold))
                Text(verbatim:draft.question.prompt).font(.caption).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("island.question.prompt")
            }.padding(.horizontal,14).frame(height:Self.header)

            if draft.ready, presentation != nil {
                reviewAnswers
            } else if draft.ready {
                Text("Answers ready in this preview.").font(.caption).padding(.horizontal,14)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .accessibilityIdentifier("island.question.ready")
            } else if !fitsChoices {
                Text("Question options unavailable here.").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity)
                    .accessibilityIdentifier("island.question.summary")
            } else if editing {
                VStack(alignment:.leading,spacing:8) {
                    IslandResponseTextField(text:$other,submit:{ text in
                        edit { controller.saveQuestionOther(text,on:screen) }
                    },label:String(localized:"Other answer"),identifier:"island.question.other.field").frame(height:24)
                    if !other.isEmpty && !controller.acceptsQuestionOther(other) {
                        Text(live ? LocalizedStringKey("Use plain text up to 1 KB, or answer in terminal.")
                                  : "Enter a nonempty answer under 4 KB.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal,14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:IslandMonitorLayout.rowSpacing) {
                        if live {
                            Text(verbatim:draft.question.prompt).font(.caption).fixedSize(horizontal:false,vertical:true)
                        }
                        ForEach(draft.question.options.indices,id:\.self) { index in option(index) }
                        HStack(spacing:10) {
                            Button {
                                edit {
                                    other = draft.answer.other ?? ""
                                    controller.beginQuestionText(on:screen)
                                }
                            } label: {
                                Text(draft.answer.other == nil ? "Other…" : "Edit other answer")
                            }.accessibilityIdentifier("island.question.other.open")
                            if draft.answer.other != nil {
                                Button("Remove other answer") { edit(controller.removeQuestionOther) }
                                    .accessibilityIdentifier("island.question.other.remove")
                            }
                        }.font(.caption).padding(.vertical,4)
                        if controller.questionInputUnavailable {
                            HStack {
                                Text("Open Dashboard to enter Other, or answer in terminal.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Open Dashboard") { controller.dashboard() }.font(.caption)
                            }
                        }
                        if let queue, showsWaiting { IslandQueueWaitingRows(queue:queue) }
                    }.padding(.horizontal,14)
                }.accessibilityIdentifier("island.question.body")
                    .id(draft.step)
            }

            HStack(spacing:12) {
                Button("Collapse") { edit(controller.close) }.accessibilityIdentifier("island.question.close")
                if let presentation {
                    Button("Answer in terminal") { controller.releaseQuestion(presentation) }
                        .disabled(waitingForWrite).accessibilityIdentifier("island.question.terminal")
                }
                Spacer(minLength:4)
                if draft.ready {
                    Button("Edit answers") { edit(controller.previousQuestion) }
                        .disabled(waitingForWrite).accessibilityIdentifier("island.question.previous")
                    if let presentation {
                        Button("Send answers") { controller.sendQuestion(presentation,draft:draft) }
                            .disabled(!canSend || controller.isArmingDecision(presentation))
                            .accessibilityIdentifier("island.question.send")
                    }
                } else if editing {
                    Button("Cancel") { edit { controller.finishQuestionText(on:screen) } }
                        .accessibilityIdentifier("island.question.other.cancel")
                    Button("Use answer",action:save).disabled(!controller.acceptsQuestionOther(other))
                        .accessibilityIdentifier("island.question.other.use")
                } else if fitsChoices {
                    if draft.step > 0 {
                        Button("Previous") { edit(controller.previousQuestion) }
                            .accessibilityIdentifier("island.question.previous")
                    }
                    Button {
                        edit(controller.advanceQuestion)
                    } label: {
                        Text(draft.step+1 == draft.questions.count ? "Prepare answers" : "Next")
                    }.disabled(!draft.canAdvance).accessibilityIdentifier("island.question.next")
                } else {
                    Button("Open Dashboard") { controller.dashboard() }.accessibilityIdentifier("island.question.dashboard")
                }
            }.buttonStyle(.borderless).font(.caption)
                .padding(.horizontal,14).frame(height:IslandMonitorLayout.footer)
        }.accessibilityElement(children:.contain).accessibilityIdentifier("island.question.preview")
    }

    private var reviewAnswers: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:8) {
                ForEach(draft.questions.indices,id:\.self) { index in
                    let question = draft.questions[index], answer = draft.answers[index]
                    let values = live ? answer.values(for:question)
                        : answer.options.sorted().map { question.options[$0].title } + [answer.other].compactMap { $0 }
                    VStack(alignment:.leading,spacing:2) {
                        Text(verbatim:question.prompt).fontWeight(.semibold)
                        Text(verbatim:values.joined(separator:", "))
                    }
                }
                if let queue, showsWaiting { IslandQueueWaitingRows(queue:queue) }
                if !validDraft {
                    Text(live ? LocalizedStringKey("This answer cannot be sent here. Answer in terminal.")
                              : "Only the fixed test answer can be sent.").foregroundStyle(.secondary)
                }
            }.font(.caption).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,14)
        }.accessibilityIdentifier("island.question.review")
    }

    private func save() {
        guard editing else { return }
        edit { controller.saveQuestionOther(other,on:screen) }
    }

    private func option(_ index: Int) -> some View {
        let value = draft.question.options[index]
        let selected = draft.answer.options.contains(index)
        let icon = draft.question.multiple ? (selected ? "checkmark.square.fill" : "square")
            : (selected ? "largecircle.fill.circle" : "circle")
        return Button {
            edit { controller.chooseQuestionOption(index) }
        } label: {
            HStack(spacing:8) {
                Image(systemName:icon).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:value.title).font(.caption.weight(.semibold)).lineLimit(live ? nil : 1)
                    if let detail = value.detail {
                        Text(verbatim:detail).font(.caption2).foregroundStyle(.secondary).lineLimit(live ? nil : 1)
                    }
                }
                Spacer(minLength:4)
                Text(verbatim:(index+1).formatted()).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.padding(.horizontal,10).padding(.vertical,live ? 6 : 0).frame(minHeight:Self.row)
                .fixedSize(horizontal:false,vertical:true)
                .background(selected ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(selected ? Text("Selected") : Text("Not selected"))
            .accessibilityIdentifier("island.question.option.\(index+1)")
    }
}

/// The panel is already key when this field is inserted. Request its native
/// field editor after attachment, and keep marked IME text in that editor.
private struct IslandResponseTextField: NSViewRepresentable {
    @Binding var text: String
    let submit: ((String) -> Void)?
    let label, identifier: String

    final class Field: NSTextField {
        override var needsPanelToBecomeKey: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, window.isKeyWindow else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var view: IslandResponseTextField
        init(_ view: IslandResponseTextField) { self.view = view }

        func controlTextDidChange(_ message: Notification) {
            guard let field = message.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView {
                guard !editor.hasMarkedText() else { return }
                view.text = editor.string
            } else {
                view.text = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            view.text = textView.string
            view.submit?(textView.string)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string:text)
        field.isEditable = true
        field.isSelectable = true
        field.placeholderString = label
        field.setAccessibilityLabel(label)
        field.setAccessibilityIdentifier(identifier)
        field.usesSingleLineMode = true
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.view = self
        if field.currentEditor() == nil, field.stringValue != text { field.stringValue = text }
    }
}

private enum IslandFilter: String,CaseIterable {
    case all, needs, running
    var label: LocalizedStringResource {
        switch self { case .all:"All"; case .needs:"Needs you"; case .running:"Running" }
    }
}


private struct IslandSpinner: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeNSView(context: Context) -> IslandSpinnerMarks { .init(reduced:reduced) }
    func updateNSView(_ view: IslandSpinnerMarks, context: Context) { view.setReducedMotion(reduced) }
    static func dismantleNSView(_ view: IslandSpinnerMarks, coordinator: ()) { view.setReducedMotion(true) }
}

@MainActor private final class IslandSpinnerMarks: NSView {
    private let marks = (0..<4).map { _ in CALayer() }
    private var reduced: Bool

    init(reduced: Bool) {
        self.reduced = reduced
        super.init(frame:CGRect(x:0,y:0,width:9,height:9))
        wantsLayer = true
        for (i, mark) in marks.enumerated() {
            let x = i == 1 || i == 2 ? 5 : 0
            let y = i < 2 ? 5 : 0
            mark.frame = CGRect(x:x,y:y,width:4,height:4)
            mark.backgroundColor = NSColor(Color.green).cgColor
            layer?.addSublayer(mark)
        }
        updateMarks()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMarks()
    }

    func setReducedMotion(_ value: Bool) {
        guard reduced != value else { return }
        reduced = value
        updateMarks()
    }

    private func updateMarks() {
        let start = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, mark) in marks.enumerated() {
            mark.removeAnimation(forKey:"working-cycle")
            mark.opacity = i == 0 ? 1 : 0.36
            guard !reduced, window != nil else { continue }
            let pulse = CAKeyframeAnimation(keyPath:"opacity")
            pulse.keyTimes = [0,0.25,0.5,0.75,1]
            pulse.values = (0...4).map { $0 % 4 == i ? 1.0 : 0.36 }
            pulse.calculationMode = .linear
            pulse.timingFunction = CAMediaTimingFunction(name:.linear)
            pulse.duration = 1
            pulse.repeatCount = .infinity
            pulse.beginTime = mark.convertTime(start,from:nil)
            mark.add(pulse,forKey:"working-cycle")
        }
        CATransaction.commit()
    }
}
