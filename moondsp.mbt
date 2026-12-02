///|
/// Public API facade for the `dowdiness/moondsp` library.
///
/// This file re-exports the library surface directly from `@dsp`, `@graph`,
/// `@engine`, and `@voice`. External consumers and internal sub-packages import
/// `dowdiness/moondsp` and access types as `@moondsp.X`.

///|
// Re-export dsp/ package — DSP primitives, tagless algebra, utilities.
pub using @dsp {
  type AudioBuffer,
  type DspContext,
  type SampleRate,
  type PhaseStep,
  type FrequencyRatio,
  type DspValueError,
  type Mono,
  type Stereo,

  // DSP primitives — stateful
  type Oscillator,
  type Noise,
  type SamplePlayer,
  type SampleStore,
  type SampleLimit,
  type Adsr,
  type Biquad,
  type DelayLine,
  type StereoReverb,
  type ParamSmoother,
  trait Smoothable,

  // DSP primitives — stateless
  type Gain,
  type Clip,
  type Mix,
  type Pan,

  // Enums
  type Waveform,
  type BiquadMode,
  type EnvStage,

  // Tagless algebra traits
  trait ArithSym,
  trait DspSym,
  trait FilterSym,
  trait DelaySym,
  trait StereoSym,
  trait StereoFilterSym,
  trait StereoDelaySym,
  trait ChannelSpec,

  // Utility functions
  is_finite,
  is_finite_positive,
  effective_sample_count,
  sanitize_buffer,
  mono_shape,
  stereo_shape,
  max_feedback_amount,
  pan_left_gain,
  pan_right_gain,

  // Tagless compositions
  exit_deliverable,
  range,
  lin_map,

  // Demo
  type DemoSource,
}

///|
// Re-export identity/ package — stable IDs and revision tokens used by
// authoring-layer APIs.
pub using @identity {type GraphNodeId, type Revision, type StableIdError}

///|
// Re-export control/ package — the closed set of controls voice pools bind,
// and the value a voice follower reads.
pub using @control {type Control, type ControlValue}

///|
// Re-export graph/ package — compiled graph runtime, topology editing, etc.
pub using @graph {
  type Dsp,
  type DspHotSwap,
  type DspTopologyController,
  type StereoDsp,
  type StereoDspHotSwap,
  type StereoDspTopologyController,
  type AnalyzedGraph,
  type DspNode,
  type DspNodeKind,
  type GraphBuilder,
  type GraphCompileError,
  type GraphControl,
  type GraphControlError,
  type GraphControlKind,
  type GraphIndexMap,
  type GraphParamSlot,
  type ParamTarget,
  type GraphDocument,
  type GraphDocumentError,
  type GraphTopologyEdit,
  type GraphTopologyInputSlot,
  type GraphTopologyQueueError,
  type GraphValidationError,
  type HotSwapQueueError,

  // Control binding
  type ControlBinding,
  type ControlTarget,
  type BoundTarget,
  type ControlUnit,
  type VoiceParam,
  type ControlBindingBuilder,
  type ControlBindingError,
  type ControlBindingMap,

  // Traits
  trait GraphControllable,
  trait GraphDebuggable,

  // Functions
  node_accepts_slot,
  replay,
}

///|
// Re-export voice/ package — polyphonic voice pool with priority stealing.
pub using @voice {
  type BoundVoicePool,
  type BoundVoicePoolError,
  type NoteGate,
  type GateSeconds,
  type FollowError,
  type VoiceControlError,
  type VoiceFollower,
  type VoiceHandle,
  type VoicePool,
  type VoicePoolError,
  type VoiceState,
  type VoiceParamTarget,
  apply_controls_to_voices,
}

///|
// Host-independent graph lifecycle and mixing.
pub using @engine {type GraphEngine, type MountedGraph, type GraphEngineError}
