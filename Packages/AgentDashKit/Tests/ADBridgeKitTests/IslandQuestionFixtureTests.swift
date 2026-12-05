@testable import ADBridgeKit
import Foundation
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
func fixtureQuestionAnswerRejectsAmbiguousInput() throws {
    let questions = IslandQuestionFixture.questions
    #expect(IslandQuestionFixture.answers(nativeSelections, for: Array(questions.reversed())) == nil)
    let encoded = String(decoding:try JSONEncoder().encode(questions),as:UTF8.self)
    let differentBytes = encoded.replacingOccurrences(of:"Keep the fixture concise.",with:"Keep the fixture concise.")
    let lookalike = try JSONDecoder().decode([IslandQuestionFixture.Question].self,from:Data(differentBytes.utf8))
    #expect(lookalike == questions) // Swift canonical equality alone is insufficient here.
    #expect(IslandQuestionFixture.answers(nativeSelections,for:lookalike) == nil)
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
