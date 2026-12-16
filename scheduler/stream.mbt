///|
/// The selected image can outlive the query (Ready and Ended). Only the
/// scheduler's own clock, voices and carry are used when it plays.
pub struct Stream {
  priv owner : PatternScheduler
  priv arena : @session.Arena
  priv mut tempo : @transport.Tempo
  priv mut stop : Int64
}

///|
pub fn Stream::Stream(
  _ : @port.Key,
  owner : PatternScheduler,
  read : @port.Region,
) -> Stream {
  let mut voices = 0
  for pool in owner.compiled.voices {
    voices += pool.length()
  }
  guard voices <= 128 else { abort("voice profile exceeds score arena") }
  { owner, arena: @session.arena(read), tempo: owner.tempo(), stop: -1L, }
}

///|
pub fn Stream::pools(self : Stream) -> Int32 {
  self.owner.compiled.keys.length()
}

///|
pub fn Stream::key_mask(self : Stream, i : Int32) -> UInt32 {
  let mut bits = 0U
  for j, key in controls {
    if self.owner.compiled.keys[i].contains(key) {
      bits = bits | (1U << j)
    }
  }
  bits
}

///|
pub fn Stream::base(self : Stream) -> Int32 {
  @session.arena_base(self.arena)
}

///|
pub fn Stream::grant(self : Stream) -> Int32 {
  let c = self.owner.compiled
  @session.begin_census(self.arena)
  for pool in c.voices {
    for voice in pool {
      @session.mark_reader(self.arena, voice.binding)
    }
  }
  for i in 0..<c.carried {
    @session.mark_reader(self.arena, c.rows[i].binding)
  }
  @session.next_grant(self.arena)
}

///|
pub fn Stream::select(
  self : Stream,
  slot : Int32,
  continuing : Bool,
) -> @port.Publication {
  let c = self.owner.compiled
  let p = @session.incoming(self.arena, slot)
  if continuing && !@session.stage_entries(self.arena, c.run) {
    return RestartRequired
  }
  let tempo = @read.tempo(p)
  guard @read.fits_tempo(p, tempo) else { return RepeatShorterThanBlock }
  let stop = @session.stop_tick(p, self.owner.clock)
  if stop == -2L {
    return SongEndOutOfRange
  }
  if c.reserved(p, continuing) > @read.READ_LIMIT.to_int64() {
    return EvaluationLimit
  }
  @session.select_grant(self.arena)
  self.tempo = tempo
  self.stop = stop
  Accepted
}

///|
pub fn Stream::install(
  self : Stream,
  catalog : @sound.Catalog,
  restart~ : Bool,
) -> Unit {
  let s = self.owner
  if restart {
    s.reset_transport()
    s.clock.set_tempo(self.tempo)
    @session.rewind(self.arena, s.compiled.run)
  } else {
    @session.continue_selected(self.arena, s.compiled.run)
    s.retime(self.tempo)
  }
  s.compiled.stop = self.stop
  s.compiled.catalog = catalog
}

///|
pub fn Stream::capture_end(self : Stream, end : EndPosition) -> Bool {
  let clock = self.owner.clock
  guard self.stop >= 0L && clock.tick() >= self.stop else { return false }
  end.sample = sample_at_tick(clock, self.stop)
  end.cycle = @session.end_cycle(@session.selection(self.arena))
  true
}

///|
pub fn Stream::change_tempo(
  self : Stream,
  tempo : @transport.Tempo,
  active : Bool,
) -> Bool {
  guard @read.fits_tempo(@session.selection(self.arena), tempo) else {
    return false
  }
  self.tempo = tempo
  if active {
    self.owner.retime(tempo)
  }
  true
}

///|
pub fn Stream::bpm(self : Stream) -> Double {
  self.tempo.bpm()
}

///|
pub fn Stream::song(self : Stream) -> Bool {
  @read.is_song(@session.selection(self.arena))
}

///|
pub fn Stream::setting(self : Stream, index : Int32) -> Double {
  @session.setting(self.arena, index)
}
