import ADIsland
import Testing

@Test("ISL-30: a draft keeps single and multiple choices separate across steps")
func islandQuestionDraftSteps() throws {
    let standard = try #require(IslandQuestionDraft.Option(title:"Standard"))
    let detailed = try #require(IslandQuestionDraft.Option(title:"Detailed"))
    let single = try #require(IslandQuestionDraft.Question(prompt:"Choose one",options:[standard,detailed],multiple:false))
    let multiple = try #require(IslandQuestionDraft.Question(prompt:"Choose any",options:[standard,detailed],multiple:true))
    var draft = try #require(IslandQuestionDraft([single,multiple]))
    draft.advance()
    draft.choose(9)
    #expect(draft.step == 0 && !draft.canAdvance)
    draft.choose(0)
    draft.choose(1)
    #expect(draft.answer.options == [1])
    draft.advance()
    draft.choose(0)
    draft.choose(1)
    draft.choose(0)
    #expect(draft.answer.options == [1])
    draft.previous()
    #expect(draft.answer.options == [1] && draft.step == 0)
    draft.advance()
    #expect(draft.answer.options == [1] && draft.step == 1)
    draft.advance()
    #expect(draft.ready)
    draft.choose(0)
    #expect(draft.answer.options == [1])
    draft.previous()
    #expect(!draft.ready && draft.canAdvance)
}

@Test("ISL-30: Other changes a single answer only after valid input, and can join a multiple answer")
func islandQuestionDraftOther() throws {
    let a = try #require(IslandQuestionDraft.Option(title:"A"))
    let b = try #require(IslandQuestionDraft.Option(title:"B"))
    let single = try #require(IslandQuestionDraft.Question(prompt:"One",options:[a,b],multiple:false))
    let multiple = try #require(IslandQuestionDraft.Question(prompt:"Several",options:[a,b],multiple:true))
    var draft = try #require(IslandQuestionDraft([single,multiple]))
    draft.choose(0)
    let blank = draft.saveOther(" \n ")
    #expect(!blank && draft.answer.options == [0])
    let oversized = draft.saveOther(String(repeating:"界",count:1400))
    #expect(!oversized)
    let entered = draft.saveOther(" 中文 ")
    #expect(entered && draft.answer.options.isEmpty && draft.answer.other == " 中文 ")
    draft.advance()
    draft.choose(1)
    let additional = draft.saveOther("两项")
    #expect(additional && draft.answer.options == [1] && draft.answer.other == "两项")
    draft.removeOther()
    #expect(draft.answer.options == [1] && draft.answer.other == nil)
    draft.previous()
    draft.choose(1)
    #expect(draft.answer.options == [1] && draft.answer.other == nil)
}

@Test("SEC-8: prompts and option details use approval masking before clipping")
func islandQuestionDraftMasksSourceText() throws {
    let a = try #require(IslandQuestionDraft.Option(
        title:"Choice A",detail:#"{"Name":"Set-Cookie","Value":"qa-question-credential"}"#))
    let b = try #require(IslandQuestionDraft.Option(title:"Choice B"))
    let question = try #require(IslandQuestionDraft.Question(
        prompt:"Question\nAPI_TOKEN='qa-multiline\nsecret-body'",options:[a,b],multiple:true))
    #expect(question.prompt == "Question API_TOKEN='••••••'")
    #expect(a.detail?.contains("••••••") == true && a.detail?.contains("qa-question-credential") == false)
    #expect(IslandQuestionDraft.Question(prompt:"Duplicate",options:[a,a],multiple:false) == nil)
}
