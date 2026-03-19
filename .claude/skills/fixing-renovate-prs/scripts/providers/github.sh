#!/usr/bin/env bash
# github.sh
# Provider wrapper for GitHub REST API v3 / CLI.
#
# Required (one of two auth methods):
#   GH_TOKEN  — GitHub personal access token with: repo, pull_requests, actions
#   OR: `gh` CLI authenticated via `gh auth login`
#
# Optional:
#   GITHUB_REPO — "owner/repo" (defaults to current git remote)
#
# Source this file to use the functions:
#   source .claude/skills/fixing-renovate-prs/scripts/providers/github.sh

set -euo pipefail

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_gh_check_env() {
    if ! command -v gh &>/dev/null; then
        echo "ERROR: 'gh' CLI is not installed. Install from https://cli.github.com/" >&2
        return 1
    fi
    if ! gh auth status &>/dev/null; then
        if [[ -z "${GH_TOKEN:-}" ]]; then
            echo "ERROR: Not authenticated with gh CLI and GH_TOKEN is not set." >&2
            echo "ERROR: Run 'gh auth login' or set GH_TOKEN." >&2
            return 1
        fi
        export GH_TOKEN
    fi
}

_gh_repo() {
    if [[ -n "${GITHUB_REPO:-}" ]]; then
        echo "$GITHUB_REPO"
    else
        # Parse from git remote
        git remote get-url origin 2>/dev/null \
            | sed -E 's#.*github\.com[:/]([^/]+/[^/]+)(\.git)?$#\1#'
    fi
}

# ---------------------------------------------------------------------------
# Public functions
# ---------------------------------------------------------------------------

# list_renovate_prs
# Lists all open PRs created by renovate[bot] or renovate.
# Output: JSON array of { id, title, source_branch, target_branch }
list_renovate_prs() {
    _gh_check_env
    local repo; repo=$(_gh_repo)

    gh pr list \
        --repo "$repo" \
        --state open \
        --author "renovate[bot]" \
        --json number,title,headRefName,baseRefName \
        --jq '[.[] | {
            id: .number,
            title: .title,
            source_branch: .headRefName,
            target_branch: .baseRefName
        }]' 2>/dev/null || \
    gh pr list \
        --repo "$repo" \
        --state open \
        --author "renovate" \
        --json number,title,headRefName,baseRefName \
        --jq '[.[] | {
            id: .number,
            title: .title,
            source_branch: .headRefName,
            target_branch: .baseRefName
        }]'
}

# get_pr <PR_ID>
# Fetches full PR details including body.
# Output: JSON { id, title, body, source_branch, target_branch, status }
get_pr() {
    local pr_id="${1:?Usage: get_pr <PR_ID>}"
    _gh_check_env
    local repo; repo=$(_gh_repo)

    gh pr view "$pr_id" \
        --repo "$repo" \
        --json number,title,body,headRefName,baseRefName,state \
        --jq '{
            id: .number,
            title: .title,
            body: .body,
            source_branch: .headRefName,
            target_branch: .baseRefName,
            status: .state
        }'
}

# get_pr_branch <PR_ID>
# Returns just the source branch name.
get_pr_branch() {
    local pr_id="${1:?Usage: get_pr_branch <PR_ID>}"
    get_pr "$pr_id" | jq -r '.source_branch'
}

# get_build_status <PR_ID>
# Returns the latest CI check run status for the PR.
# Output: JSON { status, build_id, url, result }
get_build_status() {
    local pr_id="${1:?Usage: get_build_status <PR_ID>}"
    _gh_check_env
    local repo; repo=$(_gh_repo)

    # Get the PR's head SHA
    local head_sha
    head_sha=$(gh pr view "$pr_id" --repo "$repo" --json headRefOid --jq '.headRefOid')

    # Get check runs for that SHA
    gh api "repos/${repo}/commits/${head_sha}/check-runs" \
        --jq 'if .total_count == 0 then {status: "none", build_id: null, url: null, result: null}
        else (
            [.check_runs[] | select(.app.slug == "github-actions" or .app.slug == "azure-pipelines")] |
            if length == 0 then .check_runs[0] else .[0] end |
            {
                status: (if .status == "completed" then "completed"
                         elif .status == "in_progress" then "inProgress"
                         else "notStarted" end),
                build_id: .id,
                url: .html_url,
                result: (if .conclusion == "success" then "succeeded"
                         elif .conclusion == "failure" then "failed"
                         elif .conclusion == null then null
                         else .conclusion end)
            }
        ) end'
}

# get_build_logs <BUILD_ID>
# Fetches logs for a GitHub Actions run.
# BUILD_ID should be a run ID (from get_build_status).
# Output: plain text log
get_build_logs() {
    local build_id="${1:?Usage: get_build_logs <BUILD_ID>}"
    _gh_check_env
    local repo; repo=$(_gh_repo)

    # Download log zip and extract
    local tmp_dir
    tmp_dir=$(mktemp -d)
    gh api "repos/${repo}/actions/runs/${build_id}/logs" > "${tmp_dir}/logs.zip" 2>/dev/null

    if [[ -s "${tmp_dir}/logs.zip" ]]; then
        unzip -p "${tmp_dir}/logs.zip" 2>/dev/null || cat "${tmp_dir}/logs.zip"
    else
        # Fallback: get individual job logs
        gh api "repos/${repo}/actions/runs/${build_id}/jobs" \
            --jq '.jobs[].id' | while IFS= read -r job_id; do
            echo "=== Job ${job_id} ==="
            gh api "repos/${repo}/actions/jobs/${job_id}/logs" 2>/dev/null || true
        done
    fi

    rm -rf "${tmp_dir}"
}

# post_pr_comment <PR_ID> <comment_text>
# Posts a comment to the PR.
post_pr_comment() {
    local pr_id="${1:?Usage: post_pr_comment <PR_ID> <comment>}"
    local comment="${2:?Usage: post_pr_comment <PR_ID> <comment>}"
    _gh_check_env
    local repo; repo=$(_gh_repo)

    gh pr comment "$pr_id" --repo "$repo" --body "$comment"
}

# approve_pr <PR_ID>
# Approves the PR.
approve_pr() {
    local pr_id="${1:?Usage: approve_pr <PR_ID>}"
    _gh_check_env
    local repo; repo=$(_gh_repo)

    gh pr review "$pr_id" --repo "$repo" --approve
}

# Check env at source time (warn but don't exit)
if ! command -v gh &>/dev/null; then
    echo "WARNING: 'gh' CLI not found. Install from https://cli.github.com/" >&2
elif ! gh auth status &>/dev/null && [[ -z "${GH_TOKEN:-}" ]]; then
    echo "WARNING: Not authenticated with gh CLI. Run 'gh auth login' or set GH_TOKEN." >&2
fi
