import ADCore
import ADIsland
import Foundation
import Testing

@Test("ISL-23: ten pending entries keep oldest first and stable order for equal timestamps")
func islandApprovalQueueOrder() throws {
    let ids = (1...11).map { UUID(uuid:(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,UInt8($0))) }
    let requests = ids.enumerated().map { index, id in
        IslandApprovalQueue.Request(id:id,agent:.claudeCode,project:"Example",tool:"Edit",
                                    received:Date(timeIntervalSince1970:Double(index/2)),
                                    details:.command("safe sample",directory:nil))
    }
    let queue = try #require(IslandApprovalQueue(Array(requests.prefix(10).reversed())))
    #expect(queue.oldest.summary.id == ids[0])
    #expect(queue.waitingCount == 9)
    #expect(queue.waiting.map(\.id) == Array(ids[1...9]))
    let overflow = try #require(IslandApprovalQueue(Array(requests.reversed())))
    #expect(overflow.waitingCount == 10)
    #expect(overflow.waiting.map(\.id) == Array(ids[1...9]))
    #expect(IslandApprovalQueue([requests[0],requests[0]]) == nil)
    #expect(IslandApprovalQueue([]) == nil)
}

@Test("SEC-8: waiting summaries mask entire labels before making one line")
func islandApprovalQueueMasksLabels() throws {
    let request = IslandApprovalQueue.Request(
        id:UUID(),agent:.codex,project:"Example\nAPI_TOKEN='qa-multiline\nsecret-body'",
        tool:String(repeating:"界",count:200)+"\nAPI_KEY=qa-beyond-preview",received:Date(),
        details:.unavailable
    )
    let summary = try #require(IslandApprovalQueue([request])).oldest.summary
    #expect(summary.project == "Example API_TOKEN='••••••'")
    #expect(summary.tool?.count == 120)
    #expect(summary.tool?.hasSuffix("…") == true)
}
