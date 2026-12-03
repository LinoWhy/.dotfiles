#!/usr/bin/env bash
set -euo pipefail

SKILLS=(
  "vercel-labs/skills find-skills"

  "plannotator/effective-html html"
  "lewislulu/html-ppt-skill html-ppt"
  "anthropics/skills frontend-design"
  "nicobailon/visual-explainer visual-explainer"

  "mattpocock/skills grilling"
  "mattpocock/skills handoff"
  "mattpocock/skills teach"
  "mattpocock/skills retro"
  "mattpocock/skills writing-for-agents"
  "mattpocock/skills research"
  "mattpocock/skills diagnosing-bugs"
  "mattpocock/skills code-review"
)

for entry in "${SKILLS[@]}"; do
  read -r source skill <<<"$entry"
  npx --yes skills@latest add "$source" --skill "$skill" --yes --global
done

npx --yes @larksuite/cli@latest install
