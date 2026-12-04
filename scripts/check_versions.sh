#!/usr/bin/env bash
# Verify each consumer file's declared version matches VERSION_MAP.yml.
# Exits non-zero on drift. Each field tracks an independent SemVer.
#
# Consumers:
#   suite           -> README.md, README.ko.md (status-line release link),
#                      docs/guides/INSTALLATION.md, docs/guides/INSTALLATION.ko.md
#                      (GITHUB_REF pins), bootstrap.sh, bootstrap.ps1
#   plugin          -> plugin/.claude-plugin/plugin.json
#   plugin-lite     -> plugin-lite/.claude-plugin/plugin.json
#   settings-schema -> global/settings.json, global/settings.windows.json
#
# Usage: scripts/check_versions.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
MAP_FILE="$ROOT_DIR/VERSION_MAP.yml"

if [ ! -f "$MAP_FILE" ]; then
    echo "ERROR: VERSION_MAP.yml not found at $MAP_FILE" >&2
    exit 1
fi

# Extract a top-level scalar from a simple YAML file (no dependency on yq).
# Only supports `key: value` at column 0 with optional inline comment.
read_map_field() {
    local key="$1"
    local value
    value=$(grep -E "^${key}:" "$MAP_FILE" | head -1 | sed -E "s/^${key}:[[:space:]]*([^[:space:]#]+).*/\1/")
    if [ -z "$value" ]; then
        echo "ERROR: field '${key}' not found in VERSION_MAP.yml" >&2
        exit 1
    fi
    printf '%s' "$value"
}

SUITE=$(read_map_field "suite")
PLUGIN=$(read_map_field "plugin")
PLUGIN_LITE=$(read_map_field "plugin-lite")
SETTINGS_SCHEMA=$(read_map_field "settings-schema")
HOOKS=$(read_map_field "hooks")

drift=0

check_json_version() {
    local file="$1"
    local expected="$2"
    local label="$3"
    local path="$ROOT_DIR/$file"
    if [ ! -f "$path" ]; then
        echo "FAIL: consumer missing: $file" >&2
        drift=1
        return
    fi
    local actual
    actual=$(grep -E '"version"[[:space:]]*:' "$path" | head -1 | sed -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/')
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $file version=$actual, VERSION_MAP[$label]=$expected" >&2
        drift=1
    fi
}

# Every release link in the README must name the suite version, in the label
# and in the tag (#931: the status line replaced the shields.io badge).
check_readme_release() {
    local file="$1"
    local expected="$2"
    local path="$ROOT_DIR/$file"
    if [ ! -f "$path" ]; then
        echo "FAIL: consumer missing: $file" >&2
        drift=1
        return
    fi
    local links
    links=$(grep -oE '\[v[0-9]+\.[0-9]+\.[0-9]+\]\(https://github\.com/kcenon/common_harness/releases/tag/v[0-9]+\.[0-9]+\.[0-9]+\)' "$path" || true)
    if [ -z "$links" ]; then
        echo "FAIL: $file has no release link" >&2
        drift=1
        return
    fi
    local link label tag
    while IFS= read -r link; do
        label=$(printf '%s' "$link" | sed -E 's/^\[v([^]]+)\].*/\1/')
        tag=$(printf '%s' "$link" | sed -E 's/.*releases\/tag\/v([^)]+)\)$/\1/')
        if [ "$label" != "$expected" ] || [ "$tag" != "$expected" ]; then
            echo "FAIL: $file release link=[v$label](.../tag/v$tag), VERSION_MAP[suite]=$expected" >&2
            drift=1
        fi
    done <<< "$links"
}

check_bootstrap_ref_sh() {
    local file="$1"
    local expected="$2"
    local path="$ROOT_DIR/$file"
    if [ ! -f "$path" ]; then
        echo "FAIL: consumer missing: $file" >&2
        drift=1
        return
    fi
    local line actual
    line=$(grep -E '^GITHUB_REF="\$\{GITHUB_REF:-v[0-9]+\.[0-9]+\.[0-9]+\}"' "$path" | head -1 || true)
    if [ -z "$line" ]; then
        echo "FAIL: $file has no default GITHUB_REF pin" >&2
        drift=1
        return
    fi
    actual=$(printf '%s' "$line" | sed -E 's/^GITHUB_REF="\$\{GITHUB_REF:-v([0-9]+\.[0-9]+\.[0-9]+)\}".*/\1/')
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $file GITHUB_REF=$actual, VERSION_MAP[suite]=$expected" >&2
        drift=1
    fi
}

check_bootstrap_ref_ps1() {
    local file="$1"
    local expected="$2"
    local path="$ROOT_DIR/$file"
    if [ ! -f "$path" ]; then
        echo "FAIL: consumer missing: $file" >&2
        drift=1
        return
    fi
    local line actual
    line=$(grep -E "else[[:space:]]*\{[[:space:]]*'v[0-9]+\.[0-9]+\.[0-9]+'[[:space:]]*\}" "$path" | head -1 || true)
    if [ -z "$line" ]; then
        echo "FAIL: $file has no default GITHUB_REF pin" >&2
        drift=1
        return
    fi
    actual=$(printf '%s' "$line" | sed -E "s/.*'v([0-9]+\.[0-9]+\.[0-9]+)'.*/\1/")
    if [ "$actual" != "$expected" ]; then
        echo "FAIL: $file GITHUB_REF=$actual, VERSION_MAP[suite]=$expected" >&2
        drift=1
    fi
}

check_readme_github_ref_pins() {
    local file="$1"
    local expected="$2"
    local path="$ROOT_DIR/$file"
    if [ ! -f "$path" ]; then
        echo "FAIL: consumer missing: $file" >&2
        drift=1
        return
    fi
    local actuals
    actuals=$(grep -E 'GITHUB_REF' "$path" | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | sed 's/^v//' | sort -u || true)
    if [ -z "$actuals" ]; then
        echo "FAIL: $file has no GITHUB_REF version pin" >&2
        drift=1
        return
    fi
    local actual
    for actual in $actuals; do
        if [ "$actual" != "$expected" ]; then
            echo "FAIL: $file GITHUB_REF pin=$actual, VERSION_MAP[suite]=$expected" >&2
            drift=1
        fi
    done
}

check_json_version "plugin/.claude-plugin/plugin.json"       "$PLUGIN"          "plugin"
check_json_version "plugin-lite/.claude-plugin/plugin.json"  "$PLUGIN_LITE"     "plugin-lite"
check_json_version "global/settings.json"                    "$SETTINGS_SCHEMA" "settings-schema"
check_json_version "global/settings.windows.json"            "$SETTINGS_SCHEMA" "settings-schema"
check_readme_release "README.md"    "$SUITE"
check_readme_release "README.ko.md" "$SUITE"
check_bootstrap_ref_sh "bootstrap.sh"     "$SUITE"
check_bootstrap_ref_ps1 "bootstrap.ps1"   "$SUITE"
check_readme_github_ref_pins "docs/guides/INSTALLATION.md"    "$SUITE"
check_readme_github_ref_pins "docs/guides/INSTALLATION.ko.md" "$SUITE"

# hooks has no consumer file to mirror; validate only that the declared value
# is well-formed SemVer so the field cannot silently rot (deep-audit P1).
if ! printf '%s' "$HOOKS" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)*$'; then
    echo "FAIL: hooks=$HOOKS is not valid SemVer in VERSION_MAP.yml" >&2
    drift=1
fi

if [ "$drift" -eq 0 ]; then
    echo "check_versions: OK"
    echo "  suite=$SUITE  plugin=$PLUGIN  plugin-lite=$PLUGIN_LITE  settings-schema=$SETTINGS_SCHEMA  hooks=$HOOKS"
    exit 0
fi

echo "" >&2
echo "check_versions: drift detected. Update consumers to match VERSION_MAP.yml," >&2
echo "or run scripts/sync_versions.sh to auto-propagate map values to consumers." >&2
exit 2
