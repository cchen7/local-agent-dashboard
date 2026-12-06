import ADBridgeKit
import ADHooksKit
import SwiftUI

/// Sheets for the in-App hook installer (DEV-161).
struct IslandHookSetupSheet: View {
    let setup: IslandHookSetup
    let sheet: IslandHookSetup.Sheet

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            switch sheet {
            case let .access(request): access(request)
            case let .preview(preview): self.preview(preview)
            case let .outcome(outcome): self.outcome(outcome)
            }
        }
        .padding(20).frame(width:560)
    }

    private static func name(_ agent: BridgeAgent) -> String {
        agent == .copilot ? "GitHub Copilot CLI" : agent.displayName
    }

    // MARK: Folder access

    @ViewBuilder private func access(_ request: IslandHookSetup.AccessRequest) -> some View {
        Text("Allow Access to Folders").font(.headline)
        Text("To change hooks, Agent Dashboard needs access to these folders. It writes only its own hook entries, backups and records, and shows each hook change before writing.")
            .fixedSize(horizontal:false,vertical:true)
        ForEach(request.folders,id:\.self) { folder in
            HStack {
                Text(verbatim:"~/" + folder.rawValue).font(.body.monospaced())
                Spacer()
                if folder == .dashboard {
                    Button("Create It…") { setup.createDashboardFolder() }
                        .accessibilityIdentifier("island.hooks.createDashboard")
                }
                Button("Grant Access…") { setup.requestAccess(folder) }
                    .accessibilityIdentifier("island.hooks.grant" + folder.rawValue)
            }
        }
        if request.folders.contains(.dashboard) {
            Text("If ~/.agent-dashboard does not exist yet, choose Create It….").font(.caption).foregroundStyle(.secondary)
        }
        if setup.createFailed {
            Text("The folder could not be created here. You can create it in Terminal, then grant access:")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            HStack {
                Text(verbatim:"mkdir -m 700 ~/.agent-dashboard").font(.caption.monospaced()).textSelection(.enabled)
                Button("Copy") { _ = SessionActionFooter.copy("mkdir -m 700 ~/.agent-dashboard") }
            }
        }
        HStack { Spacer(); Button("Cancel") { setup.dismiss() }.keyboardShortcut(.cancelAction) }
    }

    // MARK: Preview

    @ViewBuilder private func preview(_ preview: IslandHookSetup.Preview) -> some View {
        let changing = preview.plans.contains(where:\.changed)
        Text(preview.action == .install ? "Install Hooks?" : "Uninstall Hooks?").font(.headline)
        Text(preview.action == .install
             ? "Agent Dashboard adds non-blocking callbacks that only report activity. They never answer or block a request."
             : "Agent Dashboard removes only its own entries and restores each file it changed when that file is otherwise unchanged.")
            .fixedSize(horizontal:false,vertical:true)
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                ForEach(Array(preview.plans.enumerated()),id:\.offset) { _, plan in
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:Self.name(plan.agent)).font(.subheadline.weight(.semibold))
                        Text(verbatim:plan.agent.configPath).font(.caption.monospaced()).foregroundStyle(.secondary)
                        if plan.backupMissing {
                            Text("The original backup is missing: only Agent Dashboard's entries are removed; everything else stays as it is now.")
                                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                        }
                        if !plan.changed { Text("Already up to date").font(.caption).foregroundStyle(.secondary) }
                        ForEach(Array(plan.changes.enumerated()),id:\.offset) { _, change in row(change) }
                    }
                }
                ForEach(preview.skipped,id:\.self) { agent in
                    Text("Skipped \(Self.name(agent)): it cannot be changed now (a missing folder, no access, or an unsafe file).")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.frame(maxHeight:320)
        HStack {
            Spacer()
            if changing {
                Button("Cancel") { setup.dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("island.hooks.cancel")
                // Deliberately no default (Return) shortcut on the writing action.
                Button(preview.action == .install ? "Install" : "Uninstall") { setup.confirm(preview) }
                    .accessibilityIdentifier("island.hooks.confirm")
            } else {
                Button("Done") { setup.dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder private func row(_ change: BridgeInstaller.Change) -> some View {
        switch change {
        case let .link(name,repair):
            Label(repair ? "Back up and repair the helper link \(name)" : "Create the helper link \(name)",
                  systemImage:"link").font(.caption)
        case .createFile: Label("Create this hook file",systemImage:"doc.badge.plus").font(.caption)
        case .removeFile: Label("Remove this hook file (it did not exist before)",systemImage:"doc").font(.caption)
        case let .callback(event,entry,adding):
            DisclosureGroup {
                Text(verbatim:entry).font(.caption2.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
            } label: {
                Label(adding ? "Add callback \(event)" : "Remove callback \(event)",
                      systemImage:adding ? "plus.circle" : "minus.circle").font(.caption)
            }
        }
    }

    // MARK: Outcome

    @ViewBuilder private func outcome(_ outcome: IslandHookSetup.Outcome) -> some View {
        if let problem = outcome.problem {
            Text(outcome.action == .install ? "Hooks Were Not Installed" : "Hooks Were Not Uninstalled").font(.headline)
            Text(outcome.partial
                 ? "Some changes may not have completed. Agent Dashboard keeps a backup of each file it changed; check the status and try again."
                 : "No hook file was changed.")
                .fixedSize(horizontal:false,vertical:true)
            Text(Self.message(problem)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Spacer()
                Button("Close") { setup.dismiss() }.keyboardShortcut(.cancelAction)
                if problem == .changed || problem == .access {
                    Button("Try Again") { setup.start(outcome.action,agents:outcome.agents) }
                        .accessibilityIdentifier("island.hooks.retry")
                }
            }
        } else {
            Text(outcome.action == .install ? "Hooks Installed" : "Hooks Uninstalled").font(.headline)
            if outcome.action == .install {
                Text("Restart sessions that were already running so they report to Agent Dashboard.")
                if outcome.agents.contains(.codex) {
                    Text("When Codex CLI next starts, it asks you to review the new hooks. Choose Trust all.")
                }
                Text("If you move Agent Dashboard, uninstall first or install again from the new location.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Sessions that were already running may still try the removed hooks until restarted.")
            }
            HStack { Spacer(); Button("Done") { setup.dismiss() }.keyboardShortcut(.cancelAction) }
        }
    }

    private static func message(_ problem: IslandHookSetup.Problem) -> LocalizedStringResource {
        switch problem {
        case .unsafe: "A hook file is a link, has unsafe permissions, is not supported, or contains entries Agent Dashboard did not install."
        case .changed: "A file changed after the preview, or another install is running. Try again to see a new preview."
        case .unfinished: "An earlier uninstall did not finish. Choose Uninstall… to finish it, then install again."
        case .access: "Agent Dashboard cannot reach a needed folder. It may not exist, or access was not granted. Try again to grant access."
        case .moved: "Move Agent Dashboard to the Applications folder, open it from there, and try again."
        case .other: "The operation could not be completed."
        }
    }
}
