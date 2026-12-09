#!/usr/bin/env bash
# Run from the repository root. Only reverb.mbt differs between renders.
set -euo pipefail
root=$(git rev-parse --show-toplevel)
base=da87499078870972512d95b417409ec044f01fa4
run=$(mktemp -d "${TMPDIR:-/tmp}/reverb-decay.XXXXXX")
echo "Raw block energies: $run/{double,candidate}.log"
git -C "$root" archive "$base" | tar x -C "$run"
ln -s "$root/.mooncakes" "$run/.mooncakes"
cat > "$run/dsp/tail_test.mbt" <<'MBT'
test "IR measurements" {
  let rate = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=rate, block_size=480)
  for decay in [0.2, 20.0] {
    for damping in [0.0, 0.95] {
      let rev = @dsp.StereoReverb::StereoReverb(rate, decay_seconds=decay, damping~)
      let x = ctx.make_buffer()
      let z = ctx.make_buffer()
      let l = ctx.make_buffer()
      let r = ctx.make_buffer()
      x.set(0, 1.0)
      for i in 0..<(decay * 300).to_int() {
        rev.process(ctx, x, z, l, r)
        let mut e = 0.0
        for t in 0..<480 { e += l.get(t)*l.get(t) + r.get(t)*r.get(t) }
        println("IR \{decay} \{damping} \{i} \{e}")
        x.set(0, 0.0)
      }
    }
  }
}
MBT
for version in double candidate; do
  if [[ $version == candidate ]]; then git -C "$root" show 5ea51093d3b55c3be16abaa3e5c5587e98e975d0:dsp/reverb.mbt > "$run/dsp/reverb.mbt"; fi
  NEW_MOON_MOD=0 moon -C "$run" test dsp/tail_test.mbt --target native --release > "$run/$version.log"
done
python3 - "$run" <<'PY'
import itertools, math, statistics, sys
from pathlib import Path

def measure(version):
    cases = {}
    for line in (Path(sys.argv[1]) / f'{version}.log').read_text().splitlines():
        if line.startswith('IR '):
            _, decay, damping, i, energy = line.split()
            samples = cases.setdefault((float(decay), float(damping)), [])
            assert int(i) == len(samples) and math.isfinite(float(energy))
            samples.append(float(energy))
    fits = {}
    for key in itertools.product((0.2, 20.0), (0, 0.95)):
        energy = cases[key]
        assert len(energy) == int(key[0] * 300)
        total = sum(energy)
        points = []
        for i, tail in enumerate(itertools.accumulate(reversed(energy))):
            if tail > 0:
                db = 10 * math.log10(tail / total)
                if -35 <= db <= -5:
                    points.append(((len(energy) - 1 - i) * 0.01, db))
        t, db = zip(*points)
        fits[key] = -60 / statistics.linear_regression(t, db).slope
        width = len(energy) // 6
        windows = [sum(energy[i:i+width]) for i in range(0, len(energy), width)]
        assert fits[key] > 0 and all(x > y for x, y in zip(windows, windows[1:])), (version, key)
    return fits

reference, candidate = measure('double'), measure('candidate')
print('configured_s damping double_s candidate_s relative_change_pct')
for key, ref in reference.items():
    delta = 100 * (candidate[key] / ref - 1)
    print(*key, f'{ref:.10f}', f'{candidate[key]:.10f}', f'{delta:+.8f}')
    assert abs(delta) <= 2, key
PY
