<!-- baseline version=0.3.0 sha256=36bfe70b8257f4cc02a362e6cc307a6936b379efb8c8dc6da74dc69d75774d86 -->
# Baseline

This repository follows the baseline. This file is replaced whole when the baseline is updated, so do not edit it. `baseline/baseline.yml` is the project's.

- **Steering.** ADRs in `baseline/adr/` and coding standards in `baseline/standards/` steer agent-written code. Read both before you generate code. This holds in every mode, whether or not the flow runs.
- **The mode.** `flow` in `baseline/baseline.yml` is `auto` or `explicit`. A missing `flow` means `auto`.
- **Starting the flow.** The engineer starts it with the `baseline-begin` skill, or with any request that names the baseline or the baseline framework as the way to do the work. In `auto` it also starts when the engineer describes new work and you have questions: a question is anything you would otherwise have to guess that would change what gets built. In `explicit` nothing else starts it, and no stage starts by itself. When it does not start, only steering applies. Naming one stage's skill runs only that stage.
- **The stages.** This list is the only place the order is written. `baseline-begin` runs it top to bottom and stops at each gate until the engineer explicitly accepts.
  1. **Brainstorm.** Skill `baseline-brainstorm`, in the main session, never a subagent. Questions one at a time, then the desired-state file. Gate: the engineer accepts the file. With no questions, say so in one line and skip this stage and its gate.
  2. **Implement.** Skill `baseline-begin`, in the main session, never a subagent. The decisions PR first, if the engineer said yes to any ADR or standard, then the code, then a report against the accepted file (against the request when there was no file). Gate: the engineer accepts the code.
  3. **Documentation.** Skill `baseline-documentation`, in a fresh session or subagent that does not see this conversation. No gate: the engineer reviews the documentation PRs.
- **ADRs and standards.** A standard captures coding taste: how code is written, always. An ADR captures an architectural decision, which may carry domain reasoning for one pathway. The engineer says "this is an ADR" or "make this a standard". You may suggest one too, during the questions or while coding: say so in the chat, and write it only after their yes, from the `TEMPLATE.md` in its folder, in the decisions PR.
- **The contract.** An accepted file in `baseline/desired-state/` is the contract for the work. Re-read it after a compaction.
- **Refactor.** Run the `baseline-refactor` skill only when the engineer asks.
- **The check.** CI runs `python3 baseline/check.py` through `.github/workflows/baseline.yml`. Run it yourself before a PR that touches `baseline/`. It renders Mermaid when `mmdc` is installed.
