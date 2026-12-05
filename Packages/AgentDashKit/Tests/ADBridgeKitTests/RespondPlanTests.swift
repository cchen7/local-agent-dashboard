@testable import ADBridgeKit
import Darwin
import Foundation
import Testing

private final class PlanFixture {
    let root: URL
    let profile: URL
    let plans: URL
    let plan: URL

    init() throws {
        root = URL(fileURLWithPath:"/private/tmp/adb-plan-tests-" + UUID().uuidString,isDirectory:true)
        profile = root.appendingPathComponent("profile",isDirectory:true)
        plans = profile.appendingPathComponent("plans",isDirectory:true)
        plan = plans.appendingPathComponent("verify-local-check.md")
        for path in [root,profile,plans] {
            try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
    }

    deinit { try? FileManager.default.removeItem(at:root) }

    func binding() throws -> RespondPlanDirectory {
        try .captureConfiguredProfile(home:root,environment:["CLAUDE_CONFIG_DIR":profile.path])
    }

    func put(_ text: String) throws {
        try BridgeDirectory.anchor(plans,privateMode:true).put(Data(text.utf8),name:plan.lastPathComponent)
    }

    func arguments(_ text: String) -> [String:Any] { ["plan":text,"planFilePath":plan.path] }
}

@Test("ISL-40: plan reads are bound to an existing profile and pinned file identity")
func respondPlanRejectsReplacedOrEditedSource() throws {
    let f = try PlanFixture()
    let content = "# Review\n\n- Review one test plan.\n"
    try f.put(content)
    let binding = try f.binding()
    let pending = try #require(try RespondPlan(binding:binding,arguments:f.arguments(content)))
    #expect(try pending.stillMatches())
    #expect(pending.preview.markdown == content)

    // Even an in-place edit followed by restoration must require review again.
    let descriptor = try FileHandle(forWritingTo:f.plan)
    try descriptor.write(contentsOf:Data("!".utf8))
    try descriptor.seek(toOffset:0)
    try descriptor.write(contentsOf:Data("#".utf8))
    try descriptor.close()
    #expect(try !pending.stillMatches())
    let rereviewed = try #require(try RespondPlan(binding:binding,arguments:f.arguments(content)))

    let dir = try BridgeDirectory.anchor(f.plans,privateMode:true)
    let previous = try #require(try dir.read(f.plan.lastPathComponent))
    try dir.put(previous.data,name:f.plan.lastPathComponent,existing:previous)
    #expect(try !rereviewed.stillMatches())
    let again = try #require(try RespondPlan(binding:binding,arguments:f.arguments(content)))

    let previousDirectory = f.profile.appendingPathComponent("old-plans")
    try FileManager.default.moveItem(at:f.plans,to:previousDirectory)
    try FileManager.default.createDirectory(at:f.plans,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    try f.put(content)
    #expect(try !again.stillMatches())
    let latest = try #require(try RespondPlan(binding:binding,arguments:f.arguments(content)))

    try FileManager.default.moveItem(at:f.profile,to:f.root.appendingPathComponent("old-profile"))
    try FileManager.default.createDirectory(at:f.plans,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    try f.put(content)
    #expect(throws: BridgeFailure.changed) { try latest.stillMatches() }
}

@Test("SEC-7: a plan callback cannot read a different file or publish a private plan path")
func respondPlanRejectsOutsideAndAliasedSource() throws {
    let f = try PlanFixture()
    let content = "# Review\n\nA plain markdown plan.\n"
    try f.put(content)
    let binding = try f.binding()
    let parent = f.profile.appendingPathComponent("not-plans")
    try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    let outside = parent.appendingPathComponent(f.plan.lastPathComponent)
    try FileManager.default.copyItem(at:f.plan,to:outside)
    #expect(try RespondPlan(binding:binding,arguments:["plan":content,"planFilePath":outside.path]) == nil)
    #expect(try RespondPlan(binding:binding,arguments:["plan":content,"planFilePath":f.plans.path+"/../not-plans/"+outside.lastPathComponent]) == nil)
    let alias = f.plans.appendingPathComponent("alias.md")
    try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:outside)
    #expect(throws: BridgeFailure.unsafeFile) {
        try RespondPlan(binding:binding,arguments:["plan":content,"planFilePath":alias.path])
    }
    #expect(try RespondPlan(binding:binding,arguments:f.arguments(content+"Unmatched contents")) == nil)
    let valid = try #require(try RespondPlan(binding:binding,arguments:f.arguments(content)))
    let preview = String(decoding:try BridgeJSON.encode(valid.preview),as:UTF8.self)
    #expect(!preview.contains(f.root.path))
    #expect(!preview.contains(f.plan.lastPathComponent))
}

@Test("SEC-7: full plan previews preserve native markup and hide credentials before publication")
func respondPlanPreviewAdmitsCompleteReadableMarkdown() throws {
    let text = """
        # Review

        - Keep the current configuration.
        - Inspect the results.

        | Item | Choice |
        | --- | --- |
        | Example | Read only |

        ```text
        Authorization: Bearer synthetic-not-for-spool
        Preserve the next line.
        ```
        """
    let preview = try #require(RespondPlanPreview(protecting:text))
    #expect(preview.markdown.contains("| --- | --- |"))
    #expect(preview.markdown.contains("Preserve the next line."))
    #expect(preview.markdown.contains("••••••"))
    #expect(!preview.markdown.contains("synthetic-not-for-spool"))
    let full = (1...300).map { "Line \($0)" }.joined(separator:"\n") + "\n"
    let checked = try #require(RespondPlanPreview(protecting:full))
    #expect(checked.markdown == full)
    #expect(RespondPlanPreview(protecting:full+"Extra\n") == nil)
    #expect(RespondPlanPreview(protecting:"See [sample](https://example.test/hidden)") == nil)
    let embedded = "# Review\n\n```json\n{\"password\":\"synthetic-not-for-spool\"}\n```"
    #expect(RespondPlanPreview(protecting:embedded) == nil)
    #expect(RespondPlanPreview(protecting:#"Fenced payload: {"password":"synthetic-not-for-spool""#) == nil)
    #expect(RespondPlanPreview(protecting:#"Fenced payload: {"password":"synthetic-not-for-spool",}"#) == nil)
    #expect(RespondPlanPreview(protecting:#"Fenced payload: {"password":"synthetic-not-for-spool","password":null}"#) == nil)
    for count in [1,2,3,7] {
        let escape = String(repeating:"\\",count:count)
        let encoded = "Fenced payload: {" + escape + "\"password" + escape + "\":" + escape
            + "\"synthetic-not-for-spool" + escape + "\"}"
        #expect(RespondPlanPreview(protecting:encoded) == nil)
    }
    #expect(RespondPlanPreview(protecting:"Unfinished prose [\" leading characters before the JSON\n"+embedded) == nil)
    #expect(RespondPlanPreview(protecting:"# Review\n\n```json\n{\"status\":\"ready\"}\n```") != nil)
    #expect(RespondPlanPreview(protecting:"Review\n<!-- hidden\nprivate -->") == nil)
    #expect(RespondPlanPreview(protecting:"Review\n[id]:https://example.test/hidden") == nil)
    #expect(RespondPlanPreview(protecting:"Hidden <details> instructions") == nil)
    #expect(RespondPlanPreview(protecting:"Hidden\u{202e} action") == nil)
    #expect(RespondPlanPreview(protecting:"sk-aaaaaaaa**bbbbbbbbbb**") == nil)
}

@Test("SEC-9: plan launch and feedback are independently scoped")
func planLaunchAndFeedbackDoNotBroadenModes() throws {
    let helpers = URL(fileURLWithPath:"/tmp/QA.app/Contents/Helpers")
    let home = URL(fileURLWithPath:"/private/tmp/qa")
    let spool = home.appendingPathComponent(".agent-dashboard/island")
    let command = try #require(RespondWriteLaunch.planCommand(helpers:helpers,spool:spool,hostHome:home))
    #expect(command.contains("prepare-respond-plan"))
    #expect(command.contains("--permission-mode"))
    #expect(RespondTool(entry:"--respond-plan") == .plan)
    #expect(RespondTool(preparation:"prepare-respond-plan") == .plan)
    #expect(RespondPlanPreview.acceptsFeedback("Keep the initial review step."))
    #expect(!RespondPlanPreview.acceptsFeedback("Authorization: Bearer synthetic-only"))
    #expect(!RespondPlanPreview.acceptsFeedback("line one\nline two"))
    #expect(!RespondPlanPreview.acceptsFeedback("  "))
}
