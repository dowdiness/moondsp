///|
let prepared : Ref[@player.Player?] = Ref(None)

///|
let expected_state : Ref[@player.PlayState?] = Ref(None)

///|
let observed : Ref[Int32] = Ref(0)

///|
let observed_voices : Ref[Int32] = Ref(0)

///|
fn count_onset(_sample : Int64, _event : @player.Onset) -> Unit {
  observed.val += 1
}

///|
fn count_signal(
  _sample : Int64,
  _epoch : Int64,
  _serial : Int64,
  _time : Double,
  _value : Double,
) -> Unit {
  observed.val += 1
}

///|
#export_name("reset_observed")
pub fn reset_observed() -> Unit {
  observed.val = 0
  observed_voices.val = 0
}

///|
#export_name("observed_count")
pub fn observed_count() -> Int32 {
  observed.val
}

///|
#export_name("observed_voice_count")
pub fn observed_voice_count() -> Int32 {
  observed_voices.val
}

///|
/// Reading a sample keeps the whole report path live.
fn count_voice(
  _offset : Int32,
  _onset : @player.Onset,
  slice : @moondsp.VoiceSlice,
) -> Unit {
  if slice.frames > 0 && slice.left(0) == slice.left(0) {
    observed_voices.val += 1
  }
}

///|
fn prepare(
  setup : (@player.Player) -> Unit raise,
  expected : (@player.PlayState) -> Bool,
  warm_up~ : Int32 = 64,
  observe~ : Bool = true,
  sounds~ : @sound_bank.Sounds = @presets.standard(),
) -> Unit {
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    sounds,
  ) catch {
    _ => abort("player")
  }
  if observe {
    player.observe_onsets(Some(count_onset))
    player.observe_signals(Some(count_signal))
    player.observe_voices(Some(count_voice))
  } else {
    player.observe_onsets(None)
    player.observe_signals(None)
    player.observe_voices(None)
  }
  setup(player) catch {
    _ => abort("setup")
  }
  guard expected(player.state()) else { abort("unexpected state") }
  prepared.val = Some(player)
  expected_state.val = Some(player.state())
  ignore(render_player(warm_up))
  observed.val = 0
  observed_voices.val = 0
}

///|
fn score(player : @player.Player, source : String) -> @player.Cue raise {
  player.compile(@mini.compile(source))
}

///|
#export_name("prepare_silent_pattern")
pub fn prepare_silent_pattern() -> Unit {
  prepare(player => score(player, "s(\"~\")").start(), state => state is Playing)
}

///|
#export_name("prepare_ended_song")
pub fn prepare_ended_song() -> Unit {
  prepare(
    player => {
      score(
        player, "song(bpm(240),section(\"a\",1/4,note(\"60\").release(0.01)),part(\"a1\",\"a\"))",
      ).start()
      while player.state() is Playing {
        guard player.process() is None else { abort("song fault") }
      }
    },
    state => state is Ended,
    warm_up=1000,
  )
}

///|
/// A finite song whose single note has a 10-second release tail following a
/// time-transformed (`Mapped`) LPF bus signal and a triangle pan signal.
/// After the song reaches `Ended`, no pattern queries run, while every block
/// samples each live follower once for both DSP and observation.
#export_name("prepare_signal_tail")
pub fn prepare_signal_tail() -> Unit {
  prepare(
    player => {
      score(
        player, "song(bpm(240),section(\"a\",1/4,note(\"60\").lpf(saw.range(200,4000).slow(4)).pan(tri).release(10)),part(\"a1\",\"a\"))",
      ).start()
      while player.state() is Playing {
        guard player.process() is None else { abort("song fault") }
      }
    },
    state => state is Ended,
    warm_up=10,
  )
}

///|
#export_name("prepare_empty")
pub fn prepare_empty() -> Unit {
  prepare(_ => (), state => state is Empty)
}

///|
#export_name("prepare_paused")
pub fn prepare_paused() -> Unit {
  prepare(
    player => {
      score(player, "note(\"60 64\").release(1)").start()
      for _ in 0..<100 {
        guard player.process() is None else { abort("pattern fault") }
      }
      player.pause()
    },
    state => state is Paused,
  )
}

///|
#export_name("prepare_active_pattern")
pub fn prepare_active_pattern(observe : Int32) -> Unit {
  let source =
    #|bpm(240); $: note("C2*8 E2 G2*3").s("bass")
    #|$: s("bd*4 sd hh*8")
  prepare(
    player => score(player, source).start(),
    state => state is Playing,
    warm_up=375,
    observe=observe != 0,
  )
}

///|
#export_name("prepare_active_song")
pub fn prepare_active_song(observe : Int32) -> Unit {
  let source =
    #|bpm(240); song(section("a", 2, note("C2*4")),
    #|  section("b", 4, s("bd*4 hh*8")),
    #|  part("p1", "a"), part("p2", "b"))
  prepare(
    player => score(player, source).start(),
    state => state is Playing,
    warm_up=375,
    observe=observe != 0,
  )
}

///|
#export_name("prepare_active_signal_pattern")
pub fn prepare_active_signal_pattern(observe : Int32) -> Unit {
  let source =
    #|bpm(240); $: note("C2*8").lpf(saw.range(200, 4000).slow(4))
    #|$: note("G3*4").gain(isaw.range(0, 0.8)).pan(tri)
  prepare(
    player => score(player, source).start(),
    state => state is Playing,
    warm_up=375,
    observe=observe != 0,
  )
}

///|
/// Sounds after a phrase and in turns: loops whose time moves, one that grows, one that sounds by
/// itself, one whose shape starts with each note, values that change, all methods about sound, and effects that fall asleep and wake where the sections change.
#export_name("prepare_active_effects")
pub fn prepare_active_effects(observe : Int32) -> Unit {
  let text =
    #|sound echo(signal, time, level = 0.6) {
    #|  output signal + level * self.ago(time + 0.002 * sine(0.5)).lpf(1500);
    #|}
    #|sound hiss(signal) { output signal + 0.01 * noise(); }
    #|sound swell(signal) { output signal * attack(0.01).release(0.05); }
    #|bpm(240); song(section("a", 2, cat(note("C2*4").echo("0.05 0.08", 0.2).swell().hiss()
    #|    .gain("1 0.5").jux(lpf(sine.range(200, 900)).echo(sine.range(0.01, 0.02))),
    #|    note("G2*4").gain(saw).echo(0.1))),
    #|  section("b", 4, stack(s("bd*4").room(0.3).echo(0.07, "1.4 0.5"), s("hh*8").delay(0.4)).room(0.2).echo(0.3)
    #|    .hpf(300).pan(tri).room(0.2).delay("0.1 0.3").duck(0.5).fadeOut(4)),
    #|  part("p1", "a"), part("p2", "b"))
  prepare_text(text, observe)
}

///|
/// Play a score with the sounds that its text writes.
fn prepare_text(text : String, observe : Int32) -> Unit {
  let { score: source, sounds, .. } = @instrument.read(
    text,
    @presets.standard(),
  ) catch {
    _ => abort("text")
  }
  prepare(
    player => {
      player.compile(@mini.compile(source, catalog=sounds.catalog())).start()
    },
    state => state is Playing,
    warm_up=375,
    observe=observe != 0,
    sounds~,
  )
}

///|
/// Notes that are held for a time, that fall without a level of their own to stay at, and that
/// give their sound a shape.
#export_name("prepare_active_holds")
pub fn prepare_active_holds(observe : Int32) -> Unit {
  let text =
    #|sound ping(pitch, envelope = attack(0.01).decay(0.1)) { output sine(pitch) * envelope; }
    #|bpm(240); stack(note("C2*8").s("bass").hold("0.02 0.05"), note("G2*4").s("bass").attack(0.01).hold(0.05),
    #|  note("C3*4").decay(0.1), note("G3*8").s("ping").hold("0.02 0.05"), note("C4*3").s("ping"))
  prepare_text(text, observe)
}

///|
#export_name("render_player")
pub fn render_player(blocks : Int32) -> Double {
  guard prepared.val is Some(player) && expected_state.val is Some(state) else {
    abort("nothing prepared")
  }
  let mut total = 0.0
  for _ in 0..<blocks {
    guard player.process() is None else { abort("fault") }
    guard player.state() == state else { abort("state changed") }
    for i in 0..<player.block_size() {
      total += player.output().left[i].abs().to_double() +
        player.output().right[i].abs().to_double()
    }
  }
  total + player.sample_position()
}
