///|
/// Two modes that ring for about 30 ms after a strike, and what a player may move.
fn plate(
  modes : Array[Double],
  pickup~ : String = "pickup",
) -> @graph.Patch[String] raise {
  @graph.Patch::build(patch => {
    let strike = patch.input()
    let ringing = modes
      .map(hz => strike.bandpass(cutoff_hz=hz, q=40.0))
      .iter()
      .fold(init=patch.constant(0.0), (sum, mode) => sum + mode)
    ringing * patch.param(pickup, default=1.0)
  })
}

///|
const EDIT : Int32 = 1024

///|
const LATER_HIT : Int32 = 3072

///|
/// Strikes at 0, and at `LATER_HIT` when `again`, with `edit` made in the decay at `EDIT`.
fn struck(
  patch : @graph.Patch[String],
  block~ : Int32 = 128,
  again~ : Bool = false,
  edit~ : (@graph.PatchRuntime[String]) -> Unit raise = _ => (),
) -> Array[Float] raise {
  let ctx = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=block,
  )
  let runtime = @graph.PatchRuntime(patch, ctx)
  let input = ctx.make_stereo_buffer()
  let heard = []
  for start = 0; start < 4096; start = start + block {
    if start == EDIT {
      edit(runtime)
    }
    let strike : Float = if start == 0 || (again && start == LATER_HIT) {
      1.0
    } else {
      0.0
    }
    input.left[0] = strike
    input.right[0] = strike
    assert_true(runtime.feed(input.view(end=block)))
    heard.append(runtime.output().left.to_owned())
  }
  heard
}

///|
fn energy(samples : ArrayView[Float]) -> Double {
  samples.iter().fold(init=0.0, (sum, x) => sum + x.to_double() * x.to_double())
}

///|
/// The largest difference between two samples in a row, from just before `EDIT` on.
fn largest_step(samples : Array[Float]) -> Double {
  let mut largest = 0.0
  for i in EDIT..<samples.length() {
    let step = (samples[i].to_double() - samples[i - 1].to_double()).abs()
    if step > largest {
      largest = step
    }
  }
  largest
}

///|
/// Replaces the patch of a runtime.
fn swapping(
  next : @graph.Patch[String],
  fade~ : Int32 = 0,
) -> (@graph.PatchRuntime[String]) -> Unit raise {
  runtime => runtime.swap(next, crossfade_samples=fade)
}

///|
fn refusal(
  runtime : @graph.PatchRuntime[String],
  next : @graph.Patch[String],
) -> @graph.PatchSwapError? {
  runtime.swap(next) catch {
    error => return Some(error)
  }
  None
}

///|
test "a control moves a ringing tail and leaves its modes alone" {
  for block in [64, 128] {
    let before = struck(plate([440.0, 1230.0]), block~)
    let moved = struck(plate([440.0, 1230.0]), block~, edit=runtime => {
      assert_true(runtime.set("pickup", 0.5) is Applied)
    })
    assert_true(energy(before[EDIT:]) > 1.0e-4)
    assert_eq(moved[:EDIT], before[:EDIT])
    assert_eq(moved[EDIT:].to_owned(), before[EDIT:].map(x => x * 0.5))
    // A later strike has the new value too.
    let twice = struck(plate([440.0, 1230.0]), block~, again=true)
    let after = struck(plate([440.0, 1230.0]), block~, again=true, edit=runtime => {
      ignore(runtime.set("pickup", 0.5))
    })
    assert_eq(after[EDIT:].to_owned(), twice[EDIT:].map(x => x * 0.5))
  }
}

///|
test "a swap ends a ringing tail, also when the modes and the names stay" {
  let old = plate([440.0, 1230.0])
  for block in [64, 128] {
    let before = struck(old, block~, again=true)
    for
      next in [
        old, // the same
        plate([440.0, 1230.0, 2900.0]), // one mode more
        plate([440.0]), // one mode less
        plate([440.0, 1230.0], pickup="output"), // another name
      ] {
      let cut = struck(old, block~, again=true, edit=swapping(next))
      // Nothing is left, and the later strike is the first one of the new patch.
      assert_true(cut[EDIT:LATER_HIT].iter().all(x => x == 0.0))
      assert_eq(
        cut[LATER_HIT:].to_owned(),
        struck(next, block~)[:EDIT].to_owned(),
      )
      // A fade of 256 samples is the old tail under a cosine, then the same silence.
      let faded = struck(old, block~, again=true, edit=swapping(next, fade=256))
      for i in 0..<256 {
        let gain = @math.cos(i.to_double() / 256.0 * @math.PI / 2.0)
        let expected = before[EDIT + i].to_double() * gain
        assert_true((faded[EDIT + i].to_double() - expected).abs() < 1.0e-6)
      }
      assert_eq(faded[EDIT + 256:].to_owned(), cut[EDIT + 256:].to_owned())
    }
  }
}

///|
test "after a swap a control goes by the name in the first patch, until it is bound again" {
  let renamed = plate([440.0], pickup="output")
  ignore(
    struck(plate([440.0]), edit=runtime => {
      runtime.swap(renamed)
      runtime.process()
      assert_true(runtime.set("pickup", 0.5) is UnknownKey)
      assert_true(runtime.set("output", 0.5) is UnknownKey)
      assert_true(runtime.rebind(renamed).set("output", 0.5) is Applied)
    }),
  )
}

///|
test "a fade hides the step of a cut but not the loss of the tail" {
  let old = plate([440.0, 1230.0])
  let before = struck(old)
  let cut = struck(old, edit=swapping(old))
  let faded = struck(old, edit=swapping(old, fade=256))
  // The step is 3.5 times as large as any of the tail itself.
  assert_true(largest_step(cut) > largest_step(before) * 3.0)
  assert_true(largest_step(faded) <= largest_step(before))
  // 61% of the energy comes after the fade, and a fade keeps none of it.
  let share = energy(before[EDIT + 256:]) / energy(before[EDIT:])
  assert_true(share > 0.55 && share < 0.65)
  assert_eq(energy(faded[EDIT + 256:]), 0.0)
}

///|
test "a refused edit and a second one in a fade leave the tail as it was" {
  let old = plate([440.0, 1230.0])
  // An attack of 100,000 s is too long at 48 kHz.
  let unplayable = @graph.Patch::build(patch => patch.adsr(attack=1.0e5))
  for block in [64, 128] {
    let refused = struck(old, block~, again=true, edit=runtime => {
      assert_true(refusal(runtime, unplayable) is Some(RecompileRejected(_)))
      assert_true(runtime.set("output", 0.5) is UnknownKey)
      assert_true(runtime.set("pickup", 0.0 / 0.0) is InvalidParamValue)
    })
    assert_eq(refused, struck(old, block~, again=true))
    let next = plate([440.0])
    let twice = struck(old, block~, again=true, edit=runtime => {
      runtime.swap(next, crossfade_samples=256)
      assert_true(refusal(runtime, old) is Some(PendingSwap))
      // Both take the control while one replaces the other.
      assert_true(runtime.set("pickup", 0.5) is Applied)
    })
    assert_eq(
      twice[EDIT:].to_owned(),
      struck(old, block~, again=true, edit=swapping(next, fade=256))[EDIT:].map(x => {
          x * 0.5
        },
      ),
    )
  }
}
