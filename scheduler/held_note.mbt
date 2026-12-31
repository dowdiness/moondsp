///|
/// How long a note is held, or the last of those that go through an effect together. It is as
/// long as it is written, whatever becomes of its voice.
priv struct HeldNote {
  mut is_held : Bool
  /// As it is written, of which it takes this share: 0 if only `earliest` says when it ends.
  span : @read.Span
  mut share : Double
  /// It does not end before this sample, as its hold goes on until then.
  mut earliest : Int64
  /// The sample at which it ends, at the present tempo.
  mut end : Int64
}

///|
fn HeldNote::HeldNote() -> HeldNote {
  { is_held: false, span: @read.span(), share: 1.0, earliest: 0L, end: 0L, }
}

///|
/// Where its share of the span ends.
fn HeldNote::end_of_share(self : HeldNote, clock : @transport.Clock) -> Int64 {
  let end = clock.sample_at_tick(@read.finish_tick(self.span))
  if self.share == 1.0 {
    end
  } else {
    let start = clock.sample_at_tick(@read.start_tick(self.span))
    start + ((end - start).to_double() * self.share).round().to_int64()
  }
}

///|
fn HeldNote::retime(self : HeldNote, clock : @transport.Clock) -> Unit {
  self.end = self.end_of_share(clock).max(self.earliest)
}

///|
/// Hold it until `other` has ended, and what it is held for already.
fn HeldNote::join(
  self : HeldNote,
  other : HeldNote,
  clock : @transport.Clock,
) -> Unit {
  if !self.is_held {
    self.earliest = 0L
  }
  if !self.is_held || other.end_of_share(clock) > self.end_of_share(clock) {
    @read.copy_span(other.span, to=self.span)
    self.share = other.share
  }
  self.earliest = self.earliest.max(other.earliest)
  self.is_held = true
  self.retime(clock)
}
