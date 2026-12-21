# Agent Dashboard

[English](README.en.md) · [下载](https://github.com/cchen7/local-agent-dashboard/releases/latest) · [更新记录](CHANGELOG.md)

把 Claude Code、Codex（命令行和桌面应用）和 GitHub Copilot CLI 的本地会话收进一个 Mac 应用。用中文或英文搜到上周讨论过的那个报错，按项目回顾最近的进展，看清每个助手用了多少 Token、大约花了多少钱。

<img src="docs/screenshots/search-zh-Hans.png" alt="搜索会话，结果定位到命中的消息">

## 功能

- **搜索全部会话**：中英文全文搜索，结果直接定位到原始消息，`⌘G` 在命中之间切换。可以用 `agent:codex in:7d "migration"` 这样的条件缩小范围，常用查询能存成智能分组。
- **按项目回顾**：按工作目录汇总会话、主题和最近进展。
- **Token 用量和费用**：从最近 1 小时到全部历史，查看各助手的用量和吞吐。合计包含缓存读写，费用按公开 API 价格估算。菜单栏里也能搜索会话、查看今日用量。
- **灵动岛**：屏幕顶部显示正在运行的会话和「已完成」等状态，点一下打开会话。在设置里为 Claude Code、Codex CLI 和 Copilot CLI 安装钩子后，还能即时更新、跳到会话所在的终端；Claude Code 和 Copilot CLI 还会显示「需要处理」。
- **只在本机运行**：不联网，不调用任何模型。只读取会话记录，从不改动；只有你在设置里确认钩子操作或运行 `adb-hooks` 时，才会改动这些助手的钩子配置；卸载时如果该文件之后没有变化，会原样恢复。界面默认遮盖常见的密钥和令牌。

<p>
  <img src="docs/screenshots/usage-zh-Hans.png" width="49%" alt="Token 用量">
  <img src="docs/screenshots/projects-zh-Hans.png" width="49%" alt="项目">
</p>

## 安装

需要 Apple silicon 芯片和 macOS 27 或更高版本。界面支持简体中文和英文。

1. 从 [Releases](https://github.com/cchen7/local-agent-dashboard/releases/latest) 下载 DMG，把 AgentDashboard 拖进「应用程序」。应用已通过 Apple 公证。
2. 首次启动时选择要索引的助手，点「开始索引」。会话存放在其他位置的话，到「设置 → 数据源」添加目录。
3. 可选：在「设置 → 灵动岛」里为命令行助手安装钩子。以后移动应用的位置后，在那里点「修复」。

[MITNC-1.0](LICENSE) · [第三方组件沿用各自的许可证](App/Resources/THIRD-PARTY-NOTICES.txt) · [开发说明](AGENTS.md)
