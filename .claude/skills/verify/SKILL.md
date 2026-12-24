---
name: verify
description: Verify Envelope changes with the tests on GitHub's macOS runners. Use before committing, when asked to verify or check a change, or before handoff in Envelope (Swift package that reads Mail.app's Envelope Index and .emlx files).
---

# Verify Envelope

The tests build synthetic stores and messages, so they never open a live Mail folder.

Tests and builds run on GitHub's macOS runners, not on Oliver's Macs. Don't run `swift test`, `xcodebuild test`, `make test` or the check script on a local Mac.

## Steps

1. Commit on a branch, push it and open a pull request. `ci.yml` runs the checks on macOS 27 with the newest Xcode GitHub offers:
   ```bash
   gh pr create --repo oliverames/Envelope --fill
   gh pr checks --repo oliverames/Envelope --watch
   ```
   For a branch without a pull request, use `gh workflow run ci.yml --repo oliverames/Envelope --ref <branch>`.
2. When a check fails, read it with `gh run view <run-id> --repo oliverames/Envelope --log-failed`, fix it and push again.
3. Add a malformed-input negative test for the changed path. The workflow also runs the MIME fuzzer.
4. Report the run link, its result and the test counts.
