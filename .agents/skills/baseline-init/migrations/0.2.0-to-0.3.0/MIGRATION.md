# Migration 0.2.0 to 0.3.0: the flow mode

Version 0.3.0 adds `flow` to `baseline/baseline.yml`. It is `auto` or `explicit`, and a missing `flow` means `auto`. The mode says how the flow starts: `auto` also starts it when the engineer describes new work and you have questions, `explicit` starts it only when the engineer runs `baseline-begin` or asks for the baseline. ADRs and standards steer the code in both.

Before you run `apply`, put this one decision to the engineer, the recommendation first:

> Should the flow start only when you ask (`explicit`), or also start by itself when you describe new work and I have questions (`auto`)? I recommend `auto`: it keeps how the baseline behaves today.

- **`auto`:** nothing to do. `migrate.py` adds `flow: auto`.
- **`explicit`:** add the line `flow: explicit` to `baseline/baseline.yml` yourself, then run `apply`. `migrate.py` never overwrites a `flow` that is already set.

Then run `apply` and `plan` again. When no migration is pending, `finish` replaces `baseline/baseline.md` with the text that holds the flow.
