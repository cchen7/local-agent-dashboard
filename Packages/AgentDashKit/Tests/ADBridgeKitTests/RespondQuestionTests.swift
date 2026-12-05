@testable import ADBridgeKit
import Foundation
import Testing

private func tool(_ questions: [[String:Any]]) -> [String:Any] { ["questions":questions] }

private func question(_ prompt: String = "Which checks should appear?", multiple: Any = true,
                      labels: [String] = ["Build check","Runtime check"]) -> [String:Any] {
    ["question":prompt,"header":"Checks","multiSelect":multiple,
     "options":labels.map { ["label":$0,"description":#"{"authorization":"Bearer synthetic-not-in-spool","public":"Keep this"}"#] }]
}

@Test("ISL-30: a live question publishes safe display text while preserving native selection order")
func questionWireKeepsOriginalAndSelectedOrder() throws {
    let source = tool([question(),question("Which profile?",multiple:false)])
    let parsed = try #require(RespondQuestion(source))
    let safe = try BridgeJSON.encode(parsed.preview)
    #expect(!String(decoding:safe,as:UTF8.self).contains("synthetic-not-in-spool"))
    #expect(parsed.preview.questions[0].options[0].description.contains("Keep this"))
    #expect(parsed.preview.questions[0].options[0].description.contains("••••••"))
    let selected: [IslandQuestionSelection] = [
        .init(optionIndexes:[1,0],other:"One more check"),
        .init(optionIndexes:[1])
    ]
    let output = try #require(parsed.updatedInput(selected))
    #expect(output["answers"] as? [String:String] == [
        "Which checks should appear?":"Runtime check, Build check, One more check",
        "Which profile?":"Runtime check"
    ])
    let original = try JSONSerialization.data(withJSONObject:source["questions"] as Any,options:.sortedKeys)
    let transmitted = try JSONSerialization.data(withJSONObject:output["questions"] as Any,options:.sortedKeys)
    #expect(original == transmitted)
    #expect(parsed.updatedInput([.init(optionIndexes:[1,1]),.init(optionIndexes:[0])]) == nil)
    #expect(parsed.updatedInput([.init(optionIndexes:[0]),.init(optionIndexes:[0,1])]) == nil)
}

@Test("SEC-9: unknown fields, visual collisions and the native answer delimiter cannot be approved")
func questionWireRejectsUnsafeShapes() throws {
    #expect(RespondQuestion(tool([question(),question()])) == nil)
    #expect(RespondQuestion(tool([question(labels:["Build","Ｂｕｉｌｄ"])])) == nil)
    #expect(RespondQuestion(tool([question(labels:["Build","Plan, run"])])) == nil)
    #expect(RespondQuestion(tool([question(labels:["Build","Build  check"])])) == nil)
    #expect(RespondQuestion(tool([question(labels:["Build","Other"])])) == nil)
    #expect(RespondQuestion(tool([question(labels:["Build","Hidden\u{202e} label"])])) == nil)
    #expect(RespondQuestion(tool([question(multiple:1)])) == nil)
    var annotated = tool([question()])
    annotated["annotations"] = [:] as [String:Any]
    #expect(RespondQuestion(annotated) == nil)
    var withPreview = question()
    var options = try #require(withPreview["options"] as? [[String:Any]])
    options[0]["preview"] = "Review the difference in the terminal."
    withPreview["options"] = options
    #expect(RespondQuestion(tool([withPreview])) == nil)
    // A description's line breaks survive into the review; hidden
    // directionality cannot silently change what a displayed choice means.
    var explained = question()
    var details = try #require(explained["options"] as? [[String:Any]])
    details[0]["description"] = "Safe steps\nRollback steps"
    explained["options"] = details
    #expect(RespondQuestion(tool([explained]))?.preview.questions[0].options[0].description == "Safe steps\nRollback steps")
    details[0]["description"] = "Hidden\u{202e} steps"
    explained["options"] = details
    #expect(RespondQuestion(tool([explained])) == nil)
    let parsed = try #require(RespondQuestion(tool([question()])))
    #expect(parsed.updatedInput([.init(optionIndexes:[0],other:"Different, but split")]) == nil)
    #expect(parsed.updatedInput([.init(optionIndexes:[],other:"build check")]) == nil)
    #expect(parsed.updatedInput([.init(optionIndexes:[],other:"API_TOKEN=synthetic-secret")]) == nil)
    #expect(parsed.updatedInput([.init(optionIndexes:[],other:"Authorization: Bearer synthetic-secret")]) == nil)
    #expect(parsed.updatedInput([.init(optionIndexes:[],other:#"{"authorization":"Bearer synthetic-secret"}"#)]) == nil)
}

@Test("SEC-9: Write and question launch commands name different preparation and hook scopes")
func questionLaunchScopeIsExplicitAndRetainable() throws {
    let home = URL(fileURLWithPath:"/QA's home",isDirectory:true)
    let folder = home.appendingPathComponent(".agent-dashboard/island",isDirectory:true)
    let helpers = URL(fileURLWithPath:"/QA's App.app/Contents/Helpers",isDirectory:true)
    let write = try #require(RespondWriteLaunch.terminalCommand(helpers:helpers,spool:folder,hostHome:home))
    let ask = try #require(RespondWriteLaunch.questionCommand(helpers:helpers,spool:folder,hostHome:home))
    #expect(!write.contains("prepare-respond-question"))
    #expect(ask.contains("prepare-respond-question"))
    let id = UUID()
    let command = "exec " + [helpers.appendingPathComponent("adb-hook").path,RespondTool.question.entry,folder.path,id.uuidString]
        .map(RespondWriteLaunch.quote).joined(separator:" ")
    let target = try #require(RespondWriteLaunch.settingsCommandTarget(command,tool:.question))
    #expect(target.spool == folder.path)
    #expect(target.id == id)
    #expect(!target.bound)
    #expect(RespondWriteLaunch.settingsCommandTarget(command,tool:.write) == nil)
}
