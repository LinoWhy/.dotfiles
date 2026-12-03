---
name: coding-guardrails
description: Behavioral guidelines for writing, reviewing, or refactoring code. Keep changes minimal and surgical, proceed on reversible ambiguity, and verify through real entry points.
---

## 1. Think Before Coding

**State assumptions clearly. Proceed on reversible ambiguity.**

- On routine, reversible ambiguities, state your assumptions and proceed.
- Ask only when ambiguity affects scope, behavior semantics, or carries material side effects.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

## 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.

## 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- Mention unrelated dead code if noticed, but don't delete pre-existing dead code unless asked.
- Remove imports/variables/functions that YOUR changes made unused.

## 4. Verify Real Entry Points

**Verify observable behavior through the actual entry point.**

- Validate results through the commands, interfaces, or user-facing entry points actually exercised.
- Confirm the user-observable behavior, not only isolated checks or compilation.
