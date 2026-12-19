///|
/// Ownership and update timing of a host-defined instrument control.
#derive(Eq, Debug)
pub(all) enum ControlOwnership {
  /// Captured once per voice at note-on; subsequent hits do not disturb sounding tails.
  VoiceOnset
  /// Followed continuously per sounding voice.
  VoiceFollow
  /// Applied live to one shared post-voice body belonging to the instrument.
  SharedLive
}

///|
pub extend ControlOwnership with Eq::{not_equal, equal}

///|
pub extend ControlOwnership with Debug::{to_repr}

///|
/// Maximum number of continuously-followed / live controls per instrument
/// (bounded by the 64-bit follower mask minus the 23 built-in controls).
pub const MAX_FOLLOW_CONTROLS : Int32 = 41

///|
/// Why a host-defined instrument control declaration was rejected.
#non_exhaustive
#derive(Eq, Debug)
pub suberror ControlSpecError {
  InvalidControlName(String)
  DuplicateControlName(String)
  InvalidRange(String, Double, Double)
  DefaultOutOfRange(String, Double)
  TooManyFollowControls(Int32)
  IncompatibleControlKey(String, @control.Control, ControlOwnership)
}

///|
pub fn ControlSpecError::message(self : ControlSpecError) -> String {
  match self {
    InvalidControlName(name) => "invalid control name '\{name}'"
    DuplicateControlName(name) => "duplicate control name '\{name}'"
    InvalidRange(name, min, max) =>
      "control '\{name}' range [\{min}, \{max}] must be finite with min < max"
    DefaultOutOfRange(name, value) =>
      "control '\{name}' default \{value} is outside its declared range"
    TooManyFollowControls(limit) =>
      "instrument exceeds \{limit} live/followed controls"
    IncompatibleControlKey(name, key, _) =>
      "control '\{name}' key '\{key}' does not match its ownership"
  }
}

///|
/// Validated declaration of one named parameter on a host-defined instrument.
#derive(Eq, Debug)
struct ControlSpec {
  name : String
  key : @control.Control
  ownership : ControlOwnership
  min : Double
  max : Double
  default : Double
  nesting : @control.Nesting
}

///|
pub extend ControlSpec with Eq::{not_equal, equal}

///|
pub extend ControlSpec with Debug::{to_repr}

///|
fn key_matches_ownership(
  key : @control.Control,
  ownership : ControlOwnership,
) -> Bool {
  match ownership {
    VoiceOnset =>
      match key {
        OnsetParam(id) => id >= 0
        _ => false
      }
    VoiceFollow | SharedLive =>
      match key {
        FollowParam(id) => id >= 0 && id < MAX_FOLLOW_CONTROLS
        _ => false
      }
  }
}

///|
pub fn ControlSpec::new(
  name : String,
  key~ : @control.Control,
  ownership~ : ControlOwnership,
  min~ : Double,
  max~ : Double,
  default~ : Double,
  nesting~ : @control.Nesting = Override,
) -> ControlSpec raise ControlSpecError {
  guard is_valid_identifier(name[:]) else { raise InvalidControlName(name) }
  guard min.is_finite() && max.is_finite() && default.is_finite() && min < max else {
    raise InvalidRange(name, min, max)
  }
  guard default >= min && default <= max else {
    raise DefaultOutOfRange(name, default)
  }
  guard key_matches_ownership(key, ownership) else {
    raise IncompatibleControlKey(name, key, ownership)
  }
  { name, key, ownership, min, max, default, nesting, }
}

///|
pub fn ControlSpec::name(self : ControlSpec) -> String {
  self.name
}

///|
pub fn ControlSpec::key(self : ControlSpec) -> @control.Control {
  self.key
}

///|
pub fn ControlSpec::ownership(self : ControlSpec) -> ControlOwnership {
  self.ownership
}

///|
pub fn ControlSpec::min(self : ControlSpec) -> Double {
  self.min
}

///|
pub fn ControlSpec::max(self : ControlSpec) -> Double {
  self.max
}

///|
pub fn ControlSpec::default(self : ControlSpec) -> Double {
  self.default
}

///|
pub fn ControlSpec::nesting(self : ControlSpec) -> @control.Nesting {
  self.nesting
}

///|
pub fn ControlSpec::admits(self : ControlSpec, value : Double) -> Bool {
  value.is_finite() && value >= self.min && value <= self.max
}

///|
/// Single-source-of-truth builder for one instrument's control table.
/// Assigns instrument-local `OnsetParam(id)` / `FollowParam(id)` keys and
/// validates names, duplicates, ranges, and defaults fail-fast.
pub struct ControlTableBuilder {
  priv mut next_onset : Int32
  priv mut next_follow : Int32
  priv specs : Array[ControlSpec]
}

///|
pub fn ControlTableBuilder::new() -> ControlTableBuilder {
  { next_onset: 0, next_follow: 0, specs: [], }
}

///|
pub fn ControlTableBuilder::add(
  self : ControlTableBuilder,
  name : String,
  ownership~ : ControlOwnership,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  default~ : Double = 0.0,
  nesting~ : @control.Nesting = Override,
) -> @control.Control raise ControlSpecError {
  for existing in self.specs {
    if existing.name == name {
      raise DuplicateControlName(name)
    }
  }
  let key : @control.Control = match ownership {
    VoiceOnset => OnsetParam(self.next_onset)
    VoiceFollow | SharedLive => {
      guard self.next_follow < MAX_FOLLOW_CONTROLS else {
        raise TooManyFollowControls(MAX_FOLLOW_CONTROLS)
      }
      FollowParam(self.next_follow)
    }
  }
  let spec = ControlSpec::new(
    name,
    key~,
    ownership~,
    min~,
    max~,
    default~,
    nesting~,
  )
  match ownership {
    VoiceOnset => self.next_onset += 1
    VoiceFollow | SharedLive => self.next_follow += 1
  }
  self.specs.push(spec)
  key
}

///|
pub fn ControlTableBuilder::finish(
  self : ControlTableBuilder,
) -> ReadOnlyArray[ControlSpec] {
  ReadOnlyArray::from_array(self.specs)
}

///|
/// Validate a complete instrument control table: unique names and valid keys.
pub fn validate_controls(
  controls : ReadOnlyArray[ControlSpec],
) -> Unit raise ControlSpecError {
  let mut follow_count = 0
  for i in 0..<controls.length() {
    let spec = controls[i]
    for j in 0..<i {
      if controls[j].name == spec.name {
        raise DuplicateControlName(spec.name)
      }
    }
    if spec.ownership is (VoiceFollow | SharedLive) {
      follow_count += 1
      if follow_count > MAX_FOLLOW_CONTROLS {
        raise TooManyFollowControls(MAX_FOLLOW_CONTROLS)
      }
    }
  }
}
