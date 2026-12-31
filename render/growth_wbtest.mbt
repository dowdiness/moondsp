///|
fn tone(frames : Int32) -> Bytes raise {
  @wav.encode(
    format=PcmI16,
    sample_rate=48000,
    channels=1,
    samples=Array::makei(frames, i => if i / 50 % 2 == 0 { 0.4 } else { -0.4 }),
  )
}

///|
/// A long recording sounds while the store grows for another one. What is heard is the
/// same as if both had been there from the beginning.
test "voices that sound go on while the store grows" {
  let one = @palette.Catalog::standard().add_recording(
    "long",
    tone(90000),
    root="C4",
  )
  let both = one.add_recording("late", tone(30000), root="C4")
  let first = @mini.compile("s(\"long\")", catalog=one)
  let next = @mini.compile("s(\"long late\")", catalog=both)
  let play = (load_before : Bool) => {
    let ctx = standard_context(standard_rate(48000), 128)
    let p = @player.Player(
      ctx,
      @presets.standard(),
      samples=Loaded(s => load_sample(s, ctx.sample_rate)),
    )
    if load_before {
      p.compile(next).start()
    }
    p.compile(first).start()
    let a = capture(p, Frames(12800))
    let before = ctx.samples.scalar_capacity().0
    p.compile(next).replace()
    let b = capture(p, Cycles(1))
    (
      a.samples.to_owned(),
      b.samples.to_owned(),
      before,
      ctx.samples.scalar_capacity().0,
    )
  }
  let (a, b, before, after) = play(false)
  let (c, d, all, same) = play(true)
  assert_eq((before, after, all, same), (90000, 120000, 120000, 120000))
  assert_true(a == c && b == d)
  assert_true(b.iter().any(x => x != 0.0))
}
