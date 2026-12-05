import ADBridgeKit
import Foundation
import Testing

@Test("EXP-I5: the pinned Codex declaration fingerprints the quoted handler")
func codexRegistrationMatchesCanonicalFixture() throws {
    let permit = try #require(UUID(uuidString:"8CE8E205-0EF6-4217-9FD6-9D31CDE8E699"))
    let helper = URL(fileURLWithPath:"/Applications/Agent's Dashboard.app/Contents/Helpers/adb-hook")
    let spool = URL(fileURLWithPath:"/private/tmp/synthetic home/.agent-dashboard/island")
    let generated = try #require(CodexShellRegistration(helper:helper,spool:spool,permit:permit))
    // Independent vector derived from the exact 0.173.0 normalization.
    #expect(generated.trustedHash == "sha256:12d80fb48b004335041fb1c36626ee7a2573f476d65588dc4cc696c320b93023")
    let other = try #require(CodexShellRegistration(helper:helper,spool:spool,permit:UUID()))
    #expect(other.trustedHash != generated.trustedHash)
}

@Test("EXP-I5: a path that Codex could expand is not accepted as a fixed callback")
func codexRegistrationRejectsNonliteralPaths() {
    let helper = URL(fileURLWithPath:"/Applications/Agent Dashboard.app/Contents/Helpers/adb-hook")
    let spool = URL(fileURLWithPath:"/private/tmp/${FIXTURE}/.agent-dashboard/island")
    #expect(CodexShellRegistration(helper:helper,spool:spool,permit:UUID()) == nil)
}
