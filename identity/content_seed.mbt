///|
/// Rolling content seed used to derive deterministic `Degrade` RNG seeds from
/// pattern structure across both Mini parsing and direct `PatternExpr` evaluation.
#derive(Eq, Debug)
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
pub fn ContentSeed::from_text(text : String) -> ContentSeed {
  let mut seed = 17L
  let mut power = 1L
  for index in 0..<text.length() {
    seed = (seed * 131L + text[index].to_int().to_int64()) & CONTENT_SEED_MASK
    power = (power * 131L) & CONTENT_SEED_MASK
  }
  { seed, power, length: text.length().to_int64(), }
}

///|
/// Append `next`'s content seed to this one in constant time.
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
/// Combine an operator name, its child seeds, and optional parameter text into
/// the canonical `operator(len:child;params)` form.
pub fn[A] ContentSeed::compose(
  operator : String,
  children : Array[A],
  seed_of : (A) -> ContentSeed,
  params~ : String = "",
) -> ContentSeed {
  let mut acc = ContentSeed::from_text("\{operator}(")
  for child in children {
    let child_seed = seed_of(child)
    acc = acc
      .then(ContentSeed::from_text("\{child_seed.length}:"))
      .then(child_seed)
  }
  acc.then(ContentSeed::from_text(";\{params})"))
}

///|
/// Return the 32-bit RNG seed derived from this content.
pub fn ContentSeed::rng_seed(self : ContentSeed) -> Int32 {
  self.seed.to_int()
}
