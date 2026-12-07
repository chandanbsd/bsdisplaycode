---
name: baseline-begin
description: Start the baseline flow for a piece of work and carry it through its stages in order, stopping at each gate until the engineer explicitly accepts. Use when the engineer runs baseline-begin or asks to use the baseline or the baseline framework for the work, in any wording, and when the flow is auto in baseline/baseline.yml and the engineer requests new work and you have questions.
license: Apache-2.0
metadata:
  version: "0.4.0"
---

# baseline-begin

Stay in the main session: the stages need back and forth with the engineer, so never hand them to a subagent. The one exception is documentation, which runs in a fresh session or subagent.

## Before the first stage

1. Read `baseline/baseline.md`. Its list of stages is the only place the order is written. This skill carries the mechanics around the stages and never a second copy of the order.
2. Read `flow` in `baseline/baseline.yml` (a missing `flow` means `auto`). If it is `explicit` and the engineer neither ran this skill nor asked for the baseline in their request, you started the flow by mistake. Say so in one line and follow the standing instructions in `baseline/baseline.md` without running a stage.
3. Read `baseline/adr/`, `baseline/standards/` and, if the work touches the UI, `baseline/design-system/`.

## Run the list

For each stage of the list in `baseline/baseline.md`, in order:

- Run the stage's skill. The implement stage is this skill's own: follow the section below.
- At its gate, stop. Say what the engineer should read and wait for an explicit accept. If they comment, change the work and wait again. Never start the next stage before the accept.
- Start documentation in a fresh session or subagent, never inline. It must not see this conversation, so give it nothing but the instruction to run the `baseline-documentation` skill.
- A stage the list names that this skill does not describe is run by its own skill. Nothing here changes when a stage is added.

## The implement stage

1. **The decisions PR.** Write each ADR and standard the engineer said yes to (the desired-state file lists them under Settles) yourself, in this session, from the `TEMPLATE.md` in `baseline/adr/` or `baseline/standards/`. Write the design-system changes listed there with the `baseline-design-system` skill. Put all of it in the next PR above the desired-state PR. The engineer reviews it. Write none the engineer has not said yes to.
2. **The code,** in this same session, not in a subagent. Start from this brief, with the path of the accepted file:

```text
The engineer accepted baseline/desired-state/00012-order-refunds.md.
It is the intended result: implement it, following the ADRs and standards it lists, and the design system for UI code.
If something in it is unclear or wrong, ask the engineer. Do not guess.
If the engineer decides something that differs from the file, get their explicit confirmation, then amend the file: change the arrival decision, keep the old option under "Not taken", and say so in one line.
When the code is done, report against the file: what was built, what differs, why, and the amendments made.
Ask the engineer to accept the code. Run the next stage only after they do.
After any compaction, re-read the file.
```

How the code is stacked is yours to decide: when to open PRs, how to cut slices. The ADRs, the standards and the design system are context, and the code must meet them.

When there is no desired-state file because you had no questions, the request is the contract. Build it, and report against the request.

## A deviation during coding

A decision that contradicts or changes something the file says is a deviation. Where the file is silent, you decide. For a deviation, follow the deviation protocol of `baseline-brainstorm`: one question with a diagram of before and after, the engineer's explicit yes, then amend the file. Never decide a deviation silently.

## When the code is done

Report against the file: what was built, what differs, why, and the amendments. Ask the engineer to accept the code, then run the next stage of the list only after they do.

A later decision or repeatable rule is suggested in the chat, or the engineer says "this is an ADR" or "make this a standard". After their yes it goes into the decisions PR. A later design decision goes through the `baseline-design-system` skill into the same stack.
