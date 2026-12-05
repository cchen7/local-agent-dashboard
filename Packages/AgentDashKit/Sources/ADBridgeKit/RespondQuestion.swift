import CoreFoundation
import Foundation

package struct IslandQuestionSelection: Codable, Equatable, Sendable {
    package let optionIndexes: [Int]
    package let other: String?
    package init(optionIndexes: [Int], other: String? = nil) {
        self.optionIndexes = optionIndexes
        self.other = other
    }
}

/// Display and answer positions, with no tool arguments or original metadata.
package struct RespondQuestionPreview: Codable, Equatable, Sendable {
    package struct Option: Codable, Equatable, Sendable {
        package let label, description: String
    }
    package struct Question: Codable, Equatable, Sendable {
        package let prompt: String
        package let multiple: Bool
        package let options: [Option]
    }

    package let questions: [Question]

    package var valid: Bool {
        (1...4).contains(questions.count) && Set(questions.map { Self.identity($0.prompt) }).count == questions.count
            && questions.allSatisfy { question in
                Self.safeKey(question.prompt,characters:400,bytes:1024)
                    && (2...4).contains(question.options.count)
                    && Set(question.options.map { Self.identity($0.label) }).count == question.options.count
                    && question.options.allSatisfy {
                        Self.safeLabel($0.label) && Self.description($0.description)?.utf8.elementsEqual($0.description.utf8) == true
                    }
            }
    }

    package func accepts(_ selections: [IslandQuestionSelection]) -> Bool {
        Self.validSelections(selections) && selections.count == questions.count
            && zip(questions,selections).allSatisfy { question, answer in
                let indexes = answer.optionIndexes
                guard indexes.allSatisfy(question.options.indices.contains),
                      question.multiple || indexes.count + (answer.other == nil ? 0 : 1) == 1
                else { return false }
                return answer.other.map { acceptsOther($0,for:question) } != false
            }
    }

    package func acceptsOther(_ text: String, at step: Int) -> Bool {
        questions.indices.contains(step) && Self.acceptsOther(text) && acceptsOther(text,for:questions[step])
    }

    private func acceptsOther(_ text: String, for question: Question) -> Bool {
        !question.multiple || (!text.contains(",")
            && !question.options.contains { Self.identity($0.label) == Self.identity(text) })
    }

    static func validSelections(_ selections: [IslandQuestionSelection]) -> Bool {
        (1...4).contains(selections.count) && selections.allSatisfy { answer in
            let indexes = answer.optionIndexes
            return (!indexes.isEmpty || answer.other != nil) && indexes.count <= 4
                && Set(indexes).count == indexes.count && indexes.allSatisfy { (0..<4).contains($0) }
                && answer.other.map(acceptsOther) != false
        }
    }

    package static func acceptsOther(_ text: String) -> Bool {
        text.utf8.count <= 1024 && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && text.utf8.elementsEqual(removingControls(text).utf8)
            && text.utf8.elementsEqual(SecretMasker.approvalText(text).utf8)
    }

    fileprivate static func safeLabel(_ value: String) -> Bool {
        safeKey(value,characters:160,bytes:512) && !value.contains(",")
            && !["other","type something","其他"].contains(identity(value))
    }

    private static func identity(_ value: String) -> String {
        value.folding(options:[.caseInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
    }

    private static func safeKey(_ value: String, characters: Int, bytes: Int) -> Bool {
        !value.isEmpty && value.utf8.count <= bytes && value.count <= characters
            && value.utf8.elementsEqual(removingControls(value).utf8)
            && value.utf8.elementsEqual(value.split(whereSeparator:\.isWhitespace).joined(separator:" ").utf8)
            && value.utf8.elementsEqual(SecretMasker.approvalText(value).utf8)
    }

    fileprivate static func description(_ raw: String) -> String? {
        // Preserve meaningful whitespace. A removed newline or hidden
        // formatting scalar can change what an option is understood to do.
        guard raw.utf8.count <= 8 * 1024, raw.unicodeScalars.allSatisfy({ scalar in
            if scalar.value == 9 || scalar.value == 10 { return true }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }) else { return nil }
        let safe = SecretMasker.approvalText(raw)
        guard safe.count <= 400, safe.utf8.count <= 768 else { return nil }
        return safe
    }

    private static func removingControls(_ raw: String) -> String {
        String(String.UnicodeScalarView(raw.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }))
    }
}

/// Hook-only state. Recreate answers from the original question/label values,
/// never from a serialized preview or from a draft supplied by the UI.
package struct RespondQuestion {
    package let preview: RespondQuestionPreview
    private let original: [String:Any]

    package init?(_ tool: [String:Any]) {
        guard Set(tool.keys) == ["questions"], let questions = tool["questions"] as? [[String:Any]],
              (1...4).contains(questions.count) else { return nil }
        var projected: [RespondQuestionPreview.Question] = []
        for source in questions {
            guard Set(source.keys) == ["question","header","multiSelect","options"],
                  let prompt = source["question"] as? String, let header = source["header"] as? String,
                  header.utf8.count <= 128,
                  let multiple = source["multiSelect"] as? NSNumber, CFGetTypeID(multiple) == CFBooleanGetTypeID(),
                  let options = source["options"] as? [[String:Any]], (2...4).contains(options.count)
            else { return nil }
            var shown: [RespondQuestionPreview.Option] = []
            for option in options {
                guard Set(option.keys) == ["label","description"], let label = option["label"] as? String,
                      let raw = option["description"] as? String, let description = RespondQuestionPreview.description(raw)
                else { return nil }
                shown.append(.init(label:label,description:description))
            }
            projected.append(.init(prompt:prompt,multiple:multiple.boolValue,options:shown))
        }
        let preview = RespondQuestionPreview(questions:projected)
        guard preview.valid else { return nil }
        self.preview = preview
        original = tool
    }

    package func updatedInput(_ selections: [IslandQuestionSelection]) -> [String:Any]? {
        guard preview.accepts(selections), let questions = original["questions"] as? [[String:Any]] else { return nil }
        var answers: [String:String] = [:]
        for (row, selected) in zip(questions,selections) {
            guard let prompt = row["question"] as? String,
                  let labels = row["options"] as? [[String:Any]] else { return nil }
            var parts: [String] = []
            for index in selected.optionIndexes {
                guard labels.indices.contains(index), let label = labels[index]["label"] as? String else { return nil }
                parts.append(label)
            }
            // The native CLI appends Other, regardless of when it was entered.
            if let other = selected.other { parts.append(other) }
            answers[prompt] = parts.joined(separator:", ")
        }
        var output = original
        output["answers"] = answers
        return output
    }
}
