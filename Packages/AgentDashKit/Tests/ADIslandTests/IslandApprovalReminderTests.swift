import ADIsland
import Foundation
import Testing

@Test("ISL-65: reminders do not replay requests first seen while off or visible")
func approvalReminderSuppressesPreviouslySeenRequests() {
    let start = Date(timeIntervalSinceReferenceDate: 100)
    let disabled = IslandApprovalReminder.Pending(id: UUID(), expires: start + 60)
    let visible = IslandApprovalReminder.Pending(id: UUID(), expires: start + 60)
    let new = IslandApprovalReminder.Pending(id: UUID(), expires: start + 60)
    var reminder = IslandApprovalReminder()
    #expect(reminder.update([disabled], canRemind: false, now: start) == nil)
    #expect(reminder.update([disabled], canRemind: true, now: start + 1) == nil)
    #expect(reminder.update([disabled, visible], canRemind: false, now: start + 2) == nil)
    #expect(reminder.update([disabled, visible, new], canRemind: true, now: start + 3) == new)
    #expect(reminder.update([new], canRemind: false, now: start + 4) == nil)
    #expect(reminder.update([new], canRemind: true, now: start + 5) == nil)
}

@Test("ISL-65: no duplicate, expired or promoted request is offered")
func approvalReminderOffersOneFreshRequestThenRetractsIt() {
    let start = Date(timeIntervalSinceReferenceDate: 100)
    let expired = IslandApprovalReminder.Pending(id: UUID(), expires: start)
    let oldest = IslandApprovalReminder.Pending(id: UUID(), expires: start + 30)
    let queued = IslandApprovalReminder.Pending(id: UUID(), expires: start + 60)
    let new = IslandApprovalReminder.Pending(id: UUID(), expires: start + 70)
    var reminder = IslandApprovalReminder()
    #expect(reminder.update([expired, oldest, queued], canRemind: true, now: start) == oldest)
    #expect(reminder.update([oldest, queued], canRemind: true, now: start + 10) == oldest)
    #expect(reminder.update([oldest, queued], canRemind: true, now: start + 30) == nil)
    #expect(reminder.update([queued, new], canRemind: true, now: start + 31) == new)
    #expect(reminder.update([], canRemind: true, now: start + 32) == nil)
    #expect(reminder.update([new], canRemind: true, now: start + 33) == nil)
}
