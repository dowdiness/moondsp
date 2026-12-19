#!/usr/bin/env python3
"""Run the private #396 replays and export checked signals outside Git."""
import array
import csv
import math
import pathlib
import shutil
import subprocess
import sys
import tempfile
import wave

# Inject only an offline reader into a disposable test package. drum_run
# compares both voices, the input clock and every Float bit before printing.
READER = r"""
///|
fn[T : Show] dump_values(values : FixedArray[T]) -> Unit {
  let line = StringBuilder()
  for i, value in values {
    line.write_object(value)
    line.write_char(' ')
    if i % 200 == 199 || i + 1 == values.length() {
      println(line.to_string())
      line.reset()
    }
  }
}

///|
test "export checked mono signals" {
  let fixed = drum_run(8.0, 0.0)
  let coupled = drum_run(8.0, 20.0)
  let matched = drum_run(coupled.mean_rate(), 0.0)
  for take in [fixed, coupled, matched] {
    println("TAKE \{take.frame} \{take.steps} \{take.base} \{take.gain} \{take.mean_rate()}")
    for i in 0..<take.steps {
      println("\{take.cells[i]},\{take.pattern[i % take.pattern.length()]}")
    }
    dump_values(take.rates)
    dump_values(take.audio.map(y => y.reinterpret_as_uint()))
  }
}
"""


def words(stream, count):
    while count:
        items = stream.readline().split()
        if not items or len(items) > count:
            raise ValueError("incomplete trace")
        yield from items
        count -= len(items)


def little_endian(data):
    if sys.byteorder != "little":
        data.byteswap()
    return data.tobytes()


def export(stream, out, name):
    tag, frames, cells, base, gain, mean = stream.readline().split()
    if tag != "TAKE" or int(frames) != 576000:
        raise ValueError("expected a full 12-second take")
    events = [stream.readline().strip() for _ in range(int(cells))]
    (out / f"{name}-cells.csv").write_text("frame,velocity\n" + "\n".join(events) + "\n")
    with (out / f"{name}-speed.csv").open("w") as rates:
        rates.write("first_frame,cells_per_second\n")
        for i, value in enumerate(words(stream, int(frames) // 48)):
            rates.write(f"{48*i},{value}\n")
    bits = array.array("I", map(int, words(stream, int(frames))))
    samples = memoryview(bits).cast("B").cast("f")
    if not all(math.isfinite(y) and abs(y) <= 1 for y in samples):
        raise ValueError(f"{name} would clip or contains nonfinite audio")
    peak = max(map(abs, samples))
    rms = math.sqrt(math.fsum(y * y for y in samples) / len(samples))
    pcm = array.array("h", (round(y * 32767) for y in samples))
    (out / f"{name}.f32le").write_bytes(little_endian(bits))
    with wave.open(str(out / f"{name}.wav"), "wb") as wav:
        wav.setparams((1, 2, 48000, 0, "NONE", "uncompressed"))
        wav.writeframes(little_endian(pcm))
    hits = sum(float(e.split(",")[1]) > 0 for e in events)
    return [name, base, gain, mean, cells, hits, peak, rms]


def main():
    root = pathlib.Path(__file__).resolve().parents[1]
    scratch = root / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = pathlib.Path(tempfile.mkdtemp(prefix="pm-drum.", dir=scratch))
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = pathlib.Path(temp)
        shutil.copy(root / "moon.mod", module)
        for pkg in ["dsp", "pitch", "trig"]:
            shutil.copytree(root / pkg, module / pkg)
        (module / ".mooncakes").symlink_to(root / ".mooncakes", target_is_directory=True)
        (module / "dsp/drum_export_test.mbt").write_text(READER)
        with tempfile.TemporaryFile(mode="w+") as log:
            subprocess.run(["env", "NEW_MOON_MOD=0", "moon", "test", "dsp/drum_export_test.mbt",
                            "--target", "native"], cwd=module, stdout=log, check=True)
            log.seek(0)
            rows = [export(log, out, name) for name in ["fixed", "coupled", "matched"]]
    with (out / "takes.csv").open("w", newline="") as results:
        table = csv.writer(results)
        table.writerow(["take", "base", "gain", "mean_rate", "cells", "hits", "peak", "rms"])
        table.writerows(rows)
    print(out)


if __name__ == "__main__":
    main()
