#!/usr/bin/env bash
# detect-provider.sh
# Auto-detects whether the current repo uses Azure DevOps or GitHub,
# and extracts org/project (AzDO) or owner/repo (GitHub) from git remote URL.
#
# Outputs shell-sourceable variables:
#   PROVIDER=azure-devops  ORG=<org>  PROJECT=<project>
#   PROVIDER=github        REPO=<owner/repo>
#
# Env var overrides (take precedence over auto-detection):
#   AZURE_DEVOPS_ORG, AZURE_DEVOPS_PROJECT  → forces azure-devops
#   GITHUB_REPO                              → forces github

set -euo pipefail

# --- Env var overrides ---
if [[ -n "${AZURE_DEVOPS_ORG:-}" && -n "${AZURE_DEVOPS_PROJECT:-}" ]]; then
    echo "PROVIDER=azure-devops"
    echo "ORG=${AZURE_DEVOPS_ORG}"
    echo "PROJECT=${AZURE_DEVOPS_PROJECT}"
    exit 0
fi

if [[ -n "${GITHUB_REPO:-}" ]]; then
    echo "PROVIDER=github"
    echo "REPO=${GITHUB_REPO}"
    exit 0
fi

# --- Auto-detect from git remote ---
REMOTE_URL=$(git remote get-url origin 2>/dev/null || echo "")

if [[ -z "$REMOTE_URL" ]]; then
    echo "ERROR: No git remote 'origin' found. Set AZURE_DEVOPS_ORG+AZURE_DEVOPS_PROJECT or GITHUB_REPO env vars." >&2
    exit 1
fi

# Azure DevOps patterns:
#   https://dev.azure.com/{org}/{project}/_git/{repo}
#   https://{org}.visualstudio.com/{project}/_git/{repo}
#   git@ssh.dev.azure.com:v3/{org}/{project}/{repo}
if echo "$REMOTE_URL" | grep -qE '(dev\.azure\.com|visualstudio\.com|ssh\.dev\.azure\.com)'; then
    # https://dev.azure.com/myorg/myproject/_git/myrepo
    if echo "$REMOTE_URL" | grep -qE 'dev\.azure\.com'; then
        ORG=$(echo "$REMOTE_URL" | sed -E 's|.*dev\.azure\.com/([^/]+)/([^/]+).*|\1|')
        PROJECT=$(echo "$REMOTE_URL" | sed -E 's|.*dev\.azure\.com/([^/]+)/([^/]+).*|\2|')
    # https://myorg.visualstudio.com/myproject/_git/myrepo
    elif echo "$REMOTE_URL" | grep -qE 'visualstudio\.com'; then
        ORG=$(echo "$REMOTE_URL" | sed -E 's|.*://([^.]+)\.visualstudio\.com.*|\1|')
        PROJECT=$(echo "$REMOTE_URL" | sed -E 's|.*visualstudio\.com/([^/]+).*|\1|')
    # git@ssh.dev.azure.com:v3/myorg/myproject/myrepo
    else
        ORG=$(echo "$REMOTE_URL" | sed -E 's|.*:v3/([^/]+)/([^/]+)/.*|\1|')
        PROJECT=$(echo "$REMOTE_URL" | sed -E 's|.*:v3/([^/]+)/([^/]+)/.*|\2|')
    fi

    echo "PROVIDER=azure-devops"
    echo "ORG=${ORG}"
    echo "PROJECT=${PROJECT}"
    exit 0
fi

# GitHub patterns:
#   https://github.com/{owner}/{repo}.git
#   git@github.com:{owner}/{repo}.git
if echo "$REMOTE_URL" | grep -qE 'github\.com'; then
    REPO=$(echo "$REMOTE_URL" | sed -E 's|.*github\.com[:/]([^/]+/[^/]+?)(\.git)?$|\1|')
    echo "PROVIDER=github"
    echo "REPO=${REPO}"
    exit 0
fi

echo "ERROR: Unrecognized remote URL: ${REMOTE_URL}" >&2
echo "ERROR: Supported providers: Azure DevOps (dev.azure.com, visualstudio.com) and GitHub (github.com)" >&2
echo "ERROR: Set AZURE_DEVOPS_ORG+AZURE_DEVOPS_PROJECT or GITHUB_REPO env vars to override." >&2
exit 1
