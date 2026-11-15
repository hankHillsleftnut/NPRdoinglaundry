#!/bin/bash
# B.test-signin (change 32): launch a DEBUG build on a simulator, signed in as a test account.
#
#   scripts/test-signin/launch.sh [-s <simulator udid or name | booted>] [-k <account key>] [-f <env file>] [-- <more launch arguments>]
#
#   -s   the simulator (default: booted). The debug app must already be installed on it.
#   -k   which test account: 1-32 lowercase letters, digits or dashes (default: TEST_SIGNIN_KEY in the file, else "agent").
#        Each key is its own account on the server (`dev-test-user:seed-<key>`). The server opens only the accounts on
#        its list (TEST_SIGNIN_KEYS; by default agent, fresh, day-one, month, new-user) and answers 400 for any other.
#   -f   the credentials file (default: $RETRO_TEST_SIGNIN_FILE, else ~/.config/retrospect/test-signin.env).
#        It lives OUTSIDE every repo so it can never be committed. Copy test-signin.env.example there and fill it in.
#   --   anything after it goes to the app as launch arguments (for example: -- -Environment local).
#
# The secret is read from the file, handed to the app through the simulator's environment for this one launch,
# and never printed, logged or written anywhere. Release builds ignore all of this: the code is not in them.
set -eu
set +x

SIM=booted
KEY=""
FILE="${RETRO_TEST_SIGNIN_FILE:-$HOME/.config/retrospect/test-signin.env}"
BUNDLE=com.shauryanarang.Retrospect

while [ $# -gt 0 ]; do
  case "$1" in
    -s) SIM="${2:?-s needs a simulator}"; shift 2 ;;
    -k) KEY="${2:?-k needs an account key}"; shift 2 ;;
    -f) FILE="${2:?-f needs a file}"; shift 2 ;;
    --) shift; break ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "test sign-in: unknown option $1 (see --help)" >&2; exit 2 ;;
  esac
done

[ -f "$FILE" ] || { echo "test sign-in: no credentials file at $FILE. Copy scripts/test-signin/test-signin.env.example there and fill it in." >&2; exit 2; }
# The file must not sit inside a git checkout (where it could be committed) and must be readable by you alone.
if git -C "$(dirname "$FILE")" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "test sign-in: $FILE is inside a git checkout. Move it out (for example to ~/.config/retrospect/)." >&2; exit 2
fi
MODE=$(stat -f '%Lp' "$FILE" 2>/dev/null || stat -c '%a' "$FILE")
case "$MODE" in 600|400) ;; *) echo "test sign-in: $FILE is readable by others (mode $MODE). Run: chmod 600 \"$FILE\"" >&2; exit 2 ;; esac

# Read KEY=VALUE lines without running the file as a script.
read_value() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$FILE" | tail -1 | sed -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"; }
SECRET="$(read_value TEST_SIGNIN_SECRET)"
[ -n "$KEY" ] || KEY="$(read_value TEST_SIGNIN_KEY)"
[ -n "$KEY" ] || KEY=agent

case "$SECRET" in
  ""|*REPLACE*|*replace*|*your-*|*placeholder*) echo "test sign-in: TEST_SIGNIN_SECRET in $FILE is empty or still the placeholder." >&2; exit 2 ;;
esac
[ "${#SECRET}" -ge 32 ] || { echo "test sign-in: TEST_SIGNIN_SECRET must be 32 characters or more (it is ${#SECRET})." >&2; exit 2; }
printf '%s' "$KEY" | grep -Eq '^[a-z0-9-]{1,32}$' || { echo "test sign-in: the account key must be 1-32 lowercase letters, digits or dashes." >&2; exit 2; }

echo "test sign-in: launching $BUNDLE on '$SIM' as test account '$KEY' (secret read from the file, not shown)"
SIMCTL_CHILD_RETRO_TEST_SIGNIN_SECRET="$SECRET" SIMCTL_CHILD_RETRO_TEST_SIGNIN_KEY="$KEY" \
  xcrun simctl launch --terminate-running-process "$SIM" "$BUNDLE" -TestSignIn "$KEY" "$@"
echo "test sign-in: what happened is in the log:"
echo "  xcrun simctl spawn $SIM log show --last 2m --predicate 'category == \"test-signin\"' --info --style compact"
