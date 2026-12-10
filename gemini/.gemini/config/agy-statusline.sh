#!/usr/bin/env bash

metadata="$HOME/.gemini/antigravity-cli/cache/conversation_metadata.json"
[[ -r $metadata ]] || metadata=/dev/null

exec jq -r --rawfile metadata "$metadata" '
  def field($color):
    strings | select(length > 0) | gsub("[[:cntrl:]]+"; " ")
    | if $color and (env.NO_COLOR // "") == "" then "\u001b[\($color)m\(.)\u001b[0m" else . end;

  def fmt_reset:
    .reset_in_seconds | numbers | floor | select(. > 0)
    | (. / 86400 | floor) as $d
    | ((. % 86400) / 3600 | floor) as $h
    | ((. % 3600) / 60 | floor) as $m
    | if $d > 0 then "\($d)d\(if $h > 0 then "\($h)h" else "" end)"
      elif $h > 0 then "\($h)h\(if $m > 0 then "\($m)m" else "" end)"
      elif $m > 0 then "\($m)m"
      else "<1m" end;

  def remaining($prefix; $with_reset):
    select(. and (.disabled != true))
    | ((.remaining_fraction | numbers | "\(. * 100 | round)%") // .remaining_amount // empty) as $val
    | (if $with_reset then (fmt_reset // null) else null end) as $reset
    | (if $reset then "\($prefix) \($val) (\($reset))" else "\($prefix) \($val)" end)
    | field(35);

  (.model.display_name // .model.id // "") as $model
  | (.model.effort // "") as $effort
  | (.quota // {}) as $quota
  | (.conversation_id // .session_id // "") as $id
  | (if ($model | test("argon"; "i")) and ($quota["gemini-argon-wtu-weekly"] | . and (.disabled != true)) then "gemini-argon-wtu"
     elif ($model | test("gemini|orchestrator"; "i")) then "gemini"
     elif ($model | test("claude|gpt"; "i")) then "3p"
     else "" end) as $group
  | [
      (if $model != "" and $effort != "" and ($model | ascii_downcase | endswith("(\($effort | ascii_downcase))") | not)
       then "\($model) (\($effort))" else $model end | field(36)),
      ((.conversation_title | field(null)) // ($metadata | fromjson? | .conversations?[$id]?.summary?.Title | field(null))),
      ((.workspace.current_dir // .cwd) | strings
       | if . == env.HOME then "~" else split("/") | map(select(length > 0)) | last // "/" end | field(34)),
      ($quota["\($group)-5h"] | remaining("5h"; false)),
      ($quota["\($group)-weekly"] | remaining("7d"; true))
    ]
  | join(" · ")
'
