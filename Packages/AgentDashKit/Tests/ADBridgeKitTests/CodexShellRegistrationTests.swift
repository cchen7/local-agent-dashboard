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

@Test("EXP-I5: the reminder launch uses Homebrew's link and falls back to a plain Codex launch")
func codexReminderLaunchFallsBackToPlainCodex() throws {
    let helpers = URL(fileURLWithPath:"/Applications/Agent's Dashboard.app/Contents/Helpers",isDirectory:true)
    let spool = URL(fileURLWithPath:"/private/tmp/synthetic home/.agent-dashboard/island",isDirectory:true)
    let command = try #require(CodexShellLaunch.terminalCommand(helpers:helpers,spool:spool))
    #expect(CodexShellRegistration.executablePath == "/opt/homebrew/bin/codex")
    #expect(!command.contains("Caskroom"))
    // Reminder launch only after a successful preparation; otherwise a notice
    // and the user's own Codex, with no session override.
    #expect(command.contains("--permit") && command.contains(" && exec "))
    #expect(command.hasSuffix(RespondWriteLaunch.quote("; echo " + RespondWriteLaunch.quote(CodexShellLaunch.fallbackNotice)
        + " >&2; exec " + RespondWriteLaunch.quote("/opt/homebrew/bin/codex")).dropFirst()))
}

@Test("EXP-I5: verified Codex builds are distinct exact signatures")
func codexVerifiedBuildsAreExact() {
    let builds = CodexShellRegistration.verifiedBuilds
    #expect(Set(builds.map(\.version)).count == builds.count && Set(builds.map(\.cdhash)).count == builds.count)
    #expect(builds.allSatisfy { build in build.cdhash.count == 40 && build.cdhash.allSatisfy { "0123456789abcdef".contains($0) } })
    #expect(CodexShellLaunch.verifiedVersions == builds.map(\.version).joined(separator:", "))
}

@Test("EXP-I5: the identity requirement built from the verified builds parses")
func codexRequirementParses() {
    #expect(RespondClientIdentity.requirement(.codexShell) != nil)
    #expect(RespondClientIdentity.requirement(.claude) != nil)
}

/// The verified build Homebrew's link currently resolves to, if any.
private func linkedVerifiedBuild() -> String? {
    let target = URL(fileURLWithPath:CodexShellRegistration.executablePath).resolvingSymlinksInPath().path
    return CodexShellRegistration.verifiedBuilds.map(\.version)
        .first { target == "/opt/homebrew/Caskroom/codex/\($0)/bin/codex" }
}

// Machine evidence: runs only where Homebrew's link points at a verified build.
@Test("EXP-I5: the installed verified Codex build satisfies the identity requirement through Homebrew's link",
      .enabled(if:linkedVerifiedBuild() != nil))
func installedCodexBuildMatches() {
    #expect(RespondClientIdentity.matchesExecutable(URL(fileURLWithPath:CodexShellRegistration.executablePath),client:.codexShell))
}
