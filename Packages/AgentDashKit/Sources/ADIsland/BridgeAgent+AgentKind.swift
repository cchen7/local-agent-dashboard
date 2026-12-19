import ADBridgeKit
import ADCore

public extension BridgeAgent {
    /// The indexed agent whose sessions this hook agent reports.
    var agentKind: AgentKind {
        switch self { case .claude: .claudeCode; case .copilot: .copilot; case .codex: .codex }
    }
}
