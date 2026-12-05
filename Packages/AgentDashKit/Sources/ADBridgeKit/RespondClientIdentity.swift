import Darwin
import Foundation
import Security

/// Identity boundary for the qualified CLI, independent of user consent and
/// of hook registration. Nothing in this check can publish or answer a request.
package enum RespondClientIdentity {
    package static let claudeVersion = "2.1.337"
    private static let codeRequirement = """
        anchor apple generic and identifier "com.anthropic.claude-code" and
        certificate leaf[subject.OU] = "Q6L2SF6YDW" and cdhash H"8d57b333eb134eaeb205350d5e9bdf772e7c40c2"
        """

    private static func requirement() -> SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(codeRequirement as CFString, [], &requirement) == errSecSuccess
        else { return nil }
        return requirement
    }

    /// Check the exact image before preparing a launch. This alone proves
    /// nothing about which process later uses the launch settings.
    package static func matchesExecutable(_ executable: URL) -> Bool {
        guard executable.isFileURL, let requirement = requirement() else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code
        else { return false }
        let flags: SecCSFlags = [.noNetworkAccess,.init(rawValue:UInt32(kSecCSStrictValidate | kSecCSCheckAllArchitectures))]
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// Validate a live process, rather than the file currently at its path.
    /// Reject a stale generation even if the kernel has reused its PID.
    package static func matchesRunningProcess(_ process: BridgeProcessIdentity) -> Bool {
        guard BridgeProcessIdentity.running(process.pid) == process, let requirement = requirement()
        else { return false }
        let attributes = [kSecGuestAttributePid as String: Int(process.pid)] as CFDictionary
        var guest: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
              SecCodeCheckValidity(guest, .noNetworkAccess, requirement) == errSecSuccess
        else { return false }
        return BridgeProcessIdentity.running(process.pid) == process
    }

    /// The scoped command replaces its shell with the callback. Require
    /// that immediate parent, not a match elsewhere in process ancestry.
    package static func directCaller() -> BridgeProcessIdentity? {
        let parent = getppid()
        guard let process = BridgeProcessIdentity.running(parent), matchesRunningProcess(process), getppid() == parent
        else { return nil }
        return process
    }
}
