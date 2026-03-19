---
name: fixing-renovate-prs
description: Reads open Renovate dependency-update PRs from Azure DevOps (or GitHub), parses embedded release notes to understand breaking changes, diagnoses build failures by severity, applies targeted code fixes, and iterates until the build passes. Invoke when a Renovate PR is failing and automated remediation is needed. Stops and posts a detailed PR comment if a fix cannot be determined automatically.
allowed-tools: Bash, Read, Write, Edit, Grep, Glob, TodoWrite
---

# Fixing Renovate PRs

Automates the fix loop for failing Renovate dependency-update PRs: read → understand → fix → verify → repeat.

## Progress checklist

Copy this into your response and check off each phase as you complete it:

```
Progress:
- [ ] Phase 0: Gather context (Inversion)
- [ ] Phase 1: Connect to provider (Tool Wrapper)
- [ ] Phase 2: Read PR + parse release notes (Tool Wrapper)
- [ ] Phase 3: Analyze build failures (Reviewer)
- [ ] Phase 4: Generate fix strategy (Generator)
- [ ] Phase 5: Fix loop — apply, commit, push, verify (Pipeline)
```

---

## Phase 0 — Gather context

**DO NOT proceed until all four items are confirmed.**

1. **PR ID** — provided by user, OR run:
   ```bash
   bash .claude/skills/fixing-renovate-prs/scripts/providers/<provider>.sh list_renovate_prs
   ```
2. **Provider** — run auto-detection:
   ```bash
   bash .claude/skills/fixing-renovate-prs/scripts/detect-provider.sh
   ```
3. **Credentials** — verify required env vars are present (see [provider-interface.md](references/provider-interface.md))
4. **Max iterations** — default: `5`. Ask user if they want a different limit.

If any item is missing, ask the user before continuing.

---

## Phase 1 — Provider setup

Run detection and confirm connectivity:

```bash
bash .claude/skills/fixing-renovate-prs/scripts/detect-provider.sh
```

Expected output: `PROVIDER=azure-devops ORG=<org> PROJECT=<project>` (or `PROVIDER=github REPO=<owner/repo>`).

Source the appropriate provider script for the rest of the session:

```bash
# Azure DevOps
source .claude/skills/fixing-renovate-prs/scripts/providers/azure-devops.sh

# GitHub
source .claude/skills/fixing-renovate-prs/scripts/providers/github.sh
```

Test connectivity:

```bash
list_renovate_prs
```

For full provider API reference and credential setup: [provider-interface.md](references/provider-interface.md)

---

## Phase 2 — Read PR and release notes

Fetch PR details:

```bash
get_pr <PR_ID>
```

Save the `body` field to a temp file, then parse it:

```bash
get_pr <PR_ID> | jq -r '.body' > /tmp/renovate-pr-body.txt
bash .claude/skills/fixing-renovate-prs/scripts/parse-release-notes.sh /tmp/renovate-pr-body.txt
```

Output is structured JSON with: `packages`, `version_changes`, `breaking_changes`, `migration_urls`.

Also capture the PR branch name:

```bash
get_pr_branch <PR_ID>
# Checkout to inspect the code
git fetch origin
git checkout <branch>
```

For Renovate PR body patterns: [renovate-patterns.md](references/renovate-patterns.md)

---

## Phase 3 — Analyze build failures (Reviewer)

Get the latest build ID and fetch logs:

```bash
get_build_status <PR_ID>          # → {status, build_id, url}
get_build_logs <BUILD_ID> > /tmp/build.log
bash .claude/skills/fixing-renovate-prs/scripts/analyze-build-failure.sh /tmp/build.log
```

The script outputs a severity-categorized report:

```
CRITICAL: <build won't start — config/dependency errors>
HIGH:     <type errors, compilation failures>
MEDIUM:   <test failures>
LOW:      <lint warnings>
```

**Do not attempt fixes until the full report is printed.**

If the build is still running (`status: running`), poll every 30s until it completes (max 10 min).

---

## Phase 4 — Fix strategy (Generator)

Using the Phase 2 release notes JSON + Phase 3 severity report as inputs:

1. Read [fix-strategies.md](references/fix-strategies.md) to map each failure to a known strategy
2. Order fixes: CRITICAL → HIGH → MEDIUM → LOW
3. Output an explicit fix plan:
   ```
   Fix 1: <file path> — <what to change and why> [Strategy: <name>]
   Fix 2: <file path> — <what to change and why> [Strategy: <name>]
   ...
   ```

If **any failure maps to Strategy 7 (Unknown)**, do not attempt fixes. Jump directly to the dead-end handler in Phase 5.

---

## Phase 5 — Fix loop

### Normal path (known strategies)

Repeat up to `MAX_ITERATIONS`:

1. Apply the next batch of fixes using Edit/Write tools
2. Commit:
   ```bash
   git add -p   # stage only changed files explicitly
   git commit -m "fix: address breaking changes in <package> <old-version> → <new-version>"
   ```
3. Push:
   ```bash
   git push origin <branch>
   ```
4. Wait for build (poll `get_build_status <PR_ID>` every 30s, timeout 10 min)
5. **Build passed** → report success. Post a summary comment on the PR. Done.
6. **Build still failing** → re-run Phase 3 on new logs, update fix strategy, increment iteration counter, loop.

### Dead-end handler

Triggered when:
- A failure maps to **Strategy 7 (Unknown)**
- `MAX_ITERATIONS` is reached without a passing build

**Action: STOP and post a PR comment** via the provider script:

```bash
post_pr_comment <PR_ID> "<comment>"
```

Comment must include:
- Summary of what changed (packages + versions)
- What was analyzed (failure categories found)
- What was tried (fixes applied, commits made)
- What remains unresolved (specific errors)
- Recommended next steps for a human

Do not make further commits after posting the dead-end comment.
