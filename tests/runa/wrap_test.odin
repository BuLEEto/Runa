/*
Greedy wrapping in `layout_paragraph` (`max_width > 0`).

Two rules, swept over many widths rather than pinned to a few:

  1. Spaces hang. A space never pushes a word that fits onto the next line,
     no line starts with a space after a soft wrap, a soft-wrapped line's
     trailing spaces take no room (advance 0, glyph and cluster kept), and
     `Line.width` is always the sum of the advances.
  2. A word wider than the line is cut on a grapheme cluster boundary, never
     inside a character or between glyphs that share a cluster.
*/
package runa_test

import "core:slice"
import "core:testing"

import runa    "../../"
import itemize "../../itemize"

@(private="file")
WRAP_INTER :: "tests/fonts/InterVariable.ttf"
@(private="file")
WRAP_DEVA  :: "tests/fonts/NotoSansDevanagari.ttf"

@(private="file")
lines_free :: proc(lines: []runa.Line) {
	for &l in lines { runa.line_destroy(&l) }
	delete(lines)
}

@(private="file")
advances :: proc(l: runa.Line) -> (w: f32) {
	for g in l.glyphs { w += g.x_advance }
	return
}

@(private="file")
is_space_glyph :: proc(text: string, g: runa.Paragraph_Glyph) -> bool {
	return int(g.cluster) < len(text) && text[g.cluster] == ' '
}

// clusters_of collects every glyph cluster over all lines, sorted.
@(private="file")
clusters_of :: proc(lines: []runa.Line) -> []u32 {
	out := make([dynamic]u32, context.temp_allocator)
	for l in lines { for g in l.glyphs { append(&out, g.cluster) } }
	slice.sort(out[:])
	return out[:]
}

@(test)
test_wrap_spaces_hang :: proc(t: ^testing.T) {
	bytes, ok := load_font_bytes(WRAP_INTER)
	if !ok { return }
	defer delete(bytes)
	font, _ := runa.font_load(bytes)
	defer runa.font_destroy(&font)
	stack := runa.Font_Stack{&font}
	space_w, _ := runa.measure_text(" ", runa.Paragraph_Opts{fonts = stack, size = 16})

	texts := []string{
		"alpha beta gamma",
		"alpha  beta gamma   delta",
		"The quick brown fox jumps over the lazy dog",
		"a bb ccc dddd eeeee ffffff ggggggg",
	}
	for text in texts {
		flat, _ := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16})
		defer lines_free(flat)
		full := advances(flat[0])
		all_clusters := clusters_of(flat)

		// Longest word: nothing narrower can hold every word whole.
		longest: f32 = 0
		{
			w: f32 = 0
			for g in flat[0].glyphs {
				if is_space_glyph(text, g) { w = 0 } else { w += g.x_advance }
				longest = max(longest, w)
			}
		}

		for max_w := longest + 0.25; max_w <= full + 2; max_w += 0.5 {
			lines, err := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16, max_width = max_w})
			testing.expect_value(t, err, runa.Error.None)
			defer lines_free(lines)

			testing.expectf(t, slice.equal(clusters_of(lines), all_clusters), "%q @%.2f: wrapping changed the set of glyph clusters", text, max_w)
			for l, i in lines {
				last := i == len(lines) - 1
				if !testing.expectf(t, len(l.glyphs) > 0, "%q @%.2f: line %d is empty", text, max_w, i) { continue }
				testing.expectf(t, abs(l.width - advances(l)) < 0.01, "%q @%.2f: line %d width %.2f is not the sum of its advances %.2f", text, max_w, i, l.width, advances(l))
				testing.expectf(t, l.width <= max_w + 0.01, "%q @%.2f: line %d is %.2f wide", text, max_w, i, l.width)
				if i > 0 {
					testing.expectf(t, !is_space_glyph(text, l.glyphs[0]), "%q @%.2f: line %d starts with a space", text, max_w, i)
				}
				if last { continue }
				// Soft wrap: trailing spaces are present but take no room.
				trailing := 0
				for k := len(l.glyphs) - 1; k >= 0 && is_space_glyph(text, l.glyphs[k]); k -= 1 {
					testing.expectf(t, l.glyphs[k].x_advance == 0, "%q @%.2f: line %d trailing space has advance %.2f", text, max_w, i, l.glyphs[k].x_advance)
					trailing += 1
				}
				testing.expectf(t, trailing > 0, "%q @%.2f: line %d lost its trailing space glyph", text, max_w, i)
				// Greedy: the next line's first word would not have fitted here.
				next_word: f32 = 0
				for g in lines[i + 1].glyphs {
					if is_space_glyph(text, g) { break }
					next_word += g.x_advance
				}
				testing.expectf(t, l.width + f32(trailing) * space_w + next_word > max_w - 0.01,
					"%q @%.2f: line %d (%.2f) broke early; the next word (%.2f) fits", text, max_w, i, l.width, next_word)
			}
		}
	}
}

@(test)
test_wrap_word_that_just_fits_is_not_split :: proc(t: ^testing.T) {
	// "alpha beta" is exactly as wide as the line: the space after "beta"
	// must not push "beta" down, and must not open a line of its own.
	bytes, ok := load_font_bytes(WRAP_INTER)
	if !ok { return }
	defer delete(bytes)
	font, _ := runa.font_load(bytes)
	defer runa.font_destroy(&font)
	stack := runa.Font_Stack{&font}
	text := "alpha beta gamma"
	two, _ := runa.measure_text("alpha beta", runa.Paragraph_Opts{fonts = stack, size = 16})

	lines, err := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16, max_width = two + 0.5})
	testing.expect_value(t, err, runa.Error.None)
	defer lines_free(lines)
	if !testing.expect_value(t, len(lines), 2) { return }
	testing.expectf(t, abs(lines[0].width - two) < 0.01, "first line is %.2f wide, want %.2f (\"alpha beta\")", lines[0].width, two)
	testing.expect_value(t, int(lines[1].glyphs[0].cluster), len("alpha beta "))
}

@(test)
test_wrap_last_line_keeps_trailing_space :: proc(t: ^testing.T) {
	// Carets are measured with a trailing space on the last line, so it keeps
	// its width there; only a space that does not fit takes no room, and it
	// never opens a new line.
	bytes, ok := load_font_bytes(WRAP_INTER)
	if !ok { return }
	defer delete(bytes)
	font, _ := runa.font_load(bytes)
	defer runa.font_destroy(&font)
	stack := runa.Font_Stack{&font}
	with, _    := runa.measure_text("abc ", runa.Paragraph_Opts{fonts = stack, size = 16})
	without, _ := runa.measure_text("abc",  runa.Paragraph_Opts{fonts = stack, size = 16})

	roomy, _ := runa.layout_paragraph("abc ", runa.Paragraph_Opts{fonts = stack, size = 16, max_width = with + 10})
	defer lines_free(roomy)
	testing.expect_value(t, len(roomy), 1)
	testing.expectf(t, abs(roomy[0].width - with) < 0.01, "last line %.2f, want %.2f with its space", roomy[0].width, with)

	tight, _ := runa.layout_paragraph("abc ", runa.Paragraph_Opts{fonts = stack, size = 16, max_width = without + 0.1})
	defer lines_free(tight)
	testing.expect_value(t, len(tight), 1)
	testing.expectf(t, abs(tight[0].width - without) < 0.01, "a space that does not fit takes room: %.2f, want %.2f", tight[0].width, without)
	testing.expect_value(t, len(tight[0].glyphs), 4) // the space glyph is still there

	// A hard break ends a line the same way as the end of the text.
	hard, _ := runa.layout_paragraph("abc \ndef", runa.Paragraph_Opts{fonts = stack, size = 16, max_width = with + 10})
	defer lines_free(hard)
	if testing.expect(t, len(hard) >= 2, "the newline starts a second line") {
		space_adv: f32 = -1
		for g in hard[0].glyphs { if int(g.cluster) == 3 { space_adv = g.x_advance } }
		testing.expectf(t, space_adv > 0, "the space before a hard break keeps its width (got %.2f)", space_adv)
	}
}

@(private="file")
expect_forced_cuts_on_graphemes :: proc(t: ^testing.T, font_path, text: string, lo, hi: f32) {
	bytes, ok := load_font_bytes(font_path)
	if !ok { return }
	defer delete(bytes)
	font, _ := runa.font_load(bytes)
	defer runa.font_destroy(&font)
	stack := runa.Font_Stack{&font}

	starts := make(map[int]bool, context.temp_allocator)
	it := itemize.grapheme_iter_make(text)
	for {
		a, _, more := itemize.grapheme_iter_next(&it)
		if !more { break }
		starts[a] = true
	}
	flat, _ := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16})
	defer lines_free(flat)
	all_clusters := clusters_of(flat)

	for max_w := lo; max_w <= hi; max_w += 1 {
		lines, err := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16, max_width = max_w})
		testing.expect_value(t, err, runa.Error.None)
		defer lines_free(lines)
		testing.expectf(t, slice.equal(clusters_of(lines), all_clusters), "%q @%.0f: wrapping changed the set of glyph clusters", text, max_w)
		for l, i in lines {
			if !testing.expectf(t, len(l.glyphs) > 0, "%q @%.0f: line %d is empty", text, max_w, i) { continue }
			first := int(l.glyphs[0].cluster)
			testing.expectf(t, starts[first], "%q @%.0f: line %d starts inside a character (byte %d)", text, max_w, i, first)
			if i > 0 {
				prev := lines[i - 1].glyphs
				testing.expectf(t, prev[len(prev) - 1].cluster != l.glyphs[0].cluster, "%q @%.0f: lines %d and %d share cluster %d", text, max_w, i - 1, i, first)
			}
		}
	}
}

@(test)
test_wrap_forced_cut_on_grapheme_boundary :: proc(t: ^testing.T) {
	// Letter + two combining marks: the marks must never start a line.
	expect_forced_cuts_on_graphemes(t, WRAP_INTER, "x\u0323\u0301x\u0323\u0301x\u0323\u0301x\u0323\u0301x\u0323\u0301", 1, 60)
	// An unbreakable Latin word: every cut still on a character.
	expect_forced_cuts_on_graphemes(t, WRAP_INTER, "Pneumonoultramicroscopicsilicovolcanoconiosis", 1, 120)
}

@(test)
test_wrap_forced_cut_on_grapheme_boundary_devanagari :: proc(t: ^testing.T) {
	// "स्ते" is one character: a cut between स् and ते split it.
	expect_forced_cuts_on_graphemes(t, WRAP_DEVA, "नमस्तेनमस्तेनमस्ते", 1, 90)
	expect_forced_cuts_on_graphemes(t, WRAP_DEVA, "प्रार्थनाप्रार्थना", 1, 90)
}

@(test)
test_wrap_spaces_hang_right_to_left :: proc(t: ^testing.T) {
	// On an RTL line the trailing space is the LEFTMOST glyph after the
	// visual reorder, so it is found by cluster, not by position.
	Case :: struct { font, text: string }
	cases := []Case{
		{"tests/fonts/NotoSansHebrew-Regular.ttf", "שלום עולם זהו טקסט ארוך למדי בעברית"},
		{"tests/fonts/NotoSansArabic-Regular.ttf", "مرحبا بالعالم هذا نص طويل باللغة العربية"},
	}
	for cs in cases {
		bytes, ok := load_font_bytes(cs.font)
		if !ok { continue } // font not installed
		defer delete(bytes)
		font, _ := runa.font_load(bytes)
		defer runa.font_destroy(&font)
		stack := runa.Font_Stack{&font}
		flat, _ := runa.layout_paragraph(cs.text, runa.Paragraph_Opts{fonts = stack, size = 16})
		defer lines_free(flat)
		full := advances(flat[0])
		all_clusters := clusters_of(flat)

		for max_w := f32(60); max_w <= full + 2; max_w += 1.5 {
			lines, err := runa.layout_paragraph(cs.text, runa.Paragraph_Opts{fonts = stack, size = 16, max_width = max_w})
			testing.expect_value(t, err, runa.Error.None)
			defer lines_free(lines)
			testing.expectf(t, slice.equal(clusters_of(lines), all_clusters), "%q @%.1f: wrapping changed the set of glyph clusters", cs.text, max_w)
			for l, i in lines {
				testing.expectf(t, abs(l.width - advances(l)) < 0.01, "%q @%.1f: line %d width is not the sum of its advances", cs.text, max_w, i)
				testing.expectf(t, l.width <= max_w + 0.01, "%q @%.1f: line %d is %.2f wide", cs.text, max_w, i, l.width)
				if i == len(lines) - 1 { continue }
				// The space with the highest cluster on the line is the one at
				// its logical end: it must be there, and take no room.
				end_space := -1
				for g, k in l.glyphs {
					if is_space_glyph(cs.text, g) && (end_space < 0 || g.cluster > l.glyphs[end_space].cluster) { end_space = k }
				}
				highest: u32 = 0
				for g in l.glyphs { highest = max(highest, g.cluster) }
				if !testing.expectf(t, end_space >= 0 && l.glyphs[end_space].cluster == highest, "%q @%.1f: line %d does not end (logically) with a space", cs.text, max_w, i) { continue }
				testing.expectf(t, l.glyphs[end_space].x_advance == 0, "%q @%.1f: line %d trailing space has advance %.2f", cs.text, max_w, i, l.glyphs[end_space].x_advance)
			}
		}
	}
}

@(test)
test_wrap_long_word_after_a_short_one_is_still_cut :: proc(t: ^testing.T) {
	// A soft wrap carries the start of a long word down to the next line. If
	// that start plus the next glyph is still too wide, it needs a forced cut
	// too: one check per glyph used to leave such a line over the width.
	bytes, ok := load_font_bytes(WRAP_INTER)
	if !ok { return }
	defer delete(bytes)
	font, _ := runa.font_load(bytes)
	defer runa.font_destroy(&font)
	stack := runa.Font_Stack{&font}
	text := "ab Pneumonoultramicroscopic cd WWWWWWWWWWWW e"
	for max_w := f32(12); max_w <= 120; max_w += 1 {
		lines, err := runa.layout_paragraph(text, runa.Paragraph_Opts{fonts = stack, size = 16, max_width = max_w})
		testing.expect_value(t, err, runa.Error.None)
		defer lines_free(lines)
		for l, i in lines {
			if l.width <= max_w + 0.01 { continue }
			// Over the width is only right for a single glyph too wide to fit.
			drawn := 0
			for g in l.glyphs { if !is_space_glyph(text, g) { drawn += 1 } }
			testing.expectf(t, drawn <= 1, "@%.0f: line %d is %.2f wide with %d letters; it could have been cut", max_w, i, l.width, drawn)
		}
	}
}
