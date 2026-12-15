#!/usr/bin/env bash
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
weekly=$here/../../host/usr/local/bin/brief-weekly
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

cat >"$work/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_ARGS"
while (($#)); do
    [[ $1 != --config ]] || cat "$2" >>"$FAKE_CONFIG"
    shift
done
exit "${FAKE_EXIT:-0}"
FAKE
chmod +x "$work/curl"

export CURL=$work/curl FAKE_ARGS=$work/args FAKE_CONFIG=$work/config

run() {
    : >"$FAKE_ARGS"
    : >"$FAKE_CONFIG"
    status=0
    "$weekly" >"$work/out" 2>&1 || status=$?
}

check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}

unset GH_DISPATCH_TOKEN
run
check "without a token it fails" test "$status" -ne 0
check "without a token it names the missing key" grep -q 'GH_DISPATCH_TOKEN is not set' "$work/out"
check "without a token nothing is dispatched" test ! -s "$FAKE_ARGS"

export GH_DISPATCH_TOKEN=test-token
run
check "with a token it succeeds" test "$status" -eq 0
check "it dispatches once" test "$(grep -c '/dispatches$' "$FAKE_ARGS")" -eq 1
check "it dispatches weekly.yml of brief" grep -qx 'https://api.github.com/repos/Jubstaaa/brief/actions/workflows/weekly.yml/dispatches' "$FAKE_ARGS"
check "the dispatch targets main" grep -qx '{"ref":"main"}' "$FAKE_ARGS"
check "the token reaches curl through its config" grep -qx 'header = "Authorization: Bearer test-token"' "$FAKE_CONFIG"
check "the token is in neither the arguments nor the output" bash -c "! grep -q test-token '$FAKE_ARGS' '$work/out'"

FAKE_EXIT=22 run
check "a refused dispatch fails" test "$status" -eq 22

exit $((failures > 0))
