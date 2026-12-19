//! The same job as renders/report.rb, for the benchmark: every screen's answer against the base, which picture drew
//! each branch of view code, and the report. Its output matches the Ruby's.
//!
//!     report DIRECTORY [--against REF] [--root CHECKOUT]

use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::BufReader;
use std::path::{Path, PathBuf};
use std::process::exit;

fn fatal(message: &str) -> ! {
    eprintln!("{message}");
    exit(2)
}

fn check<T, E: std::fmt::Display>(result: Result<T, E>) -> T {
    result.unwrap_or_else(|error| fatal(&error.to_string()))
}

// MARK: pictures

enum Difference {
    Pixels { pixels: usize, edges: [usize; 4] },
    Sizes([[usize; 2]; 2]),
}

impl Difference {
    fn said(&self) -> String {
        match self {
            Difference::Sizes(sizes) => {
                format!(
                    "{}×{} became {}×{}",
                    sizes[0][0], sizes[0][1], sizes[1][0], sizes[1][1]
                )
            }
            Difference::Pixels { pixels, edges } => {
                let word = if *pixels == 1 {
                    "pixel differs"
                } else {
                    "pixels differ"
                };
                format!(
                    "{pixels} {word}, between {},{} and {},{}",
                    edges[0], edges[1], edges[2], edges[3]
                )
            }
        }
    }
}

struct Picture {
    width: usize,
    height: usize,
    pixels: Vec<u8>, // four bytes a pixel: red, green, blue, alpha
}

fn unreadable(path: &Path) -> ! {
    fatal(&format!(
        "{}: only 8-bit RGB or RGBA PNGs without interlacing can be read",
        path.display()
    ))
}

fn read_picture(path: &Path) -> Picture {
    let mut reader =
        check(png::Decoder::new(BufReader::new(check(fs::File::open(path)))).read_info());
    let mut buffer = vec![0; reader.output_buffer_size()];
    let frame = check(reader.next_frame(&mut buffer));
    buffer.truncate(frame.buffer_size());
    if frame.bit_depth != png::BitDepth::Eight {
        unreadable(path)
    }
    let pixels = match frame.color_type {
        png::ColorType::Rgba => buffer,
        png::ColorType::Rgb => buffer
            .chunks_exact(3)
            .flat_map(|pixel| [pixel[0], pixel[1], pixel[2], 255])
            .collect(),
        _ => unreadable(path),
    };
    Picture {
        width: frame.width as usize,
        height: frame.height as usize,
        pixels,
    }
}

impl Picture {
    /// None when the two show the same screen: no channel of any pixel more than `tolerance` of 255 apart.
    fn difference(&self, from: &Picture, tolerance: i32) -> Option<Difference> {
        if self.width != from.width || self.height != from.height {
            return Some(Difference::Sizes([
                [from.width, from.height],
                [self.width, self.height],
            ]));
        }
        let stride = self.width * 4;
        let mut pixels = 0;
        let (mut left, mut top, mut right, mut bottom) = (usize::MAX, usize::MAX, 0, 0);
        for y in 0..self.height {
            let mine = &self.pixels[y * stride..(y + 1) * stride];
            let theirs = &from.pixels[y * stride..(y + 1) * stride];
            if mine == theirs {
                continue;
            }
            for x in 0..self.width {
                let apart = |channel: usize| {
                    (mine[x * 4 + channel] as i32 - theirs[x * 4 + channel] as i32).abs()
                };
                if !(0..4).any(|channel| apart(channel) > tolerance) {
                    continue;
                }
                pixels += 1;
                left = left.min(x);
                right = right.max(x);
                top = top.min(y);
                bottom = y;
            }
        }
        (pixels > 0).then_some(Difference::Pixels {
            pixels,
            edges: [left, top, right, bottom],
        })
    }
}

// MARK: screens

const ANSWERS: [&str; 4] = ["changed", "net new", "removed", "no change"];

struct Screen {
    name: String,
    answer: Option<&'static str>,
    difference: Option<Difference>,
}

impl Screen {
    fn head(&self) -> Option<String> {
        (self.answer != Some("removed")).then(|| format!("head/{}.png", self.name))
    }

    fn base(&self) -> Option<String> {
        matches!(self.answer, Some("changed" | "removed" | "no change"))
            .then(|| format!("base/{}.png", self.name))
    }
}

fn picture_names(directory: &Path) -> Vec<String> {
    let Ok(entries) = fs::read_dir(directory) else {
        return vec![];
    };
    entries
        .filter_map(|entry| entry.ok()?.file_name().into_string().ok())
        .filter_map(|name| name.strip_suffix(".png").map(str::to_string))
        .collect()
}

fn sort_screens(directory: &Path, order: &[String]) -> Vec<Screen> {
    let head = picture_names(&directory.join("head"));
    let has_base = directory.join("base").is_dir();
    let base = picture_names(&directory.join("base"));
    let mut all = head.clone();
    all.extend(base.iter().filter(|name| !head.contains(name)).cloned());
    all.sort_by_key(|name| {
        (
            order
                .iter()
                .position(|other| other == name)
                .unwrap_or(order.len()),
            name.clone(),
        )
    });
    all.into_iter()
        .map(|name| {
            let (answer, difference) = if !has_base {
                (None, None)
            } else if !base.contains(&name) {
                (Some("net new"), None)
            } else if !head.contains(&name) {
                (Some("removed"), None)
            } else {
                let png = format!("{name}.png");
                let difference = differ(
                    &directory.join("head").join(&png),
                    &directory.join("base").join(&png),
                );
                (
                    Some(if difference.is_some() {
                        "changed"
                    } else {
                        "no change"
                    }),
                    difference,
                )
            };
            Screen {
                name,
                answer,
                difference,
            }
        })
        .collect()
}

fn differ(head: &Path, base: &Path) -> Option<Difference> {
    if check(fs::read(head)) == check(fs::read(base)) {
        return None;
    }
    read_picture(head).difference(&read_picture(base), 2)
}

// MARK: coverage

#[derive(Clone, PartialEq, Eq, Hash)]
struct Key {
    file: String,
    line: usize,
    column: usize,
    end_line: usize,
    end_column: usize,
}

struct Region {
    key: Key,
    owner: String,
    code: String,
    drawn_by: Vec<String>,
    launched: bool,
    passed: bool,
    entry: bool,
}

impl Region {
    fn place(&self) -> String {
        format!("{}:{}", self.key.file, self.key.line)
    }

    fn holds(&self, other: &Region) -> bool {
        let (mine, theirs) = (&self.key, &other.key);
        mine.file == theirs.file
            && (mine.line, mine.column) <= (theirs.line, theirs.column)
            && (mine.end_line, mine.end_column) >= (theirs.end_line, theirs.end_column)
    }

    fn at_launch(&self) -> bool {
        self.drawn_by.is_empty() && self.launched && self.entry
    }

    fn drawn(&self) -> bool {
        !self.drawn_by.is_empty() || self.at_launch()
    }

    fn why(&self) -> &'static str {
        if self.launched {
            "ran only as the app launched, before any picture"
        } else if self.passed {
            "ran only on the way between two pictures: no picture's last step drew it"
        } else {
            "never ran"
        }
    }
}

fn is_blank(letter: char) -> bool {
    matches!(letter, ' ' | '\t' | '\n' | '\x0b' | '\x0c' | '\r' | '\0')
}

fn is_word(letter: char) -> bool {
    letter.is_alphanumeric() || letter == '_'
}

/// A file with a SwiftUI body in it: a line that starts `var body: some `.
fn is_view(text: &str) -> bool {
    text.lines()
        .any(|line| line.trim_start().starts_with("var body: some "))
}

/// The type a line declares, if it starts with one: `private struct Row: View {` is `Row`.
fn declared_type(line: &str) -> Option<&str> {
    let mut rest = line;
    loop {
        let word = rest.split(char::is_whitespace).next().unwrap_or("");
        let modifier = matches!(word, "private" | "fileprivate" | "public" | "final")
            || (word.len() > 1 && word.starts_with('@') && word[1..].chars().all(is_word));
        if !modifier || word.len() == rest.len() {
            break;
        }
        rest = rest[word.len()..].trim_start();
    }
    let word = rest.split(char::is_whitespace).next().unwrap_or("");
    if !matches!(word, "struct" | "class" | "enum" | "actor" | "extension")
        || word.len() == rest.len()
    {
        return None;
    }
    let rest = rest[word.len()..].trim_start();
    let end = rest
        .find(|letter| !is_word(letter) && letter != '.')
        .unwrap_or(rest.len());
    (end > 0).then(|| &rest[..end])
}

/// A word on its own in the text: not part of a longer one.
fn has_word(text: &str, words: &[&str]) -> bool {
    words.iter().any(|word| {
        text.match_indices(word).any(|(at, _)| {
            let before = text[..at].chars().next_back();
            let after = text[at + word.len()..].chars().next();
            !before.is_some_and(is_word) && !after.is_some_and(is_word)
        })
    })
}

/// The text ends in `if`, `guard`, `while` or `switch`: what comes next is that statement's condition.
fn ends_in_condition(text: &str) -> bool {
    let text = text.trim_end();
    ["if", "guard", "while", "switch"].iter().any(|word| {
        text.strip_suffix(word)
            .is_some_and(|before| !before.chars().next_back().is_some_and(is_word))
    })
}

/// Code that returns nothing draws nothing. Swift names a closure by its signature and the function around it, so
/// one `-> ()` anywhere in that chain marks the region as a handler's.
fn is_handler(function: &str) -> bool {
    function.match_indices(')').any(|(at, _)| {
        let rest = &function[at + 1..];
        let rest = rest.strip_prefix(" async").unwrap_or(rest);
        let rest = rest.strip_prefix(" throws").unwrap_or(rest);
        rest.strip_prefix(" -> ()")
            .is_some_and(|rest| rest.is_empty() || rest.starts_with(" in "))
    })
}

/// Bytes from..to of a line, as far as it goes: the compiler counts columns in bytes.
fn cut(line: &[u8], from: usize, to: usize) -> &[u8] {
    let to = to.min(line.len());
    if from > to {
        &[]
    } else {
        &line[from..to]
    }
}

struct Coverage {
    captures: Vec<String>,
    regions: Vec<Region>,
}

struct Sources {
    root: PathBuf,
    lines: HashMap<String, Vec<Vec<u8>>>,
}

impl Sources {
    fn lines(&mut self, file: &str) -> &Vec<Vec<u8>> {
        if !self.lines.contains_key(file) {
            let data = check(fs::read(self.root.join(file)));
            let mut lines: Vec<Vec<u8>> = data
                .split(|byte| *byte == b'\n')
                .map(<[u8]>::to_vec)
                .collect();
            if lines.last().is_some_and(Vec::is_empty) {
                lines.pop();
            }
            for line in &mut lines {
                if line.last() == Some(&b'\r') {
                    line.pop();
                }
            }
            self.lines.insert(file.to_string(), lines);
        }
        &self.lines[file]
    }

    fn line(&mut self, file: &str, index: usize) -> Vec<u8> {
        self.lines(file).get(index).cloned().unwrap_or_default()
    }

    fn text(&mut self, key: &Key) -> String {
        let mut rows = self.lines(&key.file)[key.line - 1..key.end_line].to_vec();
        let last = rows.len() - 1;
        rows[last] = cut(&rows[last], 0, key.end_column.saturating_sub(1)).to_vec();
        rows[0] = cut(&rows[0], key.column - 1, rows[0].len()).to_vec();
        String::from_utf8_lossy(&rows.join(&b'\n')).into_owned()
    }

    /// The type a line is declared in: the last `struct`, `class`, `enum` or `extension` that starts a line above.
    fn owner(&mut self, file: &str, line: usize) -> String {
        let lines = self.lines(file);
        for row in lines[..line.min(lines.len())].iter().rev() {
            if let Some(name) = declared_type(&String::from_utf8_lossy(row)) {
                return name.to_string();
            }
        }
        Path::new(file)
            .file_stem()
            .map(|stem| stem.to_string_lossy().into_owned())
            .unwrap_or_default()
    }

    /// A block is shown by the line that opens it; anything smaller by its own first line.
    fn code(&mut self, key: &Key) -> String {
        let first = self.line(&key.file, key.line - 1);
        if cut(&first, key.column - 1, key.column) == b"{" {
            return String::from_utf8_lossy(&first)
                .trim_matches(is_blank)
                .to_string();
        }
        let text = self.text(key);
        let row = text
            .split('\n')
            .map(|row| row.trim_matches(is_blank))
            .find(|row| !row.is_empty())
            .unwrap_or("");
        if row.chars().count() > 80 {
            row.chars().take(79).chain(['…']).collect()
        } else {
            row.to_string()
        }
    }

    /// The regions that say nothing a region around them doesn't: the condition of an `if`, a region with no code
    /// in it, and the code after a block that can't leave.
    fn idle(&mut self, key: &Key, keys: &[Key]) -> bool {
        let line = self.line(&key.file, key.line - 1);
        if ends_in_condition(&String::from_utf8_lossy(cut(&line, 0, key.column - 1))) {
            return true;
        }
        if self
            .text(key)
            .replace(['}', ')'], "")
            .trim_matches(is_blank)
            .is_empty()
        {
            return true;
        }
        let ends_here = |other: &&Key| {
            other.file == key.file && other.end_line == key.line && other.end_column == key.column
        };
        match keys.iter().find(ends_here) {
            Some(block) => !has_word(&self.text(block), &["return", "throw", "break", "continue"]),
            None => false,
        }
    }
}

fn swift_files(folder: &Path, found: &mut Vec<PathBuf>) {
    let Ok(entries) = fs::read_dir(folder) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            swift_files(&path, found);
        } else if path
            .extension()
            .is_some_and(|extension| extension == "swift")
        {
            found.push(path);
        }
    }
}

fn view_files(root: &Path) -> HashSet<String> {
    let mut found = vec![];
    swift_files(&root.join("Fragments"), &mut found);
    found
        .into_iter()
        .filter(|path| is_view(&String::from_utf8_lossy(&check(fs::read(path)))))
        .map(|path| {
            path.strip_prefix(root)
                .unwrap_or(&path)
                .to_string_lossy()
                .replace('\\', "/")
        })
        .collect()
}

/// { region => count } for the view code in one export. Two functions can share a region; their counts add up.
fn counts(
    path: &Path,
    root: &str,
    views: &HashSet<String>,
    entries: &mut HashMap<Key, bool>,
) -> HashMap<Key, i64> {
    let export: serde_json::Value = check(serde_json::from_slice(&check(fs::read(path))));
    let mut counts = HashMap::new();
    let prefix = format!("{root}/");
    let data = export["data"]
        .as_array()
        .unwrap_or_else(|| fatal("an export with no data"));
    for function in data
        .iter()
        .flat_map(|data| data["functions"].as_array().into_iter().flatten())
    {
        if is_handler(function["name"].as_str().unwrap_or("")) {
            continue;
        }
        let Some(regions) = function["regions"].as_array() else {
            continue;
        };
        for (index, region) in regions.iter().enumerate() {
            let number = |at: usize| region[at].as_i64().unwrap_or(0);
            if number(7) != 0 {
                continue; // code; the other kinds mark gaps between statements and macro expansions
            }
            let name = function["filenames"][number(5) as usize]
                .as_str()
                .unwrap_or("");
            let file = name.strip_prefix(&prefix).unwrap_or(name);
            if !views.contains(file) {
                continue;
            }
            let key = Key {
                file: file.to_string(),
                line: number(0) as usize,
                column: number(1) as usize,
                end_line: number(2) as usize,
                end_column: number(3) as usize,
            };
            *entries.entry(key.clone()).or_insert(false) |= index == 0;
            *counts.entry(key).or_insert(0) += number(4);
        }
    }
    counts
}

fn coverage(exports: &[(String, PathBuf)], pictures: &[String], root: &Path) -> Coverage {
    let views = view_files(root);
    let root_name = root.to_string_lossy().into_owned();
    let pictures: HashSet<&String> = pictures.iter().collect();
    let mut captures: Vec<String> = vec![];
    for (name, _) in exports {
        if pictures.contains(name) && !captures.contains(name) {
            captures.push(name.clone());
        }
    }
    let (mut launched, mut passed) = (HashSet::new(), HashSet::new());
    let mut entries = HashMap::new();
    let mut drawn: HashMap<Key, Vec<String>> = HashMap::new();
    let mut before: HashMap<Key, i64> = HashMap::new();
    for (index, (name, path)) in exports.iter().enumerate() {
        let counts = counts(path, &root_name, &views, &mut entries);
        for (key, count) in &counts {
            if *count <= before.get(key).copied().unwrap_or(0) {
                continue;
            }
            if pictures.contains(name) {
                drawn.entry(key.clone()).or_default().push(name.clone());
            } else if index == 0 {
                launched.insert(key.clone());
            } else {
                passed.insert(key.clone());
            }
        }
        before = counts;
    }
    // In the file's order, a region before the ones inside it.
    let mut keys: Vec<Key> = entries.keys().cloned().collect();
    keys.sort_by(|a, b| {
        (&a.file, a.line, a.column, b.end_line, b.end_column).cmp(&(
            &b.file,
            b.line,
            b.column,
            a.end_line,
            a.end_column,
        ))
    });
    let mut sources = Sources {
        root: root.to_path_buf(),
        lines: HashMap::new(),
    };
    let mut regions = vec![];
    for key in &keys {
        if sources.idle(key, &keys) {
            continue;
        }
        regions.push(Region {
            owner: sources.owner(&key.file, key.line),
            code: sources.code(key),
            drawn_by: drawn.remove(key).unwrap_or_default(),
            launched: launched.contains(key),
            passed: passed.contains(key),
            entry: entries[key],
            key: key.clone(),
        });
    }
    Coverage { captures, regions }
}

impl Coverage {
    /// The regions no picture drew, outermost only: a branch inside an undrawn branch is the same gap.
    fn gaps(&self) -> Vec<&Region> {
        let undrawn: Vec<&Region> = self
            .regions
            .iter()
            .filter(|region| !region.drawn())
            .collect();
        let held = |region: &Region| {
            undrawn
                .iter()
                .any(|other| !std::ptr::eq(*other, region) && other.holds(region))
        };
        undrawn
            .iter()
            .copied()
            .filter(|region| !held(region))
            .collect()
    }

    /// The region right around this one, if any: what the map nests it under.
    fn parent(&self, at: usize) -> Option<usize> {
        (0..self.regions.len())
            .filter(|other| *other != at && self.regions[*other].holds(&self.regions[at]))
            .last()
    }
}

// MARK: the variant map

fn count(number: usize, noun: &str) -> String {
    count_of(number, noun, &format!("{noun}s"))
}

fn count_of(number: usize, noun: &str, plural: &str) -> String {
    format!("{number} {}", if number == 1 { noun } else { plural })
}

fn drawn_by(region: &Region) -> String {
    const SHOWN: usize = 3;
    if !region.drawn() {
        return "**never drawn**".to_string();
    }
    if region.at_launch() {
        return "as the app launches".to_string();
    }
    let names: Vec<String> = region
        .drawn_by
        .iter()
        .take(SHOWN)
        .map(|name| format!("`{name}`"))
        .collect();
    if region.drawn_by.len() > SHOWN {
        format!(
            "{} and {} more",
            names.join(", "),
            region.drawn_by.len() - SHOWN
        )
    } else {
        names.join(", ")
    }
}

fn variants_markdown(coverage: &Coverage) -> String {
    let regions = &coverage.regions;
    let parents: Vec<Option<usize>> = (0..regions.len()).map(|at| coverage.parent(at)).collect();
    let listed: Vec<bool> = (0..regions.len())
        .map(|at| !regions[at].entry || !regions[at].drawn() || parents[at].is_none())
        .collect();
    let shown: Vec<usize> = (0..regions.len()).filter(|at| listed[*at]).collect();
    let gaps = coverage.gaps().len();
    let owners: HashSet<&String> = shown.iter().map(|at| &regions[*at].owner).collect();
    let said = if gaps == 0 {
        "Every one was drawn.".to_string()
    } else {
        format!("{}: marked **never drawn**.", count(gaps, "gap"))
    };
    let mut lines = vec![
        "# Variants".to_string(),
        String::new(),
        "Every branch of view code and the pictures that drew it, from the counters of one tour. \
         `bin/renders` writes this file; change a view or the tour, not the file."
            .to_string(),
        String::new(),
        format!(
            "{} in {}, from {}. {said}",
            count(shown.len(), "variant"),
            count(owners.len(), "view"),
            count(coverage.captures.len(), "picture")
        ),
    ];
    let mut groups: Vec<((&String, &String), Vec<usize>)> = vec![];
    for at in shown {
        let group = (&regions[at].key.file, &regions[at].owner);
        match groups.iter_mut().find(|(other, _)| *other == group) {
            Some((_, members)) => members.push(at),
            None => groups.push((group, vec![at])),
        }
    }
    for ((file, owner), members) in groups {
        lines.extend([
            String::new(),
            format!("## {owner}"),
            String::new(),
            format!("`{file}`"),
            String::new(),
        ]);
        for at in members {
            let mut depth = 0;
            let mut parent = parents[at];
            while let Some(above) = parent {
                depth += usize::from(listed[above]);
                parent = parents[above];
            }
            let region = &regions[at];
            lines.push(format!(
                "{}- {}: `{}` — {}",
                "  ".repeat(depth),
                region.key.line,
                region.code.replace('`', ""),
                drawn_by(region)
            ));
        }
    }
    lines.join("\n") + "\n"
}

// MARK: JSON, written the way the Ruby writes it

enum Json {
    Null,
    Bool(bool),
    Number(usize),
    Text(String),
    List(Vec<Json>),
    Object(Vec<(&'static str, Json)>),
}

impl Json {
    fn text(text: Option<String>) -> Json {
        text.map_or(Json::Null, Json::Text)
    }

    fn write(&self, out: &mut String, depth: usize) {
        let indent = "  ".repeat(depth + 1);
        match self {
            Json::Null => out.push_str("null"),
            Json::Bool(value) => out.push_str(&value.to_string()),
            Json::Number(value) => out.push_str(&value.to_string()),
            Json::Text(value) => out.push_str(&check(serde_json::to_string(value))),
            Json::List(items) if items.is_empty() => out.push_str("[]"),
            Json::Object(items) if items.is_empty() => out.push_str("{}"),
            Json::List(items) => {
                out.push_str("[\n");
                for (at, item) in items.iter().enumerate() {
                    out.push_str(&indent);
                    item.write(out, depth + 1);
                    out.push_str(if at + 1 < items.len() { ",\n" } else { "\n" });
                }
                out.push_str(&"  ".repeat(depth));
                out.push(']');
            }
            Json::Object(items) => {
                out.push_str("{\n");
                for (at, (name, item)) in items.iter().enumerate() {
                    out.push_str(&format!("{indent}\"{name}\": "));
                    item.write(out, depth + 1);
                    out.push_str(if at + 1 < items.len() { ",\n" } else { "\n" });
                }
                out.push_str(&"  ".repeat(depth));
                out.push('}');
            }
        }
    }
}

fn region_json(region: &Region, why: bool) -> Json {
    let mut fields = vec![
        ("file", Json::Text(region.key.file.clone())),
        ("line", Json::Number(region.key.line)),
        ("column", Json::Number(region.key.column)),
        ("owner", Json::Text(region.owner.clone())),
        ("code", Json::Text(region.code.clone())),
        (
            "drawn_by",
            Json::List(region.drawn_by.iter().cloned().map(Json::Text).collect()),
        ),
        ("at_launch", Json::Bool(region.at_launch())),
    ];
    if why {
        fields.push(("why", Json::Text(region.why().to_string())));
    }
    Json::Object(fields)
}

// MARK: the report

/// A pull request artifact takes this many pictures. Past it, the report names the file instead.
const PICTURES: usize = 50;

struct Report {
    directory: PathBuf,
    against: Option<String>,
    screens: Vec<Screen>,
    coverage: Option<Coverage>,
    error: Option<String>,
}

impl Report {
    fn new(directory: &Path, root: &Path, against: Option<String>) -> Report {
        let mut paths: Vec<PathBuf> = fs::read_dir(directory.join("coverage"))
            .map(|entries| entries.flatten().map(|entry| entry.path()).collect())
            .unwrap_or_default();
        paths.retain(|path| {
            path.extension()
                .is_some_and(|extension| extension == "json")
        });
        paths.sort();
        let exports: Vec<(String, PathBuf)> = paths
            .into_iter()
            .map(|path| {
                let stem = path
                    .file_stem()
                    .map(|stem| stem.to_string_lossy().into_owned())
                    .unwrap_or_default();
                let digits = stem.chars().take_while(char::is_ascii_digit).count();
                let name = match stem[digits..].strip_prefix('-') {
                    Some(rest) if digits > 0 => rest.to_string(),
                    _ => stem.clone(),
                };
                (name, path)
            })
            .collect();
        let order: Vec<String> = exports.iter().map(|(name, _)| name.clone()).collect();
        let coverage = (!exports.is_empty())
            .then(|| coverage(&exports, &picture_names(&directory.join("head")), root));
        let stopped = |side: &str, saying: &str| {
            let log = fs::read(directory.join(side).join("error.txt")).ok()?;
            Some(format!(
                "{saying}: {}",
                String::from_utf8_lossy(&log).trim_matches(is_blank)
            ))
        };
        let mut error = stopped(
            "head",
            "The tour stopped early, so screens after that point have no picture",
        )
        .or_else(|| {
            stopped(
                "base",
                "The base's tour stopped early, so screens after that point only look new",
            )
        });
        match &coverage {
            None if error.is_none() => {
                error = Some(
                    "No counters were saved, so nothing says what the pictures drew.".to_string(),
                );
            }
            Some(coverage) if error.is_none() && coverage.regions.is_empty() => {
                error = Some(format!(
                    "The counters name no view code under {}.",
                    root.display()
                ));
            }
            _ => {}
        }
        Report {
            directory: directory.to_path_buf(),
            against,
            screens: sort_screens(directory, &order),
            coverage,
            error,
        }
    }

    fn gaps(&self) -> Vec<&Region> {
        self.coverage
            .as_ref()
            .map(Coverage::gaps)
            .unwrap_or_default()
    }

    fn complete(&self) -> bool {
        self.error.is_none() && self.gaps().is_empty()
    }

    fn json(&self) -> String {
        let screens = self.screens.iter().map(|screen| {
            let difference = match &screen.difference {
                None => Json::Null,
                Some(Difference::Sizes(sizes)) => Json::Object(vec![(
                    "sizes",
                    Json::List(
                        sizes
                            .iter()
                            .map(|size| Json::List(size.iter().map(|n| Json::Number(*n)).collect()))
                            .collect(),
                    ),
                )]),
                Some(Difference::Pixels { pixels, edges }) => Json::Object(vec![
                    ("pixels", Json::Number(*pixels)),
                    (
                        "box",
                        Json::List(edges.iter().map(|n| Json::Number(*n)).collect()),
                    ),
                ]),
            };
            Json::Object(vec![
                ("name", Json::Text(screen.name.clone())),
                ("answer", Json::text(screen.answer.map(str::to_string))),
                ("head", Json::text(screen.head())),
                ("base", Json::text(screen.base())),
                ("difference", difference),
            ])
        });
        let variants = self
            .coverage
            .iter()
            .flat_map(|coverage| &coverage.regions)
            .map(|region| region_json(region, false));
        let whole = Json::Object(vec![
            ("against", Json::text(self.against.clone())),
            ("complete", Json::Bool(self.complete())),
            ("error", Json::text(self.error.clone())),
            ("screens", Json::List(screens.collect())),
            (
                "gaps",
                Json::List(
                    self.gaps()
                        .into_iter()
                        .map(|gap| region_json(gap, true))
                        .collect(),
                ),
            ),
            ("variants", Json::List(variants.collect())),
        ]);
        let mut out = String::new();
        whole.write(&mut out, 0);
        out + "\n"
    }

    fn heading(&self) -> String {
        match &self.against {
            Some(against) => format!("Renders against `{against}`"),
            None => "Renders".to_string(),
        }
    }

    fn answered(&self, answer: &str) -> Vec<&Screen> {
        self.screens
            .iter()
            .filter(|screen| screen.answer == Some(answer))
            .collect()
    }

    fn tally(&self) -> String {
        if self.against.is_none() {
            let them = if self.screens.len() == 1 {
                "it"
            } else {
                "them"
            };
            return format!(
                "{}, nothing to compare {them} with",
                count(self.screens.len(), "screen")
            );
        }
        let parts: Vec<String> = ANSWERS
            .iter()
            .map(|answer| format!("{} {answer}", self.answered(answer).len()))
            .collect();
        parts.join(" · ")
    }

    /// Why the lists can't be taken as the whole truth, as the lines of a GitHub alert.
    fn warning(&self) -> Vec<String> {
        let mut lines = vec![
            "[!WARNING]".to_string(),
            "**“No change” is incomplete.**".to_string(),
        ];
        lines.extend(self.error.clone());
        let gaps = self.gaps();
        if !gaps.is_empty() {
            lines.push(format!(
                "{} of view code ran in no picture, so no picture here shows {}:",
                count_of(gaps.len(), "branch", "branches"),
                if gaps.len() == 1 { "it" } else { "them" }
            ));
            lines.push(String::new());
            for gap in gaps {
                lines.push(format!(
                    "- `{}` `{}`: {}",
                    gap.place(),
                    gap.code.replace('`', ""),
                    gap.why()
                ));
            }
        }
        lines
    }

    fn quoted(&self) -> Vec<String> {
        self.warning()
            .iter()
            .map(|line| format!("> {line}").trim_end_matches(is_blank).to_string())
            .collect()
    }

    /// The lists, short enough for a PR comment: every screen named under its answer.
    fn summary(&self) -> String {
        let mut lines = vec![
            format!("**{}**: {}", self.heading(), self.tally()),
            String::new(),
        ];
        if self.against.is_some() {
            for answer in ANSWERS {
                lines.push(format!(
                    "- {}: {}",
                    capitalize(answer),
                    names(&self.answered(answer))
                ));
            }
            if self.answered("no change").len() != self.screens.len() {
                lines.push(String::new());
                lines.push("Look at every changed, new and removed one: a change nobody meant is a regression.".to_string());
            }
        } else {
            lines.push(names(&self.screens.iter().collect::<Vec<_>>()));
        }
        if !self.complete() {
            lines.push(String::new());
            lines.extend(self.quoted());
        }
        lines.join("\n") + "\n"
    }

    /// The report a person reads on the PR: every screen's picture under its answer.
    fn markdown(&self, pictures: &HashMap<(String, bool), String>) -> String {
        let mut lines = vec![
            format!("# {}", self.heading()),
            String::new(),
            format!("**{}**", self.tally()),
            String::new(),
        ];
        if !self.complete() {
            lines.extend(self.quoted());
            lines.push(String::new());
        }
        let shown = |screen: &Screen, base: bool, alt: String, path: Option<String>| match pictures
            .get(&(screen.name.clone(), base))
        {
            Some(picture) => format!("![{alt}]({picture})"),
            None => format!(
                "No room for the picture here: `{}` in the `renders` workflow artifact.",
                path.unwrap_or_default()
            ),
        };
        for answer in ANSWERS {
            let answered = self.answered(answer);
            lines.extend([
                format!("## {} ({})", capitalize(answer), answered.len()),
                String::new(),
            ]);
            if answered.is_empty() {
                lines.extend(["None.".to_string(), String::new()]);
            }
            for screen in answered {
                let name = &screen.name;
                lines.extend([format!("### `{name}`"), String::new()]);
                if let Some(difference) = &screen.difference {
                    lines.extend([
                        format!("{}.", capitalize(&difference.said())),
                        String::new(),
                    ]);
                }
                match screen.answer {
                    Some("changed") => lines.extend([
                        "| Before | After |".to_string(),
                        "| --- | --- |".to_string(),
                        format!(
                            "| {} | {} |",
                            shown(screen, true, format!("{name}, before"), screen.base()),
                            shown(screen, false, format!("{name}, after"), screen.head())
                        ),
                    ]),
                    Some("removed") => lines.push(shown(
                        screen,
                        true,
                        format!("{name}, as it was"),
                        screen.base(),
                    )),
                    _ => lines.push(shown(screen, false, name.clone(), screen.head())),
                }
                lines.push(String::new());
            }
        }
        lines.join("\n")
    }

    /// report/: report.md and a copy of each picture it shows, under names that differ.
    fn write_report(&self) {
        let folder = self.directory.join("report");
        let _ = fs::remove_dir_all(&folder);
        check(fs::create_dir_all(&folder));
        let mut pictures = HashMap::new();
        for screen in ANSWERS.iter().flat_map(|answer| self.answered(answer)) {
            let base = if screen.answer == Some("no change") {
                None
            } else {
                screen.base()
            };
            let wanted: Vec<(bool, String)> = base
                .map(|path| (true, path))
                .into_iter()
                .chain(screen.head().map(|path| (false, path)))
                .collect();
            if pictures.len() + wanted.len() > PICTURES {
                continue;
            }
            for (is_base, path) in wanted {
                let name = if is_base {
                    format!("{}.before.png", screen.name)
                } else {
                    format!("{}.png", screen.name)
                };
                check(fs::copy(self.directory.join(path), folder.join(&name)));
                pictures.insert((screen.name.clone(), is_base), name);
            }
        }
        check(fs::write(
            folder.join("report.md"),
            self.markdown(&pictures),
        ));
    }

    fn write(&self) {
        check(fs::write(self.directory.join("renders.json"), self.json()));
        check(fs::write(self.directory.join("summary.md"), self.summary()));
        if let Some(coverage) = &self.coverage {
            check(fs::write(
                self.directory.join("variants.md"),
                variants_markdown(coverage),
            ));
        }
        if self.against.is_some() {
            self.write_report();
        }
    }

    /// What a failing run prints: each gap as `file:line: code`, and with `annotations`, in the form GitHub Actions
    /// turns into a note on that line of the PR's diff.
    fn complaints(&self, annotations: bool) -> Vec<String> {
        let mut lines: Vec<String> = self.error.iter().cloned().collect();
        for gap in self.gaps() {
            lines.push(format!("{}: `{}` {}", gap.place(), gap.code, gap.why()));
            if annotations {
                lines.push(format!(
                    "::error file={},line={},title=No picture draws this::{}. \
                     Add a step to the tour in Fragments/Snapshot.swift that reaches it, and a picture of it.",
                    gap.key.file,
                    gap.key.line,
                    gap.why()
                ));
            }
        }
        lines
    }
}

fn capitalize(text: &str) -> String {
    let mut letters = text.chars();
    match letters.next() {
        Some(first) => first.to_uppercase().chain(letters).collect(),
        None => String::new(),
    }
}

fn names(screens: &[&Screen]) -> String {
    if screens.is_empty() {
        return "none".to_string();
    }
    screens
        .iter()
        .map(|screen| format!("`{}`", screen.name))
        .collect::<Vec<_>>()
        .join(" ")
}

fn main() {
    let (mut directory, mut against, mut root) = (None, None, None);
    let mut arguments = std::env::args().skip(1);
    while let Some(argument) = arguments.next() {
        match argument.as_str() {
            "--against" => against = arguments.next(),
            "--root" => root = arguments.next(),
            _ if directory.is_none() => directory = Some(argument),
            _ => {}
        }
    }
    let Some(directory) = directory else {
        fatal("usage: report DIRECTORY [--against REF] [--root CHECKOUT]")
    };
    let root = root
        .map(PathBuf::from)
        .unwrap_or_else(|| check(std::env::current_dir()));
    let report = Report::new(Path::new(&directory), &root, against);
    report.write();
    print!("{}", report.summary());
    if !report.complete() {
        for line in report.complaints(std::env::var_os("GITHUB_ACTIONS").is_some()) {
            eprintln!("{line}");
        }
        exit(1);
    }
}
