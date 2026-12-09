///|
/// `input` scaled by an envelope value, then by `amount`.
pub fn envelope_gain_sample(
  input : Float,
  envelope : Float,
  amount : Float,
) -> Float {
  input * envelope * amount
}
