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

@Test("SEC-8: queue labels use the same structured masking as approval details")
func islandApprovalQueueMasksEncodedHeaders() throws {
    let request = IslandApprovalQueue.Request(
        id:UUID(),agent:.codex,project:#"{"Authorization":"Bearer qa-queue-project"}"#,
        tool:#"{"Name":"Set-Cookie","Value":"qa-queue-tool"}"#,received:Date(),details:.unavailable
    )
    let summary = try #require(IslandApprovalQueue([request])).oldest.summary
    let project = try #require(summary.project)
    let tool = try #require(summary.tool)
    #expect(project.contains("Authorization") && project.contains("••••••") && !project.contains("qa-queue-project"))
    #expect(tool.contains("Set-Cookie") && tool.contains("••••••") && !tool.contains("qa-queue-tool"))
}

@Test("ISL-20: late earlier requests do not replay the displaced request's sound")
func approvalSoundDoesNotReplayWhenHeadReturns() {
    var audio = IslandApprovalSoundHistory()
    let now = Date(timeIntervalSince1970:100)
    let expires = now.addingTimeInterval(60)
    let later = UUID(), earlier = UUID(), next = UUID()
    #expect(audio.recordPresentation(later,expires:expires,now:now))
    #expect(audio.recordPresentation(earlier,expires:expires,now:now.addingTimeInterval(1)))
    #expect(!audio.recordPresentation(later,expires:expires,now:now.addingTimeInterval(2)))
    #expect(audio.recordPresentation(next,expires:expires,now:now.addingTimeInterval(3)))
    #expect(!audio.recordPresentation(earlier,expires:expires,now:now.addingTimeInterval(4)))
    #expect(!audio.recordPresentation(UUID(),expires:expires,now:expires))
}

@Test("NFR-I6: capacity recovery does not replay a skipped live request")
func approvalSoundHistoryRemembersOverflowUntilExpiry() {
    var audio = IslandApprovalSoundHistory()
    let now = Date(timeIntervalSince1970:100)
    let short = now.addingTimeInterval(15), long = now.addingTimeInterval(60)
    let overflow = now.addingTimeInterval(30), overlap = now.addingTimeInterval(40)
    let first = UUID(), skipped = UUID(), alsoSkipped = UUID()
    #expect(audio.recordPresentation(first,expires:long,now:now))
    for _ in 1..<256 {
        #expect(audio.recordPresentation(UUID(),expires:short,now:now))
    }
    #expect(!audio.recordPresentation(skipped,expires:overflow,now:now))
    #expect(!audio.recordPresentation(skipped,expires:overflow,now:short))
    #expect(!audio.recordPresentation(alsoSkipped,expires:overlap,now:short))
    #expect(!audio.recordPresentation(alsoSkipped,expires:overlap,now:overflow))
    #expect(audio.recordPresentation(UUID(),expires:long,now:overlap))
    #expect(!audio.recordPresentation(first,expires:long,now:overlap))
}
