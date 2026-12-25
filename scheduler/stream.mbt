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
  {
    owner,
    arena: @session.arena(read),
    tempo: owner.tempo(),
    stop: @read.OPEN_END,
  }
}

///|
pub fn Stream::pools(self : Stream) -> Int32 {
  self.owner.compiled.keys.length()
}

///|
pub fn Stream::key_mask(self : Stream, i : Int32) -> UInt32 {
  for j, key in controls; bits = 0U {
    continue if self.owner.compiled.keys[i].contains(key) {
        bits | (1U << j)
      } else {
        bits
      }
  } nobreak {
    bits
  }
}

///|
pub fn Stream::pool_voices(self : Stream, i : Int32) -> Int32 {
  self.owner.compiled.voices[i].length()
}

///|
pub fn Stream::base(self : Stream) -> Int32 {
  @session.arena_base(self.arena)
}

///|
/// The slot for the next score. A note reads the signals of the score that
/// started it for as long as it sounds. Once more scores sound together than the
/// arena has slots, the notes of the oldest keep the last values of its signals.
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
  let grant = @session.next_grant(self.arena)
  for pool in c.voices {
    for voice in pool {
      @session.release_grant(self.arena, voice.binding)
    }
  }
  for i in 0..<c.carried {
    @session.release_grant(self.arena, c.rows[i].binding)
  }
  grant
}

///|
pub fn Stream::select(
  self : Stream,
  slot : Int32,
  continuing : Bool,
) -> @port.Publication {
  let c = self.owner.compiled
  let p = @session.incoming(self.arena, slot)
  guard !continuing || @session.stage_entries(self.arena, c.run) else {
    return RestartRequired
  }
  let tempo = @read.tempo(p)
  guard @read.fits_tempo(p, tempo) else { return RepeatShorterThanBlock }
  let stop = @read.stop_tick(p, self.owner.clock)
  guard stop != @read.END_OUT_OF_RANGE else { return SongEndOutOfRange }
  let mode : ActivationMode = if continuing { LiveReplace } else { FreshStart }
  guard c.required_block_reads(p, mode~) <= @read.READ_LIMIT.to_int64() else {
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
  s.compiled.install(self.stop, catalog)
}

///|
pub fn Stream::capture_end(self : Stream, end : EndPosition) -> Bool {
  end.capture(self.owner.clock, self.stop, @session.selection(self.arena))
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
pub fn Stream::tempo(self : Stream) -> @transport.Tempo {
  self.tempo
}

///|
pub fn Stream::song(self : Stream) -> Bool {
  @read.is_song(@session.selection(self.arena))
}

///|
pub fn Stream::setting(self : Stream, index : Int32) -> Double {
  @session.setting(self.arena, index)
}
