///|
/// SplitMix64 step. Preserves all 64 bits of the signed key, including bits a
/// `Double` loses.
fn mix(state : UInt64, word : Int64) -> UInt64 {
  let x = (state ^ word.reinterpret_as_uint64()) + 0x9e3779b97f4a7c15UL
  let x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL
  let x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL
  x ^ (x >> 31)
}

///|
const U53_SCALE : Double = 9007199254740992.0 // 2^53

///|
const U24_SCALE : Float = 16777216.0F // 2^24

///|
/// Convert a probability in `[0.0, 1.0]` to a 53-bit integer threshold in
/// `[0, 2^53]` for comparing against `draw_pair_u53` or `RandomStream::u53`.
///
/// Returns `0` for `probability <= 0.0` or `NaN`, and `2^53` for
/// `probability >= 1.0`, so `draw < u53_threshold(p)` is exact across all
/// boundary values.
///
/// ```mbt check
/// test {
///   inspect(@random.u53_threshold(0.0), content="0")
///   inspect(@random.u53_threshold(0.5), content="4503599627370496")
///   inspect(@random.u53_threshold(1.0), content="9007199254740992")
/// }
/// ```
pub fn u53_threshold(probability : Double) -> UInt64 {
  if !(probability > 0.0) {
    return 0UL
  }
  if probability >= 1.0 {
    return 1UL << 53
  }
  (probability * U53_SCALE).ceil().to_uint64()
}

///|
/// Low-level 2-key SplitMix64 draw returning a 53-bit integer in `[0, 2^53)`.
///
/// Strictly O(1) and zero-allocation on both native and WasmGC.
/// Prefer `RandomStream` for ordinary indexed streams; use this when hashing a
/// pair of `Int64` keys directly (e.g., rational `(num, den)` coordinates) or
/// switching channels dynamically on a WasmGC hot path.
///
/// ```mbt check
/// test {
///   inspect(
///     @random.draw_pair_u53(seed=42, first=0L, second=1L),
///     content="6421550638679170",
///   )
/// }
/// ```
pub fn draw_pair_u53(seed~ : Int32, first~ : Int64, second~ : Int64) -> UInt64 {
  mix(mix(mix(0UL, seed.to_int64()), first), second) >> 11
}

///|
/// Stateless, deterministic random stream identified by `(seed, channel)`.
///
/// All draw/query methods (`u53`, `unit_double`, `bipolar_double`, `unit_float`,
/// `bipolar_float`, `passes`) are O(1), bit-identical across backends, and
/// strictly zero-allocation on both native and WasmGC.
///
/// Value-returning builders (`RandomStream(...)`, `with_seed`, `with_channel`)
/// are register/stack values on native; on WasmGC they may construct a small GC
/// struct when not inlined, so pre-construct per-channel streams or call
/// `draw_pair_u53` on WasmGC hot paths.
///
/// ```mbt check
/// test {
///   let stream = @random.RandomStream(seed=42, channel=1)
///   let a = stream.unit_double(0L)
///   let b = stream.unit_double(0L)
///   inspect(a == b && a >= 0.0 && a < 1.0, content="true")
/// }
/// ```
#valtype
#derive(Eq, Debug)
pub struct RandomStream {
  seed : Int32
  channel : Int32
}

///|
/// Construct a deterministic `RandomStream` with optional `seed` and `channel`.
pub fn RandomStream::RandomStream(
  seed~ : Int32 = 0,
  channel~ : Int32 = 0,
) -> RandomStream {
  { seed, channel, }
}

///|
/// Return a copy of this stream with a different `seed`.
pub fn RandomStream::with_seed(
  self : RandomStream,
  seed : Int32,
) -> RandomStream {
  { seed, channel: self.channel, }
}

///|
/// Return a copy of this stream with a different `channel`.
pub fn RandomStream::with_channel(
  self : RandomStream,
  channel : Int32,
) -> RandomStream {
  { seed: self.seed, channel, }
}

///|
/// Draw a 53-bit unsigned integer in `[0, 2^53)` at `position`.
pub fn RandomStream::u53(self : RandomStream, position : Int64) -> UInt64 {
  draw_pair_u53(seed=self.seed, first=self.channel.to_int64(), second=position)
}

///|
/// Draw a `Double` uniformly distributed in `[0.0, 1.0)` using all 53 bits.
pub fn RandomStream::unit_double(
  self : RandomStream,
  position : Int64,
) -> Double {
  self.u53(position).to_double() / U53_SCALE
}

///|
/// Draw a `Double` uniformly distributed in `[-1.0, 1.0)`.
pub fn RandomStream::bipolar_double(
  self : RandomStream,
  position : Int64,
) -> Double {
  self.unit_double(position) * 2.0 - 1.0
}

///|
/// Draw a `Float` uniformly distributed in `[0.0, 1.0)` using the top 24 bits
/// to avoid rounding bias in single-precision IEEE-754 floats.
pub fn RandomStream::unit_float(self : RandomStream, position : Int64) -> Float {
  Float::from_uint((self.u53(position) >> 29).to_uint()) / U24_SCALE
}

///|
/// Draw a `Float` uniformly distributed in `[-1.0, 1.0)`.
pub fn RandomStream::bipolar_float(
  self : RandomStream,
  position : Int64,
) -> Float {
  self.unit_float(position) * 2.0F - 1.0F
}

///|
/// Trigger gate that returns `true` with probability `probability`.
///
/// Returns `false` for `probability <= 0.0` or `NaN`, and `true` for
/// `probability >= 1.0`.
///
/// ```mbt check
/// test {
///   let stream = @random.RandomStream(seed=7, channel=0)
///   inspect(stream.passes(0L, probability=0.0), content="false")
///   inspect(stream.passes(0L, probability=1.0), content="true")
/// }
/// ```
pub fn RandomStream::passes(
  self : RandomStream,
  position : Int64,
  probability~ : Double,
) -> Bool {
  self.u53(position) < u53_threshold(probability)
}
