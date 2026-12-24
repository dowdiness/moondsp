#!/usr/bin/env python3
"""Render #599 fixtures with a release CLI. Pass --baseline for pre-599 builds."""
import argparse
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import wave

from write_flac import write_flac_s16


def fixtures():
    for label, pair in zip('ABC', [(1, 0), (0, 1), (1, -1)]):
        yield label, [(0.5 * pair[0], 0.5 * pair[1]) if i == 240 else (0, 0)
                      for i in range(4800)]
    yield 'D', [(tone(i, 440), tone(i, 660)) for i in range(4800)]
    yield 'E', [({240: .5, 1259: -.35, 3599: .25}.get(i, 0),
                 {374: -.4, 1782: .5, 3011: -.3}.get(i, 0)) for i in range(4800)]
    yield 'F', [(bell(i, 523), bell(i - 7200, 784)) for i in range(48000)]


def tone(i, hz):
    return .45 * math.sin(math.tau * hz * i / 48000)


def bell(i, hz):
    return 0 if i < 0 else math.exp(-i / 8000) * (tone(i, hz) + .4 * tone(i, hz * 2.71))


def render(name, source, policy, score='s("forest")', pan='0', count=1):
    path = args.folder / name
    entry = dict(name='forest', file=source.name, root='C4')
    if policy:
        entry['channels'] = policy
    bank = path.with_suffix('.json')
    bank.write_text(json.dumps(dict(samples=[entry])))
    wav = path.with_suffix('.wav')
    events = path.with_suffix('.jsonl')
    subprocess.run([args.cli, 'render', '--sample-bank', bank, '--cycles', '1',
                    '--tail', '0', '--out', wav, '--events', events, '-'],
                   input=f'bpm(120); {score}.pan({pan})\n', text=True,
                   check=True, stdout=subprocess.DEVNULL)
    onsets = [json.loads(line) for line in events.read_text().splitlines()]
    assert [e['sample'] for e in onsets] == [i * 96000 // count for i in range(count)]
    assert all(e['sound'] == 'forest' for e in onsets)
    return channels(wav)


def channels(wav):
    data = wav.read_bytes()
    assert struct.unpack_from('<HHI', data, 20) == (3, 2, 48000)
    frames = list(struct.iter_unpack('<ff', data[data.index(b'data') + 8:]))
    return list(zip(*frames))


def stats(name, left, right):
    def power(xs):
        return math.sqrt(sum(x*x for x in xs) / len(xs))
    l, r = power(left), power(right)
    corr = sum(a*b for a, b in zip(left, right)) / len(left) / (l*r) if l*r else None
    peaks = [max(map(abs, xs)) for xs in (left, right)]
    positions = [max(range(len(xs)), key=lambda i: abs(xs[i])) if peak else None
                 for xs, peak in zip((left, right), peaks)]
    print(name, 'peak', peaks, 'RMS', l, r, 'correlation', corr, 'peak frames', positions)


def projection(xs, hz):
    # Middle 50 ms contains exactly 22 and 33 periods.
    return abs(sum(x * complex(math.cos(t), math.sin(t))
                   for i, x in enumerate(xs[1200:3600])
                   for t in [math.tau * hz * i / 48000])) / 1200


def check():
    args.folder.mkdir(parents=True, exist_ok=True)
    for label, pairs in fixtures():
        source = args.folder / f'{label}-input.wav'
        with wave.open(str(source), 'wb') as f:
            f.setparams((2, 2, 48000, 0, 'NONE', ''))
            f.writeframes(b''.join(struct.pack('<hh', round(l*32768), round(r*32768))
                                   for l, r in pairs))
        mono_name = label + ('-default' if args.baseline else '-mono')
        mono = render(mono_name, source, None if args.baseline else 'mono')
        stats(mono_name, *mono)
        assert mono[0] == mono[1]
        if label == 'C':
            assert not any(mono[0])
        if args.baseline:
            continue
        stereo = render(label + '-default', source, None)
        assert stereo == render(label + '-stereo', source, 'preserve')
        left, right = stereo
        stats(label + '-stereo', left, right)
        if label in 'ABC':
            for xs, sign in zip((left, right), pairs[240]):
                if sign:
                    assert not any(xs[:240]) and xs[240] * sign > 0
                else:
                    assert not any(xs)
            if label == 'C':
                assert all(l == -r for l, r in zip(left, right))
                # The same opposite-polarity hit must survive a factory override.
                factory = Path(__file__).resolve().parents[1] / 'web/live/public/samples/vcsl'
                bank = args.folder / 'factory'
                shutil.copytree(factory, bank, dirs_exist_ok=True)
                write_flac_s16(
                    bank / 'piano_c4.flac',
                    48000,
                    [[round(l*32768) for l, _ in pairs],
                     [round(r*32768) for _, r in pairs]],
                )
                wav = args.folder / 'C-factory.wav'
                subprocess.run([args.cli, 'render', '--samples', bank, '--cycles', '1',
                                '--tail', '0', '--out', wav, '-'],
                               input='bpm(120); s("piano_c4").pan(0)\n', text=True,
                               check=True, stdout=subprocess.DEVNULL)
                assert channels(wav) == stereo
                for pan in (-1, 1):
                    a, b = render(f'pan{pan}', source, 'preserve', pan=pan)
                    assert (a == left and not any(b)) if pan < 0 else (b == right and not any(a))
        if label == 'D':
            for xs, hz, other in [(left, 440, 660), (right, 660, 440)]:
                signal, leak = projection(xs, hz), projection(xs, other)
                print(hz, signal, 'other/own dB', 20*math.log10(leak / signal))
                assert signal > .01 and leak < .01 * signal
        if label == 'E':
            score = 's("forest*8").begin("0 0.125 0.25 0.375").end(0.75).speed("1 -1 0.5 2")'
            a, b = render('slices', source, 'preserve', score, count=8)
            # Each control lasts two hits. The strip peaks one frame after
            # an isolated integer-speed impulse. At 2x both remaining markers
            # are on odd frames, so the last two hits skip them entirely.
            for lane, expected in [(a, [[241, 1260, 3600], [2341], [118, 4798], []]),
                                   (b, [[375, 1783, 3012], [589, 1818], [1164, 3622], []])]:
                for i in range(8):
                    hit = lane[i*12000:(i+1)*12000]
                    peaks = [j for j, x in enumerate(hit) if abs(x) > .004 and
                             abs(x) == max(map(abs, hit[max(0, j-8):j+9]))]
                    assert peaks == expected[i//2], (i, peaks)
            # 4800 source frames in one 96000-frame cycle. The first
            # marker in slice 2 (source 2400..3599) lies on the right.
            a, b = render('fit', source, 'preserve',
                          's("forest").slice(4, "2 0 1 3").loopAt(1)', count=4)
            assert abs(max(range(24000), key=lambda i: abs(b[i])) - 611*20) < 5
            assert abs(max(range(24000), key=lambda i: abs(a[i])) - 1199*20) < 5
            # The previous voice's high-pass history rings into the empty cut.
            for channel in (a, b):
                assert max(map(abs, channel[72000:])) < 1e-8


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cli')
    parser.add_argument('folder', type=Path)
    parser.add_argument('--baseline', action='store_true')
    args = parser.parse_args()
    check()
