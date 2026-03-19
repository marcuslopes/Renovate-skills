# Renovate PR Body Patterns

Renovate embeds structured information in its PR description. This document explains how to read it.

---

## Overall PR Body Structure

A Renovate PR body is divided into named sections separated by HTML comments:

```
<!-- renovate-config-hash:<hash> -->

## <Package name> <old-version> → <new-version>

### Release Notes

<release-notes-content>

---

### Configuration

📅 Schedule: ...
🚦 Automerge: ...
...

---

### Renovate configuration

...
```

Multiple packages in a single PR are stacked vertically, each with its own heading and release-notes block.

---

## Extracting the Package List

### From the heading

```
## lodash 4.17.20 → 4.17.21
## typescript 4.9.5 → 5.0.4
```

Regex: `^## (\S+) ([\d.]+(?:-\S+)?) → ([\d.]+(?:-\S+)?)`

Groups: `(package_name, old_version, new_version)`

### From the PR title (single-package PRs)

```
Update dependency typescript to v5
chore(deps): update dependency react to v18
```

Regex: `(?:update|upgrade|bump)\s+(?:dependency\s+)?(\S+)\s+to\s+v?([\d.x]+)`

---

## Release Notes Section

### Sourced from GitHub/GitLab releases

```markdown
### Release Notes

<details>
<summary>microsoft/TypeScript (typescript)</summary>

### [`v5.0.4`](https://github.com/microsoft/TypeScript/releases/tag/v5.0.4)

[Compare Source](https://github.com/microsoft/TypeScript/compare/v5.0.3...v5.0.4)

...release content...

### [`v5.0.3`](...) ...
</details>
```

Key markers:
- `<summary>` tag: `<owner>/<repo> (<npm-package-name>)`
- Version headers: `` ### [`v<version>`](<release-url>) ``
- Compare link: `[Compare Source](<compare-url>)`

### Sourced from CHANGELOG.md

```markdown
### Release Notes

<details>
<summary>lodash/lodash (lodash)</summary>

### `v4.17.21` (2021-02-20)

#### Bug Fixes
- fix prototype pollution in ...

</details>
```

Version headers: `` ### `v<version>` `` (no link) or `## <version>`

---

## Breaking Change Signals

Look for these patterns inside release-notes blocks:

| Pattern | Signal |
|---|---|
| `BREAKING CHANGE:` | Explicit breaking change (conventional-commits) |
| `⚠ BREAKING CHANGES` or `### Breaking changes` | Section heading |
| `## [x.0.0]` / major version bump | Likely has breaking changes |
| `### Migration guide` | Step-by-step migration instructions |
| `See migration guide` + URL | External migration docs |
| `removed:` / `dropped:` / `deleted:` | API removal |
| `renamed:` / `moved to:` | API rename |
| `is no longer` | Behavioral change |
| `now throws` / `throws an error` | New error conditions |
| `default.*changed` | Default value changed |
| `requires Node` / `requires TypeScript` | Minimum version bump |

---

## Migration URL Patterns

Renovate sometimes embeds direct migration links:

```markdown
For more information, see the [migration guide](https://example.com/migrate-v4-to-v5).
```

Common URL patterns to extract:
- `https://<domain>/migration` or `.../migrat*`
- `https://<domain>/upgrade`
- `https://<domain>/changelog`
- `CHANGELOG.md` links in the same repo

Regex to capture: `\[(?:migration guide|upgrade guide|changelog)\]\((https?://[^\)]+)\)`

---

## Configuration Section Patterns

```markdown
### Configuration

📅 **Schedule**: ["at any time"]
🚦 **Automerge**: Disabled by config. Please merge this manually once you are satisfied.
♻ **Rebasing**: Whenever PR becomes conflicted, or you tick the rebase/retry checkbox.
🔕 **Ignore**: Close this PR and you won't be reminded about this update again.
```

These are informational only — not needed for fix strategies.

---

## Parsed JSON Output from `parse-release-notes.sh`

The script produces:

```json
{
  "packages": [
    {
      "name": "typescript",
      "old_version": "4.9.5",
      "new_version": "5.0.4",
      "is_major": true
    }
  ],
  "breaking_changes": [
    "TypeScript 5.0 drops support for Node.js 12",
    "Removed `--noImplicitUseStrict` flag"
  ],
  "migration_urls": [
    "https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-0.html"
  ],
  "raw_release_notes": "..."
}
```

Fields:
- `is_major` — `true` when the major version number incremented
- `breaking_changes` — array of extracted breaking-change lines
- `migration_urls` — links to migration/upgrade guides found in the body
