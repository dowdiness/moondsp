"""Checks layer.py against real renders.

    MOONDSP="moon run cli/main --target native --release --" python3 examples/resynthesis/test_layer.py

Run it from the root of the repository.
"""

import math
import os
import pathlib
import shlex
import subprocess
import tempfile
import unittest

import layer

HERE = pathlib.Path(__file__).parent
MOONDSP = shlex.split(
    os.environ.get("MOONDSP", "moon run cli/main --target native --release --")
)


def level(samples, pitch):
    """How much of `samples` is a tone of this pitch."""
    turn = 2 * math.pi * layer.frequency(pitch) / layer.RATE
    re = sum(x * math.cos(turn * i) for i, x in enumerate(samples))
    im = sum(x * math.sin(turn * i) for i, x in enumerate(samples))
    return 2 * math.hypot(re, im) / len(samples)


class Layer(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)

    def render(self, text, *options):
        """The notes, and the left sides of the sound, the layer and the mix."""
        score = self.folder / "score.mini"
        score.write_text(text)
        names = [str(self.folder / name) for name in ("n.jsonl", "s.wav", "l.wav", "m.wav")]
        subprocess.run(
            [*MOONDSP, str(score), "-o", names[0], "-o", names[1]],
            check=True,
            capture_output=True,
        )
        layer.main([*names, *options])
        sounds = [layer.read_sound(name)[::2] for name in names[1:]]
        return layer.read_notes(names[0]), *sounds

    def test_tide(self):
        notes, piano, own, mix = self.render((HERE / "tide.mini").read_text())
        self.assertEqual(len(notes), 39)
        self.assertEqual(sorted({sample for sample, _ in notes}), [i * 120000 for i in range(8)])
        self.assertEqual([p for s, p in notes if s == 0], [57, 60, 62, 65, 70])
        self.assertEqual(len(piano), len(own))
        self.assertTrue(any(own))
        for i in range(0, len(mix), 997):
            self.assertLessEqual(abs(mix[i] - piano[i] - own[i]), 2)

    def test_between_bar_lines(self):
        notes, _, own, _ = self.render((HERE / "between.mini").read_text())
        # Two bars of 120,000 samples: four steps of 60,000, the third in halves.
        self.assertEqual(notes, [(0, 60), (0, 64), (150000, 67), (180000, 67)])
        # Each note is there from its own start: nothing of the 67 before, and then it comes.
        self.assertLess(level(own[120000:150000], 67), 3)
        self.assertGreater(level(own[162000:180000], 67), 25)

    def test_a_repeated_pitch_sounds_each_time(self):
        notes, _, own, _ = self.render('bpm(96); note("67 67").slow(4).s("piano_c4").gain(0.3)')
        self.assertEqual(notes, [(0, 67), (240000, 67)])
        # The first lasts 216,000 samples, and then the second comes.
        self.assertFalse(any(own[220000:240000]))
        self.assertGreater(level(own[264000:288000], 67), 25)

    def test_another_chord_is_followed(self):
        text = (HERE / "tide.mini").read_text()
        other = text.replace("Bbmaj9 Am7 Dm9", "Bbmaj9 Am7 Dbmaj9", 1)
        before, _, own, _ = self.render(text)
        after, _, changed, _ = self.render(other)
        self.assertNotEqual(before, after)
        # What was there before the changed chord is the same.
        self.assertEqual(own[:240000], changed[:240000])
        self.assertNotEqual(own[240000:360000], changed[240000:360000])
        new = {p for s, p in after if s == 240000} - {p for s, p in before if s == 240000}
        self.assertTrue(new)
        for pitch in new:
            self.assertGreater(level(changed[264000:336000], pitch), 25)

    def test_voicings_with_the_same_lowest_and_highest_note(self):
        own = [
            self.render(f'bpm(96); note("[{chord}]").s("piano_c4").gain(0.3)')[2]
            for chord in ("48,58,63,72", "48,59,64,72")
        ]
        # 64 is no overtone of the others.
        self.assertLess(level(own[0][24000:96000], 64), 5)
        self.assertGreater(level(own[1][24000:96000], 64), 25)

    def test_stagger(self):
        notes = [(0, 70), (0, 57), (0, 60), (0, 60), (500, 50)]
        self.assertEqual(
            layer.staggered(notes, 1104),
            [(0, 57), (1104, 60), (2208, 60), (3312, 70), (500, 50)],
        )
        self.assertEqual(layer.staggered(notes, 0), sorted(notes))

    def test_the_option_staggers_what_is_heard(self):
        text = 'bpm(96); note("[48,64]").s("piano_c4").gain(0.3)'
        plain, late = (
            self.render(text, *options)[2] for options in ([], ["--stagger-ms", "500"])
        )
        # 64 is the second, so it comes 24,000 samples later.
        self.assertGreater(level(plain[12000:24000], 64), 10)
        self.assertLess(level(late[12000:24000], 64), 5)
        self.assertGreater(level(late[36000:48000], 64), 10)

    def test_a_pitch_between_two_keys(self):
        notes, _, own, _ = self.render('note("60.5").s("piano_c4").gain(0.3)')
        self.assertEqual(notes, [(0, 60.5)])
        self.assertGreater(level(own[24000:72000], 60.5), 2 * level(own[24000:72000], 60))

    def test_no_notes(self):
        notes, piano, own, _ = self.render("silence()")
        self.assertEqual(notes, [])
        self.assertEqual(len(own), len(piano))
        self.assertFalse(any(own))


if __name__ == "__main__":
    unittest.main()
