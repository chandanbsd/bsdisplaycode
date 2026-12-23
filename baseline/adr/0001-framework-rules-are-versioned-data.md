# Framework rules are versioned, data-only relationship descriptions

## Decision
Framework conventions are described by rule packs that contain only data. A pack cannot run scripts, load executable plugins, reach the network or read files outside the open project. Each pack declares a schema version, new relationship kinds are added by raising that version, and packs written for an older version keep loading and behaving as before.

## Why
Built-in packs, community packs and a reader's private packs all run through one engine, so framework support can grow without an app release and without extending trust to imported rules. Packs outlive app releases, so the schema is a contract that has to stay compatible.
