---
name: agent-control
description: 在本机 tmux 中启动或恢复 Codex、Antigravity（agy），改线程名、给指定 pane 发消息或收发通知。
---

# Agent 命令速查

## tmux

| 操作                 | 命令                                                                                                                            |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| 列出 pane            | `tmux list-panes -a -F '#{session_name}:#{window_index}.#{pane_index} #{pane_id} #{pane_current_command} #{pane_current_path}'` |
| 获取 pane ID         | `tmux display-message -p -t "$target" '#{pane_id}'`                                                                             |
| 查看内容             | `tmux capture-pane -p -t "$pane" -S -30`                                                                                        |
| 新建窗口             | `tmux new-window -dP -F '#{pane_id}' -c "$project"`                                                                             |
| 左右分屏             | `tmux split-window -hdP -F '#{pane_id}' -t "$pane" -c "$project"`                                                               |
| 上下分屏             | `tmux split-window -vdP -F '#{pane_id}' -t "$pane" -c "$project"`                                                               |
| 发消息（单行或多行） | `sh "$ctl/scripts/send.sh" "$pane" "$key" < "$message_file"`                                                                    |
| 后台等通知           | `tmux wait-for "$channel"`                                                                                                      |
| 发通知               | `tmux wait-for -S "$channel"`                                                                                                   |

`target` 形如 `M:2.1`。固定使用返回的 `%数字` 作为 `pane`。`ctl` 为本技能目录。`send.sh` 从标准输入读取正文，省略按键时默认用 `Enter`。

## Agents

| 操作             | Codex                       | Antigravity                                              |
| ---------------- | --------------------------- | -------------------------------------------------------- |
| 启动             | `codex`                     | `agy --dangerously-skip-permissions`                     |
| 按线程名恢复     | `codex resume "$name"`      | 在客户端输入 `/resume`，按线程名搜索并选中               |
| 带共享目录启动   | `codex --add-dir "$shared"` | `agy --dangerously-skip-permissions --add-dir "$shared"` |
| 立即发送         | `Enter`                     | `M-m`（Alt+M）                                           |
| 排队（Queue）    | `Tab`                       | `Enter`                                                  |
| 改线程名         | `/rename 新名称`            | `/rename 新名称`                                         |
| 退出本轮自建会话 | `/exit`                     | `/exit`                                                  |

## 启动客户端

新建窗口或分屏时，可直接把程序和参数传给 tmux。按需选一条，使用返回的新 pane ID。

```sh
tmux new-window -dP -F '#{pane_id}' -c "$project" codex --add-dir "$shared"
tmux split-window -hdP -F '#{pane_id}' -t "$pane" -c "$project" agy --dangerously-skip-permissions --add-dir "$shared"
```

若本轮已新建空闲 zsh，先确认工作目录正确、输入框无残留，再选一条启动客户端。

```sh
tmux send-keys -t "$pane" -l 'codex' \; send-keys -t "$pane" Enter
tmux send-keys -t "$pane" -l 'agy --dangerously-skip-permissions' \; send-keys -t "$pane" Enter
```

## 发送与确认

发送前用 `capture-pane` 确认会话正确、输入框为空。遇到草稿、选择菜单或权限提示时暂停，保留原输入。普通消息按需立即发送或排队。

等目标客户端就绪后再用 `send.sh` 发送正文。多行消息须启用括号粘贴（bracketed paste）。拒发时先核对 pane，不要改用 `send-keys` 重投正文。

发送后用 `capture-pane` 确认消息已提交或入队。脚本成功只表示按键已送出。状态不明时先查会话和输入框，确认未送达才重发。

## 需要回报时

1. 每轮在同一 tmux 服务上选新频道，先在后台等通知并保留任务句柄。把填好频道名的 `tmux wait-for -S "$channel"` 命令写入消息，发送并确认送达。
2. 分段等待，长时间无回报时查看 pane。确认消息未送达、目标退出或 pane 消失后，若仍在等待，执行 `tmux wait-for -S "$channel"` 解除等待，回收后台任务并弃用该频道。
3. 解除等待本身不能证明对方已停笔或任务已完成。
