import Foundation
import Darwin
import Testing
@testable import ADBridgeKit
@testable import ADHooksCLI
@testable import ADHooksKit

private let fixtureInstallation = UUID()

private func temp() throws -> URL {
    let u = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return u
}
@Test func patchOnlyOwnedEntriesAndRestoreExactBytes() throws {
    let home = try temp(); defer { try? FileManager.default.removeItem(at: home) }
    let helper = home.appendingPathComponent("test.app/Contents/Helpers")
    try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
    for n in ["adb-hook","adb-hooks"] { try Data().write(to: helper.appendingPathComponent(n)); chmod(helper.appendingPathComponent(n).path,0o700) }
    let claude = home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: false)
    let file = claude.appendingPathComponent("settings.json")
    let original = Data("{\n  \"model\" : \"private-choice\",\n  \"hooks\": {\"SessionStart\":[{\"hooks\":[{\"type\":\"command\",\"command\":\"a user owned command\"}]}]}\n}\n".utf8)
    try original.write(to: file)
    let installer = BridgeInstaller(home: home, helpersDirectory: helper)
    let install = try installer.plan(.install, agent: .claude)
    #expect(!install.summary.contains("private-choice"))
    #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".agent-dashboard").path))
    try installer.apply(install)
    let installed = try Data(contentsOf: file)
    #expect(String(decoding: installed,as: UTF8.self).contains("\"model\" : \"private-choice\""))
    #expect(try installer.plan(.install, agent: .claude).changed == false)
    try installer.apply(try installer.plan(.uninstall, agent: .claude))
    #expect(try Data(contentsOf: file) == original)
    try installer.apply(try installer.plan(.install, agent: .claude))
    let revised = String(decoding: try Data(contentsOf: file), as: UTF8.self).replacingOccurrences(of: "private-choice",with:"later-user-choice")
    try Data(revised.utf8).write(to: file)
    try installer.apply(try installer.plan(.uninstall, agent: .claude))
    let final = String(decoding: try Data(contentsOf: file), as: UTF8.self)
    #expect(final.contains("later-user-choice")); #expect(final.contains("a user owned command"))
    #expect(!final.contains("adb-hook"))
}
@Test func invalidInputNeverProducesAnEventOrDecision() throws {
    let p = Data(#"{"session_id":"../escape","hook_event_name":"SessionStart"}"#.utf8)
    #expect(throws: BridgeFailure.self) { try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"SessionStart", input:p,environment:[:]) }
    #expect(throws: BridgeFailure.self) { try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"PermissionRequest",input:p,environment:[:]) }
    #expect(try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"SessionStart",input:p,environment:["GROK_SESSION_ID":"synthetic"]) == nil)
}

@Test("EXP-I6: iTerm2 uses the stable GUID rather than the positional prefix")
func iTermSessionIdentityRequiresTheQualifiedFormatAndScope() throws {
    let raw = Data(#"{"session_id":"fixture","hook_event_name":"SessionStart"}"#.utf8)
    let expected = UUID()
    func guid(_ first: String?, _ second: String?, program: String = "iTerm.app", tmux: Bool = false,
              pane: String? = nil) throws -> UUID? {
        var env = ["TERM_PROGRAM":program]
        env["ITERM_SESSION_ID"] = first; env["TERM_SESSION_ID"] = second
        if tmux { env["TMUX"] = "fixture" }
        env["TMUX_PANE"] = pane
        return try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"SessionStart",
                                     input:raw,environment:env,tty:"/dev/ttys016")?.terminal?.iTermSessionGUID
    }
    let original = "w1t2p0:"+expected.uuidString
    let moved = "w31t0p12:"+expected.uuidString
    #expect(try guid(original,original) == expected)
    #expect(try guid(moved,moved) == expected)
    #expect(try guid(original,nil) == nil)
    #expect(try guid(original,"w1t2p0:"+UUID().uuidString) == nil)
    #expect(try guid("w1p0:"+expected.uuidString,"w1p0:"+expected.uuidString) == nil)
    #expect(try guid("w1t2p0:not-a-guid","w1t2p0:not-a-guid") == nil)
    #expect(try guid(original,original,program:"Apple_Terminal") == nil)
    #expect(try guid(original,original,tmux:true) == nil)
    #expect(try guid(original,original,pane:"%12") == nil)
    #expect(try guid(original,original,pane:"malformed") == nil)

    // Older v1 records can carry a pane despite a false flag, or omit
    // the flag entirely. They still identify the app, but not a tab.
    let tokens = """
        "bundle_id":"com.googlecode.iterm2","tty":"/dev/ttys016",
        "terminal_session_id":"\(original)","iterm_session_id":"\(original)"
        """
    for fields in [tokens, tokens + #","inside_tmux":false,"tmux_pane":"%12""#] {
        let terminal = try JSONDecoder().decode(BridgeTerminal.self,from:Data("{\(fields)}".utf8))
        #expect(terminal.valid)
        #expect(terminal.iTermSessionGUID == nil)
    }
}

private func spoolFixture(_ root: URL) throws -> IslandSpool {
    for n in ["events","sessions"] {
        try FileManager.default.createDirectory(at:root.appendingPathComponent(n),withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    }
    return IslandSpool(directory:root)
}
private func event(_ native: String, at time: Date, cwd: String = "/demo", installation: UUID = fixtureInstallation) throws -> BridgeEvent {
    let object = ["session_id":"session-A","hook_event_name":native,"cwd":cwd,"prompt":"fictional secret free text"]
    return try #require(try BridgeInput.event(agent:.claude,installationID:installation,callback:native,input:JSONSerialization.data(withJSONObject:object),
                                               environment:["TERM_PROGRAM":"iTerm.app"],tty:"/dev/ttys016",now:time))
}
private func registeredSpoolFixture(_ path: URL, installation: UUID) throws -> IslandSpool {
    try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let spool = try spoolFixture(path)
    try fixtureRegister(installation,in:path)
    return spool
}
private func fixtureRegister(_ installation: UUID, in path: URL) throws {
    let status = BridgeInstallStatus(v:1,updatedAt:.now,agents:BridgeAgent.allCases.map { agent in
        .init(agent:agent,state:agent == .claude ? .installed : .notInstalled,
              configPath:agent.configPath,installationID:agent == .claude ? installation : nil)
    })
    let dir = try BridgeDirectory.anchor(path,privateMode:true)
    try dir.put(BridgeJSON.encode(status),name:"installer-status.json",existing:dir.read("installer-status.json"))
}

@Test("BR-2: a registered callback cannot write into a replacement spool")
func bridgeRegisteredWriterRejectsReplacedRoot() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let path = root.appendingPathComponent("island")
    let replacement = root.appendingPathComponent("replacement")
    let previous = root.appendingPathComponent("previous")
    let spool = try registeredSpoolFixture(path,installation:fixtureInstallation)
    let foreignID = UUID()
    _ = try registeredSpoolFixture(replacement,installation:foreignID)
    let outgoing = try event("SessionStart",at:.now)

    let staged = try spool.registeredWriter()
    try FileManager.default.moveItem(at:path,to:previous)
    try FileManager.default.moveItem(at:replacement,to:path)
    #expect(throws: BridgeFailure.changed) { try staged.record(outgoing) }
    #expect(try spool.consumeEvents().events.isEmpty)
    #expect(try spool.sessionSnapshot().isEmpty)
    #expect(try spool.installerStatus()?.installations[.claude] == foreignID)
    #expect(try IslandSpool(directory:previous).consumeEvents().events.isEmpty)
    let current = try event("SessionStart",at:.now,installation:foreignID)
    try spool.registeredWriter().record(current)
    #expect(try spool.consumeEvents().events.map(\.id) == [current.id])
}

@Test("BR-2: a registered writer refuses a replaced queue or recovery directory",
      arguments: ["events","sessions"])
func bridgeRegisteredWriterRejectsReplacedChild(_ name: String) throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let path = root.appendingPathComponent("island")
    let spool = try registeredSpoolFixture(path,installation:fixtureInstallation)
    let staged = try spool.registeredWriter()
    let child = path.appendingPathComponent(name), previous = root.appendingPathComponent("previous")
    try FileManager.default.moveItem(at:child,to:previous)
    try FileManager.default.createDirectory(at:child,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let outgoing = try event("SessionStart",at:.now)

    #expect(throws: BridgeFailure.changed) { try staged.record(outgoing) }
    #expect(try spool.consumeEvents().events.isEmpty)
    #expect(try spool.sessionSnapshot().isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath:previous.path).isEmpty)
}

@Test("BR-2: a staged writer checks the current registration before publishing")
func bridgeRegisteredWriterRechecksRegistration() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let path = root.appendingPathComponent("island")
    let spool = try registeredSpoolFixture(path,installation:fixtureInstallation)
    let staged = try spool.registeredWriter()
    let latest = UUID()
    try fixtureRegister(latest,in:path)
    try staged.record(event("SessionStart",at:.now))
    #expect(try spool.consumeEvents().events.isEmpty)
    #expect(try spool.sessionSnapshot().isEmpty)

    let current = try event("SessionStart",at:.now,installation:latest)
    try spool.registeredWriter().record(current)
    #expect(try spool.consumeEvents().events.map(\.id) == [current.id])
    #expect(try spool.sessionSnapshot().map(\.id) == [current.id])
}

@Test func ownerOnlyEventQueueAndSessionIdentitySurviveDrainAndRestart() throws {
    let root = try temp(); defer {try? FileManager.default.removeItem(at:root)}
    let spool = try spoolFixture(root), now=Date.now
    for (i,n) in ["SessionStart","UserPromptSubmit","SessionEnd"].enumerated() {
        try spool.record(event(n,at:now.addingTimeInterval(Double(i)/100)))
    }
    let events=root.appendingPathComponent("events")
    let firstFile=try #require(FileManager.default.contentsOfDirectory(at:events,includingPropertiesForKeys:nil).first)
    let bytes=try Data(contentsOf:firstFile)
    #expect(!String(decoding:bytes,as:UTF8.self).contains("fictional secret free text"))
    #expect((try FileManager.default.attributesOfItem(atPath:firstFile.path)[.posixPermissions] as? NSNumber)?.intValue==0o600)
    let first=try spool.consumeEvents(limit:1); #expect(first.events.map(\.event)==[.sessionStart]); #expect(first.hasMore)
    let rest=try spool.consumeEvents(); #expect(rest.events.map(\.event)==[.promptSubmit,.sessionEnd])
    #expect(first.events.first?.terminal?.tty=="/dev/ttys016")
    #expect(rest.events.allSatisfy { $0.terminal == nil }); #expect(!rest.hasMore)
    let restarted=try IslandSpool(directory:root).sessionSnapshot()
    #expect(restarted.map(\.event)==[.sessionEnd]); #expect(restarted.first?.terminal == nil)
    #expect(try spool.consumeEvents().events.isEmpty)
}
@Test func rejectUnknownSchemaOversizeWrongModeAndSymlinkWithoutTouchingReferent() throws {
    let root=try temp(); defer {try? FileManager.default.removeItem(at:root)}
    let spool=try spoolFixture(root), events=root.appendingPathComponent("events")
    func location() -> URL {events.appendingPathComponent("0000000000000123-"+UUID().uuidString+".json")}
    let future=location(), bad=location(), oversized=location(), symbolic=location(), sentinel=root.appendingPathComponent("sentinel")
    try Data(#"{"v":47}"#.utf8).write(to:future);chmod(future.path,0o600)
    try Data(#"{"v":1}"#.utf8).write(to:bad);chmod(bad.path,0o644)
    try Data(repeating:0,count:256*1024+1).write(to:oversized);chmod(oversized.path,0o600)
    try Data("do-not-change".utf8).write(to:sentinel)
    try FileManager.default.createSymbolicLink(at:symbolic,withDestinationURL:sentinel)
    let batch=try spool.consumeEvents()
    #expect(batch.events.isEmpty && batch.unknownVersion==1 && batch.rejected==3)
    #expect(try Data(contentsOf:sentinel)==Data("do-not-change".utf8))
    let stale=try event("SessionStart",at:.now.addingTimeInterval(-90000))
    try spool.record(stale); #expect(try spool.consumeEvents().events.isEmpty)
    #expect(try spool.sessionSnapshot().isEmpty)
    let privatePath="/example/"+"ghp_"+String(repeating:"X",count:30)
    #expect(try event("SessionStart",at:.now,cwd:privatePath).terminal?.cwd==nil)
}
@Test func installerRejectsReplacedConfigAndAmbiguousOwnership() throws {
    let root=try temp(); defer {try? FileManager.default.removeItem(at:root)}
    let profile=root.appendingPathComponent(".claude");try FileManager.default.createDirectory(at:profile,withIntermediateDirectories:false)
    let file=profile.appendingPathComponent("settings.json"), sentinel=root.appendingPathComponent("sentinel")
    let original=Data("{}".utf8); try original.write(to:sentinel)
    let installer=try installerFixture(root)
    try FileManager.default.createSymbolicLink(at:file,withDestinationURL:sentinel)
    #expect(throws:BridgeFailure.self){try installer.plan(.install,agent:.claude)}
    #expect(try Data(contentsOf:sentinel)==original)
    try FileManager.default.removeItem(at:file)
    try Data(#"{"hooks":{},"hooks":{}}"#.utf8).write(to:file)
    #expect(throws:BridgeFailure.self){try installer.plan(.install,agent:.claude)}
    try original.write(to:file);let preview=try installer.plan(.install,agent:.claude)
    let later=Data(#"{"setting":"later"}"#.utf8);try later.write(to:file)
    #expect(throws:BridgeFailure.changed){try installer.apply(preview)}
    #expect(try Data(contentsOf:file)==later)
}
@Test func watcherObservesFileWriteAndFinishesAfterDirectoryRemoval() async throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let spool=try spoolFixture(root), changes=try spool.changes()
    var it=changes.makeAsyncIterator()
    #expect(await it.next() != nil)
    try spool.record(event("SessionStart",at:.now))
    #expect(await it.next() != nil)
    let dir=root.appendingPathComponent("events")
    try FileManager.default.moveItem(at:dir,to:root.appendingPathComponent("events.old"))
    // Coalesced writes may precede the final rename notification.
    while await it.next() != nil {}
    #expect(throws:BridgeFailure.absent){try spool.changes()}
}

private func installerFixture(_ root: URL) throws -> BridgeInstaller {
    let helpers = root.appendingPathComponent("Test.app/Contents/Helpers")
    try FileManager.default.createDirectory(at:helpers,withIntermediateDirectories:true)
    for name in ["adb-hook","adb-hooks"] {
        let url=helpers.appendingPathComponent(name);try Data("fixture".utf8).write(to:url); chmod(url.path,0o700)
    }
    return BridgeInstaller(home:root,helpersDirectory:helpers)
}

@Test func concurrentCallbacksConvergeAndEndedOrExpiredSessionsNeverLendHints() async throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let spool=try spoolFixture(root), now=Date.now.addingTimeInterval(-2)
    try spool.record(event("SessionStart",at:now))
    try await withThrowingTaskGroup(of:Void.self) { group in
        for n in (1...32).reversed() {
            group.addTask {
                try spool.record(event(n==32 ? "SessionEnd" : "UserPromptSubmit", at:now.addingTimeInterval(Double(n)/100)))
            }
        }
        try await group.waitForAll()
    }
    let snapshot=try #require(spool.sessionSnapshot().first)
    #expect(snapshot.event == .sessionEnd && snapshot.terminal == nil)
    #expect(try spool.consumeEvents().events.count == 33)
    try spool.record(event("UserPromptSubmit",at:now.addingTimeInterval(1)))
    #expect(try spool.consumeEvents().events.first?.terminal == nil)
    let afterEnd = try spool.sessionSnapshot()
    #expect(afterEnd.map(\.event) == [.sessionEnd,.promptSubmit])
    #expect(afterEnd.allSatisfy { $0.terminal == nil })

    let other=try temp();defer {try? FileManager.default.removeItem(at:other)}
    let expired=try spoolFixture(other)
    try expired.record(event("SessionStart",at:now.addingTimeInterval(-86401)))
    try expired.record(event("UserPromptSubmit",at:now))
    #expect(try expired.consumeEvents().events.first?.terminal == nil)
    let afterExpiry = try expired.sessionSnapshot()
    #expect(afterExpiry.map(\.event) == [.promptSubmit])
    #expect(afterExpiry.first?.terminal == nil)
}

@Test("BR-2: a recovery backlog does not require full cleanup before publishing")
func recoveryBacklogConvergesAcrossCallbacksWithoutLosingTiedStarts() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at: root) }
    let spool = try spoolFixture(root)
    let now = Date.now.addingTimeInterval(-2)
    let tied = try (1...3).map { try event("SessionStart",at:now.addingTimeInterval(-1),cwd:"/demo/start-\($0)") }
    let journal = try BridgeDirectory.anchor(root,privateMode:true).child("sessions",privateMode:true)
        .child(IslandSpool.sessionName(tied[0]),create:true,privateMode:true)
    let older = try (1...96).map {
        try event($0 == 1 ? "SessionEnd" : "UserPromptSubmit",at:now.addingTimeInterval(-4 + Double($0)/100))
    }
    for entry in older + tied {
        try journal.put(BridgeJSON.encode(entry),name:IslandSpool.eventName(entry))
    }

    let incoming = try event("UserPromptSubmit",at:now)
    try spool.record(incoming)
    #expect(try spool.consumeEvents().events.map(\.id) == [incoming.id])
    let after = try journal.names().count
    #expect(after > older.count / 2 && after < older.count + tied.count + 1)

    let startIDs = Array(tied.map(\.id).sorted { $0.uuidString < $1.uuidString }.suffix(2))
    #expect(try spool.sessionSnapshot().map(\.id) == startIDs + [incoming.id])

    var latest = incoming
    for i in 1...12 {
        latest = try event("UserPromptSubmit",at:now.addingTimeInterval(Double(i)/100))
        try spool.record(latest)
    }
    #expect(try journal.names().count == 3)
    #expect(try spool.sessionSnapshot().map(\.id) == startIDs + [latest.id])
}

@Test func undeletableDirectoryDoesNotStarveQueueOrLoop() throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let spool=try spoolFixture(root), events=root.appendingPathComponent("events")
    let prefix=events.appendingPathComponent("0000000000000001-"+UUID().uuidString+".json")
    try FileManager.default.createDirectory(at:prefix,withIntermediateDirectories:false)
    try spool.record(event("SessionStart",at:.now))
    let first=try spool.consumeEvents(limit:1)
    #expect(first.rejected==1 && first.hasMore)
    let next=try spool.consumeEvents(limit:1)
    #expect(next.events.count==1 && !next.hasMore)
    let idle=try spool.consumeEvents(limit:1);#expect(idle.rejected==0 && !idle.hasMore)
    try FileManager.default.removeItem(at:prefix)
    try Data(#"{"v":90}"#.utf8).write(to:prefix);chmod(prefix.path,0o600)
    #expect(try spool.consumeEvents(limit:1).unknownVersion==1)
}

@Test func linkHealthRepairIsExplicitAndHelperMustExist() throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let installer=try installerFixture(root), fm=FileManager.default
    try fm.createDirectory(at:root.appendingPathComponent(".claude"),withIntermediateDirectories:false)
    try installer.apply(try installer.plan(.install,agent:.claude))
    func state() -> BridgeInstallState? {installer.status().agents.first(where:{$0.agent == .claude})?.state}
    #expect(state() == .installed)
    let link=root.appendingPathComponent(".agent-dashboard/bin/adb-hook")
    try fm.removeItem(at:link);#expect(state() == .error)
    let repair=try installer.plan(.install,agent:.claude);#expect(repair.changed)
    try installer.apply(repair);#expect(state() == .installed)
    try fm.removeItem(at:link)
    try fm.createSymbolicLink(at:link,withDestinationURL:root.appendingPathComponent("someone-elses-tool"))
    #expect(state() == .error)
    try installer.apply(try installer.plan(.install,agent:.claude));#expect(state() == .installed)
    #expect(try fm.contentsOfDirectory(atPath:link.deletingLastPathComponent().path).contains(where:{$0.hasPrefix("adb-hook.adb-backup-")}))
    let binary=root.appendingPathComponent("Test.app/Contents/Helpers/adb-hook")
    try fm.removeItem(at:binary);#expect(state() == .error)
    #expect(throws:BridgeFailure.notBundled){try installer.plan(.install,agent:.claude)}
}

@Test func uninstallKeepsUserAuthoredActionOnSameObjectAndDetectsModeDrift() throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let installer=try installerFixture(root), fm=FileManager.default
    for dir in [".copilot",".claude"] {try fm.createDirectory(at:root.appendingPathComponent(dir),withIntermediateDirectories:false)}
    try installer.apply(try installer.plan(.install,agent:.copilot))
    let cop=root.appendingPathComponent(".copilot/hooks/agent-dashboard.json")
    var document=try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:cop)) as? [String:Any])
    var hooks=try #require(document["hooks"] as? [String:[[String:Any]]])
    var items=try #require(hooks["sessionStart"]);items[0]["powershell"]="user supplied";hooks["sessionStart"]=items
    document["hooks"]=hooks;try JSONSerialization.data(withJSONObject:document).write(to:cop)
    try installer.apply(try installer.plan(.uninstall,agent:.copilot))
    let remaining=String(decoding:try Data(contentsOf:cop),as:UTF8.self)
    #expect(remaining.contains("user supplied") && !remaining.contains("adb-hook"))
    let claude=root.appendingPathComponent(".claude/settings.json")
    try Data("{}".utf8).write(to:claude); chmod(claude.path,0o600)
    let pending=try installer.plan(.install,agent:.claude); chmod(claude.path,0o640)
    #expect(throws:BridgeFailure.changed){try installer.apply(pending)}
    try installer.apply(try installer.plan(.install,agent:.claude))
    let userModified=String(decoding:try Data(contentsOf:claude),as:UTF8.self)
        .replacingOccurrences(of:"\"type\":\"command\"",with:"\"type\":\"command\",\"userOwned\":true")
    try Data(userModified.utf8).write(to:claude)
    #expect(throws:BridgeFailure.unowned){try installer.plan(.uninstall,agent:.claude)}
    #expect(try Data(contentsOf:claude)==Data(userModified.utf8))
}

@Test func caseDistinctNativeIDsAreDifferentOnCaseInsensitiveVolumes() throws {
    let root=try temp();defer {try? FileManager.default.removeItem(at:root)}
    let spool=try spoolFixture(root), now=Date.now
    for session in ["Example-A","example-a"] {
        let bytes=try JSONSerialization.data(withJSONObject:["session_id":session,"hook_event_name":"SessionStart"])
        let e=try #require(try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"SessionStart",input:bytes,environment:[:],now:now))
        try spool.record(e)
    }
    #expect(Set(try spool.sessionSnapshot().map(\.sessionID)) == ["Example-A","example-a"])
}

@Test func movingBundleStillAllowsCleanUninstallAndFreshRegistration() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let app = root.appendingPathComponent("Test.app"), moved = root.appendingPathComponent("Moved.app")
    let installer = try installerFixture(root), fm = FileManager.default
    try fm.createDirectory(at:root.appendingPathComponent(".claude"),withIntermediateDirectories:false)
    let cfg = root.appendingPathComponent(".claude/settings.json"), original = Data("{\"user\":true}\n".utf8)
    try original.write(to:cfg)
    try installer.apply(installer.plan(.install,agent:.claude))
    let first = try #require(installer.status().installations[.claude])
    #expect(try installer.plan(.install,agent:.claude).changed == false)
    #expect(installer.status().installations[.claude] == first)

    try fm.moveItem(at:app,to:moved)
    let movedInstaller = BridgeInstaller(home:root,helpersDirectory:moved.appendingPathComponent("Contents/Helpers"))
    try movedInstaller.apply(movedInstaller.plan(.uninstall,agent:.claude))
    #expect(try Data(contentsOf:cfg) == original)
    let bin = try BridgeDirectory.anchor(root.appendingPathComponent(".agent-dashboard/bin"))
    #expect(try bin.linkTarget("adb-hook") == nil) // fileExists would miss a dangling link.
    #expect(try bin.linkTarget("adb-hooks") == nil)
    try movedInstaller.apply(movedInstaller.plan(.install,agent:.claude))
    let second = try #require(movedInstaller.status().installations[.claude])
    #expect(second != first)
    #expect(String(decoding: try Data(contentsOf:cfg),as:UTF8.self).contains(second.uuidString))
}

@Test func failedUninstallRemainsRevokedAfterStatusRefresh() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let profile = root.appendingPathComponent(".claude"), fm = FileManager.default
    try fm.createDirectory(at:profile,withIntermediateDirectories:false)
    let cfg = profile.appendingPathComponent("settings.json"), original = Data("{}\n".utf8)
    try original.write(to:cfg)
    let installer = try installerFixture(root)
    try installer.apply(installer.plan(.install,agent:.claude))
    let first = try #require(installer.status().installations[.claude])
    let uninstall = try installer.plan(.uninstall,agent:.claude)
    try fm.setAttributes([.posixPermissions:0o500],ofItemAtPath:profile.path)
    do {
        defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:profile.path) }
        #expect(throws:BridgeFailure.denied) { try installer.apply(uninstall) }
        #expect(try installer.refreshStatus().installations[.claude] == nil)
        #expect(throws:BridgeFailure.changed) { try installer.plan(.install,agent:.claude) }
    }
    try installer.apply(installer.plan(.uninstall,agent:.claude))
    #expect(try Data(contentsOf:cfg) == original)
    try installer.apply(installer.plan(.install,agent:.claude))
    let next = try #require(installer.status().installations[.claude])
    #expect(next != first)
}

@Test("IN-6: status from a second copy of the App keeps a working registration")
func statusFromAnotherAppCopyKeepsTheInstallation() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let fm = FileManager.default
    try fm.createDirectory(at:root.appendingPathComponent(".claude"),withIntermediateDirectories:false)
    let first = try installerFixture(root)
    try first.apply(first.plan(.install,agent:.claude))
    let installation = try #require(first.status().installations[.claude])
    let other = root.appendingPathComponent("Other.app/Contents/Helpers")
    try fm.createDirectory(at:other,withIntermediateDirectories:true)
    for name in ["adb-hook","adb-hooks"] {
        let url = other.appendingPathComponent(name); try Data("other".utf8).write(to:url); chmod(url.path,0o700)
    }
    let second = BridgeInstaller(home:root,helpersDirectory:other)
    #expect(try second.refreshStatus().installations[.claude] == installation)
    #expect(first.status().installations[.claude] == installation)
    // Once the linked copy is gone, the registration really is broken.
    try fm.removeItem(at:root.appendingPathComponent("Test.app"))
    #expect(second.status().agents.first(where:{ $0.agent == .claude })?.state == .error)
    // Installing from the remaining copy repairs the links.
    try second.apply(second.plan(.install,agent:.claude))
    #expect(second.status().installations[.claude] == installation)
}

@Test("IN-2/IN-3: a deleted backup still allows removing only the owned entries")
func uninstallWithoutBackupRemovesOnlyOwnedEntries() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let fm = FileManager.default, profile = root.appendingPathComponent(".claude")
    try fm.createDirectory(at:profile,withIntermediateDirectories:false)
    let cfg = profile.appendingPathComponent("settings.json")
    try Data("{\"user\":true}\n".utf8).write(to:cfg)
    let installer = try installerFixture(root)
    try installer.apply(installer.plan(.install,agent:.claude))
    for name in try fm.contentsOfDirectory(atPath:profile.path) where name.hasPrefix("settings.json.adb-backup-") {
        try fm.removeItem(at:profile.appendingPathComponent(name))
    }
    let plan = try installer.plan(.uninstall,agent:.claude)
    #expect(plan.changed && plan.summary.contains("Backup not found"))
    try installer.apply(plan)
    let remaining = String(decoding:try Data(contentsOf:cfg),as:UTF8.self)
    #expect(remaining.contains("\"user\"") && !remaining.contains("adb-hook"))
    #expect(installer.status().agents.first(where:{ $0.agent == .claude })?.state == .notInstalled)
    #expect(try installer.plan(.install,agent:.claude).changed)
}

@Test("IN-5: confirmed changes print the remaining steps")
func installerFollowUpNamesTheRemainingSteps() {
    #expect(followUp(.install,agents:[.claude]).contains("Claude Code sessions that were already running"))
    #expect(!followUp(.install,agents:[.claude]).contains("Copilot"))
    #expect(followUp(.install,agents:[.claude,.copilot]).contains("Claude Code and Copilot CLI"))
    #expect(followUp(.install,agents:[.copilot]).contains("Choose hook folder"))
    #expect(followUp(.uninstall,agents:[.copilot]).contains("Copilot CLI sessions"))
}

// EXP-I1 (Claude Code CLI 2.1.337): sanitized shapes of the observed callbacks.
private func claudeCallback(_ name: String, _ extra: [String:String] = [:]) throws -> Data {
    var object = ["session_id":"synthetic-session","hook_event_name":name,"prompt_id":"synthetic-turn",
                  "cwd":"/synthetic/work","transcript_path":"/synthetic/transcript.jsonl"]
    object.merge(extra) { $1 }
    return try JSONSerialization.data(withJSONObject:object)
}

@Test("EXP-I1: a permission notice, Stop and StopFailure become content-free events")
func claudeAttentionAndTurnEndCallbacks() throws {
    func parse(_ name: String, _ extra: [String:String] = [:]) throws -> BridgeEvent? {
        try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:name,
                              input:claudeCallback(name,extra),environment:[:])
    }
    let notice = try #require(try parse("Notification",["notification_type":"permission_prompt",
                                                        "message":"Claude needs your permission"]))
    #expect(notice.event == .permissionNotice && notice.terminal == nil && notice.sessionID == "synthetic-session")
    // Idle reminders and other notices are not a pending terminal decision.
    #expect(try parse("Notification",["notification_type":"idle_prompt","message":"Claude is waiting for your input"]) == nil)
    #expect(try parse("Notification",["message":"no type"]) == nil)
    #expect(try parse("Stop",["last_assistant_message":"fictional reply text","stop_hook_active":"false"])?.event == .turnStop)
    #expect(try parse("StopFailure",["error":"unknown","last_assistant_message":"fictional error text"])?.event == .turnFail)
    let encoded = String(decoding:try BridgeJSON.encode(try #require(try parse("Stop",["last_assistant_message":"fictional reply text"]))),as:UTF8.self)
    #expect(!encoded.contains("fictional") && !encoded.contains("synthetic-turn") && !encoded.contains("/synthetic"))
    // A mismatched event name, an unregistered callback and Copilot names stay rejected.
    #expect(throws: BridgeFailure.self) {
        try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"Stop",input:claudeCallback("Notification"),environment:[:])
    }
    #expect(throws: BridgeFailure.self) {
        try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:"SubagentStop",input:claudeCallback("SubagentStop"),environment:[:])
    }
    #expect(throws: BridgeFailure.self) {
        try BridgeInput.event(agent:.copilot,installationID:fixtureInstallation,callback:"Stop",input:claudeCallback("Stop"),environment:[:])
    }
}

@Test("EXP-I1: recovery keeps the start boundary when a turn ends after it")
func recoveryKeepsStartWhenTurnEnds() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let spool = try spoolFixture(root), now = Date.now
    try spool.record(event("SessionStart",at:now))
    try spool.record(event("UserPromptSubmit",at:now.addingTimeInterval(0.01)))
    for (i,(name,extra)) in [("Notification",["notification_type":"permission_prompt"]),("Stop",[:])].enumerated() {
        let e = try #require(try BridgeInput.event(agent:.claude,installationID:fixtureInstallation,callback:name,
                                                   input:claudeCallback(name,extra.merging(["session_id":"session-A"]) { $1 }),
                                                   environment:[:],now:now.addingTimeInterval(0.02+Double(i)/100)))
        try spool.record(e)
    }
    let recovered = try IslandSpool(directory:root).sessionSnapshot()
    #expect(recovered.map(\.event) == [.sessionStart,.turnStop])
    #expect(recovered.first?.terminal?.tty == "/dev/ttys016")
}

@Test("IN-6: an older three-callback registration stays installed and reports an update")
func olderRegistrationReportsUpdateAndReinstallAddsCallbacks() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let fm = FileManager.default
    try fm.createDirectory(at:root.appendingPathComponent(".claude"),withIntermediateDirectories:false)
    let installer = try installerFixture(root)
    try installer.apply(installer.plan(.install,agent:.claude))
    func row() -> BridgeInstallRow? { installer.status().agents.first(where:{ $0.agent == .claude }) }
    #expect(row()?.state == .installed && row()?.updateAvailable == false)
    // Simulate a registration written before Notification/Stop/StopFailure existed.
    let cfg = root.appendingPathComponent(".claude/settings.json")
    var document = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:cfg)) as? [String:Any])
    var hooks = try #require(document["hooks"] as? [String:Any])
    for name in ["Notification","Stop","StopFailure"] { hooks.removeValue(forKey:name) }
    document["hooks"] = hooks
    try JSONSerialization.data(withJSONObject:document).write(to:cfg)
    let installation = try #require(row()?.installationID)
    #expect(row()?.state == .installed && row()?.updateAvailable == true && row()?.installationID == installation)
    let upgrade = try installer.plan(.install,agent:.claude)
    #expect(upgrade.changed && upgrade.summary.contains("+ Stop:") && !upgrade.summary.contains("+ SessionStart:"))
    try installer.apply(upgrade)
    #expect(row()?.state == .installed && row()?.updateAvailable == false && row()?.installationID == installation)
    #expect(try installer.plan(.install,agent:.claude).changed == false)
    // An owned later callback that the user customized is not silently accepted.
    var edited = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:cfg)) as? [String:Any])
    var editedHooks = try #require(edited["hooks"] as? [String:[[String:Any]]])
    var stop = try #require(editedHooks["Stop"]?.first?["hooks"] as? [[String:Any]])
    stop[0]["timeout"] = 5
    editedHooks["Stop"] = [["hooks":stop]]
    edited["hooks"] = editedHooks
    try JSONSerialization.data(withJSONObject:edited).write(to:cfg)
    #expect(row()?.state == .error)
}

// EXP-I1 (Copilot CLI 1.0.89): sanitized shapes of the observed callbacks.
private func copilotCallback(_ extra: [String:Any] = [:]) throws -> Data {
    var object: [String:Any] = ["sessionId":"synthetic-session","timestamp":1_700_000_000_000,"cwd":"/synthetic/work"]
    object.merge(extra) { $1 }
    return try JSONSerialization.data(withJSONObject:object)
}

@Test("EXP-I1: Copilot permission notices and agentStop become content-free events")
func copilotAttentionAndTurnEndCallbacks() throws {
    func parse(_ name: String, _ extra: [String:Any] = [:]) throws -> BridgeEvent? {
        try BridgeInput.event(agent:.copilot,installationID:fixtureInstallation,callback:name,
                              input:copilotCallback(extra),environment:[:])
    }
    let notice = try #require(try parse("notification",["hook_event_name":"Notification","notification_type":"permission_prompt",
                                                        "title":"Permission needed","message":"fictional command text"]))
    #expect(notice.event == .permissionNotice && notice.terminal == nil && notice.sessionID == "synthetic-session")
    #expect(try parse("notification",["notification_type":"idle_prompt","message":"fictional"]) == nil)
    let stop = try #require(try parse("agentStop",["stopReason":"end_turn","stop_hook_active":false,
                                                   "transcriptPath":"/synthetic/events.jsonl"]))
    #expect(stop.event == .turnStop)
    let encoded = String(decoding:try BridgeJSON.encode(stop),as:UTF8.self) + String(decoding:try BridgeJSON.encode(notice),as:UTF8.self)
    #expect(!encoded.contains("fictional") && !encoded.contains("/synthetic") && !encoded.contains("end_turn"))
    // errorOccurred repeats once per retry and does not end a turn; it is not registered.
    #expect(throws: BridgeFailure.self) {
        try parse("errorOccurred",["errorContext":"model_call","recoverable":true])
    }
}

@Test("EXP-I1: recovery replays the Copilot prompt that its lazy start follows")
func recoveryKeepsCopilotPromptBeforeLazyStart() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let spool = try spoolFixture(root), now = Date.now
    for (i,name) in ["userPromptSubmitted","sessionStart"].enumerated() {
        let e = try #require(try BridgeInput.event(agent:.copilot,installationID:fixtureInstallation,callback:name,
                                                   input:copilotCallback(["source":"new"]),environment:["TERM_PROGRAM":"iTerm.app"],
                                                   now:now.addingTimeInterval(Double(i)/50)))
        try spool.record(e)
    }
    #expect(try IslandSpool(directory:root).sessionSnapshot().map(\.event) == [.promptSubmit,.sessionStart])
    // An end between the prompt and a later start keeps only that start.
    let other = try temp(); defer { try? FileManager.default.removeItem(at:other) }
    let separated = try spoolFixture(other)
    for (i,name) in ["userPromptSubmitted","sessionEnd","sessionStart"].enumerated() {
        let e = try #require(try BridgeInput.event(agent:.copilot,installationID:fixtureInstallation,callback:name,
                                                   input:copilotCallback(["source":"resume"]),environment:["TERM_PROGRAM":"iTerm.app"],
                                                   now:now.addingTimeInterval(Double(i)/50)))
        try separated.record(e)
    }
    #expect(try IslandSpool(directory:other).sessionSnapshot().map(\.event) == [.sessionStart])
}

@Test("IN-6: a Copilot install registers notification and agentStop; an older file reports an update")
func copilotInstallRegistersAttentionCallbacks() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    try FileManager.default.createDirectory(at:root.appendingPathComponent(".copilot"),withIntermediateDirectories:false)
    let installer = try installerFixture(root)
    try installer.apply(installer.plan(.install,agent:.copilot))
    func row() -> BridgeInstallRow? { installer.status().agents.first(where:{ $0.agent == .copilot }) }
    let file = root.appendingPathComponent(".copilot/hooks/agent-dashboard.json")
    var document = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
    var hooks = try #require(document["hooks"] as? [String:Any])
    #expect(Set(hooks.keys) == ["sessionStart","userPromptSubmitted","sessionEnd","notification","agentStop"])
    #expect(row()?.state == .installed && row()?.updateAvailable == false)
    for name in ["notification","agentStop"] { hooks.removeValue(forKey:name) }
    document["hooks"] = hooks
    try JSONSerialization.data(withJSONObject:document).write(to:file)
    #expect(row()?.state == .installed && row()?.updateAvailable == true)
}

@Test("IN-6: uninstall restores the exact original after an earlier three-callback registration")
func uninstallRestoresOlderRegistrationExactly() throws {
    for agent in [BridgeAgent.claude, .copilot] {
        let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
        let fm = FileManager.default
        try fm.createDirectory(at:root.appendingPathComponent(agent == .claude ? ".claude" : ".copilot"),withIntermediateDirectories:false)
        let file = root.appendingPathComponent(agent == .claude ? ".claude/settings.json" : ".copilot/hooks/agent-dashboard.json")
        let original: Data? = agent == .claude ? Data("{\n  \"model\":  \"unchanged\"\n}\n".utf8) : nil
        if let original { try original.write(to:file); chmod(file.path,0o600) }
        let installer = try installerFixture(root)
        try installer.apply(installer.plan(.install,agent:agent))
        let installation = try #require(installer.status().agents.first(where:{ $0.agent == agent })?.installationID)
        // Rewrite the file exactly as the previous installer produced it.
        var older = try HookConfig(agent:agent,existing:original,installation:installation)
        try older.add(only:agent.requiredCallbacks)
        try older.data.write(to:file)
        #expect(installer.status().agents.first(where:{ $0.agent == agent })?.updateAvailable == true)
        let plan = try installer.plan(.uninstall,agent:agent)
        #expect(!plan.summary.contains("Backup not found"))
        try installer.apply(plan)
        if let original { #expect(try Data(contentsOf:file) == original) }
        else { #expect(!fm.fileExists(atPath:file.path)) }   // as after any uninstall, a safety backup may remain
    }
}

// EXP-I1 (Codex CLI 0.174.0): sanitized shapes of the observed callbacks.
private func codexCallback(_ name: String, _ extra: [String:String] = [:]) throws -> Data {
    var object = ["session_id":"01a24941-1a84-70d0-a49a-c0e34e76516f","hook_event_name":name,"turn_id":"synthetic-turn",
                  "cwd":"/synthetic/work","transcript_path":"/synthetic/rollout.jsonl","model":"synthetic","permission_mode":"default"]
    object.merge(extra) { $1 }
    return try JSONSerialization.data(withJSONObject:object)
}

@Test("EXP-I1: Codex start, prompt, turn end and interruption become content-free events")
func codexLifecycleCallbacks() throws {
    func parse(_ name: String, _ extra: [String:String] = [:]) throws -> BridgeEvent? {
        try BridgeInput.event(agent:.codex,installationID:fixtureInstallation,callback:name,
                              input:codexCallback(name,extra),environment:["TERM_PROGRAM":"Apple_Terminal"])
    }
    let start = try #require(try parse("SessionStart",["source":"startup"]))
    #expect(start.event == .sessionStart && start.agent == .codex && start.sessionID == "01a24941-1a84-70d0-a49a-c0e34e76516f")
    #expect(try parse("UserPromptSubmit",["prompt":"fictional prompt"])?.event == .promptSubmit)
    let stop = try #require(try parse("Stop",["last_assistant_message":"fictional reply"]))
    #expect(stop.event == .turnStop && stop.terminal == nil)
    #expect(try parse("Interrupt")?.event == .turnStop)
    let encoded = String(decoding:try BridgeJSON.encode(stop),as:UTF8.self)
    #expect(!encoded.contains("fictional") && !encoded.contains("synthetic-turn") && !encoded.contains("/synthetic"))
    // No SessionEnd (unreliable) and no blocking-capable callback are registered.
    for name in ["SessionEnd","PermissionRequest","PreToolUse"] {
        #expect(throws: BridgeFailure.self) { try parse(name) }
    }
    #expect(throws: BridgeFailure.self) {
        try BridgeInput.event(agent:.codex,installationID:fixtureInstallation,callback:"Stop",input:codexCallback("Interrupt"),environment:[:])
    }
    // The untested desktop app stays Observe when it identifies itself.
    #expect(try BridgeInput.event(agent:.codex,installationID:fixtureInstallation,callback:"Stop",input:codexCallback("Stop"),
                                  environment:["__CFBundleIdentifier":"com.openai.codex"]) == nil)
}

@Test("IN-6: Codex hooks.json is created, appended after the user's groups and restored exactly")
func codexInstallerKeepsUserHooksAndTrustIndexes() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let fm = FileManager.default
    let installer = try installerFixture(root)
    #expect(throws: BridgeFailure.absent) { try installer.plan(.install,agent:.codex) }
    try fm.createDirectory(at:root.appendingPathComponent(".codex"),withIntermediateDirectories:false)
    let file = root.appendingPathComponent(".codex/hooks.json")
    func row() -> BridgeInstallRow? { installer.status().agents.first(where:{ $0.agent == .codex }) }
    // Originally absent: created on install, removed on uninstall.
    try installer.apply(installer.plan(.install,agent:.codex))
    var document = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
    var hooks = try #require(document["hooks"] as? [String:[[String:Any]]])
    #expect(Set(hooks.keys) == ["SessionStart","UserPromptSubmit","Stop","Interrupt"])
    let command = try #require((hooks["Stop"]?.first?["hooks"] as? [[String:Any]])?.first?["command"] as? String)
    #expect(command.contains("--agent codex --event Stop --installation "))
    #expect(row()?.state == .installed && row()?.updateAvailable == false)
    try installer.apply(installer.plan(.uninstall,agent:.codex))
    // An uninstalled Codex is omitted, so App copies from before Codex support keep working.
    #expect(!fm.fileExists(atPath:file.path) && row() == nil)
    #expect(installer.status().agents.map(\.agent) == [.claude,.copilot])
    // A user's own group keeps index 0, so Codex keeps its trust key.
    let original = Data(#"{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "/usr/bin/true"}]}]}}"#.utf8)
    try original.write(to:file); chmod(file.path,0o600)
    try installer.apply(installer.plan(.install,agent:.codex))
    document = try #require(try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:Any])
    hooks = try #require(document["hooks"] as? [String:[[String:Any]]])
    #expect(hooks["Stop"]?.count == 2)
    #expect((hooks["Stop"]?.first?["hooks"] as? [[String:Any]])?.first?["command"] as? String == "/usr/bin/true")
    try installer.apply(installer.plan(.uninstall,agent:.codex))
    #expect(try Data(contentsOf:file) == original)
}

@Test("IN-2: a status written before Codex support still registers Claude Code and Copilot CLI")
func statusWithoutCodexRowIsAccepted() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let spool = try spoolFixture(root)
    let older = BridgeInstallStatus(v:1,updatedAt:.now,agents:[BridgeAgent.claude,.copilot].map { agent in
        .init(agent:agent,state:agent == .claude ? .installed : .notInstalled,
              configPath:agent.configPath,installationID:agent == .claude ? fixtureInstallation : nil)
    })
    let dir = try BridgeDirectory.anchor(root,privateMode:true)
    try dir.put(BridgeJSON.encode(older),name:"installer-status.json")
    #expect(try spool.installerStatus()?.installations == [.claude:fixtureInstallation])
    let duplicate = BridgeInstallStatus(v:1,updatedAt:.now,agents:older.agents + [older.agents[1]])
    try dir.put(BridgeJSON.encode(duplicate),name:"installer-status.json",existing:dir.read("installer-status.json"))
    #expect(throws: BridgeFailure.self) { try spool.installerStatus() }
}

@Test("IN-5: install --all skips an agent whose hook file is unsafe and still installs the others")
func installAllSkipsUnsafeCodexFile() throws {
    let root = try temp(); defer { try? FileManager.default.removeItem(at:root) }
    let fm = FileManager.default
    for dir in [".claude",".codex"] { try fm.createDirectory(at:root.appendingPathComponent(dir),withIntermediateDirectories:false) }
    let target = root.appendingPathComponent("dotfiles-hooks.json")
    try Data("{}".utf8).write(to:target)
    try fm.createSymbolicLink(at:root.appendingPathComponent(".codex/hooks.json"),withDestinationURL:target)
    let helpers = root.appendingPathComponent("Test.app/Contents/Helpers")
    _ = try installerFixture(root)
    let code = try run(home:root,helpersDirectory:helpers,arguments:["install","--all","--yes"])
    #expect(code == 1)
    let installer = BridgeInstaller(home:root,helpersDirectory:helpers)
    #expect(installer.status().agents.first(where:{ $0.agent == .claude })?.state == .installed)
    #expect(try Data(contentsOf:target) == Data("{}".utf8))
    // Without a Codex receipt, an unreadable Codex file is not listed, so
    // App copies from before Codex support keep capturing Claude Code events.
    #expect(installer.status().agents.map(\.agent) == [.claude,.copilot])
    try fm.removeItem(at:root.appendingPathComponent(".codex/hooks.json"))
    try Data("not json".utf8).write(to:root.appendingPathComponent(".codex/hooks.json"))
    #expect(installer.status().agents.map(\.agent) == [.claude,.copilot])
}
