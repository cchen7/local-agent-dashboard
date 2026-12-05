import ADCore
import ADIsland
import ADIngest
import ADStore
import AppKit
import SwiftUI

struct IslandSettingsPane: View {
    let model: DashboardModel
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
                Toggle("Compact ears",isOn:binding(\.compactEars))
                Picker("Right side",selection:binding(\.readout)) {
                    Text("Session count").tag(IslandReadout.count)
                    Text("Codex 5h used").tag(IslandReadout.codex)
                    Text("Today's estimated cost").tag(IslandReadout.cost)
                }
                Toggle("Allow window sharing", isOn:binding(\.allowCapture))
            }
            Section("Island sounds") {
                Toggle("Play island sounds",isOn:binding(\.sound))
                Toggle("Session started",isOn:binding(\.startSound))
                Toggle("Turn complete",isOn:binding(\.doneSound))
                Toggle("Turn failed",isOn:binding(\.failedSound))
                Slider(value:binding(\.volume),in:0...1) { Text("Volume") }
            }
            Section("Agent integration") {
                Text("Observe uses your local index. Terminal identity and permission requests require verified hooks.")
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}

struct IslandSurface: View {
    @Bindable var controller: IslandPanelController
    let screenID: UInt32
    let gap: CGFloat, top: CGFloat
    let compact: Bool, open: Bool, banner: Bool
    @State private var filter = IslandFilter.all
    @State private var resume: String?
    @State private var turn: (card: IslandCard, readout: IslandTurnReadout)?
    private var monitor: IslandMonitor { controller.monitor }
    private var rows: [IslandCard] {
        switch filter { case .all: monitor.live; case .running: monitor.live.filter { $0.status == .running }; case .needs: [] }
    }
    private var fiveHours: UsageHeadroom? { controller.usage?.limits.codex.first { $0.windowMinutes == 300 } }
    private var todayCost: String? {
        guard let total = controller.usage?.today, total.hasPricedUsage || total.unpricedTokens == 0 else { return nil }
        let amount = controller.model.pricing.currency.formattedMicroUSD(Decimal(total.costMicroUSD))
        return total.unpricedTokens > 0 ? amount + " · " + String(localized:"Partial estimate") : amount
    }
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing:0) {
                if open {
                    ears.foregroundStyle(.white).frame(height:top)
                    filters.padding(.horizontal,12).frame(height:IslandMonitorLayout.filters)
                    if geometry.size.height < top+IslandMonitorLayout.height(cardCount:1,compact:compact) {
                        Text("Open Dashboard to see all sessions").font(.caption).frame(maxHeight:.infinity)
                    } else if rows.isEmpty {
                        Text(filter == .needs ? "No requests in Observe" : "No active sessions")
                            .foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing:IslandMonitorLayout.rowSpacing) {
                                ForEach(rows) { card in cardRow(card,narrow:geometry.size.width < 560) }
                            }.padding(.horizontal,12)
                        }
                    }
                    footer.frame(height:IslandMonitorLayout.footer)
                } else if banner, let card = monitor.banner {
                    ears.frame(height:top)
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Image(systemName: card.status == .failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(card.status == .failed ? .red : .green)
                            Text(verbatim:card.title ?? card.id.agent.sessionName).font(.headline)
                            Spacer()
                            Text(card.status == .failed ? "Failed" : "Done").font(.caption)
                        }
                        if let project = card.project { Text(verbatim:project).font(.caption2).foregroundStyle(.secondary) }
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
                    Button { controller.open(screenID) } label: { ears.contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityIdentifier("island.collapsed")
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

    private var ears: some View {
        HStack(spacing:0) {
            HStack(spacing:4) {
                if !controller.model.islandPreferences.compactEars || open {
                    if monitor.mode == .working && !open {
                        IslandSpinner()
                    } else {
                        Image(systemName: monitor.mode == .failed ? "exclamationmark.circle.fill" : monitor.mode == .done ? "checkmark.circle.fill" : "square.grid.2x2.fill")
                            .font(.caption2).foregroundStyle(monitor.mode == .failed ? .red : .green)
                    }
                }
                if open { Text("\(monitor.live.filter { $0.status == .running }.count) running").lineLimit(1) }
                else {
                    ForEach(AgentKind.allCases.filter { kind in monitor.live.contains { $0.id.agent == kind } }.prefix(4),id:\.self) { kind in
                        Circle().fill(kind.sessionColor).frame(width:5,height:5)
                    }
                }
            }.frame(maxWidth:.infinity,alignment:open ? .leading : .center)
            Color.clear.frame(width:gap)
            Group {
                if open {
                    if let v = fiveHours { Text(verbatim:"Codex 5h " + (v.usedPercent/100).formatted(.percent.precision(.fractionLength(0)))) }
                    else { Text("Observe").foregroundStyle(.secondary) }
                } else {
                    switch controller.model.islandPreferences.readout {
                    case .count: Text(verbatim:monitor.live.count.formatted())
                    case .codex: Text(verbatim:fiveHours.map { ($0.usedPercent/100).formatted(.percent.precision(.fractionLength(0))) } ?? "—")
                    case .cost: Text(verbatim:todayCost ?? "—")
                    }
                }
            }.frame(maxWidth:.infinity,alignment:open ? .trailing : .center)
        }.padding(.horizontal,open ? 16 : 0).frame(maxWidth:.infinity).frame(height:top)
        .font(.caption.weight(.semibold)).monospacedDigit()
    }
    private var filters: some View {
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
            if controller.keyboardOrigin != nil {
                Text("Keyboard mode · Esc to close").font(.caption2).foregroundStyle(.secondary)
            }
            Button { controller.close() } label: { Image(systemName:"chevron.up") }
                .help("Collapse").buttonStyle(.plain).accessibilityIdentifier("island.close")
        }
    }
    private func cardRow(_ card: IslandCard, narrow: Bool) -> some View {
        Button { controller.dashboard(card.id) } label: {
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:7) {
                    Text(verbatim:card.id.agent.sessionInitials)
                        .font(.caption2.weight(.bold)).foregroundStyle(card.id.agent.sessionColor)
                        .frame(width:26,height:24).background(card.id.agent.sessionColor.opacity(0.18),in:RoundedRectangle(cornerRadius:7))
                    VStack(alignment:.leading,spacing:1) {
                        Text(verbatim:card.title ?? card.id.agent.sessionName).font(.callout.weight(.semibold)).lineLimit(1)
                        if !compact {
                            HStack(spacing:5) {
                                if let path = card.project { Text(verbatim:path).truncationMode(.middle) }
                                Text(verbatim:card.id.agent.sessionName)
                                if let start = card.started, start <= UsageRefresh.now {
                                    Text(Date(timeIntervalSince1970:Double(start)/1000),style:.relative)
                                }
                            }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength:4)
                    if narrow { Circle().fill(card.status.color).frame(width:6,height:6) }
                    else { Text(card.status.label).font(.caption2).foregroundStyle(card.status.color) }
                }
                if !compact, let prompt = card.prompt { Text(verbatim:prompt).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let tool = card.tool { Text(verbatim:tool).font(.caption.monospaced()).lineLimit(1) }
            }.padding(.horizontal,10).padding(.vertical,5)
            .frame(maxWidth:.infinity,alignment:.leading).frame(height:IslandMonitorLayout.rowHeight(compact:compact),alignment:.leading)
            .background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:12))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("island.card."+card.id.nativeID)
    }
    private var footer: some View {
        HStack(spacing:10) {
            Button("Open Dashboard") { controller.dashboard() }.accessibilityIdentifier("island.openDashboard")
            Spacer(minLength:2)
            if let reading = controller.usage {
                Text(verbatim:reading.today.counts.total.formatted(.number.notation(.compactName)) + " tok" + (todayCost.map { " · " + $0 } ?? ""))
                    .lineLimit(1).foregroundStyle(.secondary)
            }
            Button { controller.model.updateIsland { $0.sound.toggle() } } label: {
                Image(systemName:controller.model.islandPreferences.sound ? "speaker.wave.2" : "speaker.slash")
            }.help("Island sounds").accessibilityIdentifier("island.mute")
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

private enum IslandFilter: String,CaseIterable {
    case all, needs, running
    var label: LocalizedStringResource {
        switch self { case .all:"All"; case .needs:"Needs you"; case .running:"Running" }
    }
}


private struct IslandSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval:0.25,paused:reduced)) { tick in
            let step = reduced ? 0 : Int(tick.date.timeIntervalSince1970 * 4) % 4
            Canvas { ctx,_ in
                for i in 0..<4 {
                    let x = [0,5,5,0][i], y = [0,0,5,5][i]
                    ctx.fill(Path(CGRect(x:x,y:y,width:4,height:4)),with:.color(.green.opacity(i == step ? 1 : 0.36)))
                }
            }
        }.frame(width:9,height:9).accessibilityHidden(true)
    }
}
