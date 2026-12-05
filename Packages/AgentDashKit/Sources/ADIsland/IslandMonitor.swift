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
        started = row.started; activity = row.activity; promptTime = row.promptTime
    }
}

public struct IslandMonitor: Sendable {
    public private(set) var live: [IslandCard] = []
    public private(set) var banner: IslandCard?
    private struct Seen: Sendable { var status: SessionStatus; var ended: Bool }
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
        defer { previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Seen(status:$0.status, ended:$0.turnEnded)) }); seeded = true }
        guard seeded else { return false }
        if let banner, !rows.contains(where: { $0.id == banner.id && $0.status != .running }) { self.banner = nil }
        let finished = rows.filter { row in
            guard let prior = previous[row.id] else { return false }
            let wasLive = prior.status == .running || prior.status == .waiting
            if row.status == .failed { return wasLive }
            return wasLive && !prior.ended && (row.status == .completed || row.turnEnded)
        }
        guard let chosen = (finished.first { $0.status == .failed } ?? finished.first) else { return false }
        if banner?.status == .failed, chosen.status != .failed { return false }
        banner = IslandCard(chosen)
        return true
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
