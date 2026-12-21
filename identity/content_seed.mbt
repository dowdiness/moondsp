///|
/// Rolling content seed used to derive deterministic `Degrade` RNG seeds from
/// pattern structure across both Mini parsing and direct `PatternExpr` evaluation.
pub struct ContentSeed {
  /// The seed: `17·131^n + Σ c_i·131^(n−1−i)`, mod 2^30, over the n UTF-16 units.
  priv seed : Int64
  /// `131^n` mod 2^30.
  priv power : Int64
  /// The number of UTF-16 units, n.
  priv length : Int64
}

///|
const CONTENT_SEED_MASK : Int64 = 0x3fffffffL

///|
pub fn ContentSeed::of(text : String) -> ContentSeed {
  let mut seed = 17L
  let mut power = 1L
  for index in 0..<text.length() {
    seed = (seed * 131L + text[index].to_int().to_int64()) & CONTENT_SEED_MASK
    power = (power * 131L) & CONTENT_SEED_MASK
  }
  { seed, power, length: text.length().to_int64(), }
}

///|
/// The seed of this text followed by `next`'s.
pub fn ContentSeed::then(self : ContentSeed, next : ContentSeed) -> ContentSeed {
  // Shifting this seed past `next` multiplies it by 131^|next|, and `next`
  // contributes its seed less its own initial 17.
  let tail = (next.seed - 17L * next.power) & CONTENT_SEED_MASK
  {
    seed: (self.seed * next.power + tail) & CONTENT_SEED_MASK,
    power: (self.power * next.power) & CONTENT_SEED_MASK,
    length: self.length + next.length,
  }
}

///|
/// Combine an operator name, its child seeds, and parameter text into the
/// canonical `kind(len:child;params)` form.
pub fn[A] ContentSeed::compose(
  kind : String,
  inputs : Array[A],
  seed_of : (A) -> ContentSeed,
  params : String,
) -> ContentSeed {
  let mut acc = ContentSeed::of("\{kind}(")
  for input in inputs {
    let input_seed = seed_of(input)
    acc = acc.then(ContentSeed::of("\{input_seed.length}:")).then(input_seed)
  }
  acc.then(ContentSeed::of(";\{params})"))
}

///|
/// Return the integer RNG seed derived from this content.
pub fn ContentSeed::to_int(self : ContentSeed) -> Int32 {
  self.seed.to_int()
}

///|
/// Return the rolling hash seed value (mod 2^30).
pub fn ContentSeed::seed(self : ContentSeed) -> Int64 {
  self.seed
}

///|
/// Return the number of UTF-16 code units folded into this seed.
pub fn ContentSeed::length(self : ContentSeed) -> Int64 {
  self.length
}
