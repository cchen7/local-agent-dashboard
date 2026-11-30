#if AGENTDASH_SYNTHETIC_ONLY
import ADCore
import ADPricing
import ADStore
import Foundation

/// Invented README showcase data for the isolated SyntheticQA bundle only
/// (DEV-115). Debug and Release compile none of it and refuse `--synthetic`
/// (DEV-107). Every project, path, message and number here is made up.
enum SyntheticShowcase {
    static let argument = "--synthetic-showcase"
    static var requested: Bool { CommandLine.arguments.contains(argument) }

    /// Times are relative to the launch minute, so every capture has the same shape.
    static func seed(_ store: AgentStore, home: String, priceTable: URL?,
                     now: Int64 = Int64(Date().timeIntervalSince1970) / 60 * 60_000) throws {
        if let priceTable {
            // Quote at write time with the bundled list prices, like a normal launch.
            _ = try store.activatePricing(TokenQuoteEngine.make(table: PriceTable.decode(Data(contentsOf: priceTable))))
        }
        var sources: [AgentKind: Int64] = [:]
        for (agent, label) in [(AgentKind.claudeCode, "Claude Code"), (.codex, "Codex"), (.copilot, "Copilot CLI")] {
            // Default local roots under the synthetic home group sessions by host project.
            sources[agent] = try store.upsertSource(.init(agent: agent, label: label,
                rootURL: URL(fileURLWithPath: home).appendingPathComponent(agent.defaultSourceDirectoryName)))
        }
        var records: [NormalizedRecord] = []
        for (index, plan) in plans.enumerated() {
            guard let source = sources[plan.agent] else { continue }
            records += plan.records(source: source, now: now, seed: UInt64(index + 1))
        }
        records.append(.rateLimit(.init(agent: .codex, limitID: "codex", window: .primary, timestamp: now - 120_000,
                                        windowMinutes: 300, usedPercent: 37, resetsAt: now + 134 * 60_000,
                                        planType: "pro")))
        try store.write(records)
    }

    // Minutes are before launch. Rates are thousands of cache-inclusive tokens per minute.
    private static let plans: [Plan] = [
        .init(id: "s01", agent: .claudeCode, project: "storefront", branch: "fix/webhook-signature",
              title: "Fix payment webhook signature verification", status: .running, model: "claude-opus-5-5",
              minutes: (55, 0), rate: (60, 150), context: 86_420, steps: [
                .user("Payment webhook deliveries started failing with 400 after yesterday's deploy. Can you find out why the signature check rejects them?"),
                .reply("I'll look at the webhook route first, then at what changed in the request pipeline."),
                .run("git log --oneline -3 -- src/server",
                     output: "a41c9e2 Parse JSON bodies for every route\n7d02b18 Add request ID middleware\n3f9e6c1 Upgrade the HTTP framework", ms: 180),
                .read("src/payments/signature.ts", excerpt: "     1→import { createHmac, timingSafeEqual } from 'node:crypto'"),
                .reply("Found it. Commit a41c9e2 parses JSON for every route, so the webhook handler now computes the HMAC over a re-serialized body instead of the raw bytes the provider signed. The content is the same, the bytes are not, so every signature check fails."),
                .user("Makes sense. Keep the raw body for the webhook route only, and add a webhook regression test."),
                .files([.init(path: "src/server/app.ts", operation: .edit, added: 6, removed: 2)]),
                .files([.init(path: "src/payments/signature.ts", operation: .edit, added: 9, removed: 4)]),
                .files([.init(path: "test/payments/signature.test.ts", operation: .write, added: 38, removed: 0)]),
                .run("npm test -- signature",
                     output: "PASS test/payments/signature.test.ts\n  ✓ accepts a correctly signed event (12 ms)\n  ✓ rejects a modified body (4 ms)\n  ✓ rejects an expired timestamp (3 ms)\n\nTests: 3 passed, 3 total",
                     ms: 4_210),
                .reply("The webhook route now verifies the raw request body, and three new tests cover a valid, a modified and an expired event. Next I'll replay yesterday's failed deliveries against staging."),
                .run("npm run deliveries:replay -- --since 24h --env staging"),
              ]),
        .init(id: "s02", agent: .codex, project: "storefront", branch: "feat/delivery-retries",
              title: "Retry failed webhook deliveries with backoff", status: .waiting, model: "gpt-6.2-sol",
              minutes: (75, 38), rate: (40, 110), context: 118_400, steps: [
                .user("Outgoing webhook deliveries are dropped when a partner endpoint returns a 5xx. Add a retry queue with exponential backoff and stop after 8 attempts."),
                .reply("I'll store failed deliveries in a retry table and add a worker that retries due rows, starting at 30 seconds and doubling up to one hour."),
                .run("rg -n \"deliverEvent\" src",
                     output: "src/events/deliver.ts:41:export async function deliverEvent(\nsrc/orders/paid.ts:88:  await deliverEvent(partner, event)", ms: 120),
                .files([.init(path: "migrations/0042_delivery_retries.sql", operation: .write, added: 18, removed: 0),
                        .init(path: "src/events/retry-worker.ts", operation: .write, added: 96, removed: 0),
                        .init(path: "src/events/deliver.ts", operation: .edit, added: 12, removed: 3)]),
                .run("npm test -- retry-worker", output: "PASS test/events/retry-worker.test.ts\nTests: 6 passed, 6 total", ms: 3_900),
                .reply("The migration, worker and tests are ready. Running the migration on the shared staging database needs your approval."),
              ]),
        .init(id: "s03", agent: .copilot, project: "storefront", branch: "docs/event-reference",
              title: "Document outgoing events in the API reference", status: .completed, model: "claude-sonnet-5.5",
              minutes: (140, 100), rate: (20, 60), context: 52_300, steps: [
                .user("Document each webhook event we send in the API reference, with its payload fields and an example."),
                .reply("I'll collect the event types from the delivery code and write one section per event."),
                .run("grep -c \"type: '\" src/events/types.ts", output: "6", ms: 60),
                .files([.init(path: "docs/api/events.md", operation: .write, added: 142, removed: 0)]),
                .reply("Added docs/api/events.md with all six event types, their payload fields and a signed example for order.paid, and linked it from the API reference index."),
              ]),
        .init(id: "s04", agent: .claudeCode, project: "billing-api", branch: "feat/idempotency-keys",
              title: "Add idempotency keys to invoice creation", status: .completed, model: "claude-opus-5-5",
              minutes: (380, 300), rate: (45, 120), context: 64_900, steps: [
                .user("Retried requests sometimes create duplicate invoices, for example when a payment webhook arrives twice. Add idempotency keys to POST /invoices."),
                .reply("I'll accept an Idempotency-Key header, store each key with a hash of the request, and return the stored response for repeats within 24 hours."),
                .files([.init(path: "src/routes/invoices.ts", operation: .edit, added: 24, removed: 3)]),
                .files([.init(path: "migrations/0018_idempotency_keys.sql", operation: .write, added: 14, removed: 0)]),
                .files([.init(path: "test/invoices.idempotency.test.ts", operation: .write, added: 71, removed: 0)]),
                .run("npm test -- invoices", output: "Tests: 27 passed, 27 total", ms: 6_120),
                .reply("Done. A repeated request with the same key returns the original invoice, a reused key with a different body returns 422, and the five new tests pass."),
              ]),
        .init(id: "s05", agent: .codex, project: "billing-api", branch: "perf/invoice-export",
              title: "Speed up the monthly invoice export", status: .completed, model: "gpt-6.2-sol",
              minutes: (290, 230), rate: (35, 100), context: 96_000, steps: [
                .user("The monthly invoice export takes about 40 seconds. Profile it and make it faster."),
                .run("npm run export:invoices -- --month last --profile",
                     output: "Exported 18,402 invoices in 38.6 s (1,241 queries)", ms: 38_900),
                .reply("The export runs one query per customer. I'll load invoices with a single join and stream rows to the CSV writer."),
                .files([.init(path: "src/export/invoices.ts", operation: .edit, added: 41, removed: 58)]),
                .run("npm run export:invoices -- --month last --profile",
                     output: "Exported 18,402 invoices in 2.8 s (2 queries)", ms: 3_100),
                .reply("The export now takes 2.8 s instead of 38.6 s on the staging data, and the CSV output is byte-for-byte identical."),
              ]),
        .init(id: "s06", agent: .copilot, project: "billing-api", branch: "test/tax-rounding",
              title: "Add tests for tax rounding", status: .running, model: "claude-sonnet-5.5",
              minutes: (25, 2), rate: (15, 55), context: 38_700, steps: [
                .user("Add tests for tax rounding with mixed currencies, including half-cent amounts."),
                .reply("I'll add table-driven tests for EUR, JPY and USD, including half-cent amounts and zero-decimal currencies."),
                .files([.init(path: "test/tax/rounding.test.ts", operation: .write, added: 88, removed: 0)]),
                .run("npm test -- rounding",
                     output: "FAIL test/tax/rounding.test.ts\n  ✕ rounds half-cent EUR amounts away from zero", exit: 1, ms: 2_400),
                .reply("One case fails: EUR amounts ending in exactly half a cent round down. I'm checking whether the rounding helper uses banker's rounding."),
              ]),
        .init(id: "s07", agent: .claudeCode, project: "mobile-app", branch: "fix/login-timeout",
              title: "修复弱网下登录超时", status: .completed, model: "claude-opus-5-5",
              minutes: (200, 130), rate: (50, 130), context: 73_500, steps: [
                .user("用户反馈在弱网环境下登录经常超时，帮我排查一下原因。"),
                .reply("我先看一下登录请求的超时设置和重试逻辑。"),
                .read("src/api/client.ts", excerpt: "     1→import { createClient } from './http'"),
                .run("grep -n \"timeout\" src/api/client.ts", output: "14:  timeout: 5_000,", ms: 90),
                .reply("找到原因了：登录接口和其他请求共用 5 秒超时，令牌刷新失败后也没有重试。弱网下仅 TLS 握手就可能超过 5 秒。"),
                .user("登录请求单独用 15 秒超时，登录失败后再加上指数退避重试。"),
                .files([.init(path: "src/api/client.ts", operation: .edit, added: 11, removed: 3)]),
                .files([.init(path: "src/auth/login.ts", operation: .edit, added: 18, removed: 6)]),
                .files([.init(path: "src/auth/__tests__/login.test.ts", operation: .write, added: 42, removed: 0)]),
                .run("npm test -- login", output: "Tests: 9 passed, 9 total", ms: 5_300),
                .reply("已修复：登录请求单独使用 15 秒超时，失败后按 1 秒、2 秒、4 秒退避重试，最多三次。新增的 4 个测试覆盖了超时和重试，全部通过。"),
              ]),
        .init(id: "s08", agent: .codex, project: "mobile-app", branch: "feat/oauth-login",
              title: "添加 OAuth 登录并安全保存刷新令牌", status: .completed, model: "gpt-6.2-sol",
              minutes: (560, 470), rate: (40, 110), context: 132_000, steps: [
                .user("给 App 添加 OAuth 登录，刷新令牌要存到 Keychain 里，不要写进本地存储。"),
                .reply("我会使用授权码加 PKCE 流程：回调后把刷新令牌写入 Keychain，访问令牌只保存在内存里。"),
                .files([.init(path: "src/auth/oauth.ts", operation: .write, added: 134, removed: 0),
                        .init(path: "src/auth/token-store.ts", operation: .write, added: 58, removed: 0),
                        .init(path: "src/screens/LoginScreen.tsx", operation: .edit, added: 27, removed: 9)]),
                .run("npm test -- auth", output: "Tests: 21 passed, 21 total", ms: 7_400),
                .reply("OAuth 授权流程已完成：新增第三方账号按钮，刷新令牌保存在 Keychain 中，退出账号时一并清除。21 个测试全部通过。"),
              ]),
        .init(id: "s09", agent: .copilot, project: "mobile-app", branch: "main",
              title: "整理登录页文案", status: .completed, model: "claude-sonnet-5.5",
              minutes: (450, 410), rate: (15, 50), context: 33_000, steps: [
                .user("把登录页的提示文案整理成中英文两套。"),
                .files([.init(path: "src/i18n/zh-Hans.json", operation: .edit, added: 12, removed: 0)]),
                .files([.init(path: "src/i18n/en.json", operation: .edit, added: 12, removed: 4)]),
                .reply("已把登录页的 12 条提示文案移到本地化文件并补充了中文翻译，错误提示也改成了“请检查网络后重试”这类可操作的说法。"),
              ]),
        .init(id: "s10", agent: .codex, project: "infra", branch: "ci/dependency-cache",
              title: "Cache dependencies in CI builds", status: .failed, model: "gpt-6.1-sol",
              minutes: (640, 590), rate: (30, 90), context: 71_000, steps: [
                .user("Cache the npm and Gradle dependencies in CI to cut build time."),
                .reply("I'll key the npm cache on package-lock.json and the Gradle cache on the wrapper and build files."),
                .files([.init(path: "ci/pipelines/build.yml", operation: .edit, added: 22, removed: 4)]),
                .run("./scripts/ci-local.sh build",
                     output: "error: cache restore failed: key exceeds 512 characters", exit: 1, ms: 9_800),
                .reply("The cache key lists every build file and exceeds the 512-character limit. It needs a hash of the file list instead; stopping here so you can confirm the approach."),
              ]),
        .init(id: "s11", agent: .claudeCode, project: "infra", branch: "ci/shared-pipeline",
              title: "Move CI pipelines to one shared template", status: .completed, model: "claude-sonnet-5-5",
              minutes: (1_430, 1_360), rate: (35, 100), context: 58_000, steps: [
                .user("We have three almost identical CI pipelines for web, mobile and api. Move them to one shared template."),
                .reply("I'll extract the shared steps into one template with inputs for the working directory, runtime version and test command."),
                .files([.init(path: "ci/templates/build.yml", operation: .write, added: 64, removed: 0)]),
                .files([.init(path: "ci/pipelines/web.yml", operation: .edit, added: 6, removed: 41)]),
                .run("./scripts/ci-local.sh validate", output: "3 pipelines valid", ms: 1_500),
                .reply("Done: the three pipelines now call one shared template with six lines each, and the local validator accepts all of them."),
              ]),
        .init(id: "s12", agent: .claudeCode, project: "docs-site", branch: "docs/deploy-runbook",
              title: "整理部署文档并补充回滚步骤", status: .completed, model: "claude-sonnet-5-5",
              minutes: (1_290, 1_220), rate: (25, 85), context: 47_000, steps: [
                .user("整理一下部署文档，按发布前、发布和回滚拆开，并补充数据库迁移的回滚步骤。"),
                .reply("我会把 deploy.md 拆成四节：发布前检查、发布、发布后验证和回滚，并为每个迁移写明回滚命令。"),
                .files([.init(path: "docs/deploy.md", operation: .edit, added: 118, removed: 64)]),
                .reply("已完成：deploy.md 现在分为四节，发布后验证清单包括登录、下单和支付回调三项检查，回滚一节补充了数据库迁移的注意事项。"),
              ]),
        .init(id: "s13", agent: .copilot, project: "docs-site", branch: "main",
              title: "Fix broken links in the quickstart guide", status: .completed, model: "claude-sonnet-5.5",
              minutes: (1_330, 1_300), rate: (15, 45), context: 29_000, steps: [
                .user("Find and fix the broken links in the quickstart guide."),
                .run("npm run docs:check-links -- docs/quickstart.md", output: "7 dead links found", exit: 1, ms: 2_600),
                .files([.init(path: "docs/quickstart.md", operation: .edit, added: 7, removed: 7)]),
                .reply("Fixed 7 broken links: 5 pointed to renamed pages and 2 to the removed v1 API reference; they now point to the v2 pages."),
              ]),
    ]
}

private enum Step: Sendable {
    case user(String)
    case reply(String)
    /// A command without output is still running.
    case run(String, output: String? = nil, exit: Int64 = 0, ms: Int64 = 1_000)
    case read(String, excerpt: String)
    case files([ToolFileAction])
}

private struct Plan: Sendable {
    let id: String
    let agent: AgentKind
    let project: String
    let branch: String
    let title: String
    let status: SessionStatus
    let model: String
    let minutes: (start: Int64, end: Int64)
    let rate: (low: Double, high: Double)
    let context: Int64
    let steps: [Step]

    private var root: String { "/Users/demo/Projects/" + project }

    func records(source: Int64, now: Int64, seed: UInt64) -> [NormalizedRecord] {
        let key = SessionKey(agent: agent, nativeID: "showcase-" + id)
        let started = now - minutes.start * 60_000
        let finished = now - max(minutes.end * 60_000, 40_000)
        let gap = steps.count > 1 ? (finished - started - 60_000) / Int64(steps.count - 1) : 0
        var rows: [NormalizedRecord] = []
        var sequence: Int64 = 0
        var lastEvent = started
        func event(_ kind: EventKind, _ time: Int64, tool: String? = nil, text: String?, call: String? = nil,
                   action: ToolActionEvidence? = nil) {
            let meta = call.map { json([agent == .claudeCode ? "tool_use_id" : "call_id": $0]) }
            rows.append(.event(.init(session: key, sequence: sequence, timestamp: time, kind: kind, toolName: tool,
                                     text: text, metadataJSON: meta, dedupeKey: "showcase:\(id):\(sequence)",
                                     toolAction: action)))
            sequence += 1
            lastEvent = max(lastEvent, time)
        }
        for (index, step) in steps.enumerated() {
            let time = started + 60_000 + Int64(index) * gap
            let call = "\(agent == .claudeCode ? "toolu" : "call")_showcase_\(id)_\(index)"
            switch step {
            case .user(let text): event(.user, time, text: text)
            case .reply(let text): event(.assistant, time, text: text)
            case .run(let command, let output, let exit, let ms):
                let tool = agent == .claudeCode ? "Bash" : agent == .codex ? "exec_command" : "bash"
                let input = agent == .claudeCode ? command : json([agent == .codex ? "cmd" : "command": command])
                event(.toolCall, time, tool: tool, text: input, call: call, action: .init(command: command))
                if let output {
                    let completion = agent == .copilot ? ToolCommandCompletion(success: exit == 0)
                        : .init(exitCode: exit, durationMS: ms, success: exit == 0)
                    event(.toolResult, time + max(ms, 400), tool: tool, text: output, call: call,
                          action: .init(completion: completion))
                }
            case .read(let path, let excerpt):
                let tool = agent == .claudeCode ? "Read" : agent == .codex ? "exec_command" : "view"
                if agent == .codex {
                    event(.toolCall, time, tool: tool, text: json(["cmd": "sed -n '1,80p' " + path]), call: call,
                          action: .init(command: "sed -n '1,80p' " + path))
                } else {
                    let input = agent == .claudeCode ? root + "/" + path : json(["path": root + "/" + path])
                    event(.toolCall, time, tool: tool, text: input, call: call,
                          action: .init(files: [.init(path: root + "/" + path, operation: .read)]))
                }
                event(.toolResult, time + 400, tool: tool, text: excerpt, call: call)
            case .files(let changes):
                if agent == .codex {
                    let patch = ["*** Begin Patch"] + changes.map {
                        ($0.operation == .write ? "*** Add File: " : "*** Update File: ") + $0.path
                    } + ["*** End Patch"]
                    let summary = ["Success. Updated the following files:"] + changes.map {
                        ($0.operation == .write ? "A " : "M ") + $0.path
                    }
                    event(.toolCall, time, tool: "apply_patch", text: patch.joined(separator: "\n"), call: call,
                          action: .init(files: changes))
                    event(.toolResult, time + 600, tool: "apply_patch", text: summary.joined(separator: "\n"), call: call)
                } else {
                    for (offset, change) in changes.enumerated() {
                        let path = root + "/" + change.path
                        let file = ToolFileAction(path: path, operation: change.operation,
                                                  added: change.added, removed: change.removed)
                        let created = change.operation == .write
                        let tool = agent == .claudeCode ? (created ? "Write" : "Edit") : (created ? "create" : "edit")
                        let input = agent == .claudeCode ? path : json(["path": path])
                        let result = agent == .claudeCode
                            ? (created ? "File created successfully at: \(path)" : "The file \(path) has been updated.")
                            : (created ? "Created file \(path)" : "File \(path) updated with changes.")
                        let callID = "\(call)_\(offset)"
                        event(.toolCall, time + Int64(offset) * 2_000, tool: tool, text: input, call: callID,
                              action: .init(files: [file]))
                        event(.toolResult, time + Int64(offset) * 2_000 + 500, tool: tool, text: result, call: callID)
                    }
                }
            }
        }
        rows.insert(.session(.init(key: key, sourceID: source, environment: "Local", cwd: root, title: title,
                                   startedAt: started, lastEventAt: lastEvent, status: status, gitBranch: branch,
                                   model: model, contextWindow: agent == .codex ? 272_000 : 200_000,
                                   contextUsed: context, contextModel: model)), at: 0)
        rows += usage(key, now: now, seed: seed)
        return rows
    }

    /// One call-precision record per active minute, shaped as a ramp, a plateau and a tail.
    private func usage(_ key: SessionKey, now: Int64, seed: UInt64) -> [NormalizedRecord] {
        var random = SplitMix(state: seed)
        // A finished session has no usage after its last minute; a running one stops before launch.
        let span = max(1, minutes.start - minutes.end)
        return (0..<span).map { offset in
            let minute = minutes.start - offset
            let progress = (Double(offset) + 0.5) / Double(span)
            let shape = pow(sin(Double.pi * progress), 0.6) * (0.78 + 0.44 * random.unit())
            let total = 1_000 * (rate.low + (rate.high - rate.low) * min(1, shape))
            func part(_ share: Double) -> Int64 { Int64((total * share).rounded()) }
            let counts: TokenCounts = switch agent {
            case .codex: .init(inputFresh: part(0.13), cacheRead: part(0.83), output: part(0.04))
            case .copilot: .init(inputFresh: part(0.08), cacheRead: part(0.80), cacheWrite: part(0.08), output: part(0.04))
            default: .init(inputFresh: part(0.04), cacheRead: part(0.86), cacheWrite: part(0.07), output: part(0.03))
            }
            let time = now - minute * 60_000 + 10_000 + Int64(random.unit() * 40_000)
            return .tokens(.init(session: key, timestamp: time, model: model, counts: counts,
                                 dedupeKey: "showcase:\(id):usage:\(minute)"))
        }
    }

    private func json(_ object: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// Deterministic jitter; the same launch minute always draws the same curve.
private struct SplitMix {
    var state: UInt64

    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value >> 11) / Double(1 << 53)
    }
}
#endif
