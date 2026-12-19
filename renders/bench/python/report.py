"""The same job as renders/report.rb, for the benchmark: every screen's answer against the base, which picture drew
each branch of view code, and the report. Standard library only. Its output matches the Ruby's byte for byte.

    python3 report.py DIRECTORY [--against REF] [--root CHECKOUT]
"""

import glob
import json
import os
import re
import shutil
import struct
import sys
import zlib
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

# What Ruby's `strip` takes off the ends of a string. Python's own takes more: a no-break space, for one.
BLANK = "\0\t\n\v\f\r "


# ---- pictures


class Unreadable(Exception):
    pass


SIGNATURE = b"\x89PNG\r\n\x1a\n"


@dataclass
class Difference:
    """Where two pictures differ: how many pixels, and the box that holds them all (left, top, right, bottom, counted
    from the top left, the last column and row included). `sizes` is set instead when the pictures' sizes differ."""

    pixels: Optional[int] = None
    box: Optional[list] = None
    sizes: Optional[list] = None

    def __str__(self):
        if self.sizes:
            before, after = ("×".join(map(str, size)) for size in self.sizes)
            return f"{before} became {after}"
        left, top, right, bottom = self.box
        differ = "pixel differs" if self.pixels == 1 else "pixels differ"
        return f"{self.pixels} {differ}, between {left},{top} and {right},{bottom}"

    def to_dict(self):
        return {"sizes": self.sizes} if self.sizes else {"pixels": self.pixels, "box": self.box}


class Picture:
    """One picture the tour took, read from its PNG: the size and every pixel as four bytes (red, green, blue, alpha).
    Reads what macOS writes for a window: 8 bits a channel, RGB or RGBA, not interlaced."""

    def __init__(self, width, height, rows):
        self.width = width
        self.height = height
        self.rows = rows

    @classmethod
    def read(cls, path):
        data = Path(path).read_bytes()
        if not data.startswith(SIGNATURE):
            raise Unreadable(f"{path} is not a PNG")
        header = None
        packed = bytearray()
        at = len(SIGNATURE)
        while at + 8 <= len(data):
            length, kind = struct.unpack(">I4s", data[at:at + 8])
            if kind == b"IHDR":
                header = struct.unpack(">IIBBBBB", data[at + 8:at + 8 + length])
            if kind == b"IDAT":
                packed += data[at + 8:at + 8 + length]
            at += length + 12
        width, height, depth, color, _, _, interlace = header or [None] * 7
        channels = {2: 3, 6: 4}.get(color)
        if not (depth == 8 and channels and interlace == 0):
            raise Unreadable(f"{path}: only 8-bit RGB or RGBA PNGs without interlacing can be read")
        rows = unfilter(zlib.decompress(packed), width * channels, channels)
        if channels == 3:
            rows = [b"".join(row[at:at + 3] + b"\xff" for at in range(0, len(row), 3)) for row in rows]
        return cls(width, height, [bytes(row) for row in rows])

    def difference(self, before, tolerance=2):
        """None when the two show the same screen: no channel of any pixel more than `tolerance` of 255 apart. An
        overlay scroll bar fades on its own clock and can land a grey level apart between two renders of the same
        code; a real change moves far more."""
        if not (self.width == before.width and self.height == before.height):
            return Difference(sizes=[[before.width, before.height], [self.width, self.height]])
        pixels = 0
        left = top = right = bottom = None
        for y, mine in enumerate(self.rows):
            theirs = before.rows[y]
            if mine == theirs:
                continue
            for x in range(self.width):
                at = x * 4
                if (mine[at] == theirs[at] and mine[at + 1] == theirs[at + 1] and mine[at + 2] == theirs[at + 2]
                        and mine[at + 3] == theirs[at + 3]):
                    continue
                if not any(abs(mine[at + channel] - theirs[at + channel]) > tolerance for channel in range(4)):
                    continue
                pixels += 1
                if left is None or x < left:
                    left = x
                if right is None or x > right:
                    right = x
                if top is None:
                    top = y
                bottom = y
        return Difference(pixels=pixels, box=[left, top, right, bottom]) if pixels else None


def unfilter(raw, stride, step):
    """PNG stores each row as its difference from the pixels before it; this undoes that, row by row."""
    above = bytearray(stride)
    rows = []
    for y in range(len(raw) // (stride + 1)):
        start = y * (stride + 1)
        kind = raw[start]
        row = bytearray(raw[start + 1:start + 1 + stride])
        if kind == 1:
            for i in range(step, stride):
                row[i] = (row[i] + row[i - step]) & 255
        elif kind == 2:
            for i in range(stride):
                row[i] = (row[i] + above[i]) & 255
        elif kind == 3:
            for i in range(stride):
                row[i] = (row[i] + (((0 if i < step else row[i - step]) + above[i]) >> 1)) & 255
        elif kind == 4:
            for i in range(stride):
                left, corner = (0, 0) if i < step else (row[i - step], above[i - step])
                row[i] = (row[i] + paeth(left, above[i], corner)) & 255
        rows.append(row)
        above = row
    return rows


def paeth(left, up, corner):
    toward_left = abs(up - corner)
    toward_up = abs(left - corner)
    toward_corner = abs(left + up - 2 * corner)
    if toward_left <= toward_up and toward_left <= toward_corner:
        return left
    if toward_up <= toward_corner:
        return up
    return corner


# ---- screens


@dataclass
class Screen:
    """One capture, and the answer its pixels give when the PR's picture is held against the base branch's."""

    name: str
    answer: Optional[str] = None
    difference: Optional[Difference] = None

    # Where each picture is, from the renders folder: this branch's, and the base branch's.
    @property
    def head(self):
        return None if self.answer == "removed" else f"head/{self.name}.png"

    @property
    def base(self):
        return f"base/{self.name}.png" if self.answer in ("changed", "removed", "no change") else None


# Every capture lands in exactly one, listed in the order a reader needs them.
ANSWERS = ["changed", "net new", "removed", "no change"]


def sort_screens(directory, order=()):
    """Sorts the captures under `directory`: head/*.png are this branch's, base/*.png the base branch's. Without a
    base there is nothing to answer, and each screen's answer is None. `order` is the tour's, for the screens it
    names; the rest follow by name."""
    head = picture_names(os.path.join(directory, "head"))
    base = picture_names(os.path.join(directory, "base")) if os.path.isdir(os.path.join(directory, "base")) else None
    names = list(dict.fromkeys(head + (base or [])))
    names.sort(key=lambda name: (order.index(name) if name in order else len(order), name))
    screens = []
    for name in names:
        if base is None:
            screens.append(Screen(name))
        elif name not in base:
            screens.append(Screen(name, "net new"))
        elif name not in head:
            screens.append(Screen(name, "removed"))
        else:
            difference = differ(os.path.join(directory, "head", f"{name}.png"),
                                os.path.join(directory, "base", f"{name}.png"))
            screens.append(Screen(name, "changed" if difference else "no change", difference))
    return screens


def picture_names(directory):
    if not os.path.isdir(directory):
        return []
    return [os.path.splitext(file)[0] for file in os.listdir(directory) if file.endswith(".png")]


def differ(head, base):
    if Path(head).read_bytes() == Path(base).read_bytes():
        return None
    return Picture.read(head).difference(Picture.read(base))


# ---- coverage


@dataclass
class Region:
    """A region of view code and the captures that drew it. `code` is what the map shows for it; `owner` is the type
    it is declared in. `launched` says it ran as the app launched, before the first picture; `passed`, that it ran on
    the way between two pictures; `entry`, that it is the whole body of a function rather than a branch inside one."""

    file: str
    line: int
    column: int
    end_line: int
    end_column: int
    owner: str
    code: str
    drawn_by: list
    launched: bool
    passed: bool
    entry: bool

    def __str__(self):
        return f"{self.file}:{self.line}"

    def holds(self, other):
        return (self.file == other.file and (self.line, self.column) <= (other.line, other.column)
                and (self.end_line, self.end_column) >= (other.end_line, other.end_column))

    @property
    def at_launch(self):
        """SwiftUI builds the app's scenes once, as it launches, and never again: their bodies can't run during a
        picture, so having run at launch is all there is to ask of them. A branch is different. One that ran only
        at launch was never drawn into a picture, and the tour has to reach it again."""
        return not self.drawn_by and self.launched and self.entry

    @property
    def drawn(self):
        return bool(self.drawn_by) or self.at_launch

    @property
    def why(self):
        """What to say of a region no picture drew."""
        if self.launched:
            return "ran only as the app launched, before any picture"
        if self.passed:
            return "ran only on the way between two pictures: no picture's last step drew it"
        return "never ran"

    def to_dict(self):
        return {
            "file": self.file, "line": self.line, "column": self.column, "owner": self.owner, "code": self.code,
            "drawn_by": self.drawn_by, "at_launch": self.at_launch,
        }


# View code is every file with a SwiftUI body in it: what it holds decides what a screen shows. Source is read as
# bytes, because the compiler counts columns in bytes; Ruby's \s and \w take ASCII only, as a bytes pattern does.
VIEW = re.compile(rb"^\s*var body: some ", re.MULTILINE)
TYPE = re.compile(
    rb"(?:(?:private|fileprivate|public|final|@\w+)\s+)*(?:struct|class|enum|actor|extension)\s+([\w.]+)")
LEAVES = re.compile(r"\b(?:return|throw|break|continue)\b")
CONDITION = re.compile(r"\b(?:if|guard|while|switch)(?a:\s*)\Z")
HANDLER = re.compile(r"\)(?: async)?(?: throws)? -> \(\)(?: in |\Z)")
CLOSERS = str.maketrans("", "", "})")


def view_files(root, under="Fragments"):
    found = glob.glob(os.path.join(glob.escape(root), under, "**", "*.swift"), recursive=True)
    files = sorted(os.path.relpath(path, root) for path in found)
    return [file for file in files if VIEW.search(Path(root, file).read_bytes())]


def is_handler(function):
    """Code that returns nothing draws nothing: it is a handler, run by a key or a click or as a view appears, and
    the UI tests are what press those. Swift names a closure by its signature and the function around it, so one
    `-> ()` anywhere in that chain marks the region as a handler's."""
    return HANDLER.search(function) is not None


class Coverage:
    """What the tour drew, from the compiler's own counters. The renders build counts every region of code that runs:
    a function's body, each branch of an `if` or a `switch`, each side of a `?:`, the right of a `??`, each closure.
    The tour saves the counters at every picture, so a region whose count rose since the copy before it ran to draw
    that picture. A copy with no picture is a checkpoint: what ran up to it counts for no picture (the app launching,
    a state the tour only passes through). A region of view code that no picture drew is a gap: a screen or a variant
    nobody compares."""

    def __init__(self, exports, pictures, root, views, sources=None):
        """`exports` are llvm-cov's JSON for each copy of the counters, in the tour's order: (name, path) pairs.
        `pictures` names the copies that go with a picture; the rest are checkpoints. `root` is the checkout the
        paths in the exports start with; `sources` is where to read the code from, when that is somewhere else."""
        self.captures = list(dict.fromkeys(name for name, _ in exports if name in pictures))
        self.sources = root if sources is None else sources
        self._lines = {}
        launched = set()
        passed = set()
        before = {}
        drawn = defaultdict(list)
        entries = {}
        for index, (name, path) in enumerate(exports):
            counts = self.counts(json.loads(Path(path).read_text(encoding="utf-8")), root, views, entries)
            for key, count in counts.items():
                if count <= before.get(key, 0):
                    continue
                if name in pictures:
                    drawn[key].append(name)
                elif index == 0:
                    launched.add(key)
                else:
                    passed.add(key)
            before = counts
        # In the file's order, a region before the ones inside it.
        keys = sorted(entries, key=lambda key: (key[0], key[1], key[2], -key[3], -key[4]))
        idle = set(self.idle(keys))
        self.regions = [
            Region(
                file=key[0], line=key[1], column=key[2], end_line=key[3], end_column=key[4],
                owner=self.owner(key[0], key[1]), code=self.code(key), drawn_by=drawn[key], launched=key in launched,
                passed=key in passed, entry=entries[key])
            for key in keys if key not in idle
        ]

    def gaps(self):
        """The regions no picture drew, outermost only: a branch inside an undrawn branch is the same gap."""
        undrawn = [region for region in self.regions if not region.drawn]
        return [region for region in undrawn
                if not any(other is not region and other.holds(region) for other in undrawn)]

    def parent(self, region):
        """The region right around this one, if any: what the map nests it under."""
        around = [other for other in self.regions if other is not region and other.holds(region)]
        return around[-1] if around else None

    def counts(self, export, root, views, entries):
        """{ (file, line, column, end line, end column): count } for the view code in one export. Two functions can
        share a region (a property wrapper's initializer has two); their counts add up."""
        counts = defaultdict(int)
        for data in export["data"]:
            for function in data["functions"]:
                if is_handler(function["name"]):
                    continue
                for index, (line, column, end_line, end_column, count, file, _, kind) in enumerate(function["regions"]):
                    if kind != 0:  # code; the other kinds mark gaps between statements and macro expansions
                        continue
                    path = function["filenames"][file].removeprefix(f"{root}/")
                    if path not in views:
                        continue
                    key = (path, line, column, end_line, end_column)
                    entries[key] = entries.get(key) or index == 0
                    counts[key] += count
        return counts

    def idle(self, keys):
        """The regions that say nothing a region around them doesn't: they run whenever it does, so they are no
        variant. The condition of an `if` or the subject of a `switch`. A region with no code in it, which is what
        follows the last brace of a `switch`. And the code after an `if`, which the compiler counts apart for the case
        where the `if` returned early: when the block can't leave (in a view builder none can), it always runs, and
        in a view builder its count is wrong besides, twice the block's. After a block that can leave it stays: it is
        the other branch."""
        idle = []
        for key in keys:
            file, line, column = key[:3]
            block = next(
                (other for other in keys if other[0] == file and other[3] == line and other[4] == column), None)
            if (CONDITION.search(self.lines(file)[line - 1][:column - 1].decode("utf-8", "replace"))
                    or not self.text(key).translate(CLOSERS).strip(BLANK)
                    or (block and not LEAVES.search(self.text(block)))):
                idle.append(key)
        return idle

    def lines(self, file):
        if file not in self._lines:
            with open(os.path.join(self.sources, file), "rb") as source:
                self._lines[file] = [row[:-2] if row.endswith(b"\r\n") else row.rstrip(b"\n") for row in source]
        return self._lines[file]

    def text(self, key):
        """The compiler counts columns in bytes, and a line with ⌘ in it has more bytes than characters."""
        file, line, column, end_line, end_column = key
        rows = self.lines(file)[line - 1:end_line]
        rows[-1] = rows[-1][:end_column - 1]
        rows[0] = rows[0][column - 1:]
        return b"\n".join(rows).decode("utf-8", "replace")

    def owner(self, file, line):
        """The type a line is declared in: the last `struct`, `class`, `enum` or `extension` that starts a line above
        it."""
        for row in reversed(self.lines(file)[:line]):
            match = TYPE.match(row)
            if match:
                return match.group(1).decode()
        return Path(file).stem

    def code(self, key):
        """A block is shown by the line that opens it (`if model.fragments.isEmpty {`); anything smaller, such as one
        side of a `?:` or the code after an early return, by its own first line."""
        file, line, column = key[:3]
        first = self.lines(file)[line - 1]
        if first[column - 1:column] == b"{":
            return first.decode("utf-8").strip(BLANK)
        stripped = (candidate.strip(BLANK) for candidate in self.text(key).split("\n"))
        row = next((candidate for candidate in stripped if candidate), "")
        return f"{row[:79]}…" if len(row) > 80 else row


# ---- the variant map: each view, the branches it can take, and the pictures that drew each. Written from the tour's
# counters, so it says what was drawn, not what someone remembers drawing.

SHOWN = 3


def listed(coverage):
    """The regions worth a line: a view's own functions and every branch in them. The closure a `VStack` or a
    `ForEach` takes is structure rather than a choice, so it is left out unless nothing drew it."""
    return [region for region in coverage.regions
            if not region.entry or not region.drawn or coverage.parent(region) is None]


def variants_markdown(coverage):
    regions = listed(coverage)
    gaps = coverage.gaps()
    lines = ["# Variants", ""]
    lines.append("Every branch of view code and the pictures that drew it, from the counters of one tour. "
                 "`bin/renders` writes this file; change a view or the tour, not the file.")
    lines.append("")
    every = f"{count(len(gaps), 'gap')}: marked **never drawn**." if gaps else "Every one was drawn."
    lines.append(f"{count(len(regions), 'variant')} in {count(len({region.owner for region in regions}), 'view')}, "
                 f"from {count(len(coverage.captures), 'picture')}. {every}")
    groups = {}
    for region in regions:
        groups.setdefault((region.file, region.owner), []).append(region)
    for (file, owner), group in groups.items():
        lines += ["", f"## {owner}", "", f"`{file}`", ""]
        for region in group:
            depth = sum(1 for ancestor in ancestors(coverage, region) if ancestor in regions)
            code = region.code.replace("`", "")
            lines.append(f"{'  ' * depth}- {region.line}: `{code}` — {drew(region)}")
    return "\n".join(lines) + "\n"


def drew(region):
    if not region.drawn:
        return "**never drawn**"
    if region.at_launch:
        return "as the app launches"
    names = ", ".join(f"`{name}`" for name in region.drawn_by[:SHOWN])
    more = len(region.drawn_by) - SHOWN
    return f"{names} and {more} more" if more > 0 else names


def ancestors(coverage, region):
    parent = coverage.parent(region)
    return [parent, *ancestors(coverage, parent)] if parent else []


def count(number, noun, plural=None):
    return f"{number} {noun if number == 1 else plural or noun + 's'}"


# ---- the report


class Report:
    """What one run of bin/renders has to say, written into the renders folder beside head/ and base/:

        renders.json   every screen with its answer and where its pictures are, every gap, every variant
        summary.md     the lists, for the PR comment
        variants.md    the variant map
        report/        report.md and the pictures it shows, for the pull request artifact (only against a base)

    The run is complete when the tour finished and its pictures drew every branch of view code. When it isn't, the
    report still says everything it can, and says first that "no change" can't be trusted."""

    # A pull request artifact takes this many pictures. Past it, the report names the file instead.
    PICTURES = 50

    def __init__(self, directory, root, against=None):
        """`directory` is the renders folder; `root`, the checkout the app was built from; `against`, what base/ was
        drawn from, if anything. `error` is why the run can't be trusted at all, as a sentence; None when the tour
        finished and was counted."""
        self.directory = directory
        self.against = against
        exports = [(re.sub(r"\A[0-9]+-", "", Path(path).stem), path)
                   for path in sorted(glob.glob(os.path.join(directory, "coverage", "*.json")))]
        pictures = picture_names(os.path.join(directory, "head"))
        self.coverage = Coverage(exports, pictures=pictures, root=root, views=view_files(root)) if exports else None
        self.screens = sort_screens(directory, order=[name for name, _ in exports])
        self.error = (
            self.stopped("head", "The tour stopped early, so screens after that point have no picture")
            or self.stopped("base", "The base's tour stopped early, so screens after that point only look new"))
        if self.error is None and not self.coverage:
            self.error = "No counters were saved, so nothing says what the pictures drew."
        # A checkout the counters don't name (built somewhere else, or reached through a link) would match nothing
        # and pass with nothing checked.
        if self.error is None and self.coverage and not self.coverage.regions:
            self.error = f"The counters name no view code under {root}."

    def gaps(self):
        return self.coverage.gaps() if self.coverage else []

    def complete(self):
        return self.error is None and not self.gaps()

    def write(self):
        text = json.dumps(self.to_dict(), indent=2, ensure_ascii=False) + "\n"
        Path(self.directory, "renders.json").write_text(text, encoding="utf-8")
        Path(self.directory, "summary.md").write_text(self.summary(), encoding="utf-8")
        if self.coverage:
            Path(self.directory, "variants.md").write_text(variants_markdown(self.coverage), encoding="utf-8")
        if self.against is not None:
            self.write_report()

    def to_dict(self):
        return {
            "against": self.against, "complete": self.complete(), "error": self.error,
            "screens": [
                {
                    "name": screen.name, "answer": screen.answer, "head": screen.head, "base": screen.base,
                    "difference": screen.difference and screen.difference.to_dict(),
                }
                for screen in self.screens
            ],
            "gaps": [dict(gap.to_dict(), why=gap.why) for gap in self.gaps()],
            "variants": [region.to_dict() for region in self.coverage.regions] if self.coverage else [],
        }

    def summary(self):
        """The lists, short enough for a PR comment: every screen named under its answer."""
        lines = [f"**{self.heading()}**: {self.tally()}", ""]
        if self.against is not None:
            for answer in ANSWERS:
                lines.append(f"- {answer.capitalize()}: {self.names(self.answered(answer))}")
            if len(self.answered("no change")) != len(self.screens):
                lines += ["", "Look at every changed, new and removed one: a change nobody meant is a regression."]
        else:
            lines.append(self.names(self.screens))
        if not self.complete():
            lines += ["", *(f"> {line}".rstrip(BLANK) for line in self.warning())]
        return "\n".join(lines) + "\n"

    def markdown(self, pictures):
        """The report a person reads on the PR: every screen's picture under its answer."""
        lines = [f"# {self.heading()}", "", f"**{self.tally()}**", ""]
        if not self.complete():
            lines += [*(f"> {line}".rstrip(BLANK) for line in self.warning()), ""]
        for answer in ANSWERS:
            answered = self.answered(answer)
            lines += [f"## {answer.capitalize()} ({len(answered)})", ""]
            if not answered:
                lines += ["None.", ""]
            for screen in answered:
                lines += self.section(screen, pictures)
        return "\n".join(lines)

    def complaints(self, annotations=False):
        """What a failing run prints: each gap as `file:line: code`, and with `annotations`, in the form GitHub
        Actions turns into a note on that line of the PR's diff."""
        lines = [] if self.error is None else [self.error]
        for gap in self.gaps():
            lines.append(f"{gap}: `{gap.code}` {gap.why}")
            if not annotations:
                continue
            lines.append(f"::error file={gap.file},line={gap.line},title=No picture draws this::{gap.why}. "
                         "Add a step to the tour in Fragments/Snapshot.swift that reaches it, and a picture of it.")
        return lines

    def stopped(self, side, saying):
        """What a tour that failed left in its folder, said as `saying`; None when it finished."""
        log = Path(self.directory, side, "error.txt")
        if not log.exists():
            return None
        return f"{saying}: {log.read_bytes().decode('utf-8').strip(BLANK)}"

    def heading(self):
        return f"Renders against `{self.against}`" if self.against is not None else "Renders"

    def tally(self):
        if self.against is None:
            them = "it" if len(self.screens) == 1 else "them"
            return f"{count(len(self.screens), 'screen')}, nothing to compare {them} with"
        return " · ".join(f"{len(self.answered(answer))} {answer}" for answer in ANSWERS)

    def answered(self, answer):
        return [screen for screen in self.screens if screen.answer == answer]

    def names(self, screens):
        return " ".join(f"`{screen.name}`" for screen in screens) if screens else "none"

    def warning(self):
        """Why the lists above can't be taken as the whole truth, as the lines of a GitHub alert."""
        lines = ["[!WARNING]", "**“No change” is incomplete.**"]
        if self.error is not None:
            lines.append(self.error)
        gaps = self.gaps()
        if gaps:
            them = "it" if len(gaps) == 1 else "them"
            lines.append(f"{count(len(gaps), 'branch', 'branches')} of view code ran in no picture, "
                         f"so no picture here shows {them}:")
            lines.append("")
            for gap in gaps:
                code = gap.code.replace("`", "")
                lines.append(f"- `{gap}` `{code}`: {gap.why}")
        return lines

    def section(self, screen, pictures):
        lines = [f"### `{screen.name}`", ""]
        if screen.difference:
            lines += [f"{str(screen.difference).capitalize()}.", ""]
        before = pictures.get((screen.name, "base"))
        after = pictures.get((screen.name, "head"))
        if screen.answer == "changed":
            was = self.shown(before, f"{screen.name}, before", screen.base)
            now = self.shown(after, f"{screen.name}, after", screen.head)
            lines += ["| Before | After |", "| --- | --- |", f"| {was} | {now} |"]
        elif screen.answer == "removed":
            lines.append(self.shown(before, f"{screen.name}, as it was", screen.base))
        else:
            lines.append(self.shown(after, screen.name, screen.head))
        lines.append("")
        return lines

    def shown(self, picture, alt, path):
        if picture:
            return f"![{alt}]({picture})"
        return f"No room for the picture here: `{path}` in the `renders` workflow artifact."

    def write_report(self):
        """report/: report.md and a copy of each picture it shows, under names that differ, since that is all an
        attachment keeps. Pictures go to the screens a reader needs first."""
        folder = os.path.join(self.directory, "report")
        shutil.rmtree(folder, ignore_errors=True)
        os.makedirs(folder, exist_ok=True)
        pictures = {}
        for screen in [screen for answer in ANSWERS for screen in self.answered(answer)]:
            wanted = {"base": None if screen.answer == "no change" else screen.base, "head": screen.head}
            wanted = {side: path for side, path in wanted.items() if path is not None}
            if len(pictures) + len(wanted) > self.PICTURES:
                continue
            for side, path in wanted.items():
                pictures[(screen.name, side)] = f"{screen.name}.before.png" if side == "base" else f"{screen.name}.png"
                shutil.copy(os.path.join(self.directory, path), os.path.join(folder, pictures[(screen.name, side)]))
        Path(folder, "report.md").write_text(self.markdown(pictures), encoding="utf-8")


def option(arguments, name):
    """Takes `name VALUE` out of the arguments, wherever it stands, and returns the value: None without one."""
    if name not in arguments:
        return None
    at = arguments.index(name)
    value = arguments.pop(at + 1) if at + 1 < len(arguments) else None
    arguments.remove(name)
    return value


def main(arguments):
    # The Ruby writes UTF-8 whatever the locale says.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    against = option(arguments, "--against")
    # The Ruby finds the checkout from where its own file is; this is told, and takes the current folder otherwise.
    root = os.path.abspath(option(arguments, "--root") or os.getcwd())
    if not arguments:
        print("usage: python3 report.py DIRECTORY [--against REF] [--root CHECKOUT]", file=sys.stderr)
        return 2
    report = Report(arguments[0], root=root, against=against)
    report.write()
    sys.stdout.write(report.summary())
    if not report.complete():
        for line in report.complaints(annotations="GITHUB_ACTIONS" in os.environ):
            print(line, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as error:  # a file that isn't there or can't be read: no report, and 2, as the Go port leaves
        print(f"{type(error).__name__}: {error}", file=sys.stderr)
        sys.exit(2)
