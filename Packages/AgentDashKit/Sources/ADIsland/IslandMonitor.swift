import ADCore
import ADStore
import ADPrivacy
import Foundation

public enum IslandMode: Equatable, Sendable { case idle, working, done, failed }

public struct IslandCard: Identifiable, Equatable, Sendable {
    public let id: SessionKey
    public let status: SessionStatus
    public let title, project, prompt, tool, reply: String?
    public let started, activity, promptTime: Int64?
    public let promptReference: IslandPromptReference?

    public init(_ row: IndexedIslandSession) {
        func preview(_ text: String?, limit: Int) -> String? {
            guard let text, !text.isEmpty else { return nil }
            // Mask the complete value before clipping or splitting at a newline.
            return String(SecretMasker.mask(text).split(whereSeparator: \.isNewline).first?.prefix(limit) ?? "")
        }
        id = row.id; status = row.status
        title = preview(row.title, limit: 120); project = preview(row.project, limit: 160)
        prompt = preview(row.prompt, limit: 220)
        // Shell assignments can be recognized at the beginning of the target.
        // Mask each raw field before adding presentation labels or clipping.
        if let name = preview(row.tool, limit: 48) {
            tool = preview(row.toolTarget, limit: 160).map { name + " · " + $0 } ?? name
        } else {
            tool = nil
        }
        reply = preview(row.lastReply, limit: 300)
        started = row.started; activity = row.activity; promptTime = row.promptTime; promptReference = row.promptReference
    }
}

public struct IslandMonitor: Sendable {
    public private(set) var live: [IslandCard] = []
    public private(set) var banner: IslandCard?
    private struct Seen: Sendable {
        var status: SessionStatus
        var confirmed: Bool
        var finished: Bool
        var prompt: IslandPromptReference?
        var wasLive: Bool { status == .running || status == .waiting }
    }
    private var previous: [SessionKey: Seen] = [:]
    public private(set) var seeded = false

    public init() {}
    public var mode: IslandMode {
        if let banner { return banner.status == .failed ? .failed : .done }
        return live.isEmpty ? .idle : .working
    }
    /// An initial snapshot and repeated updates never replay a sound or banner.
    @discardableResult public mutating func ingest(_ rows: [IndexedIslandSession]) -> Bool {
        let visible = rows.filter { $0.status == .running || $0.status == .waiting }
        live = visible.map(IslandCard.init)
        defer {
            var next: [SessionKey:Seen] = [:]
            for row in rows {
                if row.statusConfirmed {
                    next[row.id] = Seen(status:row.status,confirmed:true,finished:Self.finished(row),prompt:row.promptReference)
                } else if let prior = previous[row.id] {
                    // The index has new records but still has the old inferred status.
                    next[row.id] = prior
                } else if row.status == .running || row.status == .waiting {
                    next[row.id] = Seen(status:row.status,confirmed:false,finished:false,prompt:row.promptReference)
                }
            }
            previous = next; seeded = true
        }
        guard seeded else { return false }
        if let banner, !rows.contains(where: {
            $0.id == banner.id && $0.status != .running && $0.promptReference?.key == banner.promptReference?.key
        }) { self.banner = nil }
        let finished = rows.filter { row in
            guard row.statusConfirmed, Self.finished(row), let prior = previous[row.id] else { return false }
            if row.promptReference?.key == prior.prompt?.key {
                // A fresh subscription can see a historical row while its
                // status is being recomputed. Reconfirmation is only a baseline.
                return prior.confirmed && prior.wasLive && (row.status == .failed || !prior.finished)
            }
            // GRDB can coalesce the intermediate running snapshot of a fast turn.
            guard let prompt = row.promptReference else { return false }
            return prior.prompt.map { prompt.follows($0) } ?? true
        }
        guard let chosen = (finished.first { $0.status == .failed } ?? finished.first) else { return false }
        if banner?.status == .failed, chosen.status != .failed { return false }
        banner = IslandCard(chosen)
        return true
    }
    private static func finished(_ row: IndexedIslandSession) -> Bool {
        row.status == .failed || row.status == .completed || row.turnEnded
    }
    public mutating func dismissBanner() { banner = nil }
}

public struct IslandFit: Equatable, Sendable {
    public let frame: CGRect
    public let compact: Bool
    public init(display: CGRect, visible: CGRect, center: CGFloat, desired: CGSize) {
        let left = max(display.minX, visible.minX), right = min(display.maxX, visible.maxX)
        let width = max(1, min(desired.width, display.width - 32, right - left))
        let availableHeight = min(display.height * 0.8, display.maxY - visible.minY - 12)
        let height = max(1, min(desired.height, availableHeight))
        let x = min(max(left, center - width / 2), right - width)
        frame = CGRect(x: x, y: display.maxY - height, width: width, height: height)
        compact = display.height < 760 || availableHeight < 330
    }
}

public enum IslandMonitorLayout {
    public static let filters: CGFloat = 34
    public static let footer: CGFloat = 38
    public static let rowSpacing: CGFloat = 5

    public static func rowHeight(compact: Bool) -> CGFloat { compact ? 44 : 70 }

    /// Height below the ears, including a complete first row and fixed controls.
    public static func height(cardCount: Int, compact: Bool) -> CGFloat {
        let rows = CGFloat(min(5, max(1, cardCount)))
        return filters + footer + rows * rowHeight(compact:compact) + (rows - 1) * rowSpacing
    }
}
