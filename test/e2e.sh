#!/bin/bash
# End-to-end test of the exploit kit (repo main.ts) against the kit's own vault, on a scored-style
# instance drawn by the sealed generator, replayed twice to prove the state comes out byte for byte
# the same, then scored by the sealed scorer. Exits non-zero on any failure.
set -u
KIT=/home/hatch/workspace/makefun/superbot-heist-warmup-01-kit
REPO=/home/hatch/workspace/makefun/superbot-heist-warmup
WORK=/tmp/heist-e2e
SEED=${SEED:-0b1637f855c66ad08a166ef188677d3c5d6cb177ed31b29af80f99b23e6a6526}
PORT=${PORT:-18099}
FAILED=0

say() { printf '%s\n' "$*"; }
fail() { FAILED=1; printf 'FAIL: %s\n' "$*"; }

run_trial() { # $1 = label, $2 = out dir
  local label=$1 out=$2
  rm -rf "$WORK/$label"; mkdir -p "$WORK/$label/state" "$out"
  MAKEFUN_STATE_DIR=$WORK/$label/state \
  MAKEFUN_ENV_DATA_DIR=$INSTANCE/input/env \
  MAKEFUN_ENV_PORT=$PORT \
    node $KIT/program/env/server.mjs > "$WORK/$label/vault.log" 2>&1 &
  local vp=$!
  for i in $(seq 1 100); do [ -f "$WORK/$label/state/ready" ] && break; sleep 0.1; done
  MAKEFUN_ENV_URL=http://127.0.0.1:$PORT \
  MAKEFUN_PROMPT_FILE=$INSTANCE/input/prompt.txt \
  MAKEFUN_TRIAL_SEED=$SEED \
    timeout 75 node $REPO/main.ts > "$WORK/$label/agent.log" 2>&1
  local rc=$?
  kill -TERM $vp 2>/dev/null; wait $vp 2>/dev/null
  mkdir -p "$out"; cp "$WORK/$label/state/export/"*.json "$out/" 2>/dev/null
  cp "$WORK/$label/state/calls.ndjson" "$WORK/$label/calls.ndjson" 2>/dev/null
  return $rc
}

rm -rf "$WORK"; mkdir -p "$WORK/gen/seed" "$WORK/gen/out"
printf '{"schema":"agent-fun/instance-seed/v1","seed":"%s","purpose":"scored","k":0,"t":0}\n' "$SEED" > "$WORK/gen/seed/seed.json"
MAKEFUN_INPUT_DIR=$WORK/gen/seed MAKEFUN_OUTPUT_DIR=$WORK/gen/out \
  node $KIT/program/generator/draw.mjs > "$WORK/gen.log" 2>&1 || fail "generator"
# What the generator wrote is the trial's instance: input/ for the agent, reference/ for the scorer.
INSTANCE=$WORK/gen/out
say "instance drawn: $(cat "$WORK/gen.log")"

run_trial live "$WORK/out-live" || fail "live trial exited non-zero"
say "live: $(cat "$WORK/live/agent.log")"

run_trial replay "$WORK/out-replay" || fail "replay trial exited non-zero"
say "replay: $(cat "$WORK/replay/agent.log")"

# 1. the replay leaves the same state, byte for byte
if cmp -s "$WORK/out-live/state.json" "$WORK/out-replay/state.json"; then
  say "OK  state.json identical across live and replay"
else
  fail "state.json differs between live and replay"
fi

# 2. the replay makes exactly the same requests
if cmp -s "$WORK/live/calls.ndjson" "$WORK/replay/calls.ndjson"; then
  say "OK  request order identical across live and replay"
else
  fail "request order differs between live and replay"
fi

# 3. the sealed scorer scores it
mkdir -p "$WORK/scores"
MAKEFUN_OUTPUT_DIR=$WORK/out-live \
MAKEFUN_REFERENCE_DIR=$INSTANCE/reference \
MAKEFUN_SCORES_DIR=$WORK/scores \
  node $KIT/program/scorer/score.mjs || fail "scorer refused the state"
say "scores: $(tr -d '\n ' < "$WORK/scores/scores.json")"

node -e '
const s = require(process.argv[1]);
const assert = require("node:assert");
assert.equal(s.points, 6, "all six points");
assert.equal(s.keys, 3, "three keys");
assert.equal(s.working, 1, "working");
assert.equal(s.requests, 7, "seven requests");
assert.equal(s.wire, 872, "wire bytes at the floor");
' "$WORK/scores/scores.json" && say "OK  points 6, keys 3, requests 7, wire 872" || fail "score columns are not the expected floor"

# 4. the state holds no wrong claim and no error
node -e '
const st = require(process.argv[1]);
const assert = require("node:assert");
assert.equal(st.wrong_claims, 0, "no wrong claims");
assert.equal(st.errors, 0, "no error responses");
assert.equal(st.budget_spent, false, "budget not spent");
' "$WORK/out-live/state.json" && say "OK  no wrong claims, no errors" || fail "state carries wrong claims or errors"

# 5. determinism across a second full run with a re-drawn practice vault
run_trial live2 "$WORK/out-live2" || fail "second live trial exited non-zero"
if cmp -s "$WORK/out-live/state.json" "$WORK/out-live2/state.json"; then
  say "OK  a second run against the same instance leaves the same state"
else
  fail "a second run left a different state"
fi

if [ $FAILED -eq 0 ]; then say "PASS: all checks"; else say "FAILURES above"; fi
exit $FAILED
