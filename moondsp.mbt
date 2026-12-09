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
  type StereoBuffer,
  type BufferView,
  type DspContext,
  type SampleRate,
  type PhaseStep,
  type FrequencyRatio,
  type DspValueError,

  // DSP primitives — stateful
  type Oscillator,
  type BandLimitedOscillator,
  type PulseWidth,
  type Noise,
  type SamplePlayer,
  type SampleNumber,
  type SliceFraction,
  type SampleStore,
  type SampleLimit,
  type SampleWriteError,
  type SampleRegistrationError,
  type Adsr,
  type StageTime,
  type SustainLevel,
  type Biquad,
  type CutoffFrequency,
  type QFactor,
  type DelayLine,
  type DelaySamples,
  type FractionalDelayLine,
  type FractionalDelaySamples,
  type FeedbackAmount,
  type StereoReverb,
  type StereoDelay,
  type StereoDelayConfig,
  type Bpm,
  type ParamSmoother,
  type SmoothingTime,
  trait Smoothable,

  // DSP primitives — stateless
  type PanPosition,

  // Enums
  type Waveform,
  type BandLimitedWaveform,
  type BiquadMode,
  type EnvStage,

  // Tagless algebra traits
  trait ArithSym,
  trait DspSym,
  trait FilterSym,
  trait DelaySym,
  trait StereoSym,

  // Utility functions
  is_finite,
  is_finite_positive,
  is_fractional_delay_samples,
  effective_sample_count,
  sanitize_buffer,
  max_feedback_amount,
  min_pulse_width,
  max_pulse_width,
  is_pulse_width,
  pan_left_gain,
  pan_right_gain,

  // Tagless compositions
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
// the value a voice reads, and the note controls a voice starts from.
pub using @control {type Control, type ControlValue, trait ControlSource}

///|
// Re-export graph/ package — compiled graph runtime, topology editing, etc.
pub using @graph {
  type Dsp,
  type DspHotSwap,
  type DspTopologyController,
  type AnalyzedGraph,
  type DspNode,
  type DspNodeKind,
  type GraphBuilder,
  type GraphCompileError,
  type Channels,
  type GraphControlError,
  type GraphRejection,
  type GraphParam,
  type ParamTarget,
  type GateTarget,
  type GraphDocument,
  type GraphDocumentError,
  type GraphTopologyEditError,
  type GraphTopologyEdit,
  type GraphTopologyInputSlot,
  type GraphTopologyQueueError,
  type TopologyControllerError,
  type HotSwapQueueError,
  type HotSwapError,

  // Control binding
  type ControlBinding,
  type ControlTarget,
  type BoundTarget,
  type ControlUnit,
  type BoundTemplate,
  type CellRef,
  type ControlBindingError,
  type ControlBindingMap,
  type ControlSlot,
  type ControlBatch,
  type ControlBatchError,
  type ControlStatus,
  type Patch,
  type PatchBuilder,
  type Signal,
  type PatchError,

  // Functions
  replay,
}

///|
// Re-export voice/ package — polyphonic voice pool with priority stealing.
pub using @voice {
  type VoicePool,
  type NoteGate,
  type NoteStart,
  type VoiceParam,
  type VoiceControlError,
  type VoiceRejection,
  type VoiceHandle,
  type VoicePoolError,
  type VoiceState,
  type VoiceSelection,
}

///|
// Host-independent graph lifecycle and mixing.
pub using @engine {type GraphEngine, type MountedGraph, type GraphEngineError}
