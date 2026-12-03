---
name: git-commit
description: Create local Git commits from staged or specified changes. Use when the user asks to commit changes, split commits, or invokes /commit.
---

# Git Commit

- **Scope**: Create one commit from all staged changes unless the user explicitly specifies a different scope or asks to split the changes.
- **Message**:
  - Read the staged diff, recent commit messages (subjects and bodies), and lint rules first; follow repository conventions, or default to English Conventional Commits (e.g., `feat(cli): add an option`).
  - Aim for a 72-character subject and 80-column body text.
  - Add a concise body when the commit spans multiple changes or needs context the subject cannot carry (motivation, impact, trade-offs, or key changes).
  - Never add AI attribution or agent `Co-authored-by` trailers.
- **Execute & Verify**: Commit with hooks enabled. Verify the result with `git show --stat` and `git status --short`, then report the short hash and subject.
