"""Render and level-match three takes of Countercurrent with the native CLI."""

import argparse
import json
from math import exp, log10, sin, sqrt, tau
from pathlib import Path
import struct
import subprocess
import wave

RATE = 48000


def record(path):
    # MIDI pitches per eighth note; the higher line answers on sixteenths.
    left = [64, 67, 71, 74, 72, 67, 69, 62]
    right = [83, 79, 76, 78, 79, 83, 81, 78]
    pcm = bytearray()
    for step, (lo, hi) in enumerate(zip(left, right)):
        a, b = [tau * 440 * 2 ** ((n - 69) / 12) for n in (lo, hi)]
        offset = 0.125 if step in (0, 2, 3, 5, 7) else 0.015
        for i in range(RATE // 4):
            t = i / RATE
            u = max(0, t - offset)
            fade = min(1, (0.25 - t) / 0.018)
            wood = sin(a * t + 1.6 * exp(-35 * t) * sin(2 * a * t))
            glass = sin(b * u) + 0.32 * exp(-40 * u) * sin(3.01 * b * u)
            l = wood * min(1, t / 0.004) * exp(-10 * t)
            r = glass * min(1, u / 0.002) * exp(-14 * u)
            pcm.extend(struct.pack("<hh", round(19500 * fade * l), round(21000 * fade * r)))
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "s16le", "-ar", str(RATE),
                    "-ac", "2", "-i", "pipe:0", "-bitexact", path], input=pcm, check=True)


def audio(path):
    data = path.read_bytes()
    if struct.unpack_from("<HHI", data, 20) != (1, 2, RATE):
        raise ValueError(f"expected stereo 48 kHz 16-bit WAV: {path}")
    return [(l / 32768, r / 32768)
            for l, r in struct.iter_unpack("<hh", memoryview(data)[data.index(b"data") + 8:])]


def measure(data, reference):
    peak = ll = rr = lr = mid = side = error = 0.0
    for (l, r), (a, b) in zip(data, reference, strict=True):
        peak = max(peak, abs(l), abs(r))
        ll += l * l
        rr += r * r
        lr += l * r
        mid += ((l + r) / 2) ** 2
        side += ((l - r) / 2) ** 2
        error += ((l + r - a - b) / 2) ** 2
    frames = len(data)
    rms = sqrt((mid + side) / frames)
    return dict(seconds=frames / RATE, peak=peak, rms=rms, mid_rms=sqrt(mid / frames),
                side_rms=sqrt(side / frames), correlation=lr / sqrt(ll * rr),
                mono_change_db=10 * log10(mid / (mid + side)), mono_error_vs_A=sqrt(error / frames))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    out = args.destination.resolve()
    out.mkdir(parents=True, exist_ok=True)
    score = Path(__file__).with_name("song.mini").read_text()
    renders = {}
    for take, channels in [("A", "mono"), ("B", "preserve"), ("C", "preserve")]:
        # A score's samples are those of the samples.json beside it.
        project = out / take
        project.mkdir(exist_ok=True)
        record(project / "tines.flac")
        sample = dict(name="tines", file="tines.flac", root="A4", channels=channels)
        (project / "samples.json").write_text(json.dumps({"samples": [sample]}, indent=2) + "\n")
        song = project / "song.mini"
        song.write_text(score if take != "C" else score.replace(".pan(0)", ".pan(sine.range(-0.8, 0.8).slow(2))"))
        raw = out / f"{take}.wav"
        subprocess.run([args.cli.resolve(), song, "-o", raw], check=True, stdout=subprocess.DEVNULL)
        renders[take] = audio(raw)
    # The takes may ring for different times after the song.
    shortest = min(map(len, renders.values()))
    renders = {take: frames[:shortest] for take, frames in renders.items()}
    results = {take: measure(frames, renders["A"]) for take, frames in renders.items()}

    # Match whole-song RMS while leaving peak headroom in every take.
    target = min(0.9 * m["rms"] / m["peak"] for m in results.values())
    for take, stats in results.items():
        gain = target / stats["rms"]
        stats["listening_gain"] = gain
        pcm = bytearray()
        for l, r in renders[take]:
            pcm.extend(struct.pack("<hh", round(l * gain * 32768), round(r * gain * 32768)))
        with wave.open(str(out / f"{take}-matched.wav"), "wb") as wav:
            wav.setparams((2, 2, RATE, 0, "NONE", "not compressed"))
            wav.writeframes(pcm)
    report = json.dumps(results, indent=2)
    (out / "levels.json").write_text(report + "\n")
    print(report)


if __name__ == "__main__":
    main()
