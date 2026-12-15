#!/usr/bin/env bash
set -Eeuo pipefail

here=$(cd "$(dirname "$0")" && pwd)
watch=$here/../../host/usr/local/bin/bishy-dev-watch
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

old=1111111111111111111111111111111111111111
new=2222222222222222222222222222222222222222

mkdir "$work/bin"
cat >"$work/bin/docker" <<'FAKE'
#!/usr/bin/env bash
case "$1 ${2:-}" in
"buildx imagetools") echo "$FAKE_DEVELOP" ;;
"ps --filter") [[ -z $FAKE_RUNNING ]] || echo "$FAKE_RUNNING" ;;
*) echo "unexpected: $*" >&2; exit 2 ;;
esac
FAKE
cat >"$work/bin/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >>"$FAKE_LOG"
while [[ $# -gt 0 ]]; do
    [[ $1 == --config ]] && cat "$2" >"$FAKE_LOG.config"
    shift
done
FAKE
chmod +x "$work/bin/docker" "$work/bin/curl"

export DOCKER=$work/bin/docker CURL=$work/bin/curl FAKE_LOG=$work/calls STATE=$work/dispatched

run() {
    : >"$FAKE_LOG"
    FAKE_DEVELOP=$1 FAKE_RUNNING=$2 "$watch" >"$work/out" 2>&1
}

check() {
    local name=$1
    shift
    if "$@"; then echo "ok   $name"; else echo "FAIL $name"; failures=$((failures + 1)); fi
}


unset GH_DISPATCH_TOKEN
run "$new" "$old"
check "without a token it logs and stays inert" grep -q 'GH_DISPATCH_TOKEN is not set' "$work/out"
check "without a token nothing is dispatched" bash -c "! grep -q . '$FAKE_LOG'"

export GH_DISPATCH_TOKEN=test-token
run "$old" "$old"
check "the running revision is not dispatched again" bash -c "! grep -q . '$FAKE_LOG'"

run "$new" "$old"
check "a new develop revision is dispatched" grep -q -- '/dispatches$' "$FAKE_LOG"
check "the dispatch targets main" grep -qx '{"ref":"main"}' "$FAKE_LOG"
check "the token is passed in a config file" grep -qx 'header = "Authorization: Bearer test-token"' "$FAKE_LOG.config"
check "the token stays out of the arguments and the log" bash -c "! grep -q test-token '$FAKE_LOG' '$work/out'"
check "the dispatched revision is recorded" grep -qx "$new" "$STATE"

run "$new" "$old"
check "a revision already dispatched is not dispatched twice" bash -c "! grep -q . '$FAKE_LOG'"

rm -f "$STATE"
run "$new" ""
check "nothing running is deployed" grep -q -- '/dispatches$' "$FAKE_LOG"

if FAKE_DEVELOP=latest FAKE_RUNNING=$old "$watch" >"$work/out" 2>&1; then
    check "an image without a revision label fails" false
else
    check "an image without a revision label fails" true
fi

exit $((failures > 0))
