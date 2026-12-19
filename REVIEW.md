# Review instructions

Failure in this repo means a write to, lock on, or long-held read of Mail.app's live `Envelope Index`, broken MIME, header, or `.emlx` parsing, or SwiftPM build and test regressions. Those are always Important.

- Every claim about behavior needs a file path and line number as evidence.
- If a bug is part of a pattern, name the pattern so every call site gets fixed.
- The index is Mail's live database. Connections must stay read-only and yield to Mail at once (`Sources/Envelope/Mail/Database.swift:107-113`: `SQLITE_OPEN_READONLY`, busy timeout 0). Flag any write, pragma that changes state, transaction held across calls, or retry loop that could block Mail.
- When a query reads a column, check it handles older schemas by throwing `unsupportedSchema` rather than crashing.
- Check edge cases in MIME and header parsing and malformed input handling.
- Skip `.build/`, lockfiles, and anything `swift test` already checks.
- Style and naming are a Nit. Report five of those at most.
