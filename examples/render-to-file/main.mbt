///|
async fn main {
  let args = @env.args()
  let source = if args.length() > 1 {
    args[1]
  } else {
    "song(section(\"a\",2,note(\"60 [64 67] 72 67\").release(0.2).room(0.4)),part(\"a1\",\"a\"))"
  }
  let output = if args.length() > 2 { args[2] } else { "out.wav" }
  let length = if args.length() > 3 {
    guard (Some(@string.parse_int(args[3])) catch { _ => None }) is Some(ms) &&
      ms >= 0 else {
      println("invalid milliseconds: " + args[3])
      return
    }
    Some(@render.Seconds(ms.to_double() / 1000.0))
  } else {
    None
  }
  let song = @mini.compile(source) catch {
    error => {
      println("\{error}")
      return
    }
  }
  let audio = @render.audio(song, length?) catch {
    error => {
      println("\{error}")
      return
    }
  }
  try {
    let bytes = audio.wav()
    @fs.write_binary(output, bytes)
    println("wrote \{output}: \{bytes.length()} bytes")
  } catch {
    error => println("could not write \{output}: \{error}")
  }
}
