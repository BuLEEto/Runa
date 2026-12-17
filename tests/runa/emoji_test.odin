// Emoji + variation-selector layout. VS16 (U+FE0F) is a default-ignorable
// that no text font covers; it routes to the emoji fallback font, which
// ships no space glyph, so the old zero-advance-space substitution turned
// it into .notdef — an emoji followed by a visible box (rikkiti req 152).
package runa_test

import "core:testing"
import "core:strings"
import runa "../../"

@(private="file")
INTER   :: "tests/fonts/InterVariable.ttf"
@(private="file")
TWEMOJI :: "tests/fonts/Twemoji-Mozilla.ttf"

// layout_paragraph over a {text, emoji} stack must never emit .notdef for a
// default-ignorable, and the selector must add no width.
@(test)
test_emoji_variation_selector_no_notdef_box :: proc(t: ^testing.T) {
	ib, ok := load_font_bytes(INTER)
	if !ok { return }
	defer delete(ib)
	inter, _ := runa.font_load(ib)
	defer runa.font_destroy(&inter)

	tb, tok := load_font_bytes(TWEMOJI)
	if !tok { return }
	defer delete(tb)
	twem, _ := runa.font_load(tb)
	defer runa.font_destroy(&twem)

	stack := runa.Font_Stack{&inter, &twem}

	for pair in ([]string{"❤️", "✌️", "❄️", "✈️"}) {
		base := pair[:len(pair)-3] // strip the 3-byte U+FE0F

		opts := runa.Paragraph_Opts{fonts = stack, size = 28}
		lines, err := runa.layout_paragraph(pair, opts)
		testing.expect_value(t, err, runa.Error.None)
		defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }

		// base + VS16 is an emoji cluster, so it is drawn by the emoji font;
		// measure the bare base in that font too (a bare ❤ in the full stack
		// is Inter's text heart, a different glyph and width).
		w_pair, _ := runa.measure_text(pair, opts)
		w_base, _ := runa.measure_text(base, runa.Paragraph_Opts{fonts = runa.Font_Stack{&twem}, size = 28})

		prev := -1
		for line in lines {
			for g in line.glyphs {
				testing.expectf(t, g.glyph_id != 0, "%q: no glyph may be .notdef", pair)
				c := int(g.cluster)
				testing.expectf(t, c >= prev, "%q: clusters non-decreasing", pair)
				testing.expectf(t, c >= 0 && c < len(pair), "%q: cluster names a real byte", pair)
				prev = c
			}
		}

		// The selector paints nothing and costs no width: base+VS16 measures
		// exactly as the base alone.
		testing.expectf(t, abs(w_pair - w_base) < 0.01,
			"%q width %.2f should equal base %.2f (VS16 adds no width)", pair, w_pair, w_base)
	}
}

// ---------------------------------------------------------------------
// Font choice per emoji cluster (UTS #51). A cluster that asks for emoji
// presentation goes whole to the colour font, even when the text font
// covers one of its codepoints; everything else keeps the text font.
// ---------------------------------------------------------------------

@(private="file")
Emoji_Fonts :: struct {
	ib, tb:      []u8,
	inter, twem: runa.Font,
}

@(private="file")
emoji_fonts_load :: proc(text_font: string) -> (f: ^Emoji_Fonts, ok: bool) {
	f = new(Emoji_Fonts)
	f.ib, ok = load_font_bytes(text_font)
	if !ok { free(f); return nil, false }
	f.tb, ok = load_font_bytes(TWEMOJI)
	if !ok { delete(f.ib); free(f); return nil, false }
	f.inter, _ = runa.font_load(f.ib)
	f.twem, _  = runa.font_load(f.tb)
	return f, true
}

@(private="file")
emoji_fonts_destroy :: proc(f: ^Emoji_Fonts) {
	runa.font_destroy(&f.inter)
	runa.font_destroy(&f.twem)
	delete(f.ib)
	delete(f.tb)
	free(f)
}

@(private="file")
EMOJI_CLUSTERS := []string{
	"\u2764\uFE0F",                                   // ❤️  text font has the heart
	"\u2764\uFE0F\u200D\U0001F525",                   // ❤️‍🔥 heart on fire
	"\U0001F468\u200D\u2764\uFE0F\u200D\U0001F468",   // 👨‍❤️‍👨
	"1\uFE0F\u20E3",                                  // 1️⃣  keycap
	"#\uFE0F\u20E3",                                  // #️⃣
	"\u2B1C",                                         // ⬜  Emoji_Presentation, no selector
	"\u26A1",                                         // ⚡
	"\U0001F600",                                     // 😀
	"\u261D\U0001F3FD",                               // ☝🏽 skin tone
	"\U0001F3C3\u200D\u2642\uFE0F",                   // 🏃‍♂️
	"\U0001F469\u200D\u2695\uFE0F",                   // 👩‍⚕️
	"\U0001F3F3\uFE0F\u200D\U0001F308",               // 🏳️‍🌈
	"\U0001F1EC\U0001F1E7",                           // 🇬🇧 regional-indicator pair
}

@(private="file")
TEXT_STAYS := []string{
	"\u2764",        // ❤ bare: text presentation by default
	"\u2764\uFE0E",  // ❤ + text selector
	"\u00A9", "\u2122", "\u2194", "\u25B6", "\u2600", // © ™ ↔ ▶ ☀
	"1", "#", "7 * 3", "plain text, no emoji",
}

@(private="file")
expect_emoji_stack :: proc(t: ^testing.T, text_font: string) {
	f, ok := emoji_fonts_load(text_font)
	if !ok { return }
	defer emoji_fonts_destroy(f)
	stack := runa.Font_Stack{&f.inter, &f.twem}
	opts := runa.Paragraph_Opts{fonts = stack, size = 16}

	for text in EMOJI_CLUSTERS {
		lines, err := runa.layout_paragraph(text, opts)
		testing.expect_value(t, err, runa.Error.None)
		defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }
		drawn := 0
		for line in lines {
			for g in line.glyphs {
				testing.expectf(t, g.font == &f.twem, "%s: %q has a glyph from the text font", text_font, text)
				testing.expectf(t, g.glyph_id != 0, "%s: %q has a .notdef glyph", text_font, text)
				testing.expectf(t, g.cluster == 0, "%s: %q glyph cluster %d, want 0", text_font, text, g.cluster)
				if g.x_advance > 0 { drawn += 1 }
			}
		}
		testing.expectf(t, drawn == 1, "%s: %q drew %d glyphs with width, want one", text_font, text, drawn)
	}

	for text in TEXT_STAYS {
		// Only meaningful when the text font has the character; otherwise it
		// falls back per codepoint, as it always did.
		first: rune
		for r in text { first = r; break }
		if runa.font_lookup_glyph(&f.inter, first) == 0 { continue }
		lines, err := runa.layout_paragraph(text, opts)
		testing.expect_value(t, err, runa.Error.None)
		defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }
		for line in lines {
			for g in line.glyphs {
				testing.expectf(t, g.font == &f.inter, "%s: %q moved to the emoji font", text_font, text)
			}
		}
	}
}

@(test)
test_emoji_cluster_goes_whole_to_colour_font :: proc(t: ^testing.T) {
	expect_emoji_stack(t, INTER)
}

@(test)
test_emoji_cluster_goes_whole_to_colour_font_mono :: proc(t: ^testing.T) {
	expect_emoji_stack(t, "tests/fonts/JetBrainsMono-Regular.ttf")
}

@(test)
test_emoji_without_colour_font_is_unchanged :: proc(t: ^testing.T) {
	// No colour font in the stack: the choice stays per codepoint, so the
	// text font keeps its own heart.
	ib, ok := load_font_bytes(INTER)
	if !ok { return }
	defer delete(ib)
	inter, _ := runa.font_load(ib)
	defer runa.font_destroy(&inter)
	opts := runa.Paragraph_Opts{fonts = runa.Font_Stack{&inter}, size = 16}
	heart := runa.font_lookup_glyph(&inter, 0x2764)
	lines, err := runa.layout_paragraph("\u2764\uFE0F", opts)
	testing.expect_value(t, err, runa.Error.None)
	defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }
	found := false
	for line in lines { for g in line.glyphs { if g.glyph_id == heart { found = true } } }
	testing.expect(t, found, "the text font's heart is still used when there is no colour font")
}

@(test)
test_emoji_measure_agrees_with_layout :: proc(t: ^testing.T) {
	// measure_text, measure_text_cached and layout_paragraph split runs the
	// same way, so their widths are the same.
	f, ok := emoji_fonts_load(INTER)
	if !ok { return }
	defer emoji_fonts_destroy(f)
	opts := runa.Paragraph_Opts{fonts = runa.Font_Stack{&f.inter, &f.twem}, size = 16}
	cache := runa.cache_make()
	defer runa.cache_destroy(&cache)

	texts := make([dynamic]string, context.temp_allocator)
	for s in EMOJI_CLUSTERS { append(&texts, s) }
	for s in TEXT_STAYS     { append(&texts, s) }
	append(&texts, "I \u2764\uFE0F runa 1\uFE0F\u20E3 ok \u2764 \U0001F1EC\U0001F1E7!")
	for text in texts {
		lines, err := runa.layout_paragraph(text, opts)
		testing.expect_value(t, err, runa.Error.None)
		defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }
		laid: f32
		for line in lines { for g in line.glyphs { laid += g.x_advance } }
		w, _  := runa.measure_text(text, opts)
		wc, _ := runa.measure_text_cached(text, opts, &cache)
		testing.expectf(t, abs(w - laid) < 0.01,  "%q: measure_text %.2f, layout %.2f", text, w, laid)
		testing.expectf(t, abs(wc - laid) < 0.01, "%q: measure_text_cached %.2f, layout %.2f", text, wc, laid)
	}
}

@(test)
test_measure_agrees_with_layout_complex_scripts :: proc(t: ^testing.T) {
	// measure_text used to shape without splitting by script, so Arabic was
	// measured unjoined and Devanagari without its features: a width the
	// layout never produced. All three now shape the same runs.
	Case :: struct { font, text: string }
	cases := []Case{
		{"tests/fonts/NotoSansArabic-Regular.ttf", "مرحبا بالعالم"},
		{"tests/fonts/NotoSansDevanagari.ttf",     "नमस्ते दुनिया कि कि हिन्दी"},
		{"tests/fonts/NotoSansHebrew-Regular.ttf", "שלום עולם abc 123"},
	}
	ib, ok := load_font_bytes(INTER)
	if !ok { return }
	defer delete(ib)
	inter, _ := runa.font_load(ib)
	defer runa.font_destroy(&inter)
	for cs in cases {
		fb, fok := load_font_bytes(cs.font)
		if !fok { continue } // font not installed
		defer delete(fb)
		f, _ := runa.font_load(fb)
		defer runa.font_destroy(&f)
		opts := runa.Paragraph_Opts{fonts = runa.Font_Stack{&inter, &f}, size = 16}
		cache := runa.cache_make()
		defer runa.cache_destroy(&cache)
		lines, err := runa.layout_paragraph(cs.text, opts)
		testing.expect_value(t, err, runa.Error.None)
		defer { for &l in lines { runa.line_destroy(&l) }; delete(lines) }
		laid: f32
		for line in lines { for g in line.glyphs { laid += g.x_advance } }
		w, _  := runa.measure_text(cs.text, opts)
		wc, _ := runa.measure_text_cached(cs.text, opts, &cache)
		testing.expectf(t, abs(w - laid) < 0.01,  "%q: measure_text %.2f, layout %.2f", cs.text, w, laid)
		testing.expectf(t, abs(wc - laid) < 0.01, "%q: measure_text_cached %.2f, layout %.2f", cs.text, wc, laid)
	}
}

// Twemoji maps standalone keycap components to blank glyphs with advance.
@(test)
test_keycap_presentation_both_font_orders :: proc(t: ^testing.T) {
	f, ok := emoji_fonts_load(INTER)
	if !ok { return }
	defer emoji_fonts_destroy(f)
	for stack, i in ([]runa.Font_Stack{{&f.inter, &f.twem}, {&f.twem, &f.inter}}) {
		for base in ([]string{"1", "#", "*"}) {
			for suffix in ([]string{"\u20E3", "\uFE0E\u20E3", "\uFE0F\u20E3"}) {
				text := strings.concatenate({base, suffix}, context.temp_allocator)
				lines, err := runa.layout_paragraph(text, {fonts = stack, size = 16}, allocator = context.temp_allocator)
				testing.expect_value(t, err, runa.Error.None)
				want := &f.twem if suffix == "\uFE0F\u20E3" else &f.inter
				testing.expectf(t, len(lines) == 1 && len(lines[0].glyphs) > 0 &&
					lines[0].glyphs[0].font == want && lines[0].glyphs[0].glyph_id != 0 &&
					lines[0].glyphs[0].x_advance > 0, "wrong base for %q, colour first: %v", text, i == 1)
			}
		}
	}
}

// The same text shaped under another script must not come back from the cache.
@(test)
test_cached_measure_is_keyed_by_script :: proc(t: ^testing.T) {
	ib, ok := load_font_bytes(INTER)
	if !ok { return }
	defer delete(ib)
	inter, _ := runa.font_load(ib)
	defer runa.font_destroy(&inter)
	db, dok := load_font_bytes("tests/fonts/NotoSansDevanagari.ttf")
	if !dok { return }
	defer delete(db)
	deva, _ := runa.font_load(db)
	defer runa.font_destroy(&deva)

	cache := runa.cache_make()
	defer runa.cache_destroy(&cache)
	opts := runa.Paragraph_Opts{fonts = {&inter, &deva}, size = 16}
	// Inter's dot below after a Devanagari letter keeps its width; alone it has none.
	for text in ([]string{"\u0915\u0323", "\u0323"}) {
		plain, _  := runa.measure_text(text, opts)
		cached, _ := runa.measure_text_cached(text, opts, &cache)
		testing.expectf(t, abs(plain - cached) < 0.01, "%q: measure_text %.2f, cached %.2f", text, plain, cached)
	}
}
