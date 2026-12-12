// Stand-ins for what parts.mbt takes from Sapling's instruments/bench/main.mbt.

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
