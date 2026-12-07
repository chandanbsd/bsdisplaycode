---
name: baseline-design-system
description: Create and update the design system of a project with a user-facing frontend, kept in baseline/design-system as the desired state of its UI (theme, colour palette, typography, shape, motion, voice and what the UI is built on, such as a component library). Use when the engineer names this skill, states or asks for a UI design decision (for example a new primary colour, a typeface, dark mode or adopting shadcn), or when a brainstorm raises a design-system question, whether the flow is auto or explicit. Not for choices that belong to one screen or feature, for how code is written or for system architecture.
license: Apache-2.0
metadata:
  version: "0.4.0"
---

# baseline-design-system

The design system is the desired state of a project's UI: how it looks, sounds and moves, the design philosophy behind that, and what it is built on. It lives in `baseline/design-system/`, and agents read it before they write UI code. This skill is the brainstorm for it: the engineer decides, you ask and write.

`assets/` and `references/` are this skill's folders. Every other path is in the project. Stay in the main session: this needs back and forth with the engineer, so never hand it to a subagent.

## When

- The engineer names this skill, or states or asks for a UI design decision. This holds in both flow modes.
- A brainstorm raises a question about the design system.
- An accepted desired-state file lists design-system changes under Settles and it is time to write them.

## 1. Look first

- **A frontend?** The project needs a user-facing UI, or the work at hand is about to add one. If neither, say so in one line and write nothing.
- **The baseline?** If `baseline/baseline.md` is missing or does not mention the design system, say that agents will not be told to read it until `baseline-init` has set up or updated the repository, and offer that.
- **A design system?** If there is one, read it. If there is none and the project already has a UI, read what sets its look: theme files and tokens, the component library, design documents. Start from that and have the engineer confirm each part, change it or leave it unsaid. Do not edit or delete documents outside `baseline/`. Name the ones the new design system supersedes.

## 2. Is it the design system's?

| A choice about | Belongs in |
|---|---|
| How the UI looks, sounds or moves, or what it is built on: palette, type, dark mode, voice, motion, shadcn, Tailwind | The design system |
| How code is written, always: "tokens only, never literal colours" | A standard |
| Architecture that holds under any look: Angular or React, server rendering, hosting | An ADR |
| One screen or feature: a radio list rather than a dropdown | That feature's desired state, or a standard if it is always so |

Each choice has one home, and this skill writes only the design system. Suggest an ADR or a standard as `baseline/baseline.md` says. If an existing one states a design choice, say that the choice would have two homes and let the engineer decide.

## 3. Ask

- Send one short message first: your questions, one line each.
- Then one question at a time: something to look at, the options with your recommendation first, and one reason. Stay on it until the engineer says done.
- A visual question comes with a render of the options: read `references/showing-options.md`. Any other comes with a diagram or a snippet.
- A decision the engineer states in full needs no question. Ask only what it leaves open, such as a contrast failure or the dark variant.
- Write only what the engineer decided. What they leave unsaid is the code's.

## 4. The level

For a new design system, or a frontend's own file, recommend a level and let the engineer choose.

| Level | What it holds | Recommend it when |
|---|---|---|
| `guidelines` | The README | A component library or a few rules carry the look |
| `renders` | The README, and `renders/` beside it with HTML pages or screenshots of the design | The look is the project's own and must be seen to be followed |
| `storybook` | The README, which names a living component catalogue in the frontend's code and how to open it | The project has many components of its own, or a catalogue already |

A catalogue is a Storybook or the project's own, such as a `/design` page. A `storybook` design may keep renders too.

## 5. What to write

```text
baseline/design-system/
├── README.md        the design system, with its level: line
├── renders/         for level renders
└── admin/           only for a frontend that differs
    ├── README.md    only what differs, with its own level: line
    └── renders/
```

- Start from `assets/design-system-template.md`. One line of content can be enough: "Use shadcn/ui with its default theme."
- Areas to suggest, none required: foundation, principles, colour, type, shape, motion, voice, accessibility.
- Where the engineer chose exact values, state them: hex codes, typeface names, sizes.
- A frontend that differs gets its own folder. Its README says which code it covers, and the root README links to it.
- Only the final design. Edit, rewrite or delete in place, renders included. Git is the history: no options passed over and no change log.
- A catalogue stays with the app code. If it does not exist yet, name what it will be: building it is normal work.

## 6. When it takes effect

| Where you are | What to do |
|---|---|
| Inside a brainstorm | Write no file yet. Each answer is an arrival decision with its exact values, and each change is listed under Settles. After the engineer accepts the desired state, write it in the decisions PR. |
| A direct decision, outside a flow | Write it on its own branch and open a PR, as the repository's conventions allow. |
| A decision while code is being written | Write it into that stack. If it contradicts the accepted desired-state file it is a deviation: show before and after, and after an explicit yes amend that file too. |

A change takes effect when the engineer accepts it. Run `python3 baseline/check.py` before you ask for that. Then say what you wrote, which documents it supersedes and where the code does not match yet.

Never write app code. Making the code match is normal work, after the change is accepted.
