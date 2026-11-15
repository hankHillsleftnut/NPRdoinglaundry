#!/bin/bash
# The gitleaks rules' own test (security sweep 15 Nov, S2). CI's secrets job runs it before scanning a PR.
#
# Fills the fixtures in scripts/gitleaks-fixtures/ with a FAKE OpenAI project key, made here at run time so
# no file in the repo ever holds a string the rules match, then checks with the repo's .gitleaks.toml that
#   - the key in an Info.plist <string> is caught (the shape the default rules missed from Feb to Aug),
#   - the key in an .xcconfig is caught,
#   - a plist with no key (a build-setting reference) is clean.
# Exit 0 when all three hold.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="$ROOT/.gitleaks.toml"
FIX="$ROOT/scripts/gitleaks-fixtures"
command -v gitleaks >/dev/null || { echo "gitleaks-selftest: gitleaks is not installed"; exit 1; }
[ -f "$CONFIG" ] || { echo "gitleaks-selftest: no $CONFIG"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Not a key: a fixed made-up body after the prefix, split so this file never matches the rule itself.
FAKE_KEY="sk-""proj-""S2selftestNotARealKey0123456789abcdefXYZ"

mkdir -p "$WORK/leaky" "$WORK/clean"
sed "s|@FAKE_KEY@|$FAKE_KEY|" "$FIX/Info.plist.in" > "$WORK/leaky/Info.plist"
sed "s|@FAKE_KEY@|$FAKE_KEY|" "$FIX/Secrets.xcconfig.in" > "$WORK/leaky/Secrets.xcconfig"
cp "$FIX/Clean.plist.in" "$WORK/clean/Info.plist"

fail=0
set +e
gitleaks dir --no-banner --redact --config "$CONFIG" --report-format json --report-path "$WORK/leaky.json" "$WORK/leaky" >/dev/null 2>&1
leaky_rc=$?
gitleaks dir --no-banner --redact --config "$CONFIG" --report-format json --report-path "$WORK/clean.json" "$WORK/clean" >/dev/null 2>&1
clean_rc=$?
set -e

[ "$leaky_rc" = 1 ] || { echo "✗ gitleaks exited $leaky_rc on the leaky fixtures (want 1: leaks found)"; fail=1; }
for file in Info.plist Secrets.xcconfig; do
  if grep -q "\"RuleID\": \"openai-project-key\"" "$WORK/leaky.json" && grep -q "\"File\": \"[^\"]*leaky/$file\"" "$WORK/leaky.json"; then
    echo "✓ the fake sk-proj- key in $file is caught"
  else
    echo "✗ the fake sk-proj- key in $file was missed"; fail=1
  fi
done
if [ "$clean_rc" = 0 ]; then echo "✓ a plist with no key is clean"; else echo "✗ the clean plist was flagged (exit $clean_rc)"; fail=1; fi
exit $fail
