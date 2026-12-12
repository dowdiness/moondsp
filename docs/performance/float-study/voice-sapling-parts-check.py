#!/usr/bin/env python3
"""Type-check voice-sapling-parts.mbt.txt without Sapling.

The parts file is appended to Sapling's bench (instruments/bench/main.mbt),
so it cannot build here as it stands. This builds a module with a copy of
proto/float_voice and its study package (as voice-codegen.py does), stubs of
the few names it takes from Sapling (`@dsp.SampleRate`, STRIKE's `VoiceSpec`
and patch, `rate()`, `strike_rate()`, `strike_patch()`, `BLOCK_FRAMES`) and a
`main` that calls every part list, then runs `moon check`. It proves the file
agrees with the prototypes' API; it does not prove it agrees with Sapling's.
The stubs keep only the shapes the parts file uses: `VoiceSpec` as Sapling
declares it (`pub`, so the file cannot build one by a record literal either),
and a patch whose `voice_spec(Kick)` stands in for Sapling's
`strike_rhythm.Patch` and its `Sound`. Writes nothing in the checkout.
"""

import importlib.util
import pathlib
import shutil
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
# Loading voice-codegen.py would leave a __pycache__ in the checkout.
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("voice_codegen", HERE / "voice-codegen.py")
codegen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(codegen)

STRIKE_VOICE = """\
///|
pub(all) enum Hit {
  Kick
  Snare
}

///|
pub struct VoiceSpec {
  frequency_hz : Double
  ratio : Double
  index_rad : Double
  decay_s : Double
  depth_decay_share : Double
  pitch_drop_semitones : Double
  drive : Double
}

///|
pub fn VoiceSpec::VoiceSpec(
  frequency_hz~ : Double,
  ratio~ : Double,
  index_rad~ : Double,
  decay_s~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_semitones~ : Double,
  drive~ : Double,
) -> VoiceSpec {
  {
    frequency_hz,
    ratio,
    index_rad,
    decay_s,
    depth_decay_share,
    pitch_drop_semitones,
    drive,
  }
}

///|
pub(all) struct Patch {
  kick : VoiceSpec
}

///|
pub fn Patch::voice_spec(self : Patch, hit : Hit) -> VoiceSpec {
  ignore(hit)
  self.kick
}
"""

DSP = """\
///|
pub struct SampleRate {
  hz : Double
}

///|
pub fn SampleRate::of(hz : Double) -> SampleRate {
  { hz, }
}

///|
pub fn SampleRate::hz(self : SampleRate) -> Double {
  self.hz
}
"""

BENCH = """\
///|
const BLOCK_FRAMES : Int32 = 256

///|
fn rate() -> @dsp.SampleRate {
  @dsp.SampleRate::of(48000.0)
}

///|
fn strike_rate() -> @dsp.SampleRate {
  @dsp.SampleRate::of(32000.0)
}

///|
fn strike_patch() -> @strike_voice.Patch {
  {
    kick: @strike_voice.VoiceSpec(
      frequency_hz=89.0,
      ratio=1.5,
      index_rad=0.6,
      decay_s=0.5,
      depth_decay_share=0.3,
      pitch_drop_semitones=12.0,
      drive=1.0,
    ),
  }
}

///|
fn main {
  ignore(float_voice_parts())
  ignore(float_voice_double_parts())
  ignore(float_voice_strike_parts())
  ignore(float_voice_renderers())
}
"""


def main():
    with tempfile.TemporaryDirectory(prefix="float-voice-sapling-parts-") as tmp:
        module = pathlib.Path(tmp) / "module"
        codegen.copy_packages(module)
        for name, source in (("strike_voice", STRIKE_VOICE), ("dsp", DSP)):
            package = module / name
            package.mkdir()
            (package / "moon.pkg").write_text("import {\n}\n")
            (package / "stub.mbt").write_text(source)
        main_dir = module / "main"
        main_dir.mkdir()
        (main_dir / "moon.pkg").write_text(
            'import {\n  "local/fvprobe/float_voice",\n  "local/fvprobe/float_voice/study",\n'
            '  "local/fvprobe/strike_voice",\n  "local/fvprobe/dsp",\n  "moonbitlang/core/math",\n}\n\n'
            'pkgtype(kind: "executable")\n'
        )
        (main_dir / "bench.mbt").write_text(BENCH)
        shutil.copy(HERE / "voice-sapling-parts.mbt.txt", main_dir / "parts.mbt")
        codegen.run("moon", "-C", str(module), "check", "--deny-warn")
    print("OK: voice-sapling-parts.mbt.txt type-checks against the prototypes and stubs of Sapling's bench.")


if __name__ == "__main__":
    main()
