import ADIsland
import Foundation
import Testing

@Test("ISL-21: each diff side is masked without losing source line numbers")
func islandApprovalDiffRedaction() throws {
    let raw = """
        --- a/example
        +++ b/example
        @@ -7,4 +10,6 @@
         unchanged
        -API_TOKEN=qa-old-sentinel
        +API_TOKEN=qa-new-sentinel
        +-----BEGIN PRIVATE KEY-----
        +qa-key-body
        +-----END PRIVATE KEY-----
        -legacy
         same
        """
    guard case .diff(let rows, false) = IslandApprovalDetails.unifiedDiff(raw) else {
        Issue.record("Expected a complete diff projection"); return
    }
    try #require(rows.count == 11)
    #expect(rows[3].oldNumber == 7 && rows[3].newNumber == 10)
    #expect(rows[4].oldNumber == 8 && rows[4].newNumber == nil)
    #expect(rows[4].kind == .removal && rows[4].text == "API_TOKEN=••••••")
    #expect(rows[5].oldNumber == nil && rows[5].newNumber == 11)
    #expect(rows[5].kind == .addition && rows[5].text == "API_TOKEN=••••••")
    #expect(rows[6...8].map(\.text) == ["••••••","••••••","••••••"])
    #expect(rows[10].oldNumber == 10 && rows[10].newNumber == 15)
}

@Test("ISL-21: show at most 200 diff rows and never guess malformed hunk numbers")
func islandApprovalDiffLimits() {
    let body = (1...205).map { "+row-\($0)" }.joined(separator:"\n")
    guard case .diff(let rows, true) = IslandApprovalDetails.unifiedDiff("@@ -0,0 +1,205 @@\n"+body) else {
        Issue.record("Missing bounded diff"); return
    }
    #expect(rows.count == 200)
    #expect(rows.last?.newNumber == 199)
    #expect(IslandApprovalDetails.unifiedDiff("@@ -1,2 +1,1 @@\n-old\n+new") == .unavailable)
    #expect(IslandApprovalDetails.unifiedDiff("@@ -1 +1 @@\n-old\n+new\n+extra") == .unavailable)
    #expect(IslandApprovalDetails.unifiedDiff(String(repeating:"界",count:100_000)) == .unavailable)
}

@Test("ISL-21: standard no-newline markers do not consume either source line")
func islandApprovalDiffMissingNewline() {
    let raw = #"""
        @@ -19 +23 @@
        -旧
        \ No newline at end of file
        +新
        \ No newline at end of file
        """#
    guard case .diff(let rows, false) = IslandApprovalDetails.unifiedDiff(raw) else {
        Issue.record("Expected a complete diff with no-newline markers"); return
    }
    #expect(rows.map(\.oldNumber) == [nil,19,nil,nil,nil])
    #expect(rows.map(\.newNumber) == [nil,nil,nil,23,nil])
    #expect(rows.filter { $0.text == #"\ No newline at end of file"# }.count == 2)
    #expect(IslandApprovalDetails.unifiedDiff(raw + "\n" + #"\ No newline at end of file"#) == .unavailable)
}

@Test("SEC-8: arbitrary diff metadata does not escape through a heading")
func islandApprovalDiffMetadata() {
    let raw = """
        diff --git a/API_TOKEN=qa-old-filename b/API_TOKEN=qa-new-filename
        --- a/API_TOKEN=qa-old-filename
        +++ b/API_TOKEN=qa-new-filename
        @@ -1 +1 @@ API_TOKEN=qa-hunk-trailer
        -before
        +after
        """
    guard case .diff(let rows, false) = IslandApprovalDetails.unifiedDiff(raw) else {
        Issue.record("Expected a diff with a section heading"); return
    }
    #expect(!rows.map(\.text).joined().contains("qa-"))
    #expect(rows[3].text == "@@ -1 +1 @@")
    #expect(rows.suffix(2).map(\.text) == ["before","after"])
}

@Test("SEC-8: never expose a credential past a hunk heading or near the display limit")
func islandApprovalDiffMasksBeforeClipping() throws {
    let rows = Array(repeating:"+safe context",count:196) +
        ["+-----BEGIN PRIVATE KEY-----","+qa-cross-cap-body","+second body","+-----END PRIVATE KEY-----"]
    let text = "@@ -0,0 +1,200 @@\n"+rows.joined(separator:"\n")
    guard case .diff(let shown, true) = IslandApprovalDetails.unifiedDiff(text),
          case .diff(let afterHeading, false) = IslandApprovalDetails.unifiedDiff(
              "@@ -0,0 +1 @@ -----BEGIN PRIVATE KEY-----\n+qa-after-metadata") else {
        Issue.record("Expected complete display projections"); return
    }
    #expect(shown.last?.text == "••••••")
    #expect(afterHeading.last?.text == "••••••")
}

@Test("ISL-21: commands keep the complete safe text and directory")
func islandApprovalCommandDetails() {
    let preview = IslandApprovalDetails.command("API_KEY='qa-command-secret'\nread-only sample",
                                                directory:"/example/nested space")
    #expect(preview == .command(text:"API_KEY='••••••'\nread-only sample",directory:"/example/nested space"))
}

@Test("ISL-21: MCP formatted arguments are masked before the 40-line limit")
func islandApprovalMCPArguments() throws {
    var obj: [String:Any] = [
        "aa-auth": ["Authorization":"Bearer qa-header-secret", "api-key":"qa-key-secret",
                    "nested": ["PASSWORD":"qa-password-secret"]]
    ]
    for i in 0..<45 {
        obj["z\(String(format:"%02d",i))"]="value-\(i)"
    }
    let input = try JSONSerialization.data(withJSONObject:obj)
    guard case .mcp(let server, let tool, let arguments, true) = IslandApprovalDetails.mcp(
        server:"demo",tool:"inspect",argumentsJSON:String(decoding:input,as:UTF8.self)) else {
        Issue.record("Expected capped MCP display"); return
    }
    #expect(server == "demo" && tool == "inspect")
    #expect(arguments.split(separator:"\n").count == 40)
    #expect(arguments.contains("••••••"))
    #expect(!arguments.contains("qa-header-secret"))
    #expect(!arguments.contains("qa-key-secret"))
    #expect(!arguments.contains("qa-password-secret"))
    #expect(!arguments.contains("value-44"))
    #expect(IslandApprovalDetails.mcp(server:"demo",tool:"inspect",argumentsJSON:"{bad") == .unavailable)
}

@Test("SEC-8: mask MCP headers inside encoded JSON and named header records")
func islandApprovalMCPEncodedHeaders() throws {
    let input = #"""
        {
            "encoded": "{\"Authorization\":\"Bearer qa-encoded-token\",\"keep\":\"encoded ordinary text\"}",
            "headers": [
                {"name":"proxy-authorization","value":"Basic qa-record-token"},
                {"name":"Accept","Name":"Authorization","value":"qa-duplicate-lower","Value":"qa-duplicate-upper"},
                {"name":"Accept","value":"application/json"}
            ],
            "nestedEncoded": "[{\"name\":\"Set-Cookie\",\"value\":\"qa-encoded-cookie\"}]"
        }
        """#
    guard case .mcp(_, _, let arguments, false) = IslandApprovalDetails.mcp(
        server:"demo",tool:"inspect",argumentsJSON:input) else {
        Issue.record("Expected the complete formatted argument projection"); return
    }
    #expect(!arguments.contains("qa-"))
    #expect(arguments.contains("application/json"))
    #expect(arguments.contains("encoded ordinary text"))
    let pretty = try #require(JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String:Any])
    let encoded = try #require(pretty["encoded"] as? String)
    let embedded = try #require(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String:String])
    #expect(embedded["Authorization"] == "••••••")
}
