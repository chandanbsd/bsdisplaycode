# Confirm why Swift and C-family indexing uses token-driven lexers
kind: inferred-reason
about: baseline/docs/course/09-navigate-swift-and-apple-code.md

The [Swift and Apple walkthrough](../docs/course/09-navigate-swift-and-apple-code.md#alternatives-and-why-this-one) infers that zero-dependency token lexers and pure-data parsers were chosen instead of SourceKit or libclang to keep the iPad bundle self-contained, fast offline, and free of Apple SDK redistribution. Confirm the reason or supply the original rationale.
