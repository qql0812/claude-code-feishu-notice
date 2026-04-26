# Claude Feishu Notifier

一个给 `Claude Code` 用的飞书通知助手。

它会在 Claude 每轮结束时，通过飞书自定义机器人发一条消息。当前仓库只保留稳定的 Windows 全局方案，不包含项目级 Hook 配置。

支持两个事件：

- `Stop`：本轮正常结束时通知
- `StopFailure`：本轮因为 API 错误结束时通知

## 特性

- 全局生效：安装到 `~/.claude/settings.json` 后，所有项目都可用
- 不污染仓库：`webhook` 和 `secret` 存在用户本地 `~/.claude/notify-feishu.local.json`
- 支持飞书签名校验
- 默认只发送基础元数据，不发送 Claude 文本摘要

## 仓库结构

- `.claude/hooks/notify-feishu.ps1`：飞书通知脚本
- `.claude/notify-feishu.local.example.json`：本地配置模板
- `install-global.ps1`：全局安装脚本

## 环境要求

- Windows PowerShell 5.1+
- 已安装并可正常使用 `Claude Code`
- 已创建飞书自定义机器人，并拿到 `webhook`

## 安装

在 PowerShell 中执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-global.ps1 -Webhook "https://open.feishu.cn/open-apis/bot/v2/hook/your-token"
```

如果飞书机器人开启了签名校验，再加上 `-Secret`：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-global.ps1 -Webhook "https://open.feishu.cn/open-apis/bot/v2/hook/your-token" -Secret "your-secret"
```

安装脚本会：

- 复制脚本到 `C:\Users\<User>\.claude\hooks\notify-feishu.ps1`
- 合并 `C:\Users\<User>\.claude\settings.json`
- 写入 `C:\Users\<User>\.claude\notify-feishu.local.json`
- 备份已有的全局 `settings.json`

## 飞书消息内容

正常结束时：

```text
[Claude Notice] Turn completed
Project: <project-name>
Directory: <cwd>
Time: <timestamp>
Session: <session-id>
Permission mode: <mode>
```

失败结束时会额外带上：

```text
Error type: <error>
Error details: <details>
```

## 本地配置

`~/.claude/notify-feishu.local.json` 示例：

```json
{
  "webhook": "https://open.feishu.cn/open-apis/bot/v2/hook/your-token",
  "secret": ""
}
```

也支持环境变量：

- `FEISHU_BOT_WEBHOOK`
- `FEISHU_BOT_SECRET`

环境变量优先级高于本地配置文件。

## 验证

先准备一个测试文件，例如 `hook-payload.json`：

```json
{
  "session_id": "demo-session",
  "cwd": "D:/demo/project",
  "permission_mode": "default",
  "hook_event_name": "Stop",
  "stop_hook_active": false
}
```

然后执行 dry-run：

```powershell
powershell -ExecutionPolicy Bypass -File .\.claude\hooks\notify-feishu.ps1 -InputPath .\hook-payload.json -DryRun
```

如果要真实发送，把 `-DryRun` 去掉，并确保已经配置好 `webhook`。

## 卸载

删除全局 Hook：

1. 从 `~/.claude/settings.json` 里移除 `notify-feishu.ps1` 对应的 `Stop` / `StopFailure` Hook
2. 删除以下文件：

```text
~/.claude/hooks/notify-feishu.ps1
~/.claude/notify-feishu.local.json
~/.claude/notify-feishu.local.example.json
```

## 说明

当前实现刻意不发送 Claude 的回复摘要，主要是为了避免 Windows PowerShell Hook 链路里中文编码带来的噪音和误报。对“任务完成提醒”这个目标来说，保留项目、目录、时间、会话和权限模式已经够用。
