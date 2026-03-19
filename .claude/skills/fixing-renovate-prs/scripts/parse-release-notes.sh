#!/usr/bin/env bash
# parse-release-notes.sh
# Parses a Renovate PR body to extract structured information about package
# version changes, breaking changes, and migration URLs.
#
# Usage:
#   bash parse-release-notes.sh <pr-body-file>
#   get_pr <PR_ID> | jq -r '.body' | bash parse-release-notes.sh /dev/stdin
#
# Output: JSON object with:
#   {
#     "packages": ["pkg-a", "pkg-b"],
#     "version_changes": [
#       {"package": "pkg-a", "from": "1.2.3", "to": "2.0.0"}
#     ],
#     "breaking_changes": [
#       {"package": "pkg-a", "description": "..."}
#     ],
#     "migration_urls": ["https://..."]
#   }

set -euo pipefail

INPUT="${1:?Usage: parse-release-notes.sh <pr-body-file>}"

if [[ ! -f "$INPUT" && "$INPUT" != "/dev/stdin" ]]; then
    echo "ERROR: File not found: $INPUT" >&2
    exit 1
fi

BODY=$(cat "$INPUT")

# ---------------------------------------------------------------------------
# Extract version changes
# Patterns found in Renovate PR bodies:
#   | Package | From | To |
#   pkg-a: 1.2.3 → 2.0.0
#   Updates pkg-a from 1.2.3 to 2.0.0
#   Bumps pkg-a from 1.2.3 to 2.0.0
# ---------------------------------------------------------------------------

VERSION_CHANGES_JSON="[]"

# Pattern 1: Markdown table  | package | old_version | new_version |
while IFS= read -r line; do
    if echo "$line" | grep -qE '^\|[[:space:]]*[^|]+[[:space:]]*\|[[:space:]]*[0-9]'; then
        # Extract cells
        pkg=$(echo "$line" | awk -F'|' '{print $2}' | xargs | sed 's/\[//g;s/\]([^)]*)//g' | xargs)
        from_ver=$(echo "$line" | awk -F'|' '{print $3}' | xargs | sed 's/`//g')
        to_ver=$(echo "$line" | awk -F'|' '{print $4}' | xargs | sed 's/`//g')
        if [[ -n "$pkg" && -n "$from_ver" && -n "$to_ver" ]]; then
            entry=$(jq -n --arg p "$pkg" --arg f "$from_ver" --arg t "$to_ver" \
                '{package: $p, from: $f, to: $t}')
            VERSION_CHANGES_JSON=$(echo "$VERSION_CHANGES_JSON" | jq ". + [$entry]")
        fi
    fi
done <<< "$BODY"

# Pattern 2: "Updates X from A to B" or "Bumps X from A to B"
while IFS= read -r line; do
    if echo "$line" | grep -qiE '(updates?|bumps?)[[:space:]]+\S+[[:space:]]+from[[:space:]]+\S+[[:space:]]+to[[:space:]]+\S+'; then
        pkg=$(echo "$line" | sed -E 's/.*[Uu]pdates?[[:space:]]+([^[:space:]]+)[[:space:]]+from.*/\1/;s/.*[Bb]umps?[[:space:]]+([^[:space:]]+)[[:space:]]+from.*/\1/' | head -1)
        from_ver=$(echo "$line" | sed -E 's/.*from[[:space:]]+([^[:space:]]+)[[:space:]]+to.*/\1/' | head -1)
        to_ver=$(echo "$line" | sed -E 's/.*[[:space:]]+to[[:space:]]+([^[:space:]]+).*/\1/' | sed 's/[^0-9a-zA-Z._-]//g' | head -1)
        if [[ -n "$pkg" && -n "$from_ver" && -n "$to_ver" ]]; then
            # Check not already captured
            existing=$(echo "$VERSION_CHANGES_JSON" | jq --arg p "$pkg" '[.[] | select(.package == $p)] | length')
            if [[ "$existing" == "0" ]]; then
                entry=$(jq -n --arg p "$pkg" --arg f "$from_ver" --arg t "$to_ver" \
                    '{package: $p, from: $f, to: $t}')
                VERSION_CHANGES_JSON=$(echo "$VERSION_CHANGES_JSON" | jq ". + [$entry]")
            fi
        fi
    fi
done <<< "$BODY"

# ---------------------------------------------------------------------------
# Extract packages list (unique names from version_changes)
# ---------------------------------------------------------------------------
PACKAGES_JSON=$(echo "$VERSION_CHANGES_JSON" | jq '[.[].package] | unique')

# ---------------------------------------------------------------------------
# Extract breaking changes
# Patterns:
#   ### Breaking Changes
#   ## ⚠ BREAKING CHANGES
#   BREAKING CHANGE: ...
#   - **BREAKING** ...
# ---------------------------------------------------------------------------
BREAKING_CHANGES_JSON="[]"
CURRENT_PKG=""
IN_BREAKING_SECTION=false

while IFS= read -r line; do
    # Detect package header (## package-name or ### package-name)
    if echo "$line" | grep -qE '^#{1,3}[[:space:]]+[`"]?[@a-zA-Z]'; then
        header=$(echo "$line" | sed -E 's/^#{1,3}[[:space:]]+//' | sed 's/`//g;s/"//g')
        # Check if this looks like a package name
        if echo "$header" | grep -qE '^[@a-zA-Z]'; then
            CURRENT_PKG="$header"
            IN_BREAKING_SECTION=false
        fi
    fi

    # Detect breaking change section headers
    if echo "$line" | grep -qiE '(breaking.change|⚠|BREAKING)'; then
        IN_BREAKING_SECTION=true
        continue
    fi

    # Detect end of breaking section (next section header)
    if $IN_BREAKING_SECTION && echo "$line" | grep -qE '^#{2,}[[:space:]]' && ! echo "$line" | grep -qiE 'breaking'; then
        IN_BREAKING_SECTION=false
        continue
    fi

    # Collect breaking change descriptions
    if $IN_BREAKING_SECTION && echo "$line" | grep -qE '^[[:space:]]*[-*]|^[[:space:]]*\*\*'; then
        desc=$(echo "$line" | sed 's/^[[:space:]]*[-*][[:space:]]*//' | sed 's/\*\*//g' | xargs)
        if [[ -n "$desc" && ${#desc} -gt 5 ]]; then
            pkg="${CURRENT_PKG:-unknown}"
            entry=$(jq -n --arg p "$pkg" --arg d "$desc" '{package: $p, description: $d}')
            BREAKING_CHANGES_JSON=$(echo "$BREAKING_CHANGES_JSON" | jq ". + [$entry]")
        fi
    fi

    # Also catch inline "BREAKING CHANGE:" markers
    if echo "$line" | grep -qiE 'BREAKING CHANGE[S]?:'; then
        desc=$(echo "$line" | sed -E 's/.*BREAKING CHANGE[S]?:[[:space:]]*//' | xargs)
        if [[ -n "$desc" ]]; then
            pkg="${CURRENT_PKG:-unknown}"
            entry=$(jq -n --arg p "$pkg" --arg d "$desc" '{package: $p, description: $d}')
            BREAKING_CHANGES_JSON=$(echo "$BREAKING_CHANGES_JSON" | jq ". + [$entry]")
        fi
    fi
done <<< "$BODY"

# ---------------------------------------------------------------------------
# Extract migration URLs
# Patterns:
#   - [Migration guide](https://...)
#   - https://...migration...
#   - https://...upgrade...
#   - https://...CHANGELOG...
# ---------------------------------------------------------------------------
MIGRATION_URLS_JSON="[]"

while IFS= read -r line; do
    # Markdown links
    while IFS= read -r url; do
        if echo "$url" | grep -qiE '(migrat|upgrade|changelog|release|breaking)'; then
            MIGRATION_URLS_JSON=$(echo "$MIGRATION_URLS_JSON" | jq --arg u "$url" '. + [$u] | unique')
        fi
    done < <(echo "$line" | grep -oE 'https?://[^)[:space:]"]+' || true)
done <<< "$BODY"

# ---------------------------------------------------------------------------
# Output final JSON
# ---------------------------------------------------------------------------
jq -n \
    --argjson packages "$PACKAGES_JSON" \
    --argjson version_changes "$VERSION_CHANGES_JSON" \
    --argjson breaking_changes "$BREAKING_CHANGES_JSON" \
    --argjson migration_urls "$MIGRATION_URLS_JSON" \
    '{
        packages: $packages,
        version_changes: $version_changes,
        breaking_changes: $breaking_changes,
        migration_urls: $migration_urls
    }'
