// Fallback selection per grapheme cluster. Self-contained: the faces are
// synthetic (a cmap and nothing else), so no font files are needed.
package runa_test

import "core:strings"
import "core:testing"

import runa "../../"
import parse "../../parse"

// A face that covers space plus exactly `runes` (ascending, all above U+0020).
// The space matters: without one Runa drops default-ignorables altogether.
@(private="file")
face :: proc(runes: []rune, color := false) -> runa.Font {
	groups := make([]parse.Cmap_Group, len(runes) + 1, context.temp_allocator)
	groups[0] = {start_char = ' ', end_char = ' ', start_glyph = 1}
	for r, i in runes {
		groups[i + 1] = {start_char = u32(r), end_char = u32(r), start_glyph = u32(i + 2)}
	}
	return {
		units_per_em = 1000,
		num_glyphs   = u16(len(runes) + 2),
		_cmap        = {format = .Format_12, groups = groups},
		_has_colr    = color,
	}
}

// Every glyph of `text` must come from `want`, none of them .notdef.
@(private="file")
expect_one_face :: proc(t: ^testing.T, name, text: string, stack: []^runa.Font, want: ^runa.Font, loc := #caller_location) {
	lines, err := runa.layout_paragraph(text, {fonts = runa.Font_Stack(stack), size = 16}, allocator = context.temp_allocator)
	testing.expect_value(t, err, runa.Error.None)
	got := make([dynamic]int, context.temp_allocator)    // stack index per glyph
	gids := make([dynamic]int, context.temp_allocator)
	ok := true
	for line in lines {
		for g in line.glyphs {
			for f, i in stack { if f == g.font { append(&got, i) } }
			append(&gids, int(g.glyph_id))
			ok &&= g.font == want && g.glyph_id != 0
		}
	}
	testing.expectf(t, ok && len(gids) > 0, "%s %q: face per glyph %v, glyph ids %v", name, text, got, gids, loc = loc)
}

@(test)
test_cluster_latin_combining_accent :: proc(t: ^testing.T) {
	primary  := face({'e'})
	fallback := face({'e', 0x0301})
	expect_one_face(t, "e + acute", "e\u0301", {&primary, &fallback}, &fallback)
}

@(test)
test_cluster_arabic_mark :: proc(t: ^testing.T) {
	primary  := face({0x0628})         // beh, no U+06E1
	fallback := face({0x0628, 0x06E1}) // both
	expect_one_face(t, "beh + mark", "\u0628\u06E1", {&primary, &fallback}, &fallback)
}

@(test)
test_cluster_devanagari_vowel_sign :: proc(t: ^testing.T) {
	primary  := face({0x0915})         // ka
	fallback := face({0x0915, 0x093E}) // ka, vowel sign aa
	expect_one_face(t, "ka + aa", "\u0915\u093E", {&primary, &fallback}, &fallback)
}

// The text face maps ZWJ (most Latin fonts do) and nothing Devanagari.
// ka virama ZWJ ssa asks for the half form of ka.
@(test)
test_cluster_devanagari_zwj_covered_by_text_face :: proc(t: ^testing.T) {
	latin := face({'a', 0x200D})
	deva  := face({0x0915, 0x0937, 0x094D, 0x200D})
	expect_one_face(t, "ka virama ZWJ ssa", "\u0915\u094D\u200D\u0937", {&latin, &deva}, &deva)
}

// Same thing in Arabic: ZWJ asks for the initial form of a lone beh.
@(test)
test_cluster_arabic_zwj_covered_by_text_face :: proc(t: ^testing.T) {
	latin  := face({'a', 0x200D})
	arabic := face({0x0628, 0x200D})
	expect_one_face(t, "beh ZWJ", "\u0628\u200D", {&latin, &arabic}, &arabic)
}

@(test)
test_cluster_emoji_first_color_face_has_only_the_base :: proc(t: ^testing.T) {
	old  := face({0x1F469}, color = true)                    // woman
	full := face({0x200D, 0x1F469, 0x1F4BB}, color = true)   // woman, laptop
	expect_one_face(t, "woman technologist", "\U0001F469\u200D\U0001F4BB", {&old, &full}, &full)
}

@(test)
test_cluster_emoji_modifier_first_color_face_has_only_the_base :: proc(t: ^testing.T) {
	old  := face({0x1F44D}, color = true)
	full := face({0x1F3FD, 0x1F44D}, color = true)
	expect_one_face(t, "thumbs up, skin tone", "\U0001F44D\U0001F3FD", {&old, &full}, &full)
}

@(test)
test_cluster_adjacent_arabic_stays_in_one_face :: proc(t: ^testing.T) {
	latin  := face({'a'})
	arabic := face({0x0627, 0x0633, 0x0644, 0x0645})
	expect_one_face(t, "salaam", "\u0633\u0644\u0627\u0645", {&latin, &arabic}, &arabic)
}

@(test)
test_cluster_fallback_keeps_utf8_offsets :: proc(t: ^testing.T) {
	latin := face({'a'})
	cjk   := face({0x65E5, 0x672C})
	lines, err := runa.layout_paragraph("a\u65E5\u672Ca", {fonts = {&latin, &cjk}, size = 16}, allocator = context.temp_allocator)
	testing.expect_value(t, err, runa.Error.None)
	got := make([dynamic]u32, context.temp_allocator)
	for line in lines { for g in line.glyphs { append(&got, g.cluster) } }
	testing.expectf(t, len(got) == 4 && got[0] == 0 && got[1] == 1 && got[2] == 4 && got[3] == 7,
		"clusters %v, want [0, 1, 4, 7]", got)
}

@(test)
test_cluster_uncovered_keeps_per_codepoint_fallback :: proc(t: ^testing.T) {
	mark := face({0x0301})
	base := face({'e'})
	for text in ([]string{"e\u0301", "e\u0302"}) {
		// Acute is only in the first face, circumflex is absent everywhere.
		lines, err := runa.layout_paragraph(text, {fonts = {&mark, &base}, size = 16}, allocator = context.temp_allocator)
		testing.expect_value(t, err, runa.Error.None)
		testing.expect(t, len(lines) == 1 && len(lines[0].glyphs) == 2)
		if len(lines) != 1 || len(lines[0].glyphs) != 2 { continue }
		g := lines[0].glyphs
		testing.expect(t, g[0].font == &base && g[0].glyph_id != 0)
		testing.expect(t, g[1].font == &mark && (g[1].glyph_id != 0) == (text == "e\u0301"))
	}
}

@(test)
test_cluster_joiner_needs_no_cmap_entry :: proc(t: ^testing.T) {
	latin := face({'a', 0x200D})
	arabic := face({0x0628})
	expect_one_face(t, "unmapped ZWJ", "\u0628\u200D", {&latin, &arabic}, &arabic)
}

@(test)
test_cluster_text_keycap_keeps_base :: proc(t: ^testing.T) {
	for prefix in ([]string{"1", "#", "*"}) {
		base := rune(prefix[0])
		text := face({base})
		emoji := face({base, 0x20E3}, color = true)
		for stack in ([]runa.Font_Stack{{&text, &emoji}, {&emoji, &text}}) {
			for suffix in ([]string{"\u20E3", "\uFE0E\u20E3", "\uFE0F\u20E3"}) {
				key := strings.concatenate({prefix, suffix}, context.temp_allocator)
				lines, err := runa.layout_paragraph(key, {fonts = stack, size = 16}, allocator = context.temp_allocator)
				testing.expect_value(t, err, runa.Error.None)
				want := &emoji if suffix == "\uFE0F\u20E3" else &text
				testing.expectf(t, len(lines) == 1 && len(lines[0].glyphs) > 0 &&
					lines[0].glyphs[0].font == want && lines[0].glyphs[0].glyph_id != 0,
					"wrong keycap base for %q", key)
			}
		}
		// No text face covers the base. Keep per-codepoint fallback.
		other := face({'a'})
		mark := face({0x20E3})
		key := strings.concatenate({prefix, "\u20E3"}, context.temp_allocator)
		lines, err := runa.layout_paragraph(key, {fonts = {&other, &mark, &emoji}, size = 16}, allocator = context.temp_allocator)
		testing.expect_value(t, err, runa.Error.None)
		testing.expect(t, len(lines) == 1 && len(lines[0].glyphs) == 2 &&
			lines[0].glyphs[0].font == &emoji && lines[0].glyphs[1].font == &mark)
	}
}

// A colour text face keeps the clusters it covers.
@(test)
test_cluster_colour_text_face_keeps_its_clusters :: proc(t: ^testing.T) {
	colour := face({'e', 0x0301}, color = true)
	plain  := face({'e', 0x0301})
	expect_one_face(t, "e + acute", "e\u0301", {&colour, &plain}, &colour)
}

// Digit + skin tone is one cluster; the digit must not go to the colour face.
@(test)
test_cluster_digit_with_modifier_keeps_text_base :: proc(t: ^testing.T) {
	text  := face({'3'})
	emoji := face({'3', 0x1F3FE}, color = true)
	lines, err := runa.layout_paragraph("3\U0001F3FE", {fonts = {&text, &emoji}, size = 16}, allocator = context.temp_allocator)
	testing.expect_value(t, err, runa.Error.None)
	testing.expect(t, len(lines) == 1 && len(lines[0].glyphs) == 2 &&
		lines[0].glyphs[0].font == &text && lines[0].glyphs[1].font == &emoji)
}

// No colour face has the accent: the emoji keeps its colour anyway.
@(test)
test_cluster_emoji_with_a_mark_keeps_its_colour :: proc(t: ^testing.T) {
	text  := face({0x0301, 0x2764})
	emoji := face({0x2764, 0x1F525}, color = true)
	for s in ([]string{"\u2764\uFE0F\u0301", "\u2764\uFE0F\u200D\U0001F525\u0301"}) {
		lines, err := runa.layout_paragraph(s, {fonts = {&text, &emoji}, size = 16}, allocator = context.temp_allocator)
		testing.expect_value(t, err, runa.Error.None)
		if len(lines) != 1 || len(lines[0].glyphs) < 2 { testing.fail(t); continue }
		g := lines[0].glyphs
		last := g[len(g) - 1]
		testing.expectf(t, g[0].font == &emoji && g[0].glyph_id != 0, "%q: emoji not in the colour face", s)
		testing.expectf(t, last.font == &text && last.glyph_id != 0, "%q: accent missing", s)
	}
}

@(test)
test_cluster_malformed_utf8_keeps_next_base :: proc(t: ^testing.T) {
	// The bad lead byte must not consume the next character when segmenting.
	bad := face({'a', 0xFFFD})
	latin := face({'a', 0x0301})
	lines, err := runa.layout_paragraph("\xC2a\u0301", {fonts = {&bad, &latin}, size = 16}, allocator = context.temp_allocator)
	testing.expect_value(t, err, runa.Error.None)
	testing.expect(t, len(lines) == 1 && len(lines[0].glyphs) >= 2 &&
		lines[0].glyphs[1].font == &latin && lines[0].glyphs[1].cluster == 1)
}
