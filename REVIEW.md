# Review instructions

Failure in this repo means broken mail/envelope parsing or SwiftPM build/test regressions. Those are always Important.

- Every claim about behavior needs a file path and line number as evidence.
- If a bug is part of a pattern, name the pattern so every call site gets fixed.
- Check edge cases in MIME/header parsing and malformed input handling.
- Skip `.build/`, lockfiles, and anything `swift test` already checks.
- Style and naming are a Nit. Report five of those at most.
