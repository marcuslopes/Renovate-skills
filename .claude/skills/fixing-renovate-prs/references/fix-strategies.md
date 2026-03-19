# Fix Strategies

Maps build-failure categories (from `analyze-build-failure.sh`) to concrete remediation patterns.

Use the failure **severity + error text** to select a strategy. Apply fixes in priority order: CRITICAL → HIGH → MEDIUM → LOW.

If no strategy matches, use **Strategy 7 (Unknown)** — do not guess; stop and post a PR comment.

---

## Strategy 1 — Update Import Path

**Triggers:**
- `HIGH: has no exported member`
- `HIGH: is not exported from`
- `HIGH: The requested module '...' does not provide an export`
- `HIGH: named export '...' not found`
- `HIGH: does not export '...'`

**Cause:** Package reorganized its exports in the new version (named export moved, removed, or renamed).

**Action:**
1. Check the release notes for "renamed", "moved", or "removed" entries.
2. Find all files importing the missing export: `grep -r "import.*<symbol>" src/`
3. Update the import path or symbol name to the new location.
4. If the export was removed entirely, check if a replacement API exists in the migration guide.

**Example:**
```diff
- import { createStore } from 'redux'
+ import { legacy_createStore as createStore } from 'redux'
```

---

## Strategy 2 — Update API Call Signature

**Triggers:**
- `HIGH: TS2554` (wrong number of arguments)
- `HIGH: TS2345` (argument type mismatch)
- `HIGH: TS2339` (property does not exist on type)
- `HIGH: TS2769` (no overload matches this call)
- A release note line like "parameter X removed" or "signature changed"

**Cause:** A function's signature changed — new required parameter, parameter removed, or type narrowed.

**Action:**
1. Read the release notes for the specific function mentioned in the error.
2. Search for all call sites: `grep -rn "<function_name>(" src/`
3. Update each call site to match the new signature.
4. If a parameter was removed, delete it from the call.
5. If a parameter became required, add a sensible default or propagate it from the caller.

**Example:**
```diff
- router.navigate(['/home'], { replaceUrl: true, skipLocationChange: false })
+ router.navigate(['/home'], { replaceUrl: true })
```

---

## Strategy 3 — Add Required Peer Dependency

**Triggers:**
- `CRITICAL: peer dep missing`
- `CRITICAL: ERESOLVE unable to resolve`
- `CRITICAL: unresolved peer`
- `CRITICAL: Could not resolve dependency`

**Cause:** The upgraded package requires a new or updated peer dependency that is not in `package.json`.

**Action:**
1. Read the exact peer requirement from the error (e.g. `requires peer react@"^18.0.0"`).
2. Check the current version in `package.json`.
3. If the current version satisfies the range → the issue is a lock-file conflict; run:
   ```bash
   npm install   # or: yarn install / pnpm install
   ```
4. If the current version does NOT satisfy the range → update `package.json` and install:
   ```bash
   npm install <peer-package>@<required-version>
   ```
5. Commit `package.json` and the updated lock file.

---

## Strategy 4 — Replace Removed API with Successor

**Triggers:**
- `HIGH: TS2305` (module has no exported member — member was deleted, not just moved)
- Release note: "removed", "deleted", "dropped", "no longer available"
- Release note provides an explicit replacement

**Cause:** An API that was deprecated in a prior version has been fully removed.

**Action:**
1. Find the removal notice in release notes — it usually names the replacement.
2. Search for all usages: `grep -rn "<old_symbol>" src/`
3. Replace with the new API. The replacement is often:
   - A renamed function (`oldFn` → `newFn`)
   - A method on a new object (`util.promisify(fn)` → `fn[util.promisify.custom]`)
   - A different import path
4. If no replacement is documented, escalate to Strategy 7.

**Example:**
```diff
- import { Component, OnChanges } from '@angular/core'
- ngDoCheck() { ... }   // removed lifecycle hook
+ ngOnChanges(changes: SimpleChanges) { ... }
```

---

## Strategy 5 — Fix Configuration File

**Triggers:**
- `CRITICAL: failed to load config`
- `CRITICAL: Configuration error`
- `CRITICAL: invalid configuration`
- `CRITICAL: missing required ... config`

**Cause:** The upgraded tool (eslint, jest, webpack, vite, typescript) changed its config schema.

**Action:**
1. Identify which config file is failing from the error message (e.g. `eslint.config.js`, `jest.config.ts`, `tsconfig.json`).
2. Read the file.
3. Cross-reference the migration guide for the specific config keys that changed.
4. Common patterns:
   - Renamed option key
   - Moved option to a nested object
   - New required field
   - Dropped plugin/preset that must be replaced
5. Apply targeted edits — do not rewrite the whole config.

**Example (ESLint flat config migration):**
```diff
- module.exports = { extends: ['eslint:recommended'], rules: { ... } }
+ export default [{ rules: { ... } }]
```

---

## Strategy 6 — Update Type Annotation

**Triggers:**
- `HIGH: TS2322` (type X is not assignable to type Y)
- `HIGH: TS2352` (conversion of type X to type Y may be a mistake)
- `HIGH: TS7006` (parameter implicitly has an 'any' type)
- A type was narrowed or widened in the new version

**Cause:** The library's TypeScript types changed in a way that is more strict or restructured.

**Action:**
1. Read the error to identify the specific type mismatch.
2. Check release notes for type changes.
3. Options (in order of preference):
   a. Update the local type annotation to match the new library type
   b. Add an explicit cast where the type is now more generic: `as NewType`
   c. Update an interface that extended a library type to match the new shape
4. Avoid `as any` — use the correct new type.

**Example:**
```diff
- const handler: RequestHandler = (req, res) => { ... }
+ const handler: RequestHandler<Params, ResBody, ReqBody, Query> = (req, res) => { ... }
```

---

## Strategy 7 — Unknown / Human Required

**Triggers (any of):**
- No strategy above matches the error text
- The failure is in generated code or a compiled artifact
- The release notes describe a conceptual/architectural change (e.g. "plugin system rewritten")
- The fix requires understanding business logic
- The error message alone is insufficient to identify the root cause

**Action: STOP — do not attempt further commits.**

Post a PR comment via `post_pr_comment <PR_ID> "<message>"` containing:

1. **What changed** — package names and version ranges
2. **What failed** — severity + verbatim error lines from the build log
3. **What was tried** — list of commits made (if any), what each fixed
4. **What remains** — unresolved error lines
5. **Recommended next steps** — e.g. "check migration guide at <url>", "ask a team member familiar with <module>"

---

## Strategy Selection Quick Reference

| Severity | Error pattern | Strategy |
|---|---|---|
| CRITICAL | `ERESOLVE` / `peer dep missing` | 3 |
| CRITICAL | `failed to load config` / `invalid configuration` | 5 |
| CRITICAL | `Cannot find module` (at startup) | 1 or 3 |
| HIGH | `has no exported member` / `is not exported from` | 1 |
| HIGH | `does not provide an export` | 1 or 4 |
| HIGH | `TS2554` / `TS2345` / `TS2769` | 2 |
| HIGH | `TS2339` | 2 or 4 |
| HIGH | `TS2322` / `TS2352` | 6 |
| HIGH | Release note says "removed" | 4 |
| HIGH | Release note says "renamed" / "moved" | 1 or 2 |
| MEDIUM | Test assertion mismatch | 2 or 4 |
| LOW | Lint warnings | 5 (if config-driven) or ignore |
| Any | No match above | 7 |
