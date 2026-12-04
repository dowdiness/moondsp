#!/usr/bin/env python3
import base64
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
flacs = sorted((root / "web/live/public/samples/vcsl").glob("*.flac"))
lines = ["///|", "pub fn files() -> Map[String, Bytes] {", "  {"]
lines += [f'    "{flac.stem}": decode({flac.stem}),' for flac in flacs]
lines += ["  }", "}", "", "///|", "fn decode(text : String) -> Bytes {"]
lines += ["  @base64.decode_lossy(text, ignore_whitespace=true)", "}"]
for flac in flacs:
    encoded = base64.b64encode(flac.read_bytes()).decode()
    lines += ["", "///|", f"let {flac.stem} : String ="]
    lines += [f"  #|{encoded[i:i + 96]}" for i in range(0, len(encoded), 96)]
(root / "cli/bank/bank.mbt").write_text("\n".join(lines) + "\n")
