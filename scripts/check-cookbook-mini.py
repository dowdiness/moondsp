#!/usr/bin/env python3
"""Parse Mini examples embedded in documentation with the production parser, and
check the tables of the syntax reference against the vocabulary it reads.

`<!-- vocabulary: s .gain sine.range -->` before a `<dl>` says what the table
lists. `--write` fills the tables in.
"""

from __future__ import annotations

from html import escape, unescape
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

FENCE_MODES = {
    "```mini": "parse_play_source",
    "```mini-song": "parse_song",
}
COOKBOOK = "docs/guides/live-coding-cookbook.md"
REFERENCE = "docs/mini-notation.md"
LIVE_START = "<!-- LIVE_SYNTAX_REFERENCE_START -->"
LIVE_END = "<!-- LIVE_SYNTAX_REFERENCE_END -->"
TABLE = re.compile(
    r"^<!-- vocabulary: ([^\n]*) -->\n<dl>\n(?:  <dt>[^\n]*\n)*</dl>\n", re.MULTILINE
)
# Lists every entry of the vocabulary: the name a table gives it, how it is
# written, and its description.
VOCABULARY_MARK = "VOCABULARY "
VOCABULARY_TEST = f'''///|
test "print the vocabulary" {{
  let {{ calls, signals, .. }} = vocabulary()
  let rows : Array[(String, String, String)] = [
    ..calls
    .iter()
    .filter(call => !(call.position is Callback))
    .map(call => {{
      let key = match call.position {{
        AfterPattern => ".\\{{call.name}}"
        AfterSignal => "sine.\\{{call.name}}"
        AfterSong => "song.\\{{call.name}}"
        Declaration => "\\{{call.name}};"
        _ => call.name
      }}
      (key, call.form(), call.description)
    }}),
    ..signals.map(term => ("signals", term.name, term.description)),
    ..notation_marks().map(term => ("marks", term.name, term.description)),
  ]
  println("{VOCABULARY_MARK}" + ToJson::to_json(rows).stringify())
}}
'''


def extract_blocks(path: Path) -> list[tuple[int, str, str]]:
    blocks: list[tuple[int, str, str]] = []
    active: tuple[int, str] | None = None
    lines: list[str] = []

    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        marker = line.strip()
        if active is None:
            parser = FENCE_MODES.get(marker)
            if parser is not None:
                active = (line_number, parser)
                lines = []
        elif marker == "```":
            start_line, parser = active
            blocks.append((start_line, parser, "\n".join(lines)))
            active = None
            lines = []
        else:
            lines.append(line)

    if active is not None:
        start_line, _ = active
        raise ValueError(f"unterminated Mini fence at {path}:{start_line}")
    return blocks


def live_reference(path: Path) -> list[tuple[int, str, str]]:
    """Read the same HTML section as web/live/vite.config.ts."""
    before, start, rest = path.read_text(encoding="utf-8").partition(LIVE_START)
    reference, end, _ = rest.partition(LIVE_END)
    if not start or not end:
        raise ValueError(f"missing Live syntax reference in {path}")

    blocks = []
    for line, source in enumerate(reference.splitlines(), before.count("\n") + 1):
        # Inline code in notes includes fragments and intentional counterexamples.
        if source.strip().startswith("<p><code>"):
            match = re.fullmatch(r"<p><code>(.*?)</code></p>", source.strip())
            if not match:
                raise ValueError(f"malformed Mini example at {path}:{line}")
            score = unescape(match[1].replace("<br>", "\n")).replace("\xa0", " ")
            blocks.append((line, "parse_play_source", score))
    if not blocks:
        raise ValueError(f"no runnable Live examples in {path}")
    return blocks


def with_tables(text: str, vocabulary: list[tuple[str, str, str]]) -> str:
    """The reference with every table filled in. Each entry is in one table."""
    rows: dict[str, list[str]] = {}
    for key, form, description in vocabulary:
        row = f"  <dt>{escape(form, quote=False)}</dt><dd>{escape(description, quote=False)}</dd>\n"
        rows.setdefault(key, []).append(row)
    unused = set(rows)

    def table(match: re.Match[str]) -> str:
        keys = match[1].split()
        for key in keys:
            if key not in unused:
                state = "is in two tables" if key in rows else "is not in the vocabulary"
                raise SystemExit(f"ERROR: {REFERENCE}: '{key}' {state}")
            unused.remove(key)
        body = "".join(row for key in keys for row in rows[key])
        return f"<!-- vocabulary: {match[1]} -->\n<dl>\n{body}</dl>\n"

    filled, tables = TABLE.subn(table, text)
    if tables != len(re.findall(r"^<!-- vocabulary:", text, re.MULTILINE)):
        raise SystemExit(f"ERROR: {REFERENCE}: a vocabulary mark has no table right after it")
    if unused:
        raise SystemExit(f"ERROR: {REFERENCE}: in no table: {' '.join(sorted(unused))}")
    return filled


def check_tables(path: Path, output: str, write: bool) -> bool:
    lines = [line for line in output.splitlines() if line.startswith(VOCABULARY_MARK)]
    if len(lines) != 1:
        raise ValueError("the vocabulary was not printed once")
    text = path.read_text(encoding="utf-8")
    before, start, rest = text.partition(LIVE_START)
    shown, end, after = rest.partition(LIVE_END)
    shown = with_tables(shown, json.loads(lines[0].removeprefix(VOCABULARY_MARK)))
    filled = before + start + shown + end + after
    if filled == text:
        return True
    if write:
        path.write_text(filled, encoding="utf-8")
        print(f"Wrote the tables of {REFERENCE}.")
        return True
    print(
        f"ERROR: the tables of {REFERENCE} are not those of the vocabulary; "
        "run scripts/check-cookbook-mini.py --write",
        file=sys.stderr,
    )
    return False


def generated_test(document: Path, blocks: list[tuple[int, str, str]]) -> str:
    source: list[str] = []
    label = document.as_posix()
    for index, (line, parser, text) in enumerate(blocks):
        test_name = json.dumps(f"Mini block {index + 1} at {label}:{line}")
        input_text = json.dumps(text, ensure_ascii=False)
        failure_prefix = json.dumps(f"{label}:{line}: ")
        if parser == "parse_song":
            body = [
                f"  try ignore({parser}({input_text})) catch {{",
                f"    problem => fail({failure_prefix} + problem.to_string())",
                "  }",
            ]
        else:
            body = [
                f"  match {parser}({input_text}) {{",
                "    Ok(_) => ()",
                f"    Err(problem) => fail({failure_prefix} + problem.to_string())",
                "  }",
            ]
        source.extend(
            [
                "///|",
                f"test {test_name} {{",
                *body,
                "}",
                "",
            ]
        )
    return "\n".join(source)


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    arguments = sys.argv[1:]
    write = arguments == ["--write"]
    if write:
        arguments = []
    if len(arguments) > 1 or any(argument.startswith("-") for argument in arguments):
        print(
            "usage: scripts/check-cookbook-mini.py [--write | markdown-file]",
            file=sys.stderr,
        )
        return 2
    documents = [
        (repo_root / argument).resolve() for argument in arguments or [COOKBOOK, REFERENCE]
    ]
    reference = repo_root / REFERENCE
    tests = ["// Generated by scripts/check-cookbook-mini.py; do not commit.\n"]
    pattern_count = song_count = 0
    for document in documents:
        if not document.is_file():
            print(f"ERROR: documentation file not found: {document}", file=sys.stderr)
            return 2
        blocks = extract_blocks(document)
        if document == reference:
            blocks.extend(live_reference(document))
            tests.append(VOCABULARY_TEST)
        if not blocks:
            print(f"ERROR: no Mini examples in {document}", file=sys.stderr)
            return 2
        label = (
            document.relative_to(repo_root)
            if document.is_relative_to(repo_root)
            else document
        )
        tests.append(generated_test(label, blocks))
        pattern_count += sum(parser == "parse_play_source" for _, parser, _ in blocks)
        song_count += sum(parser == "parse_song" for _, parser, _ in blocks)

    mini_dir = repo_root / "mini"
    test_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            prefix="cookbook_docs_",
            suffix="_wbtest.mbt",
            dir=mini_dir,
            delete=False,
        ) as test_file:
            test_path = Path(test_file.name)
            test_file.write("\n".join(tests))

        result = subprocess.run(
            [
                "moon",
                "test",
                str(test_path.relative_to(repo_root)),
                "--target",
                "native",
                "--deny-warn",
            ],
            cwd=repo_root,
            check=False,
            stdout=subprocess.PIPE,
            encoding="utf-8",
        )
        for line in result.stdout.splitlines():
            if not line.startswith(VOCABULARY_MARK):
                print(line)
        if result.returncode != 0:
            return result.returncode
    finally:
        if test_path is not None:
            test_path.unlink(missing_ok=True)

    if reference in documents and not check_tables(reference, result.stdout, write):
        return 1
    print(
        f"OK: parsed {pattern_count} pattern and {song_count} song "
        "documentation blocks."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
