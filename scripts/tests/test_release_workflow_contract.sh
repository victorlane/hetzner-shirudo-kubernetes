#!/usr/bin/env bash

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
workflow="$repo_root/.github/workflows/publish-release.yaml"
lint_workflow="$repo_root/.github/workflows/lint_pr.yaml"
docs_workflow="$repo_root/.github/workflows/generate-docs.yaml"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

grep -Fq -- "- 'v*'" "$workflow" || fail "release workflow must accept only v-prefixed tags"
if grep -Eq '^[[:space:]]+workflow_dispatch:' "$workflow"; then
  fail "release workflow must not execute a caller-selected workflow definition"
fi
grep -Fq 'contents: write' "$workflow" || fail "release job needs explicit contents write permission"
grep -Fq 'pull-requests: read' "$workflow" || fail "generated release notes need pull-request read permission"
grep -Fq 'persist-credentials: false' "$workflow" || fail "release checkout credentials must not persist"
grep -Fq "test \"\$(grep -Ec '^## \\[Unreleased\\]$' CHANGELOG.md)\" -eq 1" "$workflow" \
  || fail "release publication must require exactly one Unreleased section"
grep -Fq "grep -Eq '[^[:space:]]' changelog_section.md" "$workflow" \
  || fail "release publication must reject empty reviewed notes"
grep -Fq 'uses: ncipollo/release-action@339a81892b84b4eeb0f6e744e4574d79d0d9b8dd # v1.21.0' "$workflow" \
  || fail "release publication action must remain commit-pinned"
if grep -Eq 'HCLOUD_TOKEN|terraform|packer|gh api|filter-release-pr-authors|format-release-coauthors' "$workflow"; then
  fail "tag publication must not repeat local infrastructure gates or custom contributor API processing"
fi

extract_line="$(grep -n 'name: Extract reviewed changelog' "$workflow" | cut -d: -f1)"
release_line="$(grep -n 'uses: ncipollo/release-action@' "$workflow" | cut -d: -f1)"
[[ "$extract_line" -lt "$release_line" ]] || fail "reviewed changelog extraction must precede publication"

grep -Fq 'scripts/tests/test_create_distribution.sh' "$lint_workflow" \
  || fail "pull-request CI omits createhsk distribution fixtures"
grep -Fq 'scripts/tests/test_generated_site_contract.sh' "$lint_workflow" \
  || fail "pull-request CI omits generated createhsk documentation checks"
grep -Eq 'apt-get install .*fish.*zsh' "$docs_workflow" \
  || fail "main docs CI must install every shell required by the launcher contract"
grep -Fq 'HSK_REQUIRE_OPTIONAL_SHELLS: "1"' "$docs_workflow" \
  || fail "main docs CI must fail when a documented shell verifier is unavailable"
grep -Fq 'HSK_REQUIRE_OPTIONAL_SHELLS: "1"' "$lint_workflow" \
  || fail "pull-request CI must fail when a documented shell verifier is unavailable"
grep -Fq 'scripts/tests/test_release_remote_branch_contract.sh' "$lint_workflow" \
  || fail "pull-request CI omits adversarial authoritative-branch fixtures"
grep -Fq 'scripts/tests/test_release_atomic_tag_push.sh' "$lint_workflow" \
  || fail "pull-request CI omits the atomic tag-push race fixture"
[[ ! -e "$repo_root/.github/workflows/trusted_hcloud_smoke.yaml" ]] \
  || fail "GitHub-hosted HCloud smoke must be removed"

printf 'PASS: GitHub release publication is tag-only and CI keeps the release and launcher gates.\n'
