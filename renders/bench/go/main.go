// The same job as renders/report.rb, for the benchmark: every screen's answer against the base, which picture drew
// each branch of view code, and the report. Standard library only. Its output matches the Ruby byte for byte.
//
//	report DIRECTORY [--against REF] [--root CHECKOUT]
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
)

// MARK: pictures

type difference struct {
	pixels int
	box    [4]int
	sizes  [][]int
}

func (d *difference) String() string {
	if d.sizes != nil {
		return fmt.Sprintf("%d×%d became %d×%d", d.sizes[0][0], d.sizes[0][1], d.sizes[1][0], d.sizes[1][1])
	}
	word := "pixels differ"
	if d.pixels == 1 {
		word = "pixel differs"
	}
	return fmt.Sprintf("%d %s, between %d,%d and %d,%d", d.pixels, word, d.box[0], d.box[1], d.box[2], d.box[3])
}

type picture struct {
	width, height int
	pix           []byte // four bytes a pixel: red, green, blue, alpha
}

func readPicture(path string) picture {
	file, err := os.Open(path)
	check(err)
	defer file.Close()
	decoded, err := png.Decode(file)
	check(err)
	switch img := decoded.(type) {
	case *image.NRGBA:
		return picture{img.Rect.Dx(), img.Rect.Dy(), img.Pix}
	case *image.RGBA: // what RGB without alpha decodes to
		return picture{img.Rect.Dx(), img.Rect.Dy(), img.Pix}
	}
	fatal(path + ": only 8-bit RGB or RGBA PNGs without interlacing can be read")
	return picture{}
}

// nil when the two show the same screen: no channel of any pixel more than `tolerance` of 255 apart.
func (p picture) difference(from picture, tolerance int) *difference {
	if p.width != from.width || p.height != from.height {
		return &difference{sizes: [][]int{{from.width, from.height}, {p.width, p.height}}}
	}
	pixels := 0
	left, top, right, bottom := -1, -1, -1, -1
	stride := p.width * 4
	for y := 0; y < p.height; y++ {
		mine, theirs := p.pix[y*stride:(y+1)*stride], from.pix[y*stride:(y+1)*stride]
		if bytes.Equal(mine, theirs) {
			continue
		}
		for x := 0; x < p.width; x++ {
			differs := false
			for channel := 0; channel < 4; channel++ {
				gap := int(mine[x*4+channel]) - int(theirs[x*4+channel])
				if gap > tolerance || -gap > tolerance {
					differs = true
				}
			}
			if !differs {
				continue
			}
			pixels++
			if left < 0 || x < left {
				left = x
			}
			if x > right {
				right = x
			}
			if top < 0 {
				top = y
			}
			bottom = y
		}
	}
	if pixels == 0 {
		return nil
	}
	return &difference{pixels: pixels, box: [4]int{left, top, right, bottom}}
}

// MARK: screens

var answers = []string{"changed", "net new", "removed", "no change"}

type screen struct {
	name       string
	answer     string // "" without a base
	difference *difference
}

func (s screen) head() *string {
	if s.answer == "removed" {
		return nil
	}
	path := "head/" + s.name + ".png"
	return &path
}

func (s screen) base() *string {
	if s.answer == "changed" || s.answer == "removed" || s.answer == "no change" {
		path := "base/" + s.name + ".png"
		return &path
	}
	return nil
}

func isDirectory(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.IsDir()
}

func pictureNames(directory string) []string {
	names := []string{}
	entries, err := os.ReadDir(directory)
	if err != nil {
		return names
	}
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".png") {
			names = append(names, strings.TrimSuffix(entry.Name(), ".png"))
		}
	}
	return names
}

func index(list []string, wanted string) int {
	for at, item := range list {
		if item == wanted {
			return at
		}
	}
	return -1
}

func sortScreens(directory string, order []string) []screen {
	head := pictureNames(filepath.Join(directory, "head"))
	hasBase := isDirectory(filepath.Join(directory, "base"))
	base := pictureNames(filepath.Join(directory, "base"))
	all := append([]string{}, head...)
	for _, name := range base {
		if index(head, name) < 0 {
			all = append(all, name)
		}
	}
	place := func(name string) int {
		if at := index(order, name); at >= 0 {
			return at
		}
		return len(order)
	}
	sort.Slice(all, func(a, b int) bool {
		if place(all[a]) != place(all[b]) {
			return place(all[a]) < place(all[b])
		}
		return all[a] < all[b]
	})
	screens := []screen{}
	for _, name := range all {
		switch {
		case !hasBase:
			screens = append(screens, screen{name: name})
		case index(base, name) < 0:
			screens = append(screens, screen{name: name, answer: "net new"})
		case index(head, name) < 0:
			screens = append(screens, screen{name: name, answer: "removed"})
		default:
			gap := differ(filepath.Join(directory, "head", name+".png"), filepath.Join(directory, "base", name+".png"))
			answer := "no change"
			if gap != nil {
				answer = "changed"
			}
			screens = append(screens, screen{name: name, answer: answer, difference: gap})
		}
	}
	return screens
}

func differ(head, base string) *difference {
	mine, err := os.ReadFile(head)
	check(err)
	theirs, err := os.ReadFile(base)
	check(err)
	if bytes.Equal(mine, theirs) {
		return nil
	}
	return readPicture(head).difference(readPicture(base), 2)
}

// MARK: coverage

type key struct {
	file                             string
	line, column, endLine, endColumn int
}

type region struct {
	key
	owner, code             string
	drawnBy                 []string
	launched, passed, entry bool
}

func (r *region) String() string { return fmt.Sprintf("%s:%d", r.file, r.line) }

func (r *region) holds(other *region) bool {
	starts := r.line < other.line || (r.line == other.line && r.column <= other.column)
	ends := r.endLine > other.endLine || (r.endLine == other.endLine && r.endColumn >= other.endColumn)
	return r.file == other.file && starts && ends
}

func (r *region) atLaunch() bool { return len(r.drawnBy) == 0 && r.launched && r.entry }
func (r *region) drawn() bool    { return len(r.drawnBy) > 0 || r.atLaunch() }

func (r *region) why() string {
	if r.launched {
		return "ran only as the app launched, before any picture"
	}
	if r.passed {
		return "ran only on the way between two pictures: no picture's last step drew it"
	}
	return "never ran"
}

var (
	viewPattern      = regexp.MustCompile(`(?m)^\s*var body: some `)
	typePattern      = regexp.MustCompile(`^(?:(?:private|fileprivate|public|final|@\w+)\s+)*(?:struct|class|enum|actor|extension)\s+([\w.]+)`)
	leavesPattern    = regexp.MustCompile(`\b(?:return|throw|break|continue)\b`)
	conditionPattern = regexp.MustCompile(`\b(?:if|guard|while|switch)\s*\z`)
	handlerPattern   = regexp.MustCompile(`\)(?: async)?(?: throws)? -> \(\)(?: in |\z)`)
	numberedPattern  = regexp.MustCompile(`^\d+-`)
)

const blank = " \t\n\v\f\r\x00"

type export struct {
	Data []struct {
		Functions []struct {
			Name      string    `json:"name"`
			Filenames []string  `json:"filenames"`
			Regions   [][]int64 `json:"regions"`
		} `json:"functions"`
	} `json:"data"`
}

type named struct{ name, path string }

type coverage struct {
	captures []string
	regions  []*region
	sources  string
	lines    map[string][]string
}

func viewFiles(root string) map[string]bool {
	views := map[string]bool{}
	filepath.WalkDir(filepath.Join(root, "Fragments"), func(path string, entry fs.DirEntry, err error) error {
		if err != nil || entry.IsDir() || !strings.HasSuffix(path, ".swift") {
			return nil
		}
		text, err := os.ReadFile(path)
		check(err)
		if viewPattern.Match(text) {
			relative, _ := filepath.Rel(root, path)
			views[filepath.ToSlash(relative)] = true
		}
		return nil
	})
	return views
}

func newCoverage(exports []named, pictures []string, root string, views map[string]bool) *coverage {
	c := &coverage{sources: root, lines: map[string][]string{}}
	isPicture := map[string]bool{}
	for _, name := range pictures {
		isPicture[name] = true
	}
	seen := map[string]bool{}
	for _, export := range exports {
		if isPicture[export.name] && !seen[export.name] {
			seen[export.name] = true
			c.captures = append(c.captures, export.name)
		}
	}
	launched, passed, entries := map[key]bool{}, map[key]bool{}, map[key]bool{}
	drawn := map[key][]string{}
	before := map[key]int64{}
	for at, export := range exports {
		counts := c.counts(export.path, root, views, entries)
		for k, count := range counts {
			if count <= before[k] {
				continue
			}
			switch {
			case isPicture[export.name]:
				drawn[k] = append(drawn[k], export.name)
			case at == 0:
				launched[k] = true
			default:
				passed[k] = true
			}
		}
		before = counts
	}
	// In the file's order, a region before the ones inside it.
	keys := make([]key, 0, len(entries))
	for k := range entries {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(a, b int) bool {
		x, y := keys[a], keys[b]
		switch {
		case x.file != y.file:
			return x.file < y.file
		case x.line != y.line:
			return x.line < y.line
		case x.column != y.column:
			return x.column < y.column
		case x.endLine != y.endLine:
			return x.endLine > y.endLine
		}
		return x.endColumn > y.endColumn
	})
	for _, k := range keys {
		if c.idle(k, keys) {
			continue
		}
		by := drawn[k]
		if by == nil {
			by = []string{}
		}
		c.regions = append(c.regions, &region{
			key: k, owner: c.owner(k.file, k.line), code: c.code(k), drawnBy: by,
			launched: launched[k], passed: passed[k], entry: entries[k],
		})
	}
	return c
}

// { region => count } for the view code in one export. Two functions can share a region; their counts add up.
func (c *coverage) counts(path, root string, views map[string]bool, entries map[key]bool) map[key]int64 {
	data, err := os.ReadFile(path)
	check(err)
	var parsed export
	check(json.Unmarshal(data, &parsed))
	counts := map[key]int64{}
	prefix := root + "/"
	for _, data := range parsed.Data {
		for _, function := range data.Functions {
			if handlerPattern.MatchString(function.Name) {
				continue
			}
			for at, r := range function.Regions {
				if r[7] != 0 { // code; the other kinds mark gaps between statements and macro expansions
					continue
				}
				file := strings.TrimPrefix(function.Filenames[r[5]], prefix)
				if !views[file] {
					continue
				}
				k := key{file, int(r[0]), int(r[1]), int(r[2]), int(r[3])}
				entries[k] = entries[k] || at == 0
				counts[k] += r[4]
			}
		}
	}
	return counts
}

// The regions that say nothing a region around them doesn't: the condition of an `if`, a region with no code in it,
// and the code after a block that can't leave.
func (c *coverage) idle(k key, keys []key) bool {
	if conditionPattern.MatchString(cut(at(c.linesOf(k.file), k.line-1), 0, k.column-1)) {
		return true
	}
	if strings.Trim(strings.NewReplacer("}", "", ")", "").Replace(c.text(k)), blank) == "" {
		return true
	}
	for _, other := range keys {
		if other.file == k.file && other.endLine == k.line && other.endColumn == k.column {
			return !leavesPattern.MatchString(c.text(other))
		}
	}
	return false
}

func at(lines []string, index int) string {
	if index < 0 || index >= len(lines) {
		return ""
	}
	return lines[index]
}

// Bytes from..to of a line, as far as it goes: the compiler counts columns in bytes.
func cut(line string, from, to int) string {
	if to > len(line) {
		to = len(line)
	}
	if from < 0 || from > to {
		return ""
	}
	return line[from:to]
}

func (c *coverage) linesOf(file string) []string {
	if lines, ok := c.lines[file]; ok {
		return lines
	}
	data, err := os.ReadFile(filepath.Join(c.sources, file))
	check(err)
	lines := strings.Split(string(data), "\n")
	if lines[len(lines)-1] == "" {
		lines = lines[:len(lines)-1]
	}
	for i, line := range lines {
		lines[i] = strings.TrimSuffix(line, "\r")
	}
	c.lines[file] = lines
	return lines
}

func (c *coverage) text(k key) string {
	lines := c.linesOf(k.file)
	rows := append([]string{}, lines[k.line-1:k.endLine]...)
	rows[len(rows)-1] = cut(rows[len(rows)-1], 0, k.endColumn-1)
	rows[0] = cut(rows[0], k.column-1, len(rows[0]))
	return strings.ToValidUTF8(strings.Join(rows, "\n"), "\uFFFD")
}

// The type a line is declared in: the last `struct`, `class`, `enum` or `extension` that starts a line above it.
func (c *coverage) owner(file string, line int) string {
	lines := c.linesOf(file)
	if line > len(lines) {
		line = len(lines)
	}
	for i := line - 1; i >= 0; i-- {
		if match := typePattern.FindStringSubmatch(lines[i]); match != nil {
			return match[1]
		}
	}
	return strings.TrimSuffix(filepath.Base(file), ".swift")
}

// A block is shown by the line that opens it; anything smaller by its own first line.
func (c *coverage) code(k key) string {
	first := at(c.linesOf(k.file), k.line-1)
	if cut(first, k.column-1, k.column) == "{" {
		return strings.Trim(first, blank)
	}
	row := ""
	for _, candidate := range strings.Split(c.text(k), "\n") {
		if candidate = strings.Trim(candidate, blank); candidate != "" {
			row = candidate
			break
		}
	}
	if letters := []rune(row); len(letters) > 80 {
		return string(letters[:79]) + "…"
	}
	return row
}

// The regions no picture drew, outermost only: a branch inside an undrawn branch is the same gap.
func (c *coverage) gaps() []*region {
	undrawn := []*region{}
	for _, r := range c.regions {
		if !r.drawn() {
			undrawn = append(undrawn, r)
		}
	}
	gaps := []*region{}
	for _, r := range undrawn {
		held := false
		for _, other := range undrawn {
			if other != r && other.holds(r) {
				held = true
			}
		}
		if !held {
			gaps = append(gaps, r)
		}
	}
	return gaps
}

// The region right around this one, if any: what the map nests it under.
func (c *coverage) parent(r *region) *region {
	var parent *region
	for _, other := range c.regions {
		if other != r && other.holds(r) {
			parent = other
		}
	}
	return parent
}

// MARK: the variant map

func count(number int, noun string, plural ...string) string {
	if number == 1 {
		return fmt.Sprintf("%d %s", number, noun)
	}
	if len(plural) > 0 {
		return fmt.Sprintf("%d %s", number, plural[0])
	}
	return fmt.Sprintf("%d %ss", number, noun)
}

func variantsMarkdown(c *coverage) string {
	listed := []*region{}
	isListed := map[*region]bool{}
	for _, r := range c.regions {
		if !r.entry || !r.drawn() || c.parent(r) == nil {
			listed = append(listed, r)
			isListed[r] = true
		}
	}
	gaps := c.gaps()
	owners := map[string]bool{}
	for _, r := range listed {
		owners[r.owner] = true
	}
	said := "Every one was drawn."
	if len(gaps) > 0 {
		said = count(len(gaps), "gap") + ": marked **never drawn**."
	}
	lines := []string{
		"# Variants", "",
		"Every branch of view code and the pictures that drew it, from the counters of one tour. " +
			"`bin/renders` writes this file; change a view or the tour, not the file.",
		"",
		fmt.Sprintf("%s in %s, from %s. %s", count(len(listed), "variant"), count(len(owners), "view"),
			count(len(c.captures), "picture"), said),
	}
	type group struct{ file, owner string }
	order := []group{}
	groups := map[group][]*region{}
	for _, r := range listed {
		g := group{r.file, r.owner}
		if _, ok := groups[g]; !ok {
			order = append(order, g)
		}
		groups[g] = append(groups[g], r)
	}
	for _, g := range order {
		lines = append(lines, "", "## "+g.owner, "", "`"+g.file+"`", "")
		for _, r := range groups[g] {
			depth := 0
			for parent := c.parent(r); parent != nil; parent = c.parent(parent) {
				if isListed[parent] {
					depth++
				}
			}
			lines = append(lines, fmt.Sprintf("%s- %d: `%s` — %s", strings.Repeat("  ", depth), r.line,
				strings.ReplaceAll(r.code, "`", ""), drawnBy(r)))
		}
	}
	return strings.Join(lines, "\n") + "\n"
}

func drawnBy(r *region) string {
	if !r.drawn() {
		return "**never drawn**"
	}
	if r.atLaunch() {
		return "as the app launches"
	}
	const shown = 3
	names := []string{}
	for at, name := range r.drawnBy {
		if at < shown {
			names = append(names, "`"+name+"`")
		}
	}
	if more := len(r.drawnBy) - shown; more > 0 {
		return fmt.Sprintf("%s and %d more", strings.Join(names, ", "), more)
	}
	return strings.Join(names, ", ")
}

// MARK: the report

// A pull request artifact takes this many pictures. Past it, the report names the file instead.
const pictureLimit = 50

type report struct {
	directory, against string
	screens            []screen
	coverage           *coverage
	problem            *string
}

func newReport(directory, root, against string) *report {
	r := &report{directory: directory, against: against}
	paths, _ := filepath.Glob(filepath.Join(directory, "coverage", "*.json"))
	sort.Strings(paths)
	exports := []named{}
	order := []string{}
	for _, path := range paths {
		name := numberedPattern.ReplaceAllString(strings.TrimSuffix(filepath.Base(path), ".json"), "")
		exports = append(exports, named{name, path})
		order = append(order, name)
	}
	if len(exports) > 0 {
		r.coverage = newCoverage(exports, pictureNames(filepath.Join(directory, "head")), root, viewFiles(root))
	}
	r.screens = sortScreens(directory, order)
	r.problem = r.stopped("head", "The tour stopped early, so screens after that point have no picture")
	if r.problem == nil {
		r.problem = r.stopped("base", "The base's tour stopped early, so screens after that point only look new")
	}
	if r.problem == nil && r.coverage == nil {
		said := "No counters were saved, so nothing says what the pictures drew."
		r.problem = &said
	}
	if r.problem == nil && r.coverage != nil && len(r.coverage.regions) == 0 {
		said := "The counters name no view code under " + root + "."
		r.problem = &said
	}
	return r
}

// What a tour that failed left in its folder, said as `saying`; nil when it finished.
func (r *report) stopped(side, saying string) *string {
	log, err := os.ReadFile(filepath.Join(r.directory, side, "error.txt"))
	if err != nil {
		return nil
	}
	said := saying + ": " + strings.Trim(string(log), blank)
	return &said
}

func (r *report) gaps() []*region {
	if r.coverage == nil {
		return []*region{}
	}
	return r.coverage.gaps()
}

func (r *report) complete() bool { return r.problem == nil && len(r.gaps()) == 0 }

type regionJSON struct {
	File     string   `json:"file"`
	Line     int      `json:"line"`
	Column   int      `json:"column"`
	Owner    string   `json:"owner"`
	Code     string   `json:"code"`
	DrawnBy  []string `json:"drawn_by"`
	AtLaunch bool     `json:"at_launch"`
}

type gapJSON struct {
	regionJSON
	Why string `json:"why"`
}

type screenJSON struct {
	Name       string  `json:"name"`
	Answer     *string `json:"answer"`
	Head       *string `json:"head"`
	Base       *string `json:"base"`
	Difference any     `json:"difference"`
}

type rendersJSON struct {
	Against  *string      `json:"against"`
	Complete bool         `json:"complete"`
	Error    *string      `json:"error"`
	Screens  []screenJSON `json:"screens"`
	Gaps     []gapJSON    `json:"gaps"`
	Variants []regionJSON `json:"variants"`
}

func asJSON(r *region) regionJSON {
	return regionJSON{r.file, r.line, r.column, r.owner, r.code, r.drawnBy, r.atLaunch()}
}

func (r *report) json() []byte {
	out := rendersJSON{Complete: r.complete(), Error: r.problem, Screens: []screenJSON{}, Gaps: []gapJSON{},
		Variants: []regionJSON{}}
	if r.against != "" {
		out.Against = &r.against
	}
	for _, s := range r.screens {
		entry := screenJSON{Name: s.name, Head: s.head(), Base: s.base()}
		if s.answer != "" {
			answer := s.answer
			entry.Answer = &answer
		}
		if d := s.difference; d != nil && d.sizes != nil {
			entry.Difference = struct {
				Sizes [][]int `json:"sizes"`
			}{d.sizes}
		} else if d != nil {
			entry.Difference = struct {
				Pixels int   `json:"pixels"`
				Box    []int `json:"box"`
			}{d.pixels, d.box[:]}
		}
		out.Screens = append(out.Screens, entry)
	}
	for _, gap := range r.gaps() {
		out.Gaps = append(out.Gaps, gapJSON{asJSON(gap), gap.why()})
	}
	if r.coverage != nil {
		for _, region := range r.coverage.regions {
			out.Variants = append(out.Variants, asJSON(region))
		}
	}
	var buffer bytes.Buffer
	encoder := json.NewEncoder(&buffer)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", "  ")
	check(encoder.Encode(out))
	return buffer.Bytes()
}

func capitalize(text string) string {
	if text == "" {
		return text
	}
	return strings.ToUpper(text[:1]) + text[1:]
}

func (r *report) heading() string {
	if r.against != "" {
		return "Renders against `" + r.against + "`"
	}
	return "Renders"
}

func (r *report) answered(answer string) []screen {
	answered := []screen{}
	for _, s := range r.screens {
		if s.answer == answer {
			answered = append(answered, s)
		}
	}
	return answered
}

func (r *report) tally() string {
	if r.against == "" {
		them := "them"
		if len(r.screens) == 1 {
			them = "it"
		}
		return count(len(r.screens), "screen") + ", nothing to compare " + them + " with"
	}
	parts := []string{}
	for _, answer := range answers {
		parts = append(parts, fmt.Sprintf("%d %s", len(r.answered(answer)), answer))
	}
	return strings.Join(parts, " · ")
}

func names(screens []screen) string {
	if len(screens) == 0 {
		return "none"
	}
	quoted := []string{}
	for _, s := range screens {
		quoted = append(quoted, "`"+s.name+"`")
	}
	return strings.Join(quoted, " ")
}

// Why the lists can't be taken as the whole truth, as the lines of a GitHub alert.
func (r *report) warning() []string {
	lines := []string{"[!WARNING]", "**“No change” is incomplete.**"}
	if r.problem != nil {
		lines = append(lines, *r.problem)
	}
	if gaps := r.gaps(); len(gaps) > 0 {
		them := "them"
		if len(gaps) == 1 {
			them = "it"
		}
		lines = append(lines, count(len(gaps), "branch", "branches")+" of view code ran in no picture, "+
			"so no picture here shows "+them+":", "")
		for _, gap := range gaps {
			lines = append(lines, fmt.Sprintf("- `%s` `%s`: %s", gap, strings.ReplaceAll(gap.code, "`", ""), gap.why()))
		}
	}
	return lines
}

func quoted(lines []string) []string {
	out := []string{}
	for _, line := range lines {
		out = append(out, strings.TrimRight("> "+line, blank))
	}
	return out
}

// The lists, short enough for a PR comment: every screen named under its answer.
func (r *report) summary() string {
	lines := []string{"**" + r.heading() + "**: " + r.tally(), ""}
	if r.against != "" {
		for _, answer := range answers {
			lines = append(lines, "- "+capitalize(answer)+": "+names(r.answered(answer)))
		}
		if len(r.answered("no change")) != len(r.screens) {
			lines = append(lines, "", "Look at every changed, new and removed one: a change nobody meant is a regression.")
		}
	} else {
		lines = append(lines, names(r.screens))
	}
	if !r.complete() {
		lines = append(append(lines, ""), quoted(r.warning())...)
	}
	return strings.Join(lines, "\n") + "\n"
}

type shot struct {
	name string
	base bool
}

func shown(picture string, has bool, alt string, path *string) string {
	if has {
		return "![" + alt + "](" + picture + ")"
	}
	return "No room for the picture here: `" + *path + "` in the `renders` workflow artifact."
}

// The report a person reads on the PR: every screen's picture under its answer.
func (r *report) markdown(pictures map[shot]string) string {
	lines := []string{"# " + r.heading(), "", "**" + r.tally() + "**", ""}
	if !r.complete() {
		lines = append(append(lines, quoted(r.warning())...), "")
	}
	for _, answer := range answers {
		answered := r.answered(answer)
		lines = append(lines, fmt.Sprintf("## %s (%d)", capitalize(answer), len(answered)), "")
		if len(answered) == 0 {
			lines = append(lines, "None.", "")
		}
		for _, s := range answered {
			lines = append(lines, "### `"+s.name+"`", "")
			if s.difference != nil {
				lines = append(lines, capitalize(s.difference.String())+".", "")
			}
			before, hasBefore := pictures[shot{s.name, true}]
			after, hasAfter := pictures[shot{s.name, false}]
			switch s.answer {
			case "changed":
				lines = append(lines, "| Before | After |", "| --- | --- |",
					"| "+shown(before, hasBefore, s.name+", before", s.base())+" | "+
						shown(after, hasAfter, s.name+", after", s.head())+" |")
			case "removed":
				lines = append(lines, shown(before, hasBefore, s.name+", as it was", s.base()))
			default:
				lines = append(lines, shown(after, hasAfter, s.name, s.head()))
			}
			lines = append(lines, "")
		}
	}
	return strings.Join(lines, "\n")
}

// report/: report.md and a copy of each picture it shows, under names that differ.
func (r *report) writeReport() {
	folder := filepath.Join(r.directory, "report")
	check(os.RemoveAll(folder))
	check(os.MkdirAll(folder, 0o755))
	pictures := map[shot]string{}
	for _, answer := range answers {
		for _, s := range r.answered(answer) {
			type copy struct {
				base bool
				path string
			}
			wanted := []copy{}
			if s.answer != "no change" && s.base() != nil {
				wanted = append(wanted, copy{true, *s.base()})
			}
			if s.head() != nil {
				wanted = append(wanted, copy{false, *s.head()})
			}
			if len(pictures)+len(wanted) > pictureLimit {
				continue
			}
			for _, w := range wanted {
				name := s.name + ".png"
				if w.base {
					name = s.name + ".before.png"
				}
				pictures[shot{s.name, w.base}] = name
				data, err := os.ReadFile(filepath.Join(r.directory, w.path))
				check(err)
				check(os.WriteFile(filepath.Join(folder, name), data, 0o644))
			}
		}
	}
	check(os.WriteFile(filepath.Join(folder, "report.md"), []byte(r.markdown(pictures)), 0o644))
}

func (r *report) write() {
	check(os.WriteFile(filepath.Join(r.directory, "renders.json"), r.json(), 0o644))
	check(os.WriteFile(filepath.Join(r.directory, "summary.md"), []byte(r.summary()), 0o644))
	if r.coverage != nil {
		check(os.WriteFile(filepath.Join(r.directory, "variants.md"), []byte(variantsMarkdown(r.coverage)), 0o644))
	}
	if r.against != "" {
		r.writeReport()
	}
}

// What a failing run prints: each gap as `file:line: code`, and with `annotations`, in the form GitHub Actions turns
// into a note on that line of the PR's diff.
func (r *report) complaints(annotations bool) []string {
	lines := []string{}
	if r.problem != nil {
		lines = append(lines, *r.problem)
	}
	for _, gap := range r.gaps() {
		lines = append(lines, fmt.Sprintf("%s: `%s` %s", gap, gap.code, gap.why()))
		if annotations {
			lines = append(lines, fmt.Sprintf("::error file=%s,line=%d,title=No picture draws this::%s. "+
				"Add a step to the tour in Fragments/Snapshot.swift that reaches it, and a picture of it.",
				gap.file, gap.line, gap.why()))
		}
	}
	return lines
}

func check(err error) {
	if err != nil {
		fatal(err.Error())
	}
}

func fatal(message string) {
	fmt.Fprintln(os.Stderr, message)
	os.Exit(2)
}

func main() {
	directory, against, root := "", "", ""
	for at := 1; at < len(os.Args); at++ {
		switch {
		case os.Args[at] == "--against" && at+1 < len(os.Args):
			at++
			against = os.Args[at]
		case os.Args[at] == "--root" && at+1 < len(os.Args):
			at++
			root = os.Args[at]
		case directory == "":
			directory = os.Args[at]
		}
	}
	if directory == "" {
		fatal("usage: report DIRECTORY [--against REF] [--root CHECKOUT]")
	}
	if root == "" {
		root, _ = os.Getwd()
	}
	r := newReport(directory, root, against)
	r.write()
	fmt.Print(r.summary())
	if !r.complete() {
		_, annotations := os.LookupEnv("GITHUB_ACTIONS")
		for _, line := range r.complaints(annotations) {
			fmt.Fprintln(os.Stderr, line)
		}
		os.Exit(1)
	}
}
