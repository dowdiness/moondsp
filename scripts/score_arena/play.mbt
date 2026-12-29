///|
let clock : @transport.Clock = @transport.Clock::at_start(
  try! @transport.Tempo(120.0),
  try! @transport.SampleRate(48000.0),
)

///|
let voices : FixedArray[@read.Follower] = FixedArray::makei(129, _ => {
  @read.follower()
})

///|
fn read_word(i : Int32) -> Int32 = "arena" "read"

///|
let bank : @arena.Arena = @arena.arena(read_word, voices)

///|
let run : @read.Performance = @arena.performance(
  clock,
  try! @transport.BlockFrames(frames()),
)

///|
let bus : @read.BusReader = @read.bus_reader()

///|
let onset_vals : FixedArray[@control.ControlValue] = FixedArray::make(
  @read.schema_slot_count(@read.empty_param_schema()),
  @control.ControlValue::absent(),
)

///|
let follow_vals : FixedArray[@control.ControlValue] = FixedArray::make(
  @read.FOLLOWER_MASK_BITS,
  @control.ControlValue::absent(),
)

///|
let keys : ReadOnlyArray[@control.Control] = [Gain, Pan]

///|
#export_name("rate")
pub fn rate() -> Int32 {
  (clock.ticks_per_cycle() / 240000L).to_int()
}

///|
#export_name("frames")
pub fn frames() -> Int32 {
  128
}

///|
#export_name("player_pools")
pub fn player_pools() -> Int32 {
  1 + @sound.standard_instruments.length()
}

///|
#export_name("player_key_mask")
pub fn player_key_mask(_pool : Int32) -> UInt32 {
  let mut mask = 0U
  for i, key in @control.Control::all() {
    if keys.contains(key) {
      mask = mask | (1U << i)
    }
  }
  mask
}

///|
#export_name("player_pool_voices")
pub fn player_pool_voices(_pool : Int32) -> Int32 {
  1
}

///|
let span : @read.Span = @read.span()

///|
#export_name("player_decide")
pub fn player_decide(slot : Int32, expired : Bool) -> Int32 {
  let candidate = @arena.incoming(bank, slot)
  if expired {
    return 3
  }
  if read_word(3) == 1 || player_base() == 0 {
    for f in voices {
      @read.retire(f)
    }
    clock.reset()
    @arena.select_grant(bank)
    @arena.restart(run, candidate)
  } else {
    guard @arena.stage_entries(bank, run) else { return 2 }
    @arena.select_grant(bank)
    @arena.continue_selected(bank, run)
  }
  1
}

///|
#export_name("player_base")
pub fn player_base() -> Int32 {
  @arena.arena_base(bank)
}

///|
#export_name("player_grant")
pub fn player_grant() -> Int32 {
  @arena.next_grant(bank)
}

///|
#export_name("window")
pub fn window(voice : Int32) -> Double {
  let q = @read.rows(run)
  guard @read.begin_window(run) is Completed else { abort("exhausted") }
  let mut sum = 0.0
  while @read.next_entry(run) {
    for i in 0..<@read.row_count(q) {
      guard @read.project_span(q, i, span) is Completed else {
        abort("bad span")
      }
      @read.read_onset_controls(
        bus,
        q,
        i,
        onset_vals,
        schema=@read.empty_param_schema(),
        instrument_slot=-1,
      )
      sum += onset_vals[@control.Control::Gain.encode()].unwrap_or(1.0)
      @read.bind_follower(
        voices[voice],
        q,
        i,
        keys,
        schema=@read.empty_param_schema(),
      )
    }
  }
  ignore(clock.advance(128U))
  sum
}

///|
#export_name("follow")
pub fn follow(i : Int32) -> Double {
  if @read.read_followed_controls(voices[i], bus, clock, follow_vals) {
    follow_vals[@control.Control::Gain.encode()].unwrap_or(-1.0)
  } else {
    -1.0
  }
}
