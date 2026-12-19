# Claude Code、Codex 与 Antigravity CLI 配置

## Claude Code

在 `settings.json` 中添加以下 hooks，用终端响铃提示通知：

```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "",
        "hooks": [
          {
            "type": "command",
            "command": "printf '\\a'"
          }
        ]
      }
    ]
  }
}
```

## Codex

用 Stow 安装 `codex` 后，注册显示每周剩余额度和重置倒计时的本地状态栏。

```sh
codex mcp add codex-statusline -- python3 -u "$HOME/.codex/statusline.py"
```

在 `~/.codex/config.toml` 中用 `status_line_provider` 选中该服务。用 `terminal_title` 把线程标题传给 tmux，供 WezTerm 侧边栏读取。

```toml
[tui]
notifications = false
notification_method = "osc9"
status_line = ["model-with-reasoning", "thread-title", "current-dir", "five-hour-limit", "weekly-limit"]
status_line_use_colors = true
status_line_provider = { server = "codex-statusline", tool = "statusline" }
terminal_title = ["thread-title"]
screen_reader_detection_done = true
theme = "catppuccin-macchiato"
alternate_screen = "never"
```

## Antigravity CLI

在 `~/.gemini/antigravity-cli/settings.json` 中用 `jq` 把会话标题传给 tmux。

```json
{
  "altScreenMode": "never",
  "notifications": false,
  "title": {
    "type": "command",
    "command": "jq -r '.conversation_title // \"Untitled\"'"
  }
}
```

用 Stow 安装 `gemini` 后，在 `agy` 中启用状态栏。

```text
/statusline ~/.gemini/config/agy-statusline.sh
```

## NotebookLM

用 `uv` 安装 `nlm` 和 MCP 服务器，登录 Google 账号后选择要接入的 AI 工具。

```sh
uv tool install notebooklm-mcp-cli
nlm login
nlm setup
```
