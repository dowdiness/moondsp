///|
priv struct Accent {
  level : Double
}

///|
fn[T] play(steps : Array[T?], weight : (T) -> Double) -> Double {
  let sequencer = @transport.Sequencer(
    steps,
    @transport.Tempo(1000.0),
    sample_rate=48000.0,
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
    match sequencer.begin_block(frames) {
      None => ()
      Some(refusal) =>
        sum = sum + (if refusal is OnsetsUnread { 1.0 } else { 2.0 })
    }
    while sequencer.next_onset() is Some(payload) {
      sum = sum + weight(payload) * sequencer.onset_offset().to_double()
    }
  }
  sum
}

///|
fn main {
  let ints : Array[Int32?] = [
    for i in 0..<16 => if i % 3 == 0 { Some(i) } else { None }
  ]
  let doubles : Array[Double?] = [ for i in 0..<16 => Some(i.to_double()) ]
  let accents : Array[Accent?] = [
    for i in 0..<16 => Some({ level: i.to_double(), })
  ]
  println(
    play(ints, i => i.to_double()) +
    play(doubles, d => d) +
    play(accents, a => a.level),
  )
}
