///|
/// Public API facade for the `dowdiness/moondsp` library.
///
/// This file re-exports the library surface directly from `@dsp`, `@graph`,
/// `@engine`, and `@voice`. External consumers and internal sub-packages import
/// `dowdiness/moondsp` and access types as `@moondsp.X`.

///|
// Re-export dsp/ package — DSP primitives, tagless algebra, utilities.
pub using @dsp {
  DEFAULT_VIBRATO_RATE,
  type AudioBuffer,
  type StereoBuffer,
  type StereoView,
  type MutStereoView,
  type DspContext,
  type SampleRate,
  type PhaseStep,
  type FrequencyRatio,
  type DspValueError,

  // DSP primitives — stateful
  type Oscillator,
  type PulseWidth,
  type Noise,
  type ModalBank,
  type ModeStep,
  type SamplePlayer,
  type PcmLayout,
  type Pcm,
  type SampleNumber,
  type SliceFraction,
  type SampleStore,
  type FrameCount,
  type ScalarCount,
  type StoreConfigError,
  type SampleLimit,
  type SampleAppendError,
  type SampleRegistrationError,
  type Adsr,
  FOREVER,
  type StageTime,
  type SustainLevel,
  type Svf,
  type SvfOutputs,
  type CutoffFrequency,
  type QFactor,
  type DelayLine,
  type DelaySamples,
  type FractionalDelayLine,
  type FractionalDelaySamples,
  type FeedbackAmount,
  type StereoReverb,
  type MonoReverb,
  type StereoDelay,
  type StereoDelayConfig,
  type MasterDynamics,
  type MasterDynamicsConfig,
  type DuckEnvelope,
  type Bpm,
  type StepSmoother,
  type SmoothingTime,
  type Ramp,
  type RampTime,
  type Lfo,
  type LfoShape,

  // DSP primitives — stateless
  type PanPosition,
  type StereoGains,

  // Enums
  type Waveform,
  type FilterMode,
  type EnvStage,

  // Tagless algebra traits
  trait ArithSym,
  trait DspSym,
  trait FilterSym,
  trait DelaySym,
  trait StereoSym,

  // Utility functions
  sanitize_buffer,
  is_audible,

  // Tagless compositions
  map_bipolar,
  map_unit,
  remap,
}

///|
// Re-export identity/ package — stable IDs and revision tokens used by
// authoring-layer APIs.
pub using @identity {type PatchNodeId, type Revision, type StableIdError}

///|
// Re-export pitch/ package — validated sample root pitch.
pub using @pitch {type RootPitch, type InvalidRootPitch}

///|
// Re-export control/ package — the closed set of controls voice pools bind,
// the value a voice reads, and the note controls a voice starts from.
pub using @control {
  type Control,
  type PatchControl,
  type LocalParam,
  type ControlValue,
}

///|
// Re-export graph/ package — compiled graph runtime, topology editing, etc.
pub using @graph {
  type PatchRuntime,
  type PatchSwapError,
  type NodeKind,
  type PatchCompileError,
  type Channels,
  type PatchRejection,
  type NodeParam,
  type SignalRate,
  type ParamTarget,
  type GateTarget,
  type InputSlot,

  // Control binding
  type BoundTarget,
  type ControlUnit,
  type BindingMap,
  type BoundParam,
  trait SettingInput,
  trait SignalInput,
  type ParamHandle,
  type GateHandle,
  type ControlBatch,
  type ControlBatchError,
  type ControlStatus,
  type Patch,
  type PatchBuilder,
  type GateSignal,
  type Signal,
  type StereoSignal,
  type PatchError,
}

///|
// Re-export voice/ package — polyphonic voice pool with priority stealing.
pub using @voice {
  type VoicePool,
  type VoiceMixKeys,
  type NoteOnResult,
  type VoiceMixParam,
  type VoiceControlHandle,
  type VoiceControlBatch,
  type VoiceStatus,
  type VoiceRejection,
  type VoiceHandle,
  type VoicePoolError,
  type VoiceState,
  type VoiceSelection,
  type VoiceSlice,
  type EffectFeed,
  type FeedBus,
  sample_duck_gain,
}

///|
// Host-independent graph lifecycle and mixing.
pub using @engine {type PatchMixer, type MountedPatch, type PatchMixerError}
