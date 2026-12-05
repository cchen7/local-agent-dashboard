# M6 I1 — a live monitor without agent hooks

Branch: `feature/m6-island-observe` · FR-001 v0.3

Use existing local index data to show active sessions without a configuration
change or new permission. Hover or click on the panel to inspect them; opening
a session navigates to that exact session. Never infer permission requests or
terminal identity from the index. Keep the first runnable demo safe to exercise
from an isolated SyntheticQA build. Validate display fit, non-activation,
explicit navigation, privacy, transitions and idle overhead; record simulated
versus native evidence and any unavailable hardware separately. No hook
registration, agent-directory writes, networking or Automation.
