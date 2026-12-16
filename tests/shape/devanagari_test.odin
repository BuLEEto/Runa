/*
Devanagari shaper smoke tests — shape a handful of canonical
syllables end-to-end through `shape_run` against
`tests/fonts/NotoSansDevanagari.ttf` and check the gid sequence
matches HarfBuzz's reference output. Skipped if the font isn't
present (symlinked from system Noto).
*/
package shape_test

import "core:os"
import "core:testing"

import runa  "../.."
import shape "../../shape"
import parse "../../parse"

NOTO_DEV :: "tests/fonts/NotoSansDevanagari.ttf"

@(test)
test_devanagari_kta_conjunct :: proc(t: ^testing.T) {
	ctx, ok := shape_devanagari(t, "क्त") // KA + VIRAMA + TA
	if !ok { return }
	defer dev_test_destroy(&ctx)

	// HarfBuzz: [183, 40] — half-k + ta.
	testing.expect_value(t, len(ctx.gids), 2)
	testing.expect_value(t, int(ctx.gids[0]), 183)
	testing.expect_value(t, int(ctx.gids[1]), 40)
}

@(test)
test_devanagari_reph :: proc(t: ^testing.T) {
	ctx, ok := shape_devanagari(t, "र्क") // RA + VIRAMA + KA, reph cluster
	if !ok { return }
	defer dev_test_destroy(&ctx)

	// HarfBuzz: [25, 181] — base k + reph mark.
	testing.expect_value(t, len(ctx.gids), 2)
	testing.expect_value(t, int(ctx.gids[0]), 25)
	testing.expect_value(t, int(ctx.gids[1]), 181)
}

@(test)
test_devanagari_lone_reph :: proc(t: ^testing.T) {
	// "र्" — RA + VIRAMA with no base consonant after it (a "lone reph").
	// reorder_reph used to compute base_idx == len and index past the
	// glyph array, panicking. Must shape cleanly and produce glyphs.
	ctx, ok := shape_devanagari(t, "र्")
	if !ok { return }
	defer dev_test_destroy(&ctx)
	testing.expect(t, len(ctx.gids) >= 1, "lone reph should still produce glyphs")
}

@(test)
test_devanagari_reph_before_non_indic :: proc(t: ^testing.T) {
	// "र् क" — the space breaks the cluster at lo+2, so the reph syllable
	// has no base. `identify_base` used to fall back to an index pointing
	// at the NEXT syllable's first glyph, and reorder_reph rotated the
	// space to the front: [3, 181, 25] instead of [181, 3, 25].
	// In-bounds-but-wrong, so the 1.2.1 guard never fired.
	//
	// NOTE: gids here are NOT HarfBuzz-verified — HB emits [52, 81, 3, 25]
	// because it declines to form a reph with no base, while runa applies
	// `rphf` ungated. That divergence is separate and pre-existing; what
	// this pins is the ordering, which HB does agree with.
	ctx, ok := shape_devanagari(t, "र् क")
	if !ok { return }
	defer dev_test_destroy(&ctx)

	testing.expect_value(t, len(ctx.gids), 3)
	testing.expect_value(t, int(ctx.gids[0]), 181) // reph  (runa-specific, not HB)
	testing.expect_value(t, int(ctx.gids[1]), 3)   // space
	testing.expect_value(t, int(ctx.gids[2]), 25)  // ka
}

@(test)
test_devanagari_reph_before_danda :: proc(t: ^testing.T) {
	// Same defect, reached via the danda (U+0964) — Devanagari's full
	// stop, so this is the common real-text trigger rather than a
	// synthetic one. Punctuation must not sort ahead of the syllable.
	//
	// Same caveat: HB emits [52, 81, 104]. Ordering is the invariant.
	ctx, ok := shape_devanagari(t, "र्।")
	if !ok { return }
	defer dev_test_destroy(&ctx)

	testing.expect_value(t, len(ctx.gids), 2)
	testing.expect_value(t, int(ctx.gids[0]), 181) // reph  (runa-specific, not HB)
	testing.expect_value(t, int(ctx.gids[1]), 104) // danda
}

@(test)
test_devanagari_reph_punct_order_robust :: proc(t: ^testing.T) {
	// Version-independent form of the two above — gids come from the
	// font's own cmap, so this survives a font update and runs in CI.
	// Invariant: punctuation must not sort ahead of a syllable-final
	// reph. Pre-fix the space came out first.
	ctx, ok := shape_devanagari(t, "र् क")
	if !ok { return }
	defer dev_test_destroy(&ctx)

	space_gid := runa.font_lookup_glyph(&ctx.font, ' ')
	ka_gid    := runa.font_lookup_glyph(&ctx.font, 'क')

	space_at := -1
	for g, i in ctx.gids { if g == space_gid { space_at = i; break } }

	testing.expect(t, space_at > 0, "space must not be the first glyph — the reph syllable precedes it")
	testing.expect(t, len(ctx.gids) >= 2, "expected at least a syllable glyph and the space")
	testing.expect_value(t, ctx.gids[len(ctx.gids) - 1], ka_gid) // trailing KA stays last
}

@(test)
test_devanagari_reph_with_independent_vowel :: proc(t: ^testing.T) {
	// "कर्अ" — a reph whose base is an independent vowel. Spec-sanctioned:
	// the vowel-based syllable is `[Ra H] V …`. Guards the punctuation fix
	// from overcorrecting — gating the fallback on `!has_reph` alone
	// discarded the vowel as a base and emitted [25, 181, 9], putting the
	// zero-advance reph on the preceding letter.
	//
	// HarfBuzz: [25, 9, 181].
	ctx, ok := shape_devanagari(t, "कर्अ")
	if !ok { return }
	defer dev_test_destroy(&ctx)

	testing.expect_value(t, len(ctx.gids), 3)
	testing.expect_value(t, int(ctx.gids[0]), 25)  // ka
	testing.expect_value(t, int(ctx.gids[1]), 9)   // adeva — the base
	testing.expect_value(t, int(ctx.gids[2]), 181) // rephdeva, after its base
}

@(test)
test_devanagari_reph_vowel_pre_base_matra :: proc(t: ^testing.T) {
	// reph + independent vowel + pre-base I-matra. The matra must reorder
	// to the front and take its contextual pre-base form (604), not the
	// plain post-base one (67). HarfBuzz: [604, 9, 181].
	ctx, ok := shape_devanagari(t, "र्अि")
	if !ok { return }
	defer dev_test_destroy(&ctx)

	testing.expect_value(t, len(ctx.gids), 3)
	testing.expect_value(t, int(ctx.gids[0]), 604) // pre-base I-matra form
	testing.expect_value(t, int(ctx.gids[1]), 9)   // adeva
	testing.expect_value(t, int(ctx.gids[2]), 181) // rephdeva
}

@(test)
test_devanagari_pre_base_matra :: proc(t: ^testing.T) {
	ctx, ok := shape_devanagari(t, "कि") // KA + I-MATRA (pre-base)
	if !ok { return }
	defer dev_test_destroy(&ctx)

	// HarfBuzz: [607, 25] — i-matra rendered BEFORE base k.
	testing.expect_value(t, len(ctx.gids), 2)
	testing.expect_value(t, int(ctx.gids[0]), 607)
	testing.expect_value(t, int(ctx.gids[1]), 25)
}

@(test)
test_devanagari_post_base_matra :: proc(t: ^testing.T) {
	ctx, ok := shape_devanagari(t, "की") // KA + II-MATRA (post-base, no reorder)
	if !ok { return }
	defer dev_test_destroy(&ctx)

	// HarfBuzz: [25, 655] — base k then ii-matra (encoded order kept).
	testing.expect_value(t, len(ctx.gids), 2)
	testing.expect_value(t, int(ctx.gids[0]), 25)
	testing.expect_value(t, int(ctx.gids[1]), 655)
}

@(test)
test_devanagari_single_consonant :: proc(t: ^testing.T) {
	ctx, ok := shape_devanagari(t, "क") // KA alone
	if !ok { return }
	defer dev_test_destroy(&ctx)

	// HarfBuzz: [25].
	testing.expect_value(t, len(ctx.gids), 1)
	testing.expect_value(t, int(ctx.gids[0]), 25)
}

// dev_test_ctx is the cleanup bundle each test returns from
// shape_devanagari. Caller defers dev_test_destroy.
Dev_Test_Ctx :: struct {
	font:  runa.Font,
	bytes: []u8,
	gids:  []parse.Glyph_ID,
}

dev_test_destroy :: proc(c: ^Dev_Test_Ctx) {
	delete(c.gids)
	runa.font_destroy(&c.font)
	delete(c.bytes)
}

shape_devanagari :: proc(t: ^testing.T, text: string) -> (Dev_Test_Ctx, bool) {
	ctx: Dev_Test_Ctx
	bytes, oerr := os.read_entire_file_from_path(NOTO_DEV, context.allocator)
	if oerr != nil { return ctx, false }
	ctx.bytes = bytes
	f, ferr := runa.font_load(bytes)
	if ferr != .None { delete(bytes); return ctx, false }
	ctx.font = f

	out := make([dynamic]shape.Shaped_Glyph, 0, 16)
	defer delete(out)
	inputs := shape.Shape_Inputs{
		cmap         = &ctx.font._cmap,
		hmtx         = &ctx.font._hmtx,
		gsub         = ctx.font._has_gsub ? &ctx.font._gsub : nil,
		gpos         = ctx.font._has_gpos ? &ctx.font._gpos : nil,
		hvar         = nil,
		axis_values  = nil,
		units_per_em = ctx.font.units_per_em,
	}
	opts := shape.Shape_Run_Opts{script = parse.tag("deva"), language = parse.DFLT_LANG}
	shape.shape_run(&inputs, opts, text, 48.0, &out)

	ctx.gids = make([]parse.Glyph_ID, len(out))
	for sg, i in out { ctx.gids[i] = sg.glyph_id }
	return ctx, true
}

@(test)
test_devanagari_kti_multi_consonant_pre_base :: proc(t: ^testing.T) {
	// "क्ति" — KA + VIRAMA + TA + I-MATRA. The I-matra is a pre-base
	// vowel sign and must move to the START of the cluster, not just
	// before the base consonant. HarfBuzz: [604, 183, 40] — pre-base
	// I-matra variant, half-K, TA.
	ctx, ok := shape_devanagari(t, "क्ति")
	if !ok { return }
	defer dev_test_destroy(&ctx)
	testing.expect_value(t, len(ctx.gids), 3)
	testing.expect_value(t, int(ctx.gids[0]), 604)
	testing.expect_value(t, int(ctx.gids[1]), 183)
	testing.expect_value(t, int(ctx.gids[2]), 40)
}

// ---------------------------------------------------------------------
// Clusters. Every glyph must name the byte of the text it came from, even
// after earlier glyphs were joined or reordered, because carets, clicks
// and selections map glyphs back to text through `cluster`.
//
// The `_robust` tests resolve glyphs through the font's own cmap and
// assert properties rather than glyph ids, so they hold on any build of
// the font and run in CI.
// ---------------------------------------------------------------------

@(private = "file")
Cluster_Run :: struct {
	font:   runa.Font,
	bytes:  []u8,
	glyphs: [dynamic]shape.Shaped_Glyph,
}

@(private = "file")
cluster_run_destroy :: proc(c: ^Cluster_Run) {
	delete(c.glyphs)
	runa.font_destroy(&c.font)
	delete(c.bytes)
}

@(private = "file")
shape_clusters :: proc(font_path: string, script: string, text: string) -> (c: Cluster_Run, ok: bool) {
	bytes, oerr := os.read_entire_file_from_path(font_path, context.allocator)
	if oerr != nil { return c, false }
	f, ferr := runa.font_load(bytes)
	if ferr != .None { delete(bytes); return c, false }
	c.bytes, c.font = bytes, f
	inputs := shape.Shape_Inputs{
		cmap = &c.font._cmap, hmtx = &c.font._hmtx,
		gsub = c.font._has_gsub ? &c.font._gsub : nil,
		gpos = c.font._has_gpos ? &c.font._gpos : nil,
		units_per_em = c.font.units_per_em,
	}
	c.glyphs = make([dynamic]shape.Shaped_Glyph, 0, 16)
	shape.shape_run(&inputs, shape.Shape_Run_Opts{script = parse.tag(script), language = parse.DFLT_LANG}, text, 48.0, &c.glyphs)
	return c, true
}

// expect_clusters_track_text checks the properties every shaped run owes
// its caller: clusters are rune starts, never run backwards, and each
// ASCII character of the text is named by exactly one glyph — the font's
// own glyph for that character.
@(private = "file")
expect_clusters_track_text :: proc(t: ^testing.T, c: ^Cluster_Run, text: string, loc := #caller_location) {
	prev := u32(0)
	for g, i in c.glyphs {
		cl := int(g.cluster)
		testing.expectf(t, g.cluster >= prev, "%q: glyph %d cluster %d runs backwards from %d", text, i, cl, prev, loc = loc)
		prev = g.cluster
		is_start := cl < len(text) && (text[cl] & 0xC0) != 0x80
		testing.expectf(t, is_start, "%q: glyph %d cluster %d is not the start of a character", text, i, cl, loc = loc)
	}
	for i in 0 ..< len(text) {
		if text[i] >= 0x80 { continue }
		want := parse.cmap_lookup(&c.font._cmap, rune(text[i]))
		hits := 0
		for g in c.glyphs {
			if int(g.cluster) != i { continue }
			hits += 1
			testing.expectf(t, g.glyph_id == want, "%q: byte %d (%q) is named by glyph %d, want %d", text, i, rune(text[i]), g.glyph_id, want, loc = loc)
		}
		testing.expectf(t, hits == 1, "%q: byte %d (%q) is named by %d glyphs, want 1", text, i, rune(text[i]), hits, loc = loc)
	}
}

@(test)
test_devanagari_clusters_follow_joins_robust :: proc(t: ^testing.T) {
	// Conjuncts, half forms, rephs and left-side vowel signs, each followed
	// by spaces and Latin whose positions must survive the joins before them.
	texts := []string{
		"क्ष a b", "हिन्दी a b", "नमस्ते दोस्तों", "र्क क", "क्ति क", "कि कि", "र्कि क",
		"श्री राम", "प्रार्थना करो", "संस्कृत भाषा", "कर्म धर्म x", "त्र ज्ञ द्य z",
	}
	for text in texts {
		c, ok := shape_clusters(NOTO_DEV, "deva", text)
		if !ok { return }
		defer cluster_run_destroy(&c)
		expect_clusters_track_text(t, &c, text)
	}
}

@(test)
test_indic_clusters_follow_joins_other_scripts_robust :: proc(t: ^testing.T) {
	Case :: struct { font, script, text: string }
	cases := []Case{
		{"tests/fonts/NotoSansBengali.ttf", "beng", "কি কি a"},
		{"tests/fonts/NotoSansBengali.ttf", "beng", "ক্ষ ক b"},
		{"tests/fonts/NotoSansBengali.ttf", "beng", "র্ক ক c"},
		{"tests/fonts/NotoSansBengali.ttf", "beng", "বাংলা ভাষা"},
		{"tests/fonts/NotoSansTamil.ttf",   "taml", "கி கி a"},
		{"tests/fonts/NotoSansTamil.ttf",   "taml", "க்ஷ க b"},
		{"tests/fonts/NotoSansTamil.ttf",   "taml", "தமிழ் மொழி"},
	}
	for cs in cases {
		c, ok := shape_clusters(cs.font, cs.script, cs.text)
		if !ok { continue } // font not installed
		defer cluster_run_destroy(&c)
		expect_clusters_track_text(t, &c, cs.text)
	}
}

@(test)
test_devanagari_prebase_matra_stays_in_its_word_robust :: proc(t: ^testing.T) {
	// "कि कि": the second word's ि is reordered to the front of ITS
	// syllable, not in front of the space before it. Both words must shape
	// to the same glyphs, on either side of the space glyph.
	text := "कि कि"
	c, ok := shape_clusters(NOTO_DEV, "deva", text)
	if !ok { return }
	defer cluster_run_destroy(&c)
	space := parse.cmap_lookup(&c.font._cmap, ' ')
	at := -1
	for g, i in c.glyphs { if g.glyph_id == space { at = i } }
	n := len(c.glyphs)
	if !testing.expectf(t, at > 0 && n == 2 * at + 1, "space glyph at %d of %d: the two words are not equal halves", at, n) { return }
	for i in 0 ..< at {
		testing.expectf(t, c.glyphs[i].glyph_id == c.glyphs[at + 1 + i].glyph_id,
			"glyph %d differs between the two words (%d vs %d)", i, c.glyphs[i].glyph_id, c.glyphs[at + 1 + i].glyph_id)
	}
}

@(test)
test_devanagari_joiner_keeps_following_letter_robust :: proc(t: ^testing.T) {
	// "क्‍ष क" has a ZERO WIDTH JOINER inside the conjunct. The joiner is
	// invisible; the letter after it must still be drawn. (The "invisible"
	// flag used to slide onto ष, dropping it and drawing the joiner.)
	text := "क्\u200Dष क"
	c, ok := shape_clusters(NOTO_DEV, "deva", text)
	if !ok { return }
	defer cluster_run_destroy(&c)
	ssa := parse.cmap_lookup(&c.font._cmap, 'ष')
	zwj := parse.cmap_lookup(&c.font._cmap, 0x200D)
	has_ssa := false
	for g in c.glyphs {
		if g.glyph_id == ssa { has_ssa = true }
		testing.expectf(t, zwj == 0 || g.glyph_id != zwj, "the joiner is drawn as glyph %d", g.glyph_id)
	}
	testing.expect(t, has_ssa, "the letter after the joiner was dropped")
}

@(test)
test_devanagari_clusters_pinned :: proc(t: ^testing.T) {
	// Exact clusters for NotoSansDevanagari, checked against HarfBuzz
	// (uharfbuzz 0.54). runa names a trailing vowel sign by its own byte
	// where HarfBuzz merges it into its consonant ("दी": 12, 15 vs 12, 12);
	// both are valid, and those entries are marked.
	Case :: struct { text: string, want: []u32 }
	cases := []Case{
		{"क्ष a b",        {0, 9, 10, 11, 12}},
		{"हिन्दी a b",     {0, 0, 6, 12, 15 /* hb 12 */, 18, 19, 20, 21}},
		{"र्क क",          {0, 0, 9, 10}},
		{"क्ति क",         {0, 0, 0, 12, 13}},
		{"कि कि",          {0, 0, 6, 7, 7}},
		{"र्कि क",         {0, 0, 0, 12, 13}},
	}
	for cs in cases {
		c, ok := shape_clusters(NOTO_DEV, "deva", cs.text)
		if !ok { return }
		defer cluster_run_destroy(&c)
		if !testing.expectf(t, len(c.glyphs) == len(cs.want), "%q: %d glyphs, want %d", cs.text, len(c.glyphs), len(cs.want)) { continue }
		for g, i in c.glyphs {
			testing.expectf(t, g.cluster == cs.want[i], "%q: glyph %d cluster %d, want %d", cs.text, i, g.cluster, cs.want[i])
		}
	}
}
