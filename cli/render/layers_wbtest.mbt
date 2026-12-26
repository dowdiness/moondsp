///|
/// A dry song whose parts start and end inside blocks, may overlap, and are
/// as short as one frame.
fn gen_whole_layer() -> @cqc.Generator[String] {
  let sounds = [
    "s(\"bd sd\").gain(0.25)", "s(\"hh*5\").pan(-0.5)", "note(\"C3 E3 G3\").s(\"bass\").gain(0.3)",
  ]
  @cqc.int_range(1, 8, inclusive=false).flat_map(mask => {
    @cqc.elements(["1/3", "3/7", "1/2", "1/50000"])
    .array_with_size(3)
    .zip(@cqc.elements(["0", "1/11", "2/5"]).array_with_size(3))
    .zip(@cqc.elements([97, 137, 480]))
    .map(t => {
      let ((lengths, starts), bpm) = t
      let used = [
        for i, sound in sounds if ((mask >> i) & 1) == 1 => sound
      ].join(",")
      let sections = lengths
        .mapi((i, n) => "section(\"s\{i}\",\{n},whole.gain(0.\{i + 3}))")
        .join(",")
      let parts = starts
        .mapi((i, at) => "part(\"p\{i}\",\"s\{i}\",\{at})")
        .join(",")
      "let whole = stack(\{used});\nsong(bpm(\{bpm}),\{sections},\{parts})"
    })
  })
}

///|
test "prop: a layer around the whole of a dry song measures what the mix does" {
  let measures_the_mix = (source : String) => {
    let (render, wholes) = rendered_with_wholes(source)
    assert_eq(render.layers.length(), 1)
    assert_layer(render.layers[0], wholes[0], render)
  }
  @qc.quick_check(
    @qc.forall(gen_whole_layer(), source => {
      Ok(measures_the_mix(source)) catch {
        error => Err(error)
      }
    }),
    max_success=12,
  )
}

///|
test "a score may have any number of layers" {
  let count = 60
  let indices = [ for i in 0..<count => i ]
  let lets = indices
    .map(i => "let v\{i} = s(\"bd\").gain(0.\{i + 10});\n")
    .join("")
  let sections = indices.map(i => "section(\"s\{i}\",1/16,v\{i})").join(",")
  let parts = indices.map(i => "part(\"p\{i}\",\"s\{i}\")").join(",")
  let (render, wholes) = rendered_with_wholes(
    "\{lets}song(bpm(480),\{sections},\{parts})",
  )
  assert_eq(render.layers.length(), count)
  let unit = render.layers[0].level.unwrap().peak / 0.1
  assert_true(unit > 0.01)
  for i, layer in render.layers {
    assert_eq(layer.name, "v\{i}")
    assert_eq(wholes[i].onsets, 1)
    assert_eq(layer.sections[i].unwrap().onsets, 1)
    let gain = (i + 10).to_double() / 100.0
    assert_true(
      (layer.level.unwrap().peak / (unit * gain) - 1.0).abs() < 1.0e-5,
    )
  }
}

///|
test "sounds outside every let are warned about like any layer" {
  let render = rendered(
    "let hat = s(\"hh\"); song(section(\"a\", 1, stack(hat, s(\"bd\").gain(0))), part(\"p\", \"a\"))",
    layers=true,
  )
  assert_eq(render.layers.map(layer => layer.name), ["hat", "(rest)"])
  assert_eq(silent_warnings(render), [
    "Warning: (rest) makes no sound in part p",
  ])
}

///|
test "a layer is silent below -75 dBFS, however quiet the rest of the score" {
  let with_gain = (gain : String) => {
    rendered("let kick = s(\"bd\").gain(\{gain}); kick", cycles=1, layers=true)
  }
  let quiet = with_gain("0.0001")
  let peak = dbfs(quiet.layers[0].level.unwrap().peak * 1000.0).unwrap() - 60.0
  assert_true(peak < -80.0)
  assert_eq(silent_warnings(quiet), ["Warning at 1:5: kick makes no sound"])
  let soft = with_gain("0.001")
  assert_true(
    dbfs(soft.layers[0].level.unwrap().peak).unwrap() > INAUDIBLE_DBFS,
  )
  assert_true(silent_warnings(soft).is_empty())
}

///|
test "a note is heard for as long as it sounds, past the part that started it" {
  let (render, wholes) = rendered_with_wholes(
    (
      #|let swell = note("~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ ~ C4").s("pad")
      #|  .gain(0.004).attack(3).hold(3).release(1);
      #|song(bpm(120), section("a", 1, swell), section("b", 3, s("bd")),
      #|  part("first", "a"), part("second", "b"))
    ),
  )
  let swell = render.layers[0]
  let audible = @math.pow(10.0, INAUDIBLE_DBFS / 20.0)
  assert_true(swell.sections[0].unwrap().peak < audible)
  assert_true(wholes[0].peak > audible)
  assert_eq(silent_warnings(render), [])
}

///|
test "a layer's level joins the parts that use it" {
  // At 480 bpm a cycle is 24000 frames.
  let render = rendered(
    (
      #|let hit = s("bd");
      #|song(bpm(480), section("quiet", 1, hit.gain(0)), section("rest", 2, silence()),
      #|  section("loud", 1, hit),
      #|  part("p", "quiet"), part("q", "rest"), part("r", "loud"))
    ),
    layers=true,
  )
  let level = render.layers[0].level.unwrap()
  assert_eq((level.frames, level.onsets), (48000, 2))
  let loud = render.layers[0].sections[2].unwrap()
  // The part without the layer counts neither as time nor as silence.
  assert_eq(level.leading_silence, 24000 + loud.leading_silence)
  assert_eq(level.peak, loud.peak)
}

///|
test "layer levels include ducking, but not the reverb, the delay or the master" {
  let bass = (header : String, controls : String, kick : String) => {
    let render = rendered(
      "bpm(120);\{header}let bass = note(\"C2\").s(\"bass\")\{controls}; let kick = \{kick}; stack(bass, kick)",
      cycles=1,
      layers=true,
    )
    (render.layers[0], render.stats.level)
  }
  let (dry, dry_mix) = bass("", "", "s(\"~\")")
  let (wet, wet_mix) = bass(
    "master(0.8); ", ".room(0.9).delay(0.8)", "s(\"~\")",
  )
  assert_eq(wet.level.unwrap(), dry.level.unwrap())
  assert_eq(wet.brightness, dry.brightness)
  assert_true((wet_mix.rms / dry_mix.rms - 1.0).abs() > 0.01)
  let (ducked, _) = bass("", ".duck(1)", "s(\"bd*4\")")
  assert_true(ducked.level.unwrap().rms < dry.level.unwrap().rms * 0.95)
}

///|
test "sends are weighted by the energy of the notes, and absent without any" {
  let render = rendered(
    (
      #|bpm(60);
      #|let even = s("bd bd").room("0 1").delay(0.25);
      #|let muted = s("bd").gain(0).room(0.5);
      #|stack(even, muted)
    ),
    cycles=1,
    layers=true,
  )
  let even = render.layers[0]
  assert_true((even.room.unwrap() - 0.5.sqrt()).abs() < 1.0e-3)
  assert_true((even.delay.unwrap() - 0.25).abs() < 1.0e-12)
  let muted = render.layers[1]
  assert_true(muted.room is None && muted.delay is None)
  let row = render
    .to_lines()
    .iter()
    .find_first(line => line.contains("  muted "))
    .unwrap()
  assert_eq(row.split(" ").filter(cell => cell != "").collect(), [
    "3", "muted", "silent", "-", "0.3", "-", "-",
  ])
}

///|
test "a let inside itself twice, or stolen from, counts only its own notes" {
  let render = rendered(
    (
      #|bpm(240);
      #|let left = note("C2*16").s("pad").gain(0.5).release(8).pan(-1);
      #|let right = note("C4*15").s("pad").gain(0.5).release(8).pan(1);
      #|let both = stack(left, right, left.gain(0));
      #|both
    ),
    cycles=4,
    layers=true,
  )
  let side = (offset : Int32) => {
    let samples = render.samples
    [
      for i, _ in samples => if i % 2 == offset { samples[i] } else { 0.0 }
    ]
  }
  for channel in [0, 1] {
    let alone = Stats::analyze(side(channel)[:], onsets=0).level
    let level = render.layers[channel].level.unwrap()
    assert_true((level.rms - alone.rms).abs() < 1.0e-6)
    assert_true((level.peak - alone.peak).abs() < 1.0e-6)
  }
  assert_eq(render.layers.map(layer => layer.level.unwrap().onsets), [
    128, 60, 188,
  ])
}

///|
test "a stopped performance counts nothing more" {
  let job = prepare(
    "bpm(480); let hat = s(\"hh*64\"); hat",
    sample_store(@bank.files()),
    cycles=Cycles(1),
    layers=true,
  )
  let performance = job.start()
  assert_true(performance.next_block())
  let layer = performance.meter.layers[0]
  performance.stop()
  let (onsets, energy) = (performance.onsets.total(), layer.energy)
  assert_true(onsets > 0 && energy > 0.0)
  for _ in 0..<20 {
    assert_true(job.player.process() is None)
  }
  assert_eq(performance.onsets.total(), onsets)
  assert_eq(layer.onsets.total(), onsets)
  assert_eq(layer.energy, energy)
}
