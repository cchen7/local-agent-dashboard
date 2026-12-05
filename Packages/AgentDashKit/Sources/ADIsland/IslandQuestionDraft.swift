import ADPrivacy
import Foundation

/// A local draft for a normalized question sequence. Preparing a draft
/// never authorizes or sends a response.
public struct IslandQuestionDraft: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let title: String
        public let detail: String?

        public init?(title: String, detail: String? = nil) {
            guard let title = IslandQuestionDraft.display(title, limit: 160) else { return nil }
            self.title = title
            self.detail = detail.flatMap { IslandQuestionDraft.display($0, limit: 400) }
        }

        /// The Respond helper has already masked and validated this copy.
        /// Preserve its intended line breaks rather than flattening the detail.
        package init(protectedTitle: String, protectedDetail: String) {
            title = protectedTitle
            detail = protectedDetail.isEmpty ? nil : protectedDetail
        }
    }

    public struct Question: Equatable, Sendable {
        public let prompt: String
        public let options: [Option]
        public let multiple: Bool

        public init?(prompt: String, options: [Option], multiple: Bool) {
            guard (2...9).contains(options.count), Set(options.map(\.title)).count == options.count,
                  let prompt = IslandQuestionDraft.display(prompt, limit: 400) else { return nil }
            self.prompt = prompt
            self.options = options
            self.multiple = multiple
        }
    }

    public struct Answer: Equatable, Sendable {
        public fileprivate(set) var options: Set<Int> = []
        public fileprivate(set) var other: String?
        public fileprivate(set) var order: [Int] = []

        public func values(for question: Question) -> [String] {
            order.map { question.options[$0].title } + [other].compactMap { $0 }
        }
    }

    public let questions: [Question]
    public private(set) var step = 0
    public private(set) var ready = false
    public private(set) var answers: [Answer]

    public init?(_ questions: [Question]) {
        guard (1...9).contains(questions.count) else { return nil }
        self.questions = questions
        answers = Array(repeating: Answer(), count: questions.count)
    }

    public var question: Question { questions[step] }
    public var answer: Answer { answers[step] }
    public var canAdvance: Bool { !ready && (!answer.options.isEmpty || answer.other != nil) }

    public mutating func choose(_ index: Int) {
        guard !ready, question.options.indices.contains(index) else { return }
        if question.multiple {
            if answers[step].options.remove(index) == nil {
                answers[step].options.insert(index)
                answers[step].order.append(index)
            } else {
                answers[step].order.removeAll { $0 == index }
            }
        } else {
            answers[step] = .init(options:[index],other:nil,order:[index])
        }
    }

    public static func acceptsOther(_ text: String) -> Bool {
        text.utf8.count <= 4096 && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    public mutating func saveOther(_ text: String) -> Bool {
        guard !ready, Self.acceptsOther(text) else { return false }
        if !question.multiple { answers[step] = .init() }
        answers[step].other = text
        return true
    }

    public mutating func removeOther() {
        guard !ready else { return }
        answers[step].other = nil
    }

    public mutating func advance() {
        guard canAdvance else { return }
        if step + 1 == questions.count { ready = true }
        else { step += 1 }
    }

    public mutating func previous() {
        if ready { ready = false }
        else if step > 0 { step -= 1 }
    }

    private static func display(_ text: String, limit: Int) -> String? {
        guard text.utf8.count <= 8192 else { return nil }
        let safe = IndexSecretMasker.approvalText(text)
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
        guard !safe.isEmpty else { return nil }
        return safe.count > limit ? String(safe.prefix(limit-1)) + "…" : safe
    }
}
