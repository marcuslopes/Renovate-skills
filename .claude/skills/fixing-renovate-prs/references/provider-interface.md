# Provider Interface Reference

Both provider scripts expose **identical public function signatures**. Once you source the correct provider, the rest of the skill can call these functions without knowing which provider is active.

---

## Credentials & Prerequisites

### Azure DevOps

| Env var | Required | Description |
|---|---|---|
| `AZURE_DEVOPS_ORG` | yes | Organization name (e.g. `myorg`) |
| `AZURE_DEVOPS_PROJECT` | yes | Project name (e.g. `myproject`) |
| `AZURE_DEVOPS_PAT` | yes | Personal Access Token — needs **Code (Read/Write)**, **Build (Read)**, **Pull Request (Read/Write)** |
| `AZURE_DEVOPS_REPO` | no | Repository name. Defaults to the current git repo folder name. |

Quickest way to verify:
```bash
echo "org=$AZURE_DEVOPS_ORG project=$AZURE_DEVOPS_PROJECT pat_set=${AZURE_DEVOPS_PAT:+yes}"
```

### GitHub

| Env var / tool | Required | Description |
|---|---|---|
| `gh` CLI | yes | Install from https://cli.github.com/ |
| `GH_TOKEN` | one of two | GitHub PAT with `repo`, `pull_requests`, `actions` scopes |
| `gh auth login` | one of two | Interactive login (token stored by `gh`) |
| `GITHUB_REPO` | no | `owner/repo` string. Defaults to remote URL of `origin`. |

Quickest way to verify:
```bash
gh auth status
```

---

## Public Functions

### `list_renovate_prs`

Lists all open PRs created by the Renovate bot.

```bash
list_renovate_prs
```

**Output:** JSON array
```json
[
  {
    "id": 42,
    "title": "Update dependency lodash to v4.17.21",
    "source_branch": "renovate/lodash-4.x",
    "target_branch": "main"
  }
]
```

---

### `get_pr <PR_ID>`

Fetches full PR details including the body (which contains Renovate release notes).

```bash
get_pr 42
```

**Output:** JSON object
```json
{
  "id": 42,
  "title": "Update dependency lodash to v4.17.21",
  "body": "<!-- renovate ... --> ...",
  "source_branch": "renovate/lodash-4.x",
  "target_branch": "main",
  "status": "active"
}
```

- `status` values: `active` (Azure) / `OPEN` (GitHub) while open; `completed`/`MERGED` when merged.

---

### `get_pr_branch <PR_ID>`

Returns just the source branch name (no `refs/heads/` prefix).

```bash
get_pr_branch 42
# → renovate/lodash-4.x
```

---

### `get_build_status <PR_ID>`

Returns the most recent build/check status for the PR branch.

```bash
get_build_status 42
```

**Output:** JSON object
```json
{
  "status": "completed",
  "build_id": 9001,
  "url": "https://...",
  "result": "failed"
}
```

| Field | Values |
|---|---|
| `status` | `"notStarted"` \| `"inProgress"` \| `"completed"` \| `"none"` |
| `result` | `"succeeded"` \| `"failed"` \| `"canceled"` \| `null` |
| `build_id` | integer ID passed to `get_build_logs` |

---

### `get_build_logs <BUILD_ID>`

Downloads the full text log for a build run. Pipe to a file before parsing.

```bash
get_build_logs 9001 > /tmp/build.log
```

**Output:** plain text (merged log from all steps/jobs)

---

### `post_pr_comment <PR_ID> <comment_text>`

Posts a markdown comment on the PR.

```bash
post_pr_comment 42 "$(cat <<'EOF'
## Automated fix summary
...
EOF
)"
```

**Output:** minimal JSON confirmation (id, status).

---

### `approve_pr <PR_ID>`

Approves the PR (sets vote +10 on Azure DevOps; calls `gh pr review --approve` on GitHub).
Only call this after confirming the build passes.

```bash
approve_pr 42
```

---

## Error Handling

All functions use `set -euo pipefail`. On failure they print an `ERROR:` line to stderr and return non-zero.

Common error causes:

| Error message | Cause | Fix |
|---|---|---|
| `Missing required env vars` | Credential env vars not set | Export the missing vars |
| `'gh' CLI is not installed` | GitHub provider, gh missing | `brew install gh` / `apt install gh` |
| `Not authenticated` | GH_TOKEN unset and gh not logged in | `gh auth login` or export `GH_TOKEN` |
| `curl: (22) The requested URL returned error: 401` | Azure PAT is wrong or expired | Regenerate PAT |
| `curl: (22) The requested URL returned error: 404` | Wrong org/project/repo names | Check env var values |
