#!/usr/bin/env python3
"""Check the Markdown documentation.

1. Relative links point to existing files, and `#anchors` to existing headings.
2. Code blocks preceded by `<!-- snippet: <path> -->` appear verbatim in that file, so examples
   in the docs are always backed by files that the test suite renders and validates.

External (http) links are not checked, to keep the check offline and deterministic.
"""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SKIP_DIRS = {".git", "build", "node_modules", ".claude", ".archive", "schema"}

LINK = re.compile(r"(?<!!)\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
SNIPPET = re.compile(r"<!--\s*snippet:\s*(\S+)\s*-->\s*\n```[^\n]*\n(.*?)\n```", re.S)
FENCE = re.compile(r"```.*?```", re.S)


def slug(heading: str) -> str:
    """GitHub-style anchor for a heading."""
    s = heading.strip().lower()
    s = re.sub(r"[^\w\- ]", "", s)
    return s.replace(" ", "-")


def anchors(md: pathlib.Path) -> set:
    text = FENCE.sub("", md.read_text())
    return {slug(m.group(1)) for m in re.finditer(r"^#{1,6}\s+(.+?)\s*#*$", text, re.M)}


def markdown_files():
    # Files of this repository, also new ones not yet added: not the schema checkout (own repository and checks) or
    # other untracked directories. Falls back to scanning the tree outside a git checkout.
    try:
        out = subprocess.run(["git", "ls-files", "--cached", "--others", "--exclude-standard", "*.md"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
        yield from (ROOT / f for f in out.splitlines())
        return
    except (OSError, subprocess.CalledProcessError):
        pass
    for p in ROOT.rglob("*.md"):
        if not any(part in SKIP_DIRS for part in p.relative_to(ROOT).parts):
            yield p


def main() -> int:
    errors = []
    files = sorted(markdown_files())
    for md in files:
        rel = md.relative_to(ROOT)
        text = md.read_text()
        for m in LINK.finditer(FENCE.sub("", text)):
            target = m.group(1)
            if re.match(r"^[a-z]+:", target):
                continue
            path, _, anchor = target.partition("#")
            dest = (md.parent / path).resolve() if path else md
            if not dest.exists():
                errors.append(f"{rel}: broken link '{target}'")
                continue
            if anchor and dest.suffix == ".md" and anchor not in anchors(dest):
                errors.append(f"{rel}: missing anchor '#{anchor}' in {dest.relative_to(ROOT)}")
        for m in SNIPPET.finditer(text):
            src, block = m.group(1), m.group(2)
            src_file = ROOT / src
            if not src_file.exists():
                errors.append(f"{rel}: snippet source '{src}' does not exist")
            elif block not in src_file.read_text():
                errors.append(f"{rel}: snippet is out of sync with '{src}'")
    for e in errors:
        print(e, file=sys.stderr)
    print(f"checked {len(files)} Markdown files: {len(errors)} problem(s)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
