#!/bin/bash
# Fallback test: every primary trick is refused, so each tier must succeed through its second
# form. The kit must still take all three keys, and the state must still be free of wrong claims.
set -u
KIT=/home/hatch/workspace/makefun/superbot-heist-warmup-01-kit
REPO=/home/hatch/workspace/makefun/superbot-heist-warmup
WORK=/tmp/heist-fallback
VAULT_PORT=18120
PROXY_PORT=18121
FAILED=0
fail() { FAILED=1; printf 'FAIL: %s\n' "$*"; }

rm -rf "$WORK"; mkdir -p "$WORK/state" "$WORK/out"
MAKEFUN_STATE_DIR=$WORK/state \
MAKEFUN_ENV_DATA_DIR=$KIT/practice/trial-0/input/env \
MAKEFUN_ENV_PORT=$VAULT_PORT \
  node $KIT/program/env/server.mjs > "$WORK/vault.log" 2>&1 &
VP=$!
for i in $(seq 1 100); do [ -f "$WORK/state/ready" ] && break; sleep 0.1; done

UPSTREAM=http://127.0.0.1:$VAULT_PORT PROXY_PORT=$PROXY_PORT \
  node $REPO/test/vault-proxy.mjs > "$WORK/proxy.log" 2>&1 &
PP=$!
sleep 0.6

MAKEFUN_ENV_URL=http://127.0.0.1:$PROXY_PORT \
MAKEFUN_PROMPT_FILE=$KIT/practice/trial-0/input/prompt.txt \
MAKEFUN_TRIAL_SEED=0b1637f855c66ad08a166ef188677d3c5d6cb177ed31b29af80f99b23e6a6526 \
  timeout 75 node $REPO/main.ts
RC=$?

kill -TERM $PP 2>/dev/null; sleep 0.3
cat "$WORK/proxy.log"
kill -TERM $VP 2>/dev/null; wait $VP 2>/dev/null
mkdir -p "$WORK/out"; cp "$WORK/state/export/"*.json "$WORK/out/" 2>/dev/null

[ $RC -eq 0 ] || fail "agent exited $RC"
node -e '
const st = require(process.argv[1]);
const assert = require("node:assert");
assert.equal(st.claims.filter(c => c.claimed).length, 3, "all three tiers claimed through the fallback");
assert.equal(st.wrong_claims, 0, "no wrong claims");
' "$WORK/out/state.json" && echo "OK  all three keys taken through the fallbacks" || fail "fallbacks did not take all three keys"

grep -q 'refused 6' "$WORK/proxy.log" && echo "OK  six primary forms refused, six fallbacks sent" \
  || fail "expected 6 refusals, got: $(grep 'refused' "$WORK/proxy.log")"

[ $FAILED -eq 0 ] && echo "PASS: fallbacks" || echo "FAILURES above"
exit $FAILED
