@testable import ADBridgeKit
import Testing

private let nativeSelections: [IslandQuestionFixture.Selection] = [
    .init(optionIndexes: [1]),
    .init(optionIndexes: [1, 0]),
    .init(optionIndexes: [], other: "Fixed synthetic free text")
]

@Test("ISL-30: canonical positions match the native combined questionnaire answer")
func fixtureQuestionAnswerMatchesNativeTranscript() {
    #expect(IslandQuestionFixture.answers(nativeSelections, for: IslandQuestionFixture.questions) == [
        "Choose the fixture format.": "Detailed format",
        "Choose the fixture sections.": "Local checks, Review notes",
        "Choose the fixture label.": "Fixed synthetic free text"
    ])
}

@Test("ISL-30: the fixture rejects partial answers and mismatched question or selection")
func fixtureQuestionAnswerRejectsAmbiguousInput() {
    let questions = IslandQuestionFixture.questions
    #expect(IslandQuestionFixture.answers(nativeSelections, for: Array(questions.reversed())) == nil)
    #expect(IslandQuestionFixture.answers(Array(nativeSelections.dropLast()), for: questions) == nil)
    for (index, choice) in [
        (0, IslandQuestionFixture.Selection(optionIndexes: [0, 1])),
        (1, .init(optionIndexes: [1, 1])),
        (1, .init(optionIndexes: [2])),
        (1, .init(optionIndexes: [], other: "Fixed synthetic free text")),
        (2, .init(optionIndexes: [0], other: "Fixed synthetic free text")),
        (2, .init(optionIndexes: [], other: "out-of-fixture text"))
    ] {
        var changed = nativeSelections
        changed[index] = choice
        #expect(IslandQuestionFixture.answers(changed, for: questions) == nil)
    }
}
