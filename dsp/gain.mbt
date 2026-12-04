///|
/// `input` scaled by an envelope value, then by `amount`.
pub fn envelope_gain_sample(
  input : Double,
  envelope : Double,
  amount : Double,
) -> Double {
  input * envelope * amount
}
