import ADIsland
import Darwin
import Foundation
import Observation
import UserNotifications

/// Local alerts only. No session data or reply action crosses into Notification Center.
@MainActor @Observable final class IslandApprovalNotifications: NSObject, UNUserNotificationCenterDelegate {
    private(set) var enabled: Bool
    private(set) var requesting = false
    private(set) var unavailable = false

    private let preference: String?
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored var panelIsVisible: (() -> Bool)?
    @ObservationIgnored private var requests: [IslandApprovalReminder.Pending] = []
    @ObservationIgnored private var policy = IslandApprovalReminder()
    @ObservationIgnored private var notice: Notice?
    @ObservationIgnored private var delivery: Task<Void,Never>?
    @ObservationIgnored private var submissions: [String:Task<Void,Never>] = [:]
    @ObservationIgnored private var expiry: Task<Void,Never>?
    @ObservationIgnored private var permissionCheck: Task<Void,Never>?
    @ObservationIgnored private var stopped = false
    #if AGENTDASH_SYNTHETIC_ONLY
    @ObservationIgnored private var syntheticDeliveredID: String?
    #endif

    private struct Notice: Equatable {
        let request: IslandApprovalReminder.Pending
        let identifier = "island-approval.\(getpid())." + UUID().uuidString
    }

    init(prefix: String?) {
        preference = prefix.map { $0 + "island.localApprovalNotifications" }
        enabled = preference.map { UserDefaults.standard.bool(forKey:$0) } ?? false
        super.init()
    }

    func installDelegate() {
        center.delegate = self
        Task { await removeAbandonedNotices() }
        #if AGENTDASH_SYNTHETIC_ONLY
        if Self.reportsSyntheticNotices {
            Task {
                let settings = await center.notificationSettings()
                let state: String = switch settings.authorizationStatus {
                case .notDetermined: "not determined"
                case .denied: "denied"
                case .authorized: Self.allowsAlert(settings) ? "alert allowed" : "alert disabled"
                default: "unavailable"
                }
                Self.reportSynthetic("local notification authorization: " + state)
            }
        }
        #endif
    }

    /// Settings is the only entry point that can request local authorization.
    func setEnabled(_ value: Bool) {
        guard !stopped, !requesting, enabled != value else { return }
        permissionCheck?.cancel()
        if !value {
            setPreference(false)
            unavailable = false
            synchronize()
            return
        }
        requesting = true
        permissionCheck = Task { [weak self] in
            guard let self else { return }
            var settings = await self.center.notificationSettings()
            guard !Task.isCancelled, !self.stopped else { return }
            if settings.authorizationStatus == .notDetermined {
                _ = try? await self.center.requestAuthorization(options:[.alert])
                settings = await self.center.notificationSettings()
            }
            guard !Task.isCancelled, !self.stopped else { return }
            self.requesting = false
            self.apply(settings)
        }
    }

    func refreshPermission() {
        guard enabled, !requesting, !stopped else { return }
        permissionCheck?.cancel()
        permissionCheck = Task { [weak self] in
            guard let self else { return }
            let settings = await self.center.notificationSettings()
            guard !Task.isCancelled, !self.stopped else { return }
            self.apply(settings)
        }
    }

    private nonisolated static func allowsAlert(_ settings: UNNotificationSettings) -> Bool {
        settings.authorizationStatus == .authorized && settings.alertSetting == .enabled
    }

    private func apply(_ settings: UNNotificationSettings) {
        let allowed = Self.allowsAlert(settings)
        setPreference(allowed)
        unavailable = !allowed
        synchronize()
    }

    private func setPreference(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        if let preference { UserDefaults.standard.set(value,forKey:preference) }
    }

    func observe(_ pending: [IslandApprovalReminder.Pending]) {
        guard !stopped else { return }
        requests = pending
        synchronize()
    }

    private var canRemind: Bool {
        enabled && !stopped && panelIsVisible?() == false
    }

    private func synchronize() {
        let next = policy.update(requests,canRemind:canRemind,now:.now)
        guard next != notice?.request else { return }
        withdraw()
        guard let next else { return }
        let item = Notice(request:next)
        notice = item
        let submission = Task { [weak self] in
            defer { self?.submissions[item.identifier] = nil }
            // Give an ordered AppKit panel a turn to settle on its Space.
            do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
            await self?.deliver(item)
        }
        submissions[item.identifier] = submission
        delivery = submission
        expiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(max(0,next.expires.timeIntervalSinceNow))) } catch { return }
            guard let self, self.notice == item else { return }
            self.requests.removeAll { $0.id == next.id }
            self.synchronize()
        }
    }

    private func stillCurrent(_ item: Notice) -> Bool {
        notice == item && canRemind && item.request.expires > .now
    }

    private func deliver(_ item: Notice) async {
        guard stillCurrent(item) else { synchronize(); return }
        let settings = await center.notificationSettings()
        guard !Task.isCancelled else { return }
        guard stillCurrent(item) else { synchronize(); return }
        guard Self.allowsAlert(settings) else { apply(settings); return }
        let content = UNMutableNotificationContent()
        content.title = String(localized:"Agent Dashboard")
        content.body = String(localized:"A request is waiting for your review.")
        do {
            try await center.add(UNNotificationRequest(identifier:item.identifier, content:content, trigger:nil))
        } catch {
            if !stillCurrent(item) { remove(item) }
            return
        }
        // The system can finish enqueueing after the user acts or disconnects.
        if !stillCurrent(item) { remove(item); return }
        #if AGENTDASH_SYNTHETIC_ONLY
        await reportSyntheticDelivery(item)
        #endif
    }

    private func remove(_ item: Notice) {
        center.removePendingNotificationRequests(withIdentifiers:[item.identifier])
        center.removeDeliveredNotifications(withIdentifiers:[item.identifier])
        #if AGENTDASH_SYNTHETIC_ONLY
        if syntheticDeliveredID == item.identifier {
            syntheticDeliveredID = nil
            Task {
                for _ in 0..<20 {
                    if await !center.deliveredNotifications().contains(where:{ $0.request.identifier == item.identifier }) {
                        Self.reportSynthetic("local notification withdrawn from macOS")
                        return
                    }
                    try? await Task.sleep(for:.milliseconds(100))
                }
            }
        }
        #endif
    }

    private func withdraw() {
        delivery?.cancel(); delivery = nil
        expiry?.cancel(); expiry = nil
        if let notice { remove(notice) }
        notice = nil
    }

    func stop() {
        stopped = true
        permissionCheck?.cancel()
        withdraw()
    }

    func finishForTermination() async {
        // A canceled task may already have handed a request to the system.
        // Keep its completion alive so deliver can remove a late addition.
        let outstanding = Array(submissions.values)
        for task in outstanding { await task.value }
    }

    /// Quit has a bounded wait, and a process can crash. At the next launch
    /// clean up only alerts minted here by a process that no longer exists.
    private func removeAbandonedNotices() async {
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        let abandoned = Set(pending + delivered).filter { identifier in
            let parts = identifier.split(separator:".",omittingEmptySubsequences:false)
            guard parts.count == 3, parts[0] == "island-approval",
                  let owner = Int32(parts[1]), owner > 1, owner != getpid(),
                  let id = UUID(uuidString:String(parts[2])), id.uuidString == parts[2] else { return false }
            return kill(owner,0) == -1 && errno == ESRCH
        }
        guard !abandoned.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers:Array(abandoned))
        center.removeDeliveredNotifications(withIdentifiers:Array(abandoned))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let identifier = notification.request.identifier
        return await presentation(for:identifier)
    }

    private func presentation(for identifier: String) -> UNNotificationPresentationOptions {
        guard let notice, notice.identifier == identifier, stillCurrent(notice) else { return [] }
        return [.banner,.list]
    }

    #if AGENTDASH_SYNTHETIC_ONLY
    private static var reportsSyntheticNotices: Bool {
        ProcessInfo.processInfo.environment["AGENTDASH_SYNTHETIC_ISLAND_LOCAL_NOTICES"] == "1"
    }

    private static func reportSynthetic(_ message: String) {
        FileHandle.standardOutput.write(Data(("synthetic-island: " + message + "\n").utf8))
    }

    /// Observes only this test app's real OS delivery. Never changes authorization.
    private func reportSyntheticDelivery(_ item: Notice) async {
        guard Self.reportsSyntheticNotices else { return }
        for _ in 0..<20 {
            guard stillCurrent(item), !Task.isCancelled else { return }
            let delivered = await center.deliveredNotifications().map(\.request)
            if let own = delivered.first(where:{ $0.identifier == item.identifier }) {
                if own.content.body == String(localized:"A request is waiting for your review."),
                   own.content.userInfo.isEmpty {
                    syntheticDeliveredID = item.identifier
                    Self.reportSynthetic("local notification delivered by macOS")
                }
                return
            }
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
        }
    }
    #endif
}
