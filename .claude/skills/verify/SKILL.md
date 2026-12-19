---
name: verify
description: Run targeted local verification for Envelope changes. Use before committing, when asked to verify or check a change, or before handoff in Envelope (Swift package that reads Mail.app's Envelope Index and .emlx files).
---

# Verify Envelope

Run only the checks that cover what changed, then report them. The tests build synthetic stores and messages, so they never open the live Mail folder.

## Steps

`scripts/check.sh` is the pre-PR gate: it runs every fast check (on Linux too) and the cloud Stop hook runs it before a session ends.

1. Build and run the tests for the changed area, wrapped in `apple-development:apple-dev`'s `build-slots/scripts/slot-run.sh`:
   ```bash
   SLOT=~/Developer/Projects/personal-plugins/plugins/apple-development/skills/apple-dev/build-slots/scripts/slot-run.sh
   "$SLOT" Envelope swift build
   "$SLOT" Envelope swift test --filter EnvelopeTests.<TestCase>
   ```
   Run the full `swift test` when a change crosses the Mail, Emlx, and MIME areas.
2. Exercise the changed path plus a malformed-input negative test. For MIME or `.emlx` parsing changes, also run `python3 Tools/fuzz.py` with its default count.
3. Report the exact commands, exit codes, and observed output.
