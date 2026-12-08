#!/usr/bin/env bash
# Isolate storage width from arithmetic width. Neither tree is a release candidate.
set -eu -o pipefail
root=$(git rev-parse --show-toplevel)
base=7c7fcc048b4fba4728d2f048d88113ce71bf2ae8
target=${1:-native}
mkdir -p "$root/.amp/in/orb-backup"
run=$(mktemp -d "$root/.amp/in/orb-backup/graph-ab.XXXXXX")
echo "Results: $run"
for mode in double lanes32; do
  tree=$run/$mode
  mkdir "$tree"
  git -C "$root" archive "$base" | tar x -C "$tree"
  cp -a "$root/.mooncakes" "$tree/"
  if [[ $mode = lanes32 ]]; then
    # Keep scalar API and DSP arithmetic in Double; narrow only at storage.
    # The graph benchmark does not import an external Double array via adopt.
    sed -i -e 's/priv data : FixedArray\[Double\]/priv data : FixedArray[Float]/' \
      -e 's/{ data, }/{ data: FixedArray::makei(data.length(), i => Float::from_double(data[i])) }/' \
      -e 's/AudioBuffer::adopt(FixedArray::make(size, init))/{ data: FixedArray::make(size, Float::from_double(init)) }/' \
      -e 's/self.data.fill(value)/self.data.fill(Float::from_double(value))/' \
      -e 's/^  self.data\[index\]$/  self.data[index].to_double()/' \
      -e 's/self.data\[index\] = value/self.data[index] = Float::from_double(value)/' \
      -e 's/self.data.all(predicate)/self.data.all(x => predicate(x.to_double()))/' \
      -e 's/self.data.any(predicate)/self.data.any(x => predicate(x.to_double()))/' "$tree/dsp/buffer.mbt"
  fi
  cat >> "$tree/graph/graph_benchmark.mbt" <<'MBT'

///|
test "sample capture" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  let doc = build_bench_two_operator_nodes(true)
  let g = Dsp::compile(bench_unbound(AnalyzedGraph::analyze(doc)), ctx)
  for _ in 0..<16 {
    g.process(ctx)
    for i in 0..<128 { println("pcm \{g.left().get(i)}") }
  }
}
MBT
  (
    cd "$tree"
    NEW_MOON_MOD=0 moon test graph/graph_benchmark.mbt --filter 'sample capture' --target "$target" --release > "$run/$mode.log"
    grep '^pcm ' "$run/$mode.log" | cut -d' ' -f2 > "$run/$mode.pcm.txt"
    test "$(wc -l < "$run/$mode.pcm.txt")" = 2048
    NEW_MOON_MOD=0 moon bench graph/graph_benchmark.mbt --target "$target" --release -i 27 > "$run/$mode.bench"
    grep 'two_operators_modulated/' "$run/$mode.bench"
  )
done
python3 - "$run" <<'PY'
from pathlib import Path
import math, sys
root = Path(sys.argv[1]); a,b = ([float(x) for x in (root/(s+'.pcm.txt')).read_text().splitlines()] for s in ('double','lanes32'))
d = [x-y for x,y in zip(a,b)]; mse = sum(x*x for x in d)/len(d)
print(f'peak={max(map(abs,d)):.9g} rms={math.sqrt(mse):.9g} snr_db={10*math.log10(sum(x*x for x in a)/len(a)/mse):.5f}')
PY
