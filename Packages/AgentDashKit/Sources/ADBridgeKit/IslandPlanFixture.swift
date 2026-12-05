/// The exact plan and choices observed for the pinned disposable CLI fixture.
/// No production code uses this as a parser or reads an arbitrary plan path.
package enum IslandPlanFixture {
    package enum Mode: String, Codable, Equatable, Sendable {
        case auto
        case manual = "default"
    }

    package static let markdown = """
        # Agent Dashboard fixture plan

        - After a permitted edit, create only the synthetic marker.
        - Do not use any command or touch another path.

        """
    package static let feedback = "AGENTDASH_TEST_KEEP_PLANNING"

    package static func acceptsFeedback(_ candidate: String) -> Bool {
        candidate.utf8.elementsEqual(feedback.utf8)
    }
}
