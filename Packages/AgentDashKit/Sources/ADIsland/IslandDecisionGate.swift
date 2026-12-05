import Foundation

/// Accepts a decision only from input that began after its controls were
/// visible for a full arming delay (FR-001 §0: no decision without an explicit
/// answer). A new queue head, a reopened panel or a control that replaces another
/// in place (full plan text, prepared answers) is a new surface and re-arms, so
/// the second click of a double-click or a press that started earlier cannot
/// decide it. All times are system uptime seconds, the base of `NSEvent.timestamp`.
public struct IslandDecisionGate: Equatable, Sendable {
    public struct Surface: Hashable, Sendable {
        public enum Stage: Hashable, Sendable { case request, fullPlan, preparedAnswers }
        public let presentation: UUID
        public let stage: Stage
        /// Whether the deciding controls fit. A layout change that swaps a
        /// fallback (Open Dashboard) for a decision in place is a new surface.
        public let controlsShown: Bool
        public init(presentation: UUID, stage: Stage, controlsShown: Bool = true) {
            self.presentation = presentation
            self.stage = stage
            self.controlsShown = controlsShown
        }
    }

    public static let minimumDelay: TimeInterval = 0.5
    public static let maximumDelay: TimeInterval = 1.5

    public private(set) var surface: Surface?
    public private(set) var armedAt = TimeInterval.infinity

    public init() {}

    /// The delay follows the user's double-click interval, within fixed bounds.
    public static func delay(doubleClickInterval: TimeInterval) -> TimeInterval {
        guard doubleClickInterval.isFinite else { return minimumDelay }
        return min(max(doubleClickInterval, minimumDelay), maximumDelay)
    }

    /// Records the surface now on screen. Returns true when it differs from the
    /// previous one, which restarts the delay; an unchanged surface keeps its time.
    @discardableResult
    public mutating func present(_ next: Surface?, at uptime: TimeInterval, delay: TimeInterval) -> Bool {
        guard next != surface else { return false }
        surface = next
        armedAt = next == nil || !uptime.isFinite ? .infinity : uptime + max(delay, Self.minimumDelay)
        return true
    }

    public func isArmed(at uptime: TimeInterval) -> Bool { surface != nil && uptime >= armedAt }

    /// `inputBegan` is when the triggering press or key started. A different
    /// surface than the one recorded never accepts input.
    public func accepts(_ shown: Surface, inputBegan: TimeInterval) -> Bool {
        surface == shown && inputBegan.isFinite && inputBegan >= armedAt
    }
}
