///|
/// One track on a clock of its own.
priv struct Solo[T] {
  clock : @transport.Clock
  track : @transport.Track[T]
}

///|
fn[T] Solo::Solo(
  steps : @transport.Steps[T],
  tempo : @meter.Tempo,
  sample_rate~ : @meter.SampleRate,
  timing~ : @transport.Timing = @transport.Timing::straight(),
) -> Solo[T] {
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  { clock, track: @transport.Track(steps, clock, timing~), }
}
