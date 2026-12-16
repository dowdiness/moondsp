///|
/// One reader per playback thread. No score, event or voice retains it.
struct BusReader {
  time : BusTime
  age : BusTime
  mut speed : Int64
  mut span : Int64
  mut before : Bool
  mut visits : Int32
}

///|
pub fn bus_reader() -> BusReader {
  {
    time: BusTime(),
    age: BusTime(),
    speed: 1L,
    span: 1L,
    before: false,
    visits: 0,
  }
}

///|
// Loop: both endpoints are ticks, or one is a whole onset and one a tick.
// Song: the position is already section-local, with zero entry offset.
fn BusTime::since(
  self : BusTime,
  t : BusTime,
  tick : Int64,
  ticks : Int64,
) -> Unit {
  self.mixed(t.c, t.num, t.den)
  if tick != 0L {
    self.subtract(tick, ticks)
  }
}

///|
// Do not form the product of the age denominator and the path denominator.
fn BusReader::progress(self : BusReader, n : Int64, d : Int64) -> Double {
  let a = self.age
  let speed = self.speed * n
  let span = self.span * d
  if a.c < 0L || (a.c == 0L && a.num == 0L) {
    return 0.0
  }
  if a.c >= span {
    return 1.0
  }
  let rest = span - a.c * speed
  if rest <= 0L ||
    (rest < speed && compare_slot(a.num, speed, a.den, rest) >= 0) {
    return 1.0
  }
  ((a.c.to_double() + a.num.to_double() / a.den.to_double()) *
  speed.to_double() /
  span.to_double()).min(1.0)
}

///|
fn image_score_i64(w : Image, pos : Int32) -> Int64 {
  (w[pos + 1].to_int64() << 32) | (w[pos].to_int64() & 0xffffffffL)
}

///|
fn BusTime::rate(
  self : BusTime,
  w : Image,
  pos : Int32,
  inverse : Bool,
) -> Unit {
  let n = image_score_i64(w, pos)
  let d = image_score_i64(w, pos + 2)
  if inverse {
    self.map(d, n, 0L, 0L)
  } else {
    self.map(n, d, 0L, 0L)
  }
}

///|
/// Links point outward. Mirror and every act on position only.
fn BusReader::map_clock(
  self : BusReader,
  w : Image,
  link : Int32,
  once : Bool,
) -> Bool {
  if link == 0 {
    return true
  }
  self.visits += 1
  guard self.map_clock(w, w[link], once) else { return false }
  let step = w[link + 1]
  let op = step.abs()
  let t = self.time
  match w[op] {
    15 | 16 => {
      t.rate(w, op + 5, w[op] == 16)
      if once {
        self.speed *= image_score_i64(
          w,
          if w[op] == 16 {
            op + 7
          } else {
            op + 5
          },
        )
        self.span *= image_score_i64(
          w,
          if w[op] == 16 {
            op + 5
          } else {
            op + 7
          },
        )
      }
      true
    }
    17 => {
      let c = t.cycle(self.before)
      t.map(-1L, 1L, 0L, c)
      self.before = !self.before
      true
    }
    26 => {
      let c = t.cycle(self.before)
      let n = w[op + 5].to_int64()
      t.map(n, n, rotation(c, n), c)
      true
    }
    20 => (t.cycle(self.before) % w[op + 6].to_int64() == 0L) == (step > 0)
    _ => abort("not a bus clock")
  }
}

///|
/// Only an overlay needs a call frame to restore sibling time. All other
/// notation selects a single child, including repeated Euclidean hits.
fn BusReader::provider(
  self : BusReader,
  w : Image,
  root : Int32,
) -> @control.ControlValue {
  let t = self.time
  for p = root {
    self.visits += 1
    match w[p] {
      0 => return @control.ControlValue::absent()
      7 =>
        return @control.ControlValue(
          image_score_i64(w, p + 5).reinterpret_as_double(),
        )
      9 => {
        let shape = w[p + 5]
        let phase = if shape == RAMP {
          self.progress(image_score_i64(w, p + 10), image_score_i64(w, p + 12))
        } else {
          t.rate(w, p + 10, false)
          t.num.to_double() / t.den.to_double()
        }
        let low = image_score_i64(w, p + 6).reinterpret_as_double()
        let high = image_score_i64(w, p + 8).reinterpret_as_double()
        let value = match shape {
          SQUARE =>
            if self.before && t.num == 0L {
              1.0
            } else if t.num < t.den - t.num ||
              (self.before && t.num == t.den - t.num) {
              0.0
            } else {
              1.0
            }
          SAW => if self.before && t.num == 0L { 1.0 } else { phase }
          ISAW => if self.before && t.num == 0L { 0.0 } else { 1.0 - phase }
          RAMP => phase
          SINE => 0.5 + 0.5 * @trig.sine_of_turns(phase)
          COSINE => 0.5 + 0.5 * @trig.cosine_of_turns(phase)
          TRI => if phase < 0.5 { 2.0 * phase } else { 2.0 - 2.0 * phase }
          _ => abort("invalid signal instruction")
        }
        return @control.ControlValue(low + (high - low) * value)
      }
      12 => {
        let c = t.c
        let num = t.num
        let den = t.den
        for i = w[p + 1] - 1; i >= 0; i = i - 1 {
          t.c = c
          t.num = num
          t.den = den
          let v = self.provider(w, w[p + 4 + i])
          if !v.is_absent() {
            return v
          }
        }
        return @control.ControlValue::absent()
      }
      13 | 14 | 18 => {
        let i = t.slot(w, p, self.before)
        if w[p] == 18 {
          guard w[p + 5 + i] != 0 else {
            return @control.ControlValue::absent()
          }
          continue w[p + 4]
        } else {
          continue w[p + 4 + i]
        }
      }
      15 | 16 => {
        t.rate(w, p + 5, w[p] == 16)
        continue w[p + 4]
      }
      _ => abort("not a Mini control provider")
    }
  }
}

///|
fn image_read_mixed(
  self : BusReader,
  w : Image,
  route : Int32,
  key : @control.Control,
  c : Int64,
  num : Int64,
  den : Int64,
  entry_tick : Int64,
  ticks : Int64,
) -> @control.ControlValue {
  let mut cursor = -route
  let mut value = @control.ControlValue::absent()
  while cursor != 0 {
    self.visits += 1
    let op = w[cursor + 1]
    let link = w[cursor + 2]
    cursor = w[cursor]
    if score_controls[w[op + 4 + w[op + 1]]] != key {
      continue
    }
    let scalar = w[op] == 24
    let once = !scalar && w[w[op + 5]] == 9 && w[w[op + 5] + 5] == RAMP
    self.time.mixed(c, num, den)
    if once {
      self.age.since(self.time, entry_tick, ticks)
      self.speed = 1L
      self.span = 1L
    }
    self.before = false
    if !self.map_clock(w, link, once) {
      continue
    }
    let outer = if scalar {
      @control.ControlValue(image_score_i64(w, op + 6).reinterpret_as_double())
    } else {
      self.provider(w, w[op + 5])
    }
    value = match key.nesting() {
      Override => outer.or_else(value)
      Multiply => value.times(outer)
    }
  }
  value
}
