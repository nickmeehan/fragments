// The same job as renders/report.rb, for the benchmark: every screen's answer against the base, which picture drew
// each branch of view code, and the report. Node's standard library only. Its output matches the Ruby byte for byte.
// ts/report.ts is the source, and Node runs it as it is; js/report.mjs is the same file with its types taken out.
//
//   node --experimental-strip-types report.ts DIRECTORY [--against REF] [--root CHECKOUT]
//   node report.mjs DIRECTORY [--against REF] [--root CHECKOUT]

import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { basename, join } from "node:path";
import process from "node:process";
import { inflateSync } from "node:zlib";

// MARK: what Ruby's strings do

// Ruby orders strings by their bytes. JavaScript's < orders them by UTF-16 unit, which is another order once an
// emoji meets a character from U+E000 on.
function compare(a: string, b: string): number {
  return a === b ? 0 : Buffer.compare(Buffer.from(a), Buffer.from(b));
}

// Ruby strips the six ASCII blanks and NUL. JavaScript's trim() takes the no-break space and its kin as well.
function strip(text: string): string {
  return text.replace(/^[\0\t\n\v\f\r ]+|[\0\t\n\v\f\r ]+$/g, "");
}

function rstrip(text: string): string {
  return text.replace(/[\0\t\n\v\f\r ]+$/, "");
}

function capitalize(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1).toLowerCase();
}

// MARK: pictures

class Unreadable extends Error {}

const SIGNATURE = Buffer.from("\x89PNG\r\n\x1a\n", "latin1");

// A difference is where two pictures differ: how many pixels, and the box that holds them all (left, top, right,
// bottom, counted from the top left, the last column and row included). It has `sizes` instead when the pictures'
// sizes differ.
type Difference = { sizes: number[][] } | { pixels: number; box: number[] };

function describe(difference: Difference): string {
  if ("sizes" in difference) return `${difference.sizes[0].join("×")} became ${difference.sizes[1].join("×")}`;

  const [left, top, right, bottom] = difference.box;
  const differs = difference.pixels === 1 ? "pixel differs" : "pixels differ";
  return `${difference.pixels} ${differs}, between ${left},${top} and ${right},${bottom}`;
}

// One picture the tour took, read from its PNG: the size and every pixel as four bytes (red, green, blue, alpha).
// Reads what macOS writes for a window: 8 bits a channel, RGB or RGBA, not interlaced.
class Picture {
  width: number;
  height: number;
  rows: Buffer[];

  static read(path: string): Picture {
    const data = readFileSync(path);
    if (!data.subarray(0, SIGNATURE.length).equals(SIGNATURE)) throw new Unreadable(`${path} is not a PNG`);

    let header: { width: number; height: number; depth: number; color: number; interlace: number } | undefined;
    const packed: Buffer[] = [];
    let at = SIGNATURE.length;
    while (at + 8 <= data.length) {
      const length = data.readUInt32BE(at);
      const kind = data.toString("latin1", at + 4, at + 8);
      if (kind === "IHDR") {
        header = {
          width: data.readUInt32BE(at + 8),
          height: data.readUInt32BE(at + 12),
          depth: data[at + 16],
          color: data[at + 17],
          interlace: data[at + 20],
        };
      }
      if (kind === "IDAT") packed.push(data.subarray(at + 8, at + 8 + length));
      at += length + 12;
    }
    const channels = header?.color === 2 ? 3 : header?.color === 6 ? 4 : undefined;
    if (!header || header.depth !== 8 || !channels || header.interlace !== 0) {
      throw new Unreadable(`${path}: only 8-bit RGB or RGBA PNGs without interlacing can be read`);
    }

    const rows = Picture.unfilter(inflateSync(Buffer.concat(packed)), header.width * channels, channels);
    return new Picture(header.width, header.height, channels === 3 ? rows.map(Picture.opaque) : rows);
  }

  // PNG stores each row as its difference from the pixels before it; this undoes that, row by row.
  static unfilter(raw: Buffer, stride: number, step: number): Buffer[] {
    const rows: Buffer[] = [];
    const height = Math.floor(raw.length / (stride + 1));
    let above: Buffer = Buffer.alloc(stride);
    for (let y = 0; y < height; y++) {
      const filter = raw[y * (stride + 1)];
      const row = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1));
      switch (filter) {
        case 1:
          for (let i = step; i < stride; i++) row[i] = (row[i] + row[i - step]) & 255;
          break;
        case 2:
          for (let i = 0; i < stride; i++) row[i] = (row[i] + above[i]) & 255;
          break;
        case 3:
          for (let i = 0; i < stride; i++) row[i] = (row[i] + (((i < step ? 0 : row[i - step]) + above[i]) >> 1)) & 255;
          break;
        case 4:
          for (let i = 0; i < stride; i++) {
            const left = i < step ? 0 : row[i - step];
            const corner = i < step ? 0 : above[i - step];
            row[i] = (row[i] + Picture.paeth(left, above[i], corner)) & 255;
          }
          break;
      }
      rows.push(row);
      above = row;
    }
    return rows;
  }

  static paeth(left: number, up: number, corner: number): number {
    const towardLeft = Math.abs(up - corner);
    const towardUp = Math.abs(left - corner);
    const towardCorner = Math.abs(left + up - 2 * corner);
    if (towardLeft <= towardUp && towardLeft <= towardCorner) return left;
    return towardUp <= towardCorner ? up : corner;
  }

  // A row of red, green and blue with the alpha it doesn't say: all of it.
  static opaque(row: Buffer): Buffer {
    const pixels = Buffer.alloc((row.length / 3) * 4, 255);
    for (let from = 0, to = 0; from < row.length; from += 3, to += 4) {
      pixels[to] = row[from];
      pixels[to + 1] = row[from + 1];
      pixels[to + 2] = row[from + 2];
    }
    return pixels;
  }

  constructor(width: number, height: number, rows: Buffer[]) {
    this.width = width;
    this.height = height;
    this.rows = rows;
  }

  // null when the two show the same screen: no channel of any pixel more than `tolerance` of 255 apart. An overlay
  // scroll bar fades on its own clock and can land a grey level apart between two renders of the same code; a real
  // change moves far more.
  difference(from: Picture, tolerance: number = 2): Difference | null {
    if (this.width !== from.width || this.height !== from.height) {
      return {
        sizes: [
          [from.width, from.height],
          [this.width, this.height],
        ],
      };
    }

    let pixels = 0;
    let left = Infinity;
    let top = Infinity;
    let right = -Infinity;
    let bottom = -Infinity;
    for (let y = 0; y < this.rows.length; y++) {
      const mine = this.rows[y];
      const theirs = from.rows[y];
      if (mine.equals(theirs)) continue;

      for (let x = 0; x < this.width; x++) {
        const at = x * 4;
        if (
          mine[at] === theirs[at] &&
          mine[at + 1] === theirs[at + 1] &&
          mine[at + 2] === theirs[at + 2] &&
          mine[at + 3] === theirs[at + 3]
        ) {
          continue;
        }
        if (![0, 1, 2, 3].some((channel) => Math.abs(mine[at + channel] - theirs[at + channel]) > tolerance)) continue;

        pixels += 1;
        left = Math.min(left, x);
        right = Math.max(right, x);
        top = Math.min(top, y);
        bottom = y;
      }
    }
    return pixels === 0 ? null : { pixels, box: [left, top, right, bottom] };
  }
}

// MARK: screens

// Every capture lands in exactly one, listed in the order a reader needs them.
const ANSWERS = ["changed", "net new", "removed", "no change"] as const;

type Answer = (typeof ANSWERS)[number];

// One capture, and the answer its pixels give when the PR's picture is held against the base branch's.
class Screen {
  name: string;
  answer: Answer | null;
  difference: Difference | null;

  constructor(name: string, answer: Answer | null = null, difference: Difference | null = null) {
    this.name = name;
    this.answer = answer;
    this.difference = difference;
  }

  // Where each picture is, from the renders folder: this branch's, and the base branch's.
  get head(): string | null {
    return this.answer === "removed" ? null : `head/${this.name}.png`;
  }

  get base(): string | null {
    const there = this.answer === "changed" || this.answer === "removed" || this.answer === "no change";
    return there ? `base/${this.name}.png` : null;
  }
}

// Sorts the captures under `directory`: head/*.png are this branch's, base/*.png the base branch's. Without a base
// there is nothing to answer, and each screen's answer is null. `order` is the tour's, for the screens it names;
// the rest follow by name.
function sortScreens(directory: string, order: string[] = []): Screen[] {
  const head = pictureNames(join(directory, "head"));
  const base = isDirectory(join(directory, "base")) ? pictureNames(join(directory, "base")) : null;
  const all = [...new Set([...head, ...(base ?? [])])]
    .map((name) => ({ name, place: order.includes(name) ? order.indexOf(name) : order.length }))
    .sort((a, b) => a.place - b.place || compare(a.name, b.name))
    .map(({ name }) => name);
  return all.map((name) => {
    if (!base) return new Screen(name);
    if (!base.includes(name)) return new Screen(name, "net new");
    if (!head.includes(name)) return new Screen(name, "removed");

    const difference = differ(join(directory, "head", `${name}.png`), join(directory, "base", `${name}.png`));
    return new Screen(name, difference ? "changed" : "no change", difference);
  });
}

function isDirectory(path: string): boolean {
  return statSync(path, { throwIfNoEntry: false })?.isDirectory() ?? false;
}

function pictureNames(directory: string): string[] {
  if (!isDirectory(directory)) return [];

  return readdirSync(directory)
    .filter((file) => file.endsWith(".png"))
    .map((file) => basename(file, ".png"));
}

function differ(head: string, base: string): Difference | null {
  if (readFileSync(head).equals(readFileSync(base))) return null;

  return Picture.read(head).difference(Picture.read(base));
}

// MARK: coverage

// Where a Ruby pattern and a JavaScript one part ways, these are spelled out to match what the Ruby's match. There,
// ^ starts any line, where here it starts only the text. \s is the six ASCII blanks, where here it takes the
// no-break space and its kin as well. And \b knows the letters, marks and digits of every alphabet, and counts ², ³,
// ¹, ¼, ½ and ¾ among them, where here it knows only ASCII's.
const BLANK = String.raw`[ \t\n\v\f\r]`;
const WORD = String.raw`[\p{Alphabetic}\p{M}\p{Nd}\p{Pc}²³¹¼-¾]`;

// View code is every file with a SwiftUI body in it: what it holds decides what a screen shows.
const VIEW = new RegExp(String.raw`(?:^|\n)${BLANK}*var body: some `);
const TYPE = new RegExp(
  String.raw`^(?:(?:private|fileprivate|public|final|@\w+)${BLANK}+)*(?:struct|class|enum|actor|extension)${BLANK}+([\w.]+)`,
);
const LEAVES = new RegExp(String.raw`(?<!${WORD})(?:return|throw|break|continue)(?!${WORD})`, "u");
const CONDITION = new RegExp(String.raw`(?<!${WORD})(?:if|guard|while|switch)${BLANK}*$`, "u");
const HANDLER = /\)(?: async)?(?: throws)? -> \(\)(?: in |$)/;

// An export is one copy of the counters: the name the tour gave it, and the path of llvm-cov's JSON for it.
type Export = { name: string; path: string };

// What is exported is llvm-cov's JSON: its data, their functions, and each function's name, filenames and regions.
// A region there is eight numbers: line, column, end line, end column, count, file, expanded file, kind.
type Exported = { data: { functions: { name: string; filenames: string[]; regions: number[][] }[] }[] };

// A key is where a region is, and whether it is the whole body of a function. The Ruby keys its hashes by the file
// and the four numbers; a Map would tell two such keys apart even when they say the same, so `id` says them as one
// string, and that is what the Maps and Sets here are keyed by.
type Key = {
  id: string;
  file: string;
  line: number;
  column: number;
  endLine: number;
  endColumn: number;
  entry: boolean;
};

// A line is a line of code as Ruby holds one: its bytes, which are what the compiler's columns count, and its text.
type Line = { bytes: Buffer; text: string };

const NO_LINE: Line = { bytes: Buffer.alloc(0), text: "" };

// The lines of a file without their ends, as Ruby's File.readlines(chomp: true) gives them.
function readLines(path: string): Line[] {
  const data = readFileSync(path);
  const lines: Line[] = [];
  let from = 0;
  while (from < data.length) {
    const newline = data.indexOf("\n", from);
    let to = newline < 0 ? data.length : newline;
    if (newline > from && data[newline - 1] === 13) to -= 1; // "\r\n" ends a line as "\n" does
    const bytes = data.subarray(from, to);
    lines.push({ bytes, text: bytes.toString() });
    from = newline < 0 ? data.length : newline + 1;
  }
  return lines;
}

// A region of view code and the captures that drew it. `code` is what the map shows for it; `owner` is the type it
// is declared in. `launched` says it ran as the app launched, before the first picture; `passed`, that it ran on
// the way between two pictures; `entry`, that it is the whole body of a function rather than a branch inside one.
class Region {
  file: string;
  line: number;
  column: number;
  endLine: number;
  endColumn: number;
  owner: string;
  code: string;
  drawnBy: string[];
  launched: boolean;
  passed: boolean;
  entry: boolean;

  constructor(key: Key, owner: string, code: string, drawnBy: string[], launched: boolean, passed: boolean) {
    this.file = key.file;
    this.line = key.line;
    this.column = key.column;
    this.endLine = key.endLine;
    this.endColumn = key.endColumn;
    this.owner = owner;
    this.code = code;
    this.drawnBy = drawnBy;
    this.launched = launched;
    this.passed = passed;
    this.entry = key.entry;
  }

  toString(): string {
    return `${this.file}:${this.line}`;
  }

  holds(other: Region): boolean {
    return (
      this.file === other.file &&
      (this.line - other.line || this.column - other.column) <= 0 &&
      (this.endLine - other.endLine || this.endColumn - other.endColumn) >= 0
    );
  }

  // SwiftUI builds the app's scenes once, as it launches, and never again: their bodies can't run during a picture,
  // so having run at launch is all there is to ask of them. A branch is different. One that ran only at launch was
  // never drawn into a picture, and the tour has to reach it again.
  atLaunch(): boolean {
    return this.drawnBy.length === 0 && this.launched && this.entry;
  }

  drawn(): boolean {
    return this.drawnBy.length > 0 || this.atLaunch();
  }

  // What to say of a region no picture drew.
  why(): string {
    if (this.launched) return "ran only as the app launched, before any picture";
    if (this.passed) return "ran only on the way between two pictures: no picture's last step drew it";

    return "never ran";
  }

  toData() {
    return {
      file: this.file,
      line: this.line,
      column: this.column,
      owner: this.owner,
      code: this.code,
      drawn_by: this.drawnBy,
      at_launch: this.atLaunch(),
    };
  }
}

// What the tour drew, from the compiler's own counters. The renders build counts every region of code that runs: a
// function's body, each branch of an `if` or a `switch`, each side of a `?:`, the right of a `??`, each closure.
// The tour saves the counters at every picture, so a region whose count rose since the copy before it ran to draw
// that picture. A copy with no picture is a checkpoint: what ran up to it counts for no picture (the app launching,
// a state the tour only passes through). A region of view code that no picture drew is a gap: a screen or a variant
// nobody compares.
class Coverage {
  captures: string[];
  regions: Region[];
  private sources: string;
  private read = new Map<string, Line[]>();

  static viewFiles(root: string, under: string = "Fragments"): string[] {
    if (!isDirectory(join(root, under))) return [];

    // As a glob does, this passes over what is hidden: a file or a folder whose name starts with a dot.
    return readdirSync(join(root, under), { recursive: true, encoding: "utf8" })
      .filter((file) => file.endsWith(".swift") && !file.split("/").some((part) => part.startsWith(".")))
      .map((file) => `${under}/${file}`)
      .sort(compare)
      .filter((file) => VIEW.test(readFileSync(join(root, file), "utf8")));
  }

  // Code that returns nothing draws nothing: it is a handler, run by a key or a click or as a view appears, and the
  // UI tests are what press those. Swift names a closure by its signature and the function around it, so one
  // `-> ()` anywhere in that chain marks the region as a handler's.
  static handler(name: string): boolean {
    return HANDLER.test(name);
  }

  // `exports` are the copies of the counters, in the tour's order. `pictures` names the copies that go with a
  // picture; the rest are checkpoints. `root` is the checkout the paths in the exports start with; `sources` is
  // where to read the code from, when that is somewhere else.
  constructor(exports: Export[], pictures: string[], root: string, views: string[], sources: string = root) {
    this.captures = [...new Set(exports.map(({ name }) => name))].filter((name) => pictures.includes(name));
    this.sources = sources;
    const launched = new Set<string>();
    const passed = new Set<string>();
    const drawn = new Map<string, string[]>();
    const entries = new Map<string, Key>();
    let before = new Map<string, number>();
    exports.forEach(({ name, path }, index) => {
      const counts = this.counts(JSON.parse(readFileSync(path, "utf8")) as Exported, root, views, entries);
      for (const [id, count] of counts) {
        if (count <= (before.get(id) ?? 0)) continue;

        if (pictures.includes(name)) {
          const names = drawn.get(id);
          if (names) names.push(name);
          else drawn.set(id, [name]);
        } else if (index === 0) {
          launched.add(id);
        } else {
          passed.add(id);
        }
      }
      before = counts;
    });
    // In the file's order, a region before the ones inside it.
    const keys = [...entries.values()].sort(
      (a, b) =>
        compare(a.file, b.file) ||
        a.line - b.line ||
        a.column - b.column ||
        b.endLine - a.endLine ||
        b.endColumn - a.endColumn,
    );
    const idle = new Set(this.idle(keys));
    this.regions = keys
      .filter((key) => !idle.has(key))
      .map((key) => {
        const owner = this.owner(key.file, key.line);
        const code = this.code(key);
        return new Region(key, owner, code, drawn.get(key.id) ?? [], launched.has(key.id), passed.has(key.id));
      });
  }

  // The regions no picture drew, outermost only: a branch inside an undrawn branch is the same gap.
  gaps(): Region[] {
    const undrawn = this.regions.filter((region) => !region.drawn());
    return undrawn.filter((region) => !undrawn.some((other) => other !== region && other.holds(region)));
  }

  // The region right around this one, if any: what the map nests it under.
  parent(region: Region): Region | undefined {
    return this.regions.filter((other) => other !== region && other.holds(region)).at(-1);
  }

  // { region => count } for the view code in one export. Two functions can share a region (a property wrapper's
  // initializer has two); their counts add up.
  private counts(exported: Exported, root: string, views: string[], entries: Map<string, Key>): Map<string, number> {
    const counts = new Map<string, number>();
    const prefix = `${root}/`;
    for (const each of exported.data.flatMap((data) => data.functions)) {
      if (Coverage.handler(each.name)) continue;

      each.regions.forEach(([line, column, endLine, endColumn, count, file, , kind], index) => {
        if (kind !== 0) return; // code; the other kinds mark gaps between statements and macro expansions

        const name = each.filenames[file];
        const path = name.startsWith(prefix) ? name.slice(prefix.length) : name;
        if (!views.includes(path)) return;

        const id = `${path}:${line}:${column}:${endLine}:${endColumn}`;
        const key = entries.get(id);
        if (!key) entries.set(id, { id, file: path, line, column, endLine, endColumn, entry: index === 0 });
        else key.entry ||= index === 0;
        counts.set(id, (counts.get(id) ?? 0) + count);
      });
    }
    return counts;
  }

  // The regions that say nothing a region around them doesn't: they run whenever it does, so they are no variant.
  // The condition of an `if` or the subject of a `switch`. A region with no code in it, which is what follows the
  // last brace of a `switch`. And the code after an `if`, which the compiler counts apart for the case where the
  // `if` returned early: when the block can't leave (in a view builder none can), it always runs, and in a view
  // builder its count is wrong besides, twice the block's. After a block that can leave it stays: it is the other
  // branch.
  private idle(keys: Key[]): Key[] {
    return keys.filter((key) => {
      const block = keys.find(
        (other) => other.file === key.file && other.endLine === key.line && other.endColumn === key.column,
      );
      const opening = this.lines(key.file)[key.line - 1] ?? NO_LINE;
      return (
        CONDITION.test(opening.bytes.toString("utf8", 0, key.column - 1)) ||
        strip(this.text(key).replace(/[})]/g, "")) === "" ||
        (block !== undefined && !LEAVES.test(this.text(block)))
      );
    });
  }

  private lines(file: string): Line[] {
    let lines = this.read.get(file);
    if (!lines) {
      lines = readLines(join(this.sources, file));
      this.read.set(file, lines);
    }
    return lines;
  }

  // The compiler counts columns in bytes, and a line with ⌘ in it has more bytes than characters. A character cut
  // in two comes out as U+FFFD, which is what Ruby's scrub makes of it.
  private text(key: Key): string {
    const rows = this.lines(key.file)
      .slice(key.line - 1, key.endLine)
      .map((line) => line.bytes);
    rows[rows.length - 1] = rows[rows.length - 1].subarray(0, key.endColumn - 1);
    rows[0] = rows[0].subarray(key.column - 1);
    return rows.map((row) => row.toString()).join("\n");
  }

  // The type a line is declared in: the last `struct`, `class`, `enum` or `extension` that starts a line above it.
  private owner(file: string, line: number): string {
    for (const row of this.lines(file).slice(0, line).reverse()) {
      const match = TYPE.exec(row.text);
      if (match) return match[1];
    }
    return basename(file, ".swift");
  }

  // A block is shown by the line that opens it (`if model.fragments.isEmpty {`); anything smaller, such as one side
  // of a `?:` or the code after an early return, by its own first line.
  private code(key: Key): string {
    const first = this.lines(key.file)[key.line - 1] ?? NO_LINE;
    if (first.bytes[key.column - 1] === "{".charCodeAt(0)) return strip(first.text);

    const row =
      this.text(key)
        .split("\n")
        .map(strip)
        .find((candidate) => candidate !== "") ?? "";
    const letters = Array.from(row); // by character, as Ruby counts a string, not by UTF-16 unit
    return letters.length > 80 ? `${letters.slice(0, 79).join("")}…` : row;
  }
}

// MARK: the variant map
//
// Each view, the branches it can take, and the pictures that drew each. Written from the tour's counters, so it says
// what was drawn, not what someone remembers drawing.

// A line names this many of the pictures that drew it, and counts the rest.
const SHOWN = 3;

// The regions worth a line: a view's own functions and every branch in them. The closure a `VStack` or a `ForEach`
// takes is structure rather than a choice, so it is left out unless nothing drew it.
function listed(coverage: Coverage): Region[] {
  return coverage.regions.filter((region) => !region.entry || !region.drawn() || coverage.parent(region) === undefined);
}

function variantsMarkdown(coverage: Coverage): string {
  const shown = listed(coverage);
  const gaps = coverage.gaps();
  const lines = ["# Variants", ""];
  lines.push(
    "Every branch of view code and the pictures that drew it, from the counters of one tour. " +
      "`bin/renders` writes this file; change a view or the tour, not the file.",
  );
  lines.push("");
  lines.push(
    `${count(shown.length, "variant")} in ${count(new Set(shown.map((region) => region.owner)).size, "view")}, ` +
      `from ${count(coverage.captures.length, "picture")}. ` +
      (gaps.length === 0 ? "Every one was drawn." : `${count(gaps.length, "gap")}: marked **never drawn**.`),
  );
  const groups = new Map<string, Region[]>();
  for (const region of shown) {
    const group = `${region.file}\0${region.owner}`;
    const regions = groups.get(group);
    if (regions) regions.push(region);
    else groups.set(group, [region]);
  }
  for (const regions of groups.values()) {
    const { file, owner } = regions[0];
    lines.push("", `## ${owner}`, "", `\`${file}\``, "");
    for (const region of regions) {
      const depth = ancestors(coverage, region).filter((ancestor) => shown.includes(ancestor)).length;
      lines.push(`${"  ".repeat(depth)}- ${region.line}: \`${region.code.replaceAll("`", "")}\` — ${drawnBy(region)}`);
    }
  }
  return lines.join("\n") + "\n";
}

function drawnBy(region: Region): string {
  if (!region.drawn()) return "**never drawn**";
  if (region.atLaunch()) return "as the app launches";

  const names = region.drawnBy
    .slice(0, SHOWN)
    .map((name) => `\`${name}\``)
    .join(", ");
  const more = region.drawnBy.length - SHOWN;
  return more > 0 ? `${names} and ${more} more` : names;
}

function ancestors(coverage: Coverage, region: Region): Region[] {
  const parent = coverage.parent(region);
  return parent ? [parent, ...ancestors(coverage, parent)] : [];
}

function count(number: number, noun: string, plural: string = `${noun}s`): string {
  return `${number} ${number === 1 ? noun : plural}`;
}

// MARK: the report

// A pull request artifact takes this many pictures. Past it, the report names the file instead.
const PICTURES = 50;

// What one run of bin/renders has to say, written into the renders folder beside head/ and base/:
//
//   renders.json   every screen with its answer and where its pictures are, every gap, every variant
//   summary.md     the lists, for the PR comment
//   variants.md    the variant map
//   report/        report.md and the pictures it shows, for the pull request artifact (only against a base)
//
// The run is complete when the tour finished and its pictures drew every branch of view code. When it isn't, the
// report still says everything it can, and says first that "no change" can't be trusted.
class Report {
  screens: Screen[];
  coverage: Coverage | null;
  // Why the run can't be trusted at all, as a sentence; null when the tour finished and was counted.
  error: string | null;
  private directory: string;
  private against: string | null;

  // `directory` is the renders folder; `root`, the checkout the app was built from; `against`, what base/ was drawn
  // from, if anything.
  constructor(directory: string, root: string, against: string | null = null) {
    this.directory = directory;
    this.against = against;
    const folder = join(directory, "coverage");
    const exports = (isDirectory(folder) ? readdirSync(folder) : [])
      .filter((file) => file.endsWith(".json") && !file.startsWith("."))
      .sort(compare)
      .map((file) => ({ name: basename(file, ".json").replace(/^\d+-/, ""), path: join(folder, file) }));
    const pictures = pictureNames(join(directory, "head"));
    this.coverage = exports.length > 0 ? new Coverage(exports, pictures, root, Coverage.viewFiles(root)) : null;
    this.screens = sortScreens(
      directory,
      exports.map(({ name }) => name),
    );
    this.error =
      this.stopped("head", "The tour stopped early, so screens after that point have no picture") ??
      this.stopped("base", "The base's tour stopped early, so screens after that point only look new");
    if (!this.coverage) this.error ??= "No counters were saved, so nothing says what the pictures drew.";
    // A checkout the counters don't name (built somewhere else, or reached through a link) would match nothing and
    // pass with nothing checked.
    if (this.coverage?.regions.length === 0) this.error ??= `The counters name no view code under ${root}.`;
  }

  gaps(): Region[] {
    return this.coverage ? this.coverage.gaps() : [];
  }

  complete(): boolean {
    return this.error === null && this.gaps().length === 0;
  }

  write(): void {
    writeFileSync(join(this.directory, "renders.json"), JSON.stringify(this.toData(), null, 2) + "\n");
    writeFileSync(join(this.directory, "summary.md"), this.summary());
    if (this.coverage) writeFileSync(join(this.directory, "variants.md"), variantsMarkdown(this.coverage));
    if (this.against !== null) this.writeReport();
  }

  toData() {
    return {
      against: this.against,
      complete: this.complete(),
      error: this.error,
      screens: this.screens.map((screen) => ({
        name: screen.name,
        answer: screen.answer,
        head: screen.head,
        base: screen.base,
        difference: screen.difference,
      })),
      gaps: this.gaps().map((gap) => ({ ...gap.toData(), why: gap.why() })),
      variants: this.coverage ? this.coverage.regions.map((region) => region.toData()) : [],
    };
  }

  // The lists, short enough for a PR comment: every screen named under its answer.
  summary(): string {
    const lines = [`**${this.heading()}**: ${this.tally()}`, ""];
    if (this.against !== null) {
      for (const answer of ANSWERS) lines.push(`- ${capitalize(answer)}: ${this.names(this.answered(answer))}`);
      if (this.answered("no change").length !== this.screens.length) {
        lines.push("", "Look at every changed, new and removed one: a change nobody meant is a regression.");
      }
    } else {
      lines.push(this.names(this.screens));
    }
    if (!this.complete()) lines.push("", ...this.warning().map((line) => rstrip(`> ${line}`)));
    return lines.join("\n") + "\n";
  }

  // The report a person reads on the PR: every screen's picture under its answer. `pictures` are the ones copied
  // beside it, by side and screen: "base/list" is "list.before.png".
  markdown(pictures: Map<string, string>): string {
    const lines = [`# ${this.heading()}`, "", `**${this.tally()}**`, ""];
    if (!this.complete()) lines.push(...this.warning().map((line) => rstrip(`> ${line}`)), "");
    for (const answer of ANSWERS) {
      const answered = this.answered(answer);
      lines.push(`## ${capitalize(answer)} (${answered.length})`, "");
      if (answered.length === 0) lines.push("None.", "");
      for (const screen of answered) lines.push(...this.section(screen, pictures));
    }
    return lines.join("\n");
  }

  // What a failing run prints: each gap as `file:line: code`, and with `annotations`, in the form GitHub Actions
  // turns into a note on that line of the PR's diff.
  complaints(annotations: boolean = false): string[] {
    const lines = this.error === null ? [] : [this.error];
    for (const gap of this.gaps()) {
      lines.push(`${gap}: \`${gap.code}\` ${gap.why()}`);
      if (!annotations) continue;

      lines.push(
        `::error file=${gap.file},line=${gap.line},title=No picture draws this::${gap.why()}. ` +
          "Add a step to the tour in Fragments/Snapshot.swift that reaches it, and a picture of it.",
      );
    }
    return lines;
  }

  // What a tour that failed left in its folder, said as `saying`; null when it finished.
  private stopped(side: string, saying: string): string | null {
    const log = join(this.directory, side, "error.txt");
    return existsSync(log) ? `${saying}: ${strip(readFileSync(log, "utf8"))}` : null;
  }

  private heading(): string {
    return this.against !== null ? `Renders against \`${this.against}\`` : "Renders";
  }

  private tally(): string {
    if (this.against === null) {
      const them = this.screens.length === 1 ? "it" : "them";
      return `${count(this.screens.length, "screen")}, nothing to compare ${them} with`;
    }

    return ANSWERS.map((answer) => `${this.answered(answer).length} ${answer}`).join(" · ");
  }

  private answered(answer: Answer): Screen[] {
    return this.screens.filter((screen) => screen.answer === answer);
  }

  private names(screens: Screen[]): string {
    return screens.length === 0 ? "none" : screens.map((screen) => `\`${screen.name}\``).join(" ");
  }

  // Why the lists above can't be taken as the whole truth, as the lines of a GitHub alert.
  private warning(): string[] {
    const lines = ["[!WARNING]", "**“No change” is incomplete.**"];
    if (this.error !== null) lines.push(this.error);
    const gaps = this.gaps();
    if (gaps.length > 0) {
      lines.push(
        `${count(gaps.length, "branch", "branches")} of view code ran in no picture, ` +
          `so no picture here shows ${gaps.length === 1 ? "it" : "them"}:`,
      );
      lines.push("");
      for (const gap of gaps) lines.push(`- \`${gap}\` \`${gap.code.replaceAll("`", "")}\`: ${gap.why()}`);
    }
    return lines;
  }

  private section(screen: Screen, pictures: Map<string, string>): string[] {
    const lines = [`### \`${screen.name}\``, ""];
    if (screen.difference) lines.push(`${capitalize(describe(screen.difference))}.`, "");
    const before = pictures.get(`base/${screen.name}`);
    const after = pictures.get(`head/${screen.name}`);
    switch (screen.answer) {
      case "changed":
        lines.push("| Before | After |", "| --- | --- |");
        lines.push(
          `| ${this.shown(before, `${screen.name}, before`, screen.base)} ` +
            `| ${this.shown(after, `${screen.name}, after`, screen.head)} |`,
        );
        break;
      case "removed":
        lines.push(this.shown(before, `${screen.name}, as it was`, screen.base));
        break;
      default:
        lines.push(this.shown(after, screen.name, screen.head));
    }
    lines.push("");
    return lines;
  }

  private shown(picture: string | undefined, alt: string, path: string | null): string {
    if (picture !== undefined) return `![${alt}](${picture})`;

    return `No room for the picture here: \`${path ?? ""}\` in the \`renders\` workflow artifact.`;
  }

  // report/: report.md and a copy of each picture it shows, under names that differ, since that is all an
  // attachment keeps. Pictures go to the screens a reader needs first.
  private writeReport(): void {
    const folder = join(this.directory, "report");
    rmSync(folder, { recursive: true, force: true });
    mkdirSync(folder, { recursive: true });
    const pictures = new Map<string, string>();
    for (const screen of ANSWERS.flatMap((answer) => this.answered(answer))) {
      const sides = { base: screen.answer === "no change" ? null : screen.base, head: screen.head };
      const wanted = Object.entries(sides).filter((side): side is [string, string] => side[1] !== null);
      if (pictures.size + wanted.length > PICTURES) continue;

      for (const [side, path] of wanted) {
        const name = side === "base" ? `${screen.name}.before.png` : `${screen.name}.png`;
        pictures.set(`${side}/${screen.name}`, name);
        copyFileSync(join(this.directory, path), join(folder, name));
      }
    }
    writeFileSync(join(folder, "report.md"), this.markdown(pictures));
  }
}

// MARK: the command

// An option's value, taken out of `args` along with the option, wherever the two stand; null when it isn't there.
function option(args: string[], name: string): string | null {
  const at = args.indexOf(name);
  return at < 0 ? null : (args.splice(at, 2)[1] ?? null);
}

function main(): void {
  const args = process.argv.slice(2);
  const against = option(args, "--against");
  const root = option(args, "--root") ?? process.cwd();
  const directory = args[0];
  if (directory === undefined) throw new Error("usage: report DIRECTORY [--against REF] [--root CHECKOUT]");

  const report = new Report(directory, root, against);
  report.write();
  process.stdout.write(report.summary());
  if (!report.complete()) {
    const complaints = report.complaints(process.env.GITHUB_ACTIONS !== undefined);
    process.stderr.write(complaints.map((line) => `${line}\n`).join(""));
    process.exitCode = 1;
  }
}

// Whatever stops the run, a file that can't be read or a picture that isn't one, is said in a line, and is a 2.
try {
  main();
} catch (error) {
  process.stderr.write(`${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 2;
}
