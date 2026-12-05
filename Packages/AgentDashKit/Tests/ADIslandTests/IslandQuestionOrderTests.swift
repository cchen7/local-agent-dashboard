import ADIsland
import Testing

@Test("ISL-30: changing a multi-select draft keeps click order in the review")
func questionDraftReviewKeepsChoiceOrder() throws {
    let options = try [#require(IslandQuestionDraft.Option(title:"First")),#require(IslandQuestionDraft.Option(title:"Second"))]
    let question = try #require(IslandQuestionDraft.Question(prompt:"Choose checks",options:options,multiple:true))
    var draft = try #require(IslandQuestionDraft([question]))
    draft.choose(1)
    let saved = draft.saveOther("Other answer")
    #expect(saved)
    draft.choose(0)
    #expect(draft.answer.values(for:question) == ["Second","First","Other answer"])
    let edited = draft.saveOther("Edited answer")
    #expect(edited)
    draft.choose(1)
    draft.choose(1)
    draft.advance()
    #expect(draft.ready && draft.answer.values(for:question) == ["First","Second","Edited answer"])
}
