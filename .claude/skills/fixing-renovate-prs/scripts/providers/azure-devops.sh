#!/usr/bin/env bash
# azure-devops.sh
# Provider wrapper for Azure DevOps REST API.
#
# Required env vars:
#   AZURE_DEVOPS_ORG     — organization name (e.g. "myorg")
#   AZURE_DEVOPS_PROJECT — project name      (e.g. "myproject")
#   AZURE_DEVOPS_PAT     — Personal Access Token with:
#                           Code (Read/Write), Build (Read), Pull Request (Read/Write)
#
# Optional:
#   AZURE_DEVOPS_REPO    — repo name (defaults to current git repo name)
#
# Source this file to use the functions:
#   source .claude/skills/fixing-renovate-prs/scripts/providers/azure-devops.sh

set -euo pipefail

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_az_check_env() {
    local missing=()
    [[ -z "${AZURE_DEVOPS_ORG:-}"  ]] && missing+=("AZURE_DEVOPS_ORG")
    [[ -z "${AZURE_DEVOPS_PROJECT:-}" ]] && missing+=("AZURE_DEVOPS_PROJECT")
    [[ -z "${AZURE_DEVOPS_PAT:-}"  ]] && missing+=("AZURE_DEVOPS_PAT")
    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "ERROR: Missing required env vars: ${missing[*]}" >&2
        echo "ERROR: Set these before sourcing azure-devops.sh" >&2
        return 1
    fi
}

_az_repo() {
    if [[ -n "${AZURE_DEVOPS_REPO:-}" ]]; then
        echo "$AZURE_DEVOPS_REPO"
    else
        basename "$(git rev-parse --show-toplevel)"
    fi
}

_az_base_url() {
    echo "https://dev.azure.com/${AZURE_DEVOPS_ORG}/${AZURE_DEVOPS_PROJECT}/_apis"
}

_az_curl() {
    local url="$1"; shift
    local token_b64
    token_b64=$(printf ":%s" "$AZURE_DEVOPS_PAT" | base64 -w0)
    curl --silent --fail \
         -H "Authorization: Basic ${token_b64}" \
         -H "Content-Type: application/json" \
         "$@" "$url"
}

# ---------------------------------------------------------------------------
# Public functions
# ---------------------------------------------------------------------------

# list_renovate_prs
# Lists all open PRs created by Renovate.
# Output: JSON array of { id, title, source_branch, target_branch }
list_renovate_prs() {
    _az_check_env
    local repo; repo=$(_az_repo)
    local base; base=$(_az_base_url)
    local url="${base}/git/repositories/${repo}/pullrequests?searchCriteria.status=active&searchCriteria.creatorAlias=renovate%5Bbot%5D&api-version=7.1"

    _az_curl "$url" | jq '[.value[] | {
        id: .pullRequestId,
        title: .title,
        source_branch: .sourceRefName,
        target_branch: .targetRefName
    }]'
}

# get_pr <PR_ID>
# Fetches full PR details including body (description).
# Output: JSON object with { id, title, body, source_branch, target_branch, status }
get_pr() {
    local pr_id="${1:?Usage: get_pr <PR_ID>}"
    _az_check_env
    local repo; repo=$(_az_repo)
    local base; base=$(_az_base_url)
    local url="${base}/git/repositories/${repo}/pullrequests/${pr_id}?api-version=7.1"

    _az_curl "$url" | jq '{
        id: .pullRequestId,
        title: .title,
        body: .description,
        source_branch: .sourceRefName,
        target_branch: .targetRefName,
        status: .status
    }'
}

# get_pr_branch <PR_ID>
# Returns just the source branch name (stripped of refs/heads/ prefix).
get_pr_branch() {
    local pr_id="${1:?Usage: get_pr_branch <PR_ID>}"
    get_pr "$pr_id" | jq -r '.source_branch | ltrimstr("refs/heads/")'
}

# get_build_status <PR_ID>
# Returns the latest build status for the PR.
# Output: JSON { status, build_id, url, result }
# status: "notStarted" | "inProgress" | "completed"
# result: "succeeded" | "failed" | "canceled" | null
get_build_status() {
    local pr_id="${1:?Usage: get_build_status <PR_ID>}"
    _az_check_env
    local repo; repo=$(_az_repo)
    local base; base=$(_az_base_url)

    # Get the PR branch
    local branch
    branch=$(get_pr_branch "$pr_id")

    # Find builds for this branch (latest first)
    local builds_url="${base}/build/builds?branchName=refs%2Fheads%2F${branch}&\$top=1&api-version=7.1"

    _az_curl "$builds_url" | jq 'if .count == 0 then {status: "none", build_id: null, url: null, result: null}
    else (.value[0] | {
        status: .status,
        build_id: .id,
        url: .url,
        result: .result
    }) end'
}

# get_build_logs <BUILD_ID>
# Fetches the full log output for a completed build.
# Output: plain text log
get_build_logs() {
    local build_id="${1:?Usage: get_build_logs <BUILD_ID>}"
    _az_check_env
    local base; base=$(_az_base_url)
    local logs_url="${base}/build/builds/${build_id}/logs?api-version=7.1"

    # Get list of log entries
    local log_ids
    log_ids=$(_az_curl "$logs_url" | jq -r '.value[].id')

    # Fetch each log and concatenate
    while IFS= read -r log_id; do
        local log_url="${base}/build/builds/${build_id}/logs/${log_id}?api-version=7.1"
        _az_curl "$log_url" 2>/dev/null || true
        echo ""
    done <<< "$log_ids"
}

# post_pr_comment <PR_ID> <comment_text>
# Posts a comment to the PR thread.
post_pr_comment() {
    local pr_id="${1:?Usage: post_pr_comment <PR_ID> <comment>}"
    local comment="${2:?Usage: post_pr_comment <PR_ID> <comment>}"
    _az_check_env
    local repo; repo=$(_az_repo)
    local base; base=$(_az_base_url)
    local url="${base}/git/repositories/${repo}/pullrequests/${pr_id}/threads?api-version=7.1"

    local payload
    payload=$(jq -n --arg text "$comment" '{
        comments: [{
            parentCommentId: 0,
            content: $text,
            commentType: 1
        }],
        status: "active"
    }')

    _az_curl "$url" -X POST -d "$payload" | jq '{id: .id, status: .status}'
}

# approve_pr <PR_ID>
# Sets vote to +10 (approved) for the current PAT user.
approve_pr() {
    local pr_id="${1:?Usage: approve_pr <PR_ID>}"
    _az_check_env
    local repo; repo=$(_az_repo)
    local base; base=$(_az_base_url)

    # Get the current user's descriptor
    local user_url="https://dev.azure.com/${AZURE_DEVOPS_ORG}/_apis/connectionData?api-version=7.1"
    local user_id
    user_id=$(_az_curl "$user_url" | jq -r '.authenticatedUser.subjectDescriptor // .authenticatedUser.id')

    local url="${base}/git/repositories/${repo}/pullrequests/${pr_id}/reviewers/${user_id}?api-version=7.1"
    local payload='{"vote": 10}'

    _az_curl "$url" -X PUT -d "$payload" | jq '{reviewer: .displayName, vote: .vote}'
}

# Check env at source time (warn but don't exit — sourcing should be safe)
if [[ -z "${AZURE_DEVOPS_PAT:-}" ]]; then
    echo "WARNING: AZURE_DEVOPS_PAT is not set. Azure DevOps functions will fail until it is set." >&2
fi
