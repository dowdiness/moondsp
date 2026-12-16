#!/usr/bin/env bash
set -euo pipefail

spec=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$spec/arena.qnt" "$spec/followers.qnt" "$spec/selection.qnt" "$spec/binding.qnt" "$spec/mailbox.qnt" "$spec/runs.qnt" "$spec/publisher.qnt" .
quint() { npx --yes @informalsystems/quint@0.35.0 "$@"; }
verify() {
  quint verify "$model" --backend tlc --tlc-config "$spec/tlc.json" --verbosity 3 "$@"
}

model=arena.qnt
quint typecheck "$model"
verify --invariant safe --temporal responds,drains

# A tool failure is not a witness. Require the expected TLC violation as well.
counterexample() {
  local name=$1 pattern=$2
  shift 2
  if verify "$@" >trace.log 2>&1 || ! grep -q 'found a counterexample' trace.log ||
      ! grep -q "$pattern" trace.log; then
    cat trace.log >&2
    echo "Missing expected counterexample: $name" >&2
    exit 1
  fi
  echo "Confirmed: $name"
}
for step in promoteTail readTail rejectBase expireBase earlyGrant \
    unsealedRead stalePredecessor partial overwrite earlyImage forgetVoice retry earlyAck badReject reconnect twice; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample preReserve 'Temporal propert.*violated' --step preReserve --invariant safe --temporal preResponds
counterexample unfair 'Temporal propert.*violated' --temporal unconditional
for inv in noConcurrent noFull noReturn noReuse noStopAck noExpiry; do
  counterexample "$inv" 'Invariant .* is violated' --invariant "$inv"
done

model=followers.qnt
quint typecheck "$model"
verify --invariant safe
counterexample shortArena 'Invariant .* is violated' --init shortArena --invariant hasGrant
for step in mixed dedup dropLast grantCarry grantTail retarget replay staleSteal dropRelease flushReject omitCarry repeatCarry currentOnly oldEnd; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample noEndTransfer 'Invariant .* is violated' --step finalBatch --invariant noEndTransfer
for inv in noHeldCarry noSharedTail noFinalCarry; do
  counterexample "$inv" 'Invariant .* is violated' --invariant "$inv"
done

model=selection.qnt
quint typecheck "$model"
verify --invariant safe
for step in early partial aliasing; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample noRetainedReader 'Invariant .* is violated' --invariant noRetainedReader

model=binding.qnt
quint typecheck "$model"
verify --invariant safe
for step in resetFirst release reject steal foreign alias omitTail omitCarry; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
for inv in noShared noFull; do
  counterexample "$inv" 'Invariant .* is violated' --invariant "$inv"
done

model=mailbox.qnt
quint typecheck "$model"
verify --invariant safe --temporal settles
for step in lost twice stale; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample noLazy 'Invariant .* is violated' --invariant noLazy

model=runs.qnt
quint typecheck "$model"
verify --invariant safe --temporal drains
for step in retain late stale idle expired clearBase phase; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample stall 'Temporal propert.*violated' --step stall --invariant safe --temporal stalled

model=publisher.qnt
quint typecheck "$model"
verify --invariant safe --temporal settles
for step in lost escape late reject stale early; do
  counterexample "$step" 'Invariant .* is violated' --step "$step" --invariant safe
done
counterexample cold 'Invariant .* is violated' --invariant cold
counterexample noWait 'Invariant .* is violated' --invariant noWait
