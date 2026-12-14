---
name: dispatch-work
description: 将已明确的任务派发给本机指定 tmux pane 内的 Agent，通过 tmux 完成信号触发独立验收与返工。只发普通消息时可直接用 scripts/send.sh，发完即止。
disable-model-invocation: true
---

# 派发并验收单轮任务

按调用方给出的任务与验收目标执行。任务拆解与规划由调用方负责。

派发、返工与反馈优先传递已核实的事实与可复核依据。未验证的推断必须标为“待验证”。保留目标、约束、设计决策及简要依据，省略无助于执行或验收的分析。

## 基础命令

`$skill_dir` 为本技能目录，`$target` 格式为 `<session>:<window>.<pane>` 或 `%<pane_id>`。`$channel` 为本轮唯一频道名，例如 `dispatch-<pane_id>-<id>`。双方使用同一 tmux 服务端。

- 解析 pane ID `tmux display-message -p -t "$target" '#{pane_id}'`
- 抓屏 `tmux capture-pane -p -t "$target" -S -100`
- 派发方在后台等信号 `tmux wait-for "$channel"`
- 工作方完成或遇阻中断时发信号 `tmux wait-for -S "$channel"`

## 派发

1. 解析 pane ID 并固定为 `$target`。运行 `tmux capture-pane` 确认目标空闲且输入框无残留，记录产物初始状态。
2. 先在后台启动 `tmux wait-for "$channel"` 并记下任务句柄。监听就绪后，将任务正文与末尾的完成信号指令一并通过 `scripts/send.sh` 发送。`$message` 写清要求、目标文件、约束与验收标准，并纳入上述反馈要求。

   ```bash
   printf '%s\n\n完成或遇阻中断时，必须执行以下命令通知派发方。\ntmux wait-for -S "%s"\n' "$message" "$channel" |
     bash "$skill_dir/scripts/send.sh" "$target"
   ```

3. 发送后再次运行 `tmux capture-pane` 确认正文已提交且输入框无滞留。提交状态不明时先复查，避免重复派发。

## 等待与验收

- 结束当前 turn，等待后台 `tmux wait-for` 收到信号退出后由宿主自动唤醒；信号已到则直接检查。禁止使用 Agent Hook、周期轮询或 shell `sleep`。
- 唤醒后运行 `tmux capture-pane` 核对状态。信号早于空闲态时可用一次性提醒复查。确认工作方完成并回到空闲输入态后，亲自读取落盘产物，运行对应测试或校验。代码改动用 `git status` 和 `git diff` 对照初始状态，以实测结果逐项验收。
- 验收未通过时，写明文件位置、实测现象与期望结果。用新的 `$channel` 先启动后台等待，再向同一 pane 派发返工指令。

## 阻塞与收尾

- 派发前目标持续忙碌、同一问题返工满 3 轮无进展、需要交互授权、安全拒答、pane 消失、Agent 退出、环境受限、宿主无法自动唤醒或需用户决策时，按阻塞收尾。
- 验收通过或阻塞收尾前，按任务句柄检查并清理全部后台 `tmux wait-for` 任务。仅在验收通过或阻塞时汇报，说明改动与验收结果或阻塞原因。
