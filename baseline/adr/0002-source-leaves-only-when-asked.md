# Source code leaves the iPad only when the person asks

## Decision
The app sends source code off the iPad only when the person asks a question about it and has agreed to who receives it. This holds for every feature that could carry code, file names or conversations about code, including crash reports, diagnostics and syncing.

## Why
People read private and work repositories in the app, and code that has been sent cannot be taken back. Reading and navigation are analysed on the iPad, so nothing else needs to send it.
