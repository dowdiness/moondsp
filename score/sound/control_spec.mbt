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
/// Maximum number of continuously-followed per-voice controls per instrument
/// (bounded by the 64-bit follower mask minus the 23 built-in controls).
const MAX_FOLLOW_CONTROLS : Int32 = 41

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
pub impl Show for ControlSpecError with fn output(self, logger) {
  match self {
    InvalidControlName(name) =>
      logger.write_string("invalid control name '\{name}'")
    DuplicateControlName(name) =>
      logger.write_string("duplicate control name '\{name}'")
    InvalidRange(name, min, max) =>
      logger.write_string(
        "control '\{name}' range [\{min}, \{max}] must be finite with min < max",
      )
    DefaultOutOfRange(name, value) =>
      logger.write_string(
        "control '\{name}' default \{value} is outside its declared range",
      )
    TooManyFollowControls(limit) =>
      logger.write_string(
        "instrument exceeds \{limit} continuously-followed controls",
      )
    IncompatibleControlKey(name, key, _) =>
      logger.write_string(
        "control '\{name}' key '\{key}' does not match its ownership",
      )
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
}

///|
/// How many indices `Control::encode` can number.
const ONSET_INDICES : Int32 = 1 << 20

///|
fn key_matches_ownership(
  key : @control.Control,
  ownership : ControlOwnership,
) -> Bool {
  match ownership {
    VoiceOnset | SharedLive =>
      match key {
        OnsetParam(id, ..) => id >= 0 && id < ONSET_INDICES
        _ => false
      }
    VoiceFollow =>
      match key {
        FollowParam(id, ..) => id >= 0 && id < MAX_FOLLOW_CONTROLS
        _ => false
      }
  }
}

///|
pub fn ControlSpec::ControlSpec(
  name : String,
  key~ : @control.Control,
  ownership~ : ControlOwnership,
  min~ : Double,
  max~ : Double,
  default~ : Double,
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
  { name, key, ownership, min, max, default, }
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
pub fn ControlSpec::admits(self : ControlSpec, value : Double) -> Bool {
  value.is_finite() && value >= self.min && value <= self.max
}

///|
/// `controls` as instrument `number` declares them.
fn controls_of(
  number : Int32,
  controls : ReadOnlyArray[ControlSpec],
) -> ReadOnlyArray[ControlSpec] {
  controls.map(spec => { ..spec, key: spec.key.on_instrument(Some(number)), })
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
pub fn ControlTableBuilder::ControlTableBuilder() -> ControlTableBuilder {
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
) -> @control.Control raise ControlSpecError {
  for existing in self.specs {
    if existing.name == name {
      raise DuplicateControlName(name)
    }
  }
  let key : @control.Control = match ownership {
    VoiceOnset | SharedLive => OnsetParam(self.next_onset, instrument=None)
    VoiceFollow => {
      guard self.next_follow < MAX_FOLLOW_CONTROLS else {
        raise TooManyFollowControls(MAX_FOLLOW_CONTROLS)
      }
      FollowParam(self.next_follow, instrument=None)
    }
  }
  let spec = ControlSpec(name, key~, ownership~, min~, max~, default~)
  match ownership {
    VoiceOnset | SharedLive => self.next_onset += 1
    VoiceFollow => self.next_follow += 1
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
    if spec.ownership is VoiceFollow {
      follow_count += 1
      if follow_count > MAX_FOLLOW_CONTROLS {
        raise TooManyFollowControls(MAX_FOLLOW_CONTROLS)
      }
    }
  }
}
