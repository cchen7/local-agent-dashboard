import ADIsland
import Foundation
import Testing

@Test("ISL-40: native plan projection preserves block order, nesting and empty table cells")
func islandPlanBlocks() throws {
    let plan = IslandPlan("""
        # 更新计划

        A **bold** word and `inline`.

        1. first
           - nested
        2. second

        ```swift
        let x = 1
          let y = 2
        ```

        | Name | Value |
        | :--- | ---: |
        | A | 1 |
        | | 2 |
        """)
    try #require(plan.blocks.count == 7)
    let heading = try #require(plan.blocks.first)
    guard case .heading(1, let title) = heading,
          case .paragraph(let prose, 0, nil) = plan.blocks[1],
          case .paragraph(let first, 1, "1.") = plan.blocks[2],
          case .paragraph(let nested, 2, "•") = plan.blocks[3],
          case .paragraph(let second, 1, "2.") = plan.blocks[4],
          case .code(let source) = plan.blocks[5],
          case .table(let columns, let rows) = plan.blocks[6] else {
        Issue.record("Markdown block order or kind did not survive projection")
        return
    }
    #expect(String(title.characters) == "更新计划")
    #expect(String(prose.characters) == "A bold word and inline.")
    #expect(prose.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    #expect(prose.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
    #expect([first, nested, second].map { String($0.characters) } == ["first", "nested", "second"])
    #expect(source == "let x = 1\n  let y = 2\n")
    #expect(columns == [.leading, .trailing])
    #expect(rows.map(\.header) == [true, false, false])
    #expect(rows.map { $0.cells.map { String($0.characters) } } == [["Name", "Value"], ["A", "1"], ["", "2"]])
}

@Test("SEC-8: plan masking protects a credential split across Markdown runs")
func islandPlanMaskingAndPassiveLinks() throws {
    let tail = String(repeating:"9", count:24)
    let plan = IslandPlan("""
        ghp_**\(tail)**

        [reference](https://example.invalid/path) ![diagram](https://example.invalid/image)

        ```
        API_KEY=qa-secret-placeholder
        ```
        """)
    try #require(plan.blocks.count == 3)
    let first = try #require(plan.blocks.first)
    guard case .paragraph(let secret, _, _) = first,
          case .paragraph(let passive, _, _) = plan.blocks[1],
          case .code(let source) = plan.blocks[2] else {
        Issue.record("Expected projected paragraphs and code")
        return
    }
    #expect(String(secret.characters) == "••••••")
    #expect(String(passive.characters) == "reference diagram")
    #expect(passive.runs.allSatisfy { $0.link == nil && $0.imageURL == nil })
    #expect(source == "API_KEY=••••••\n")
    #expect(IslandPlan(String(repeating:"x",count:256*1024+1)).isOversized)
}

@Test("SEC-8: an already masked prefix cannot leave the formatted credential suffix visible")
func islandPlanPartlyMaskedCredential() {
    let prefix = "ghp_" + String(repeating:"8",count:24)
    let plan = IslandPlan("# Update\n\n"+prefix+"**QAHIDDENEND**")
    #expect(plan.blocks.isEmpty)
    #expect(!plan.isOversized)
}

@Test("SEC-8: a formatted private key is masked across the whole plan")
func islandPlanPrivateKeyAcrossBlocks() throws {
    let plan = IslandPlan("""
        -----BEGIN **PRIVATE** KEY-----

        qa-body-contents

        -----END **PRIVATE** KEY-----
        """)
    try #require(plan.blocks.count == 1)
    guard case .paragraph(let projected, _, _) = plan.blocks[0] else {
        Issue.record("Expected only the masked display copy")
        return
    }
    #expect(String(projected.characters) == "••••••")
}
