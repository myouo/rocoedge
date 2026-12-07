extends Node
class_name RocoEdgeSourceNumberFontOwner

## Immutable source font assets shared by the presenter's authored number slots.
const SOURCE_FONT := preload("res://Assets/Official/Fonts/BattleSourceFont.tres")
const SINGLE_GLYPH_FONT := preload("res://Assets/Official/Fonts/BattleSourceSingleGlyphFont.tres")

static func _word_character(code: int) -> bool:
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code in [44,46,63,33,34,39]

static func _available(code: int) -> bool:
	# UTF16 surrogate units are unavailable source glyphs, not Unicode scalars
	# that can be passed to the host font API.
	return (code < 0xD800 or code > 0xDFFF) and SOURCE_FONT.has_char(code)

static func _advance(code: int) -> int:
	return int((SOURCE_FONT.base_font as FontFile).get_glyph_advance(0,20,code if _available(code) else 32).x) + 4

static func source_text(text: String, field_width := 512.0) -> String:
	# The pinned field renders its first visible line. The original bitmap
	# layout tokenizes UTF16 units, including both halves of missing emoji.
	var bytes := text.to_utf16_buffer()
	var units: Array[int] = []
	for offset in range(0, bytes.size(), 2): units.append(bytes.decode_u16(offset))
	var position := 0
	var used := 0
	var rendered := ""
	while position < units.size() and units[position] != 0:
		var code := units[position]
		if code in [10,13]: break
		var end := position + 1
		var width := _advance(code)
		if _word_character(code):
			while end < units.size() and _word_character(units[end]):
				width += _advance(units[end])
				end += 1
		if used + width > field_width + 4:
			if position != 0: break
			# A word larger than the field falls back to individual characters.
			while position < end and used + _advance(units[position]) <= field_width + 4:
				used += _advance(units[position])
				rendered += String.chr(units[position]) if _available(units[position]) else " "
				position += 1
			break
		while position < end:
			rendered += String.chr(units[position]) if _available(units[position]) else " "
			position += 1
		used += width
	# Keep one placeholder for an entirely unavailable nonempty line. Full
	# source names and hidden lines remain in facts/logs and logical feedback.
	var trimmed := rendered.strip_edges(false,true)
	return " " if trimmed.is_empty() and not rendered.is_empty() else trimmed

static func font_for_text(text := "") -> FontVariation:
	return SINGLE_GLYPH_FONT if text.length() == 1 else SOURCE_FONT

func source_font(text := "") -> FontVariation:
	return font_for_text(text)
