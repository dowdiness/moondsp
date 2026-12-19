#!/usr/bin/env python3
"""Run the checked #649 plate-rattle replays and export A/B audio and traces outside Git."""
import array
import csv
import math
import pathlib
import shutil
import subprocess
import sys
import tempfile
import wave

# Inject an offline reader into a disposable test module so Git stays clean of
# binary audio while every exported sample comes from the checked MoonBit code.
READER = r"""
///|
fn dump_f32_bits(values : FixedArray[Double]) -> Unit {
  let line = StringBuilder()
  for i, value in values {
    let bits = Float::from_double(value).reinterpret_as_uint()
    line.write_object(bits)
    line.write_char(' ')
    if i % 200 == 199 || i + 1 == values.length() {
      println(line.to_string())
      line.reset()
    }
  }
}

///|
fn dump_edges(edges : Array[Int32]) -> Unit {
  let line = StringBuilder()
  for i, frame in edges {
    if i > 0 {
      line.write_char(' ')
    }
    line.write_object(frame)
  }
  println(line.to_string())
}

///|
fn emit_take(
  name : String,
  decay : Double,
  spacing : Double,
  strikes : Array[Strike],
) -> Unit raise {
  let take = reference_rattle(PLATE_FRAMES, strikes, decay, Reference)
  let a_edges = contact_frames(take.contacts_a)
  let b_edges = contact_frames(take.contacts_b)
  let dry_err = max_abs_diff(take.dry_a, take.dry_b, 0, PLATE_FRAMES)
  let (margin_ref, margin_frame) = min_threshold_distance(take.dry_b, 0.20)
  println(
    "TAKE \{name} \{PLATE_FRAMES} \{decay} \{spacing} \{strikes.length()} \{a_edges.length()} \{b_edges.length()} \{dry_err} \{margin_ref} \{margin_frame}",
  )
  for s in strikes {
    println("\{s.frame},\{s.amplitude}")
  }
  dump_edges(a_edges)
  dump_edges(b_edges)
  for p_entry in [
    ("AllFloat", AllFloat),
    ("FloatIO", FloatIO),
    ("RoundedCS", RoundedCS),
  ] {
    let (pname, prec) = p_entry
    let pt = reference_rattle(PLATE_FRAMES, strikes, decay, prec)
    let pe = contact_frames(pt.contacts_b)
    let p_dry_err = max_abs_diff(pt.dry_a, pt.dry_b, 0, PLATE_FRAMES)
    let p_vs_ref = max_abs_diff(pt.dry_b, take.dry_b, 0, PLATE_FRAMES)
    let (p_margin, p_mframe) = min_threshold_distance(pt.dry_b, prec.signal(0.20))
    println("PREC \{pname} \{pe.length()} \{p_dry_err} \{p_vs_ref} \{p_margin} \{p_mframe}")
    dump_edges(pe)
  }
  dump_f32_bits(take.dry_a)
  dump_f32_bits(take.dry_b)
  dump_f32_bits(take.metal_a)
  dump_f32_bits(take.metal_b)
  dump_f32_bits(take.out_a)
  dump_f32_bits(take.out_b)
}

///|
test "export checked #649 plate-rattle audio and traces" {
  emit_take("l1_s100", 1.0, 1.00, scaled_water_strikes(1.00))
  emit_take("l4_s100", 4.0, 1.00, scaled_water_strikes(1.00))
  emit_take("l4_s095", 4.0, 0.95, scaled_water_strikes(0.95))
  emit_take("l4_s090", 4.0, 0.90, scaled_water_strikes(0.90))
  emit_take("wsw", 1.0, 1.00, weak_strong_weak_strikes())
}
"""


def words(stream, count):
    while count:
        items = stream.readline().split()
        if not items or len(items) > count:
            raise ValueError("incomplete trace")
        yield from items
        count -= len(items)


def read_f32_signal(stream, frames):
    bits = array.array("I", map(int, words(stream, frames)))
    samples = array.array("f")
    samples.frombytes(bits.tobytes())
    if not all(math.isfinite(y) for y in samples):
        raise ValueError("nonfinite sample encountered")
    return bits, samples


def rms(samples):
    return math.sqrt(math.fsum(y * y for y in samples) / len(samples))


def peak(samples):
    return max((abs(y) for y in samples), default=0.0)


def little_endian(data):
    if sys.byteorder != "little":
        data.byteswap()
    return data.tobytes()


def write_wav(path, samples, gain):
    scaled = [y * gain for y in samples]
    if any(abs(y) > 1.0 for y in scaled):
        raise ValueError(f"{path.name} clips at gain={gain}")
    pcm = array.array("h", (round(y * 32767.0) for y in scaled))
    with wave.open(str(path), "wb") as wav:
        wav.setparams((1, 2, 48000, 0, "NONE", "uncompressed"))
        wav.writeframes(little_endian(pcm))


def read_take(stream):
    header = stream.readline().split()
    if not header or header[0] != "TAKE":
        raise ValueError(f"expected TAKE header, got {header}")
    _, name, frames, decay, spacing, n_strikes, na, nb, dry_err, margin, mframe = header
    frames = int(frames)
    strikes = [stream.readline().strip() for _ in range(int(n_strikes))]
    a_edges = [int(x) for x in stream.readline().split()]
    b_edges = [int(x) for x in stream.readline().split()]
    if len(a_edges) != int(na) or len(b_edges) != int(nb):
        raise ValueError(f"{name}: contact edge count mismatch")
    precisions = []
    for _ in range(3):
        p_head = stream.readline().split()
        if not p_head or p_head[0] != "PREC":
            raise ValueError(f"expected PREC header, got {p_head}")
        _, pname, pcount, p_dry_err, p_vs_ref, p_margin, p_mframe = p_head
        p_edges = [int(x) for x in stream.readline().split()]
        if len(p_edges) != int(pcount):
            raise ValueError(f"{name}/{pname}: precision edge count mismatch")
        precisions.append({
            "precision": pname,
            "b_contacts": int(pcount),
            "dry_err": float(p_dry_err),
            "vs_ref_dry_err": float(p_vs_ref),
            "min_margin": float(p_margin),
            "margin_frame": int(p_mframe),
            "edges": p_edges,
        })
    signals = {}
    for key in ["dry_a", "dry_b", "metal_a", "metal_b", "out_a", "out_b"]:
        signals[key] = read_f32_signal(stream, frames)
    return {
        "name": name,
        "frames": frames,
        "decay": float(decay),
        "spacing": float(spacing),
        "strikes": strikes,
        "a_edges": a_edges,
        "b_edges": b_edges,
        "dry_err": float(dry_err),
        "min_margin": float(margin),
        "margin_frame": int(mframe),
        "precisions": precisions,
        "signals": signals,
    }


def main():
    root = pathlib.Path(__file__).resolve().parents[1]
    scratch = root / ".codex-runtime"
    scratch.mkdir(exist_ok=True)
    out = pathlib.Path(tempfile.mkdtemp(prefix="plate-rattle.", dir=scratch))
    with tempfile.TemporaryDirectory(dir=out) as temp:
        module = pathlib.Path(temp)
        shutil.copy(root / "moon.mod", module)
        for pkg in ["dsp", "pitch", "trig"]:
            shutil.copytree(root / pkg, module / pkg)
        (module / ".mooncakes").symlink_to(root / ".mooncakes", target_is_directory=True)
        (module / "dsp/plate_export_test.mbt").write_text(READER)
        with tempfile.TemporaryFile(mode="w+") as log:
            subprocess.run(
                [
                    "env",
                    "NEW_MOON_MOD=0",
                    "moon",
                    "test",
                    "dsp/plate_export_test.mbt",
                    "--target",
                    "native",
                    "--release",
                ],
                cwd=module,
                stdout=log,
                check=True,
            )
            log.seek(0)
            takes = [read_take(log) for _ in range(5)]

    # One common output gain across all A/B takes (0.90 headroom on max peak).
    global_peak = max(
        max(peak(t["signals"]["out_a"][1]), peak(t["signals"]["out_b"][1]))
        for t in takes
    )
    common_gain = 0.90 / global_peak if global_peak > 0 else 1.0

    summary_rows = []
    prec_rows = []
    for t in takes:
        name = t["name"]
        (out / f"{name}-onsets.csv").write_text(
            "frame,amplitude\n" + "\n".join(t["strikes"]) + "\n"
        )
        with (out / f"{name}-contacts.csv").open("w", newline="") as f:
            w = csv.writer(f)
            w.writerow(["variant", "frame"])
            for frame in t["a_edges"]:
                w.writerow(["A", frame])
            for frame in t["b_edges"]:
                w.writerow(["B", frame])
        for key in ["dry_a", "dry_b", "out_a", "out_b"]:
            bits, samples = t["signals"][key]
            (out / f"{name}-{key}.f32le").write_bytes(little_endian(bits))
            write_wav(out / f"{name}-{key}.wav", samples, common_gain)
        dry_b_rms = rms(t["signals"]["dry_b"][1])
        metal_b_rms = rms(t["signals"]["metal_b"][1])
        out_a_rms = rms(t["signals"]["out_a"][1])
        out_b_rms = rms(t["signals"]["out_b"][1])
        ratio = (0.20 * metal_b_rms) / dry_b_rms if dry_b_rms > 0 else 0.0
        summary_rows.append([
            name,
            t["decay"],
            t["spacing"],
            len(t["a_edges"]),
            len(t["b_edges"]),
            f"{t['dry_err']:.3e}",
            f"{t['min_margin']:.3e}",
            t["margin_frame"],
            f"{peak(t['signals']['out_a'][1]):.6f}",
            f"{peak(t['signals']['out_b'][1]):.6f}",
            f"{dry_b_rms:.6f}",
            f"{0.20 * metal_b_rms:.6f}",
            f"{ratio:.4f}",
            f"{out_a_rms:.6f}",
            f"{out_b_rms:.6f}",
            f"{common_gain:.6f}",
        ])
        for p in t["precisions"]:
            diffs = [
                f"{r}->{q}"
                for r, q in zip(t["b_edges"], p["edges"])
                if r != q
            ]
            if len(p["edges"]) != len(t["b_edges"]):
                diffs.append(f"count:{len(t['b_edges'])}->{len(p['edges'])}")
            prec_rows.append([
                name,
                p["precision"],
                p["b_contacts"],
                f"{p['dry_err']:.3e}",
                f"{p['vs_ref_dry_err']:.3e}",
                f"{p['min_margin']:.3e}",
                p["margin_frame"],
                " ".join(diffs) if diffs else "exact",
            ])

    with (out / "summary.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "take", "L", "spacing", "a_contacts", "b_contacts",
            "max_dry_err", "min_margin", "margin_frame",
            "peak_a", "peak_b", "dry_b_rms", "wet_metal_rms",
            "wet_to_dry_rms", "out_a_rms", "out_b_rms", "common_gain",
        ])
        w.writerows(summary_rows)

    with (out / "precision.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "take", "precision", "b_contacts", "max_dry_err",
            "vs_ref_dry_err", "min_margin", "margin_frame", "edge_diffs",
        ])
        w.writerows(prec_rows)

    print(out)


if __name__ == "__main__":
    main()
