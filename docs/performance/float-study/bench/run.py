"""Build the Linux host model in scratch; write CSV and build metadata in --out."""
import argparse
import csv
import datetime
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import platform
import random
import statistics
import subprocess
import tempfile

here = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--out', type=Path)
args = parser.parse_args()
scratch = Path(tempfile.mkdtemp(prefix='moondsp-float-study-'))
print(f'Executable: {scratch / "host"}', flush=True)
if args.out is None:
    args.out = scratch / 'results'
args.out.mkdir(exist_ok=True, parents=True)
exe = scratch / 'host'
cc = os.environ.get('CXX', 'g++')
flags = '-std=c++17 -O3 -fno-fast-math -ffp-contract=off -Wall -Wextra'.split()
subprocess.run([cc, *flags, here / 'host.cpp', '-o', exe], check=True)
cpu = min(os.sched_getaffinity(0))
os.sched_setaffinity(0, {cpu})
modes = ['f64', 'f32', 'mixed', 'q32']
kernels = ['osc', 'filter', 'env', 'delay', 'pm', 'fm', 'poly8']
rates = [44100, 48000, 96000]
blocks = [64, 128, 512]
seed, frames, reps = 731, 524288, 7


def measure(job, mode, kernel, sr, block, count):
    cmd = [exe, job, mode, kernel, str(sr), str(block), str(count), str(seed)]
    values = list(map(float, subprocess.check_output(cmd, text=True).split()))
    assert all(map(math.isfinite, values)), cmd
    return values


def write(name, header, rows):
    with (args.out / name).open('w', newline='') as f:
        w = csv.writer(f, lineterminator='\n')
        w.writerow(header.split())
        w.writerows(rows)


cases = list(itertools.product(modes, kernels, rates, blocks))
samples = {key: [] for key in cases}
rng = random.Random(seed)
for _ in range(reps):
    rng.shuffle(cases)
    for key in cases:
        samples[key].append(measure('time', *key, frames))
rows = []
for key, values in samples.items():
    times, checks, sizes = zip(*values)
    assert len(set(checks)) == len(set(sizes)) == 1 and checks[0] != 0
    rows.append([*key, statistics.median(times), int(sizes[0]), checks[0], *times])
write('timing.csv', 'mode kernel rate block median_ns_per_frame fixture_bytes last_block_sum '
      + ' '.join(f'ns{i+1}' for i in range(reps)), rows)

rows = []
for m, k, r in itertools.product(modes, kernels, rates):
    values = measure('error', m, k, r, 1, r * 4)
    rows.append([m, k, r, r * 4, *values])
write('precision.csv', 'mode kernel rate frames rms_error peak_error reference_rms', rows)
rows = []
for m, r in itertools.product(modes, rates):
    results = measure('edge', m, 'osc', r, 1, r*10)
    for i, test in enumerate(['slow_phase_cycles', 'slow_filter', 'slow_release']):
        rows.append([m, r, r*10, test, results[i], results[i+3], abs(results[i]-results[i+3])])
write('edges.csv', 'mode rate frames test observed analytic abs_error', rows)
info = dict(utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
            compiler=subprocess.check_output([cc, '--version'], text=True).splitlines()[0],
            platform=platform.platform(), flags=flags, pinned_logical_cpu=cpu,
            cpu_model=next(x.split(':')[1].strip() for x in Path('/proc/cpuinfo').read_text().splitlines()
                           if x.startswith('model name')), seed=seed, timed_frames=frames,
            warmup_frames=8192, reps=reps, source_sha256=hashlib.sha256((here/'host.cpp').read_bytes()).hexdigest())
(args.out / 'run.json').write_text(json.dumps(info, indent=2)+'\n')
