///|
priv struct Accent {
  level : Double
}

///|
priv enum Sound {
  Kick
  Snare
  Hat
}

///|
fn[T] play(
  steps : Array[T?],
  groove : Array[T?],
  weight : (T) -> Double,
) -> Double {
  let (steps, groove) = (
    @transport.Steps(steps[:]),
    @transport.Steps(groove[:]),
  ) catch {
    _ => abort("steps")
  }
  let sequencer = @transport.Sequencer(
    steps,
    @transport.Tempo(1000.0),
    sample_rate=@transport.SampleRate(48000.0),
  ) catch {
    _ => abort("sequencer")
  }
  let frames = @transport.BlockFrames(128) catch { _ => abort("frames") }
  let slower = @transport.Tempo(500.0) catch { _ => abort("tempo") }
  sequencer.start()
  let mut sum = 0.0
  for block in 0..<1000 {
    if block % 100 == 50 {
      sequencer.stop()
      sequencer.start()
      sequencer.set_tempo(slower)
    }
    steps[block % 16] = groove[block % 16]
    if block % 64 == 32 {
      sequencer.play(groove)
    } else if block % 64 == 0 {
      sequencer.play(steps)
    }
    match sequencer.begin_block(frames) {
      None => ()
      Some(refusal) =>
        sum = sum + (if refusal is OnsetsUnread { 1.0 } else { 2.0 })
    }
    if block % 2 == 0 {
      while sequencer.next_onset() is Some(payload) {
        sum = sum + weight(payload) * sequencer.onset_offset().to_double()
        groove[0] = steps[block % 16]
      }
    } else {
      while sequencer.next_step() is Some(step) {
        let offset = sequencer.step_offset().to_double()
        let value = match sequencer.step_payload() {
          Some(payload) => weight(payload)
          None => 0.5
        }
        sum = sum + (step.to_double() + value) * offset
        groove[0] = steps[block % 16]
      }
    }
    sum = sum +
      sequencer.current_step().to_double() +
      sequencer.step_phase() +
      sequencer.step_phase_num().to_double() /
      sequencer.step_phase_den().to_double()
  }
  sum
}

///|
fn main {
  let ints : Array[Int32?] = [
    for i in 0..<16 => if i % 3 == 0 { Some(i) } else { None }
  ]
  let int_groove : Array[Int32?] = [
    for i in 0..<16 => if i % 2 == 0 { Some(i + 1) } else { None }
  ]
  let doubles : Array[Double?] = [ for i in 0..<16 => Some(i.to_double()) ]
  let double_groove : Array[Double?] = [
    for i in 0..<16 => if i % 4 == 1 { Some(i.to_double()) } else { None }
  ]
  let accents : Array[Accent?] = [
    for i in 0..<16 => Some({ level: i.to_double(), })
  ]
  let accent_groove : Array[Accent?] = [
    for i in 0..<16 => if i % 5 == 0 { None } else { Some({ level: 1.0, }) }
  ]
  let sounds : Array[Sound?] = [
    for i in 0..<16 => if i % 4 == 0 { Some(Kick) } else { None }
  ]
  let sound_groove : Array[Sound?] = [
    for i in 0..<16 => if i % 2 == 0 { Some(Hat) } else { Some(Snare) }
  ]
  let weight = (sound : Sound) => {
    match sound {
      Kick => 1.0
      Snare => 2.0
      Hat => 3.0
    }
  }
  println(
    play(ints, int_groove, i => i.to_double()) +
    play(sounds, sound_groove, weight) +
    play(doubles, double_groove, d => d) +
    play(accents, accent_groove, a => a.level),
  )
}
