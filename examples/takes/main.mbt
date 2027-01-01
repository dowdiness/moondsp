///|
const FRAMES : Int32 = 16 * SAMPLE_RATE

///|
/// How often the trace shows the clock and the level. Operations and hits are at their frame.
const SHOWN_EVERY : Int32 = 480

///|
let takes : Array[(String, Score)] = [
  ("steady", []),
  ("push-290993", [(290_993, Push)]),
  ("push-290994", [(290_994, Push)]),
  ("hurry", [(0, Hurry(4.0))]),
]

///|
fn Operation::json(self : Operation) -> Json {
  match self {
    Push => { "push": 1.0 }
    Hurry(amount) => { "hurry": amount }
  }
}

///|
async fn main {
  guard @env.args() is [_, folder, toolchain, ..] else {
    println("usage: takes FOLDER TOOLCHAIN")
    return
  }
  let steady = Take(Cell(rate_hz=8.0), [], frames=FRAMES)
  for each in takes {
    let (name, score) = each
    let cell = Cell(rate_hz=8.0)
    let shown : Array[Json] = []
    let take = Take(cell, score, frames=FRAMES, watch=(at, cell) => {
      if at % SHOWN_EVERY == 0 {
        shown.push([at, cell.clock, cell.power.sqrt()])
      }
    })
    let trace : Json = {
      "take": name,
      "toolchain": toolchain,
      "sample_rate": SAMPLE_RATE,
      "frames": take.samples.length(),
      "initial": { "rate_hz": 8.0, "clock": 0.0, "bump": 0.0, "hurry": 0.0 },
      "gain": 1.0,
      "operations": take.applied.map(each => {
        Json::array([Json::number(each.0.to_double()), each.1.json()])
      }),
      "hits": take.hits,
      "frame_clock_rms": shown,
    }
    @fs.write_binary(
      "\{folder}/\{name}.wav",
      @wav.encode_from_float(
        format=IeeeF32,
        sample_rate=SAMPLE_RATE,
        channels=1,
        samples=take.samples,
      ),
    )
    @fs.write_text("\{folder}/\{name}.json", trace.stringify())
    match steady.difference(take) {
      None => println("\{name}: the steady take")
      Some({ first, largest, }) =>
        println(
          "\{name}: differs from the steady take from frame \{first} on, by \{largest} at most",
        )
    }
  }
}
