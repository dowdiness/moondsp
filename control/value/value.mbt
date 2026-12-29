///|
/// A control's value at one time, or its absence there (ADR-0020 Decision 3).
/// A single-field value type, so it costs no allocation on any backend; its
/// methods are the only code that knows how absence is represented.
// `pub` keeps the layout visible to `#valtype` holders in other packages.
#valtype
#warnings("-pub_struct_all_private")
pub struct ControlValue {
  priv value : Double
}

///|
let absent : ControlValue = { value: @double.not_a_number, }

///|
/// No value.
pub fn ControlValue::absent() -> ControlValue {
  absent
}

///|
/// `value`, or no value where `value` is `NaN`: `NaN` is never a control value.
pub fn ControlValue::ControlValue(value : Double) -> ControlValue {
  { value, }
}

///|
pub fn ControlValue::is_absent(self : ControlValue) -> Bool {
  self.value.is_nan()
}

///|
/// The value, if there is one.
pub fn ControlValue::get(self : ControlValue) -> Double? {
  if self.is_absent() {
    None
  } else {
    Some(self.value)
  }
}

///|
/// The value, or `fallback` where there is none. Allocates nothing, unlike
/// `get`, so the audio thread reads values this way.
pub fn ControlValue::unwrap_or(
  self : ControlValue,
  fallback : Double,
) -> Double {
  if self.is_absent() {
    fallback
  } else {
    self.value
  }
}

///|
/// This value, or `fallback` where this one is absent.
pub fn ControlValue::or_else(
  self : ControlValue,
  fallback : ControlValue,
) -> ControlValue {
  if self.is_absent() {
    fallback
  } else {
    self
  }
}

///|
/// The product where both are present, else whichever is present.
pub fn ControlValue::times(
  self : ControlValue,
  other : ControlValue,
) -> ControlValue {
  if self.is_absent() {
    other
  } else if other.is_absent() {
    self
  } else {
    { value: self.value * other.value, }
  }
}

///|
pub impl Mul for ControlValue with fn mul(self, other) {
  self.times(other)
}

///|
/// Two absent values are equal; a present value equals only the same value.
pub impl Eq for ControlValue with fn equal(self, other) {
  if self.is_absent() {
    other.is_absent()
  } else {
    self.value == other.value
  }
}

///|
pub impl Show for ControlValue with fn output(self, logger) {
  match self.get() {
    Some(value) => logger.write_object(value)
    None => logger.write_string("absent")
  }
}
