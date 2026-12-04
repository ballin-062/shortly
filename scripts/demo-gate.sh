#!/usr/bin/env bash
# Evidence 06: open a PR that the pipeline MUST block.
#   ./scripts/demo-gate.sh security   - adds a dependency with a fixable CRITICAL CVE -> Trivy gate fails
#   ./scripts/demo-gate.sh test       - breaks a unit test -> lint-test fails, nothing downstream runs
# Requires: gh (authenticated), a clean working tree, origin = your GitHub repo.
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:?usage: $0 security|test}"
[[ -z "$(git status --porcelain)" ]] || { echo "working tree not clean"; exit 1; }
base=$(git rev-parse --abbrev-ref HEAD)
branch="demo/gate-${mode}-$(date +%Y%m%d%H%M%S)"
git switch -c "$branch"

case "$mode" in
  security)
    # Django 2.2.0: CVE-2019-14234 (CVSS 9.8, CRITICAL), fixed in 2.2.4 -> "fixable", so the policy blocks it.
    echo "django==2.2.0  # DEMO ONLY: intentionally vulnerable to prove the Trivy gate" >> requirements.txt
    msg="demo: add vulnerable dependency (expect Trivy gate to FAIL)"
    ;;
  test)
    sed -i.bak 's/assert body\["service"\] == "shortly"/assert body["service"] == "intentionally-wrong"/' tests/test_api.py
    rm -f tests/test_api.py.bak
    msg="demo: break a unit test (expect lint-test to FAIL)"
    ;;
  *) echo "unknown mode $mode"; exit 1 ;;
esac

git commit -am "$msg"
git push -u origin "$branch"
gh pr create --base main --head "$branch" --title "$msg" \
  --body "Intentional failure to demonstrate the CI gate for evidence/06-ci-fail-gate.png. Do not merge."
git switch "$base"

echo
echo "Watch it fail:  gh run watch   (or the PR's Checks tab)"
echo "Afterwards:     gh pr close $branch --delete-branch"
