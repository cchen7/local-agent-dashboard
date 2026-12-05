import Foundation

/// The test helper and signed SyntheticQA panel agree on exactly one
/// disposable questionnaire. This is not a decoder for real user questions.
package enum IslandQuestionFixture {
    package struct Option: Codable, Equatable, Sendable {
        package let label, description: String
    }

    package struct Question: Codable, Equatable, Sendable {
        package let question, header: String
        package let multiSelect: Bool
        package let options: [Option]
    }

    package struct Selection: Codable, Equatable, Sendable {
        package let optionIndexes: [Int]
        package let other: String?

        package init(optionIndexes: [Int], other: String? = nil) {
            self.optionIndexes = optionIndexes
            self.other = other
        }
    }

    package static let questions: [Question] = [
        .init(question: "Choose the fixture format.", header: "Format", multiSelect: false, options: [
            .init(label: "Standard format", description: "Keep the fixture concise."),
            .init(label: "Detailed format", description: "Include a fixture explanation.")
        ]),
        .init(question: "Choose the fixture sections.", header: "Sections", multiSelect: true, options: [
            .init(label: "Local checks", description: "Show the offline examples."),
            .init(label: "Review notes", description: "Show the synthetic notes.")
        ]),
        .init(question: "Choose the fixture label.", header: "Label", multiSelect: false, options: [
            .init(label: "Alpha label", description: "Use the first test label."),
            .init(label: "Beta label", description: "Use the second test label.")
        ])
    ]
    package static let other = "Fixed synthetic free text"

    private static let encodedQuestions = encode(questions)

    private static func encode(_ input: [Question]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(input)
    }

    // Bind positions to the original input, not masked or clipped display strings.
    package static func answers(_ selections: [Selection], for input: [Question]) -> [String: String]? {
        guard let encodedQuestions, encode(input) == encodedQuestions, selections.count == input.count else { return nil }
        var result: [String: String] = [:]
        for (index, question) in input.enumerated() {
            let selection = selections[index]
            let options = selection.optionIndexes
            if let text = selection.other {
                guard index == questions.count - 1, options.isEmpty, text.utf8.elementsEqual(other.utf8) else { return nil }
                result[question.question] = text
                continue
            }
            guard !options.isEmpty, options.count <= question.options.count,
                  question.multiSelect || options.count == 1,
                  Set(options).count == options.count,
                  options.allSatisfy(question.options.indices.contains) else { return nil }
            result[question.question] = options.sorted().map { question.options[$0].label }.joined(separator: ", ")
        }
        return result
    }
}
