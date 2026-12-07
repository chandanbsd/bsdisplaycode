---
name: baseline-brainstorm
description: Ask the engineer questions about new work one at a time, each with a diagram, then write the desired-state file they review and accept before any code. Use as the first stage of the baseline flow, when the engineer names this skill, and when a decision during coding deviates from the accepted file.
compatibility: Python 3.9+ (standard library only)
license: Apache-2.0
metadata:
  version: "0.4.0"
---

# baseline-brainstorm

Paths are relative to this skill's folder. Run the script with `python3`. Stay in the main session: this needs back and forth with the engineer, so never hand it to a subagent.

## When

- As the first stage of the flow, run by `baseline-begin`, or when the engineer names this skill. It never starts by itself.
- Later, when a decision during coding deviates from the accepted file (step 5).

## 1. List the questions

Send one short message: your questions, one line each, and a proposed name for the file. Run `python3 scripts/next_number.py <repo>` for the number, then name the topic in two to four words, for example `00012-order-refunds`. The engineer may rename it.

## 2. Ask one question at a time

- Lead with a diagram that fits the question. A diagram is a must. `references/diagram-guide.md` says which kind fits which question. Add a snippet or text only where it says more.
- A question about the design system (how the UI looks, sounds or moves, or what it is built on) is asked as the `baseline-design-system` skill says, so load it. A render of the options may then stand in for the diagram.
- Give the options, your recommendation first, and one reason.
- Stay on the question until the engineer says done. Follow-up questions about the same decision come before the next question.
- Keep notes of every decision as you go: the decision, why, and the options not taken. Write no file yet.
- When an answer is a coding preference or an architectural decision worth keeping, suggest it: "I would make this a standard" or "I would make this an ADR". `references/deciding-adrs-and-standards.md` tells them apart. The engineer may say so first. Only their yes puts it in Settles.
- Keep text short. The engineer reads the diagram first.

## 3. Write the desired-state file

When no question is left, write `baseline/desired-state/<number>-<name>.md` from `assets/desired-state-template.md`.

- **End state:** diagrams, then the expected result as a checklist.
- **Arrival decisions:** one per answer that shaped the work: the decision, why, and each option not taken with a line on why it lost. Do not paste the Q&A.
- **Settles:** the ADRs and standards the engineer said yes to and the design-system changes they decided, or `none`.
- Write for two readers: the engineer, who reviews it before any code, and the coding agent, which gets it as its single context. It must stand alone. Say what and why, never how.

Put it on its own branch and open a PR if the repo has a GitHub remote and `gh` works. Otherwise commit it on a branch and say so. Tell the engineer to read it. If they comment, edit the file and wait again. Do not start coding before they accept it.

## 4. After acceptance

This stage ends when the engineer accepts the file. When `baseline-begin` is running the flow, it carries on with the next stage in `baseline/baseline.md`. When the engineer named this skill directly, stop here.

## 5. A deviation during coding

A deviation is a decision that contradicts or changes something the file says. Where the file is silent, you decide.

- Ask the engineer with the same protocol: one question, with a diagram of before and after.
- Only after their explicit yes, amend the file in the desired-state PR: change the arrival decision or the end state, keep the old option under "Not taken" with the reason it changed, and say so in one line. Rebase the PRs above it.
- Never decide a deviation silently.
