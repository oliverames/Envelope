---
name: verify
description: Run targeted local verification for Envelope changes before committing.
---

# Verify Envelope

Run targeted checks for what changed before committing or handing off.

## Steps

1. Run the project checks:
   ```bash
   swift build
swift test
   ```
2. Exercise the changed path plus a malformed-input negative test.
3. Report the exact commands run, exit codes, and observed output.
