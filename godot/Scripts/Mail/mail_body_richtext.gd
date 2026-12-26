extends RefCounted
class_name RocoEdgeMailBodyRichtext

## The mail body's own module: the Flash `htmlText` dialect the server sends, translated into the
## BBCode a `RichTextLabel` draws.
##
## It sat inside 邮件 窗口 until the window turned out to be mostly other things -- a 229-line
## parser with no instance state and one caller, which is a section that was only kept there by
## where it had been written. Nothing here reads the scene, the host or the window: `to_bbcode`
## takes the body and answers the markup.

## The detail content is drawn at 0.72 of the stage units the export measures in, which is the one
## place a size from outside the scene has to be converted rather than placed.
const FLASH_SCALE := 0.72
## `CommStyle` paints every `<a>` in the client's own text fields red and underlined.
const LINK_INK := "#ff0000"

## The entities a Flash text field decodes. Everything the body does not name is left as it was
## written, so a mail can talk about an `&` without the window guessing what it meant.
const BODY_ENTITIES := {
	"amp": "&",
	"lt": "<",
	"gt": ">",
	"quot": "\"",
	"apos": "'",
	"nbsp": " ",
}


## One tag the body left open and the close that matches it. A closing tag walks the stack by
## name, so the two fields always travel together.
class OpenTag extends RefCounted:
	var key: String
	var close: String

	func _init(tag_key: String, tag_close: String) -> void:
		key = tag_key
		close = tag_close


## Track open names so a run of unmatched closes never walks the whole stack.
## Each source tag has exactly one entry, even if it emits several BBCode tags.
class Body extends RefCounted:
	var _opened: Array[OpenTag] = []
	var _counts: Dictionary[String, int] = {}
	var _parts := PackedStringArray()

	func append(text: String) -> void:
		if not text.is_empty(): _parts.append(text)

	func open(key: String, prefix: String, suffix: String) -> void:
		append(prefix)
		_opened.append(OpenTag.new(key, suffix))
		_counts[key] = _counts.get(key, 0) + 1

	func _pop() -> String:
		var tag: OpenTag = _opened.pop_back()
		_counts[tag.key] -= 1
		append(tag.close)
		return tag.key

	func close(key: String) -> void:
		if _counts.get(key, 0) == 0: return
		while not _opened.is_empty():
			if _pop() == key: return

	func paragraph() -> void:
		close("p")
		if not _parts.is_empty() and not _parts[-1].ends_with("\n"):
			append("\n")

	func finish() -> String:
		while not _opened.is_empty(): _pop()
		return "".join(_parts)


## The body is a Flash `TextField`'s `htmlText` rather than plain text -- the server sends a small
## HTML dialect and the client's own field lays it out -- so handing it to a label is what makes a
## mail read as tag soup. `RichTextLabel` speaks BBCode, which is the same idea spelled
## differently, and this translates the whole of the vocabulary such a field accepts: `p align`,
## `font size|color`, `b`, `i`, `u`, `br` and `a`.
##
## Three parts of that vocabulary are flattened rather than ported, deliberately. `face`, because
## the window ships one font. A colour that is not hex, because BBCode would have to guess at a
## name. And the links themselves: the client answers an `event:` href by calling a plugin or
## changing the scene, which is the shell's router and not this window's, so a link keeps the
## client's own red underline and goes no further than the drawing.
static func to_bbcode(html: String) -> String:
	var body := Body.new()
	var index := 0
	while index < html.length():
		var bracket := html.find("<", index)
		if bracket < 0:
			body.append(_body_text(html.substr(index)))
			break
		body.append(_body_text(html.substr(index, bracket - index)))
		var end := html.find(">", bracket)
		if end < 0:
			body.append(_body_text(html.substr(bracket)))
			break
		var tag := html.substr(bracket + 1, end - bracket - 1).strip_edges()
		index = end + 1
		var words := tag.lstrip("/!").split(" ", false, 1)
		if words.is_empty(): continue
		var name := words[0].to_lower().trim_suffix("/")
		if tag.begins_with("/"):
			body.close(name)
			continue
		match name:
			"br":
				body.append("\n")
			"p":
				body.paragraph()
				var align := _body_align(tag)
				if not align.is_empty():
					body.open("p", "[%s]" % align, "[/%s]" % align)
			"b", "i", "u":
				body.open(name, "[%s]" % name, "[/%s]" % name)
			"font":
				var prefix := ""
				var suffix := ""
				var size := _tag_attr(tag, "size")
				if size.is_valid_float():
					var scaled := size.to_float() * FLASH_SCALE
					if is_finite(scaled) and scaled >= 0.5 and scaled <= 2147483647:
						prefix = "[font_size=%d]" % roundi(scaled)
						suffix = "[/font_size]"
				var ink := _body_colour(_tag_attr(tag, "color"))
				if not ink.is_empty():
					prefix += "[color=%s]" % ink
					suffix = "[/color]" + suffix
				body.open("font", prefix, suffix)
			"a":
				body.open("a", "[color=%s][u]" % LINK_INK, "[/u][/color]")
	return body.finish()


## Decode first, then protect both BBCode delimiters without re-escaping the
## brackets we emit ourselves.
static func _body_text(text: String) -> String:
	var decoded := _body_entities(text)
	if not decoded.contains("[") and not decoded.contains("]"): return decoded
	var parts := decoded.split("[")
	for index in range(parts.size()):
		parts[index] = parts[index].replace("]", "[rb]")
	return "[lb]".join(parts)


static func _body_entities(text: String) -> String:
	var at := text.find("&")
	if at < 0: return text
	var parts := PackedStringArray()
	var start := 0
	while at >= 0:
		# Bound the search itself. Unknown entities stay in the original text.
		var candidate := text.substr(at + 1, 10)
		var end := candidate.find(";")
		if end > 0:
			var name := candidate.left(end).to_lower()
			var decoded: String = _body_codepoint(name) if name.begins_with("#") else BODY_ENTITIES.get(name, "")
			if not decoded.is_empty():
				parts.append(text.substr(start, at - start))
				parts.append(decoded)
				start = at + end + 2
		at = text.find("&", maxi(at + 1, start))
	parts.append(text.substr(start))
	return "".join(parts)


## Only complete unsigned numbers denoting Unicode scalar values are entities.
static func _body_codepoint(entity: String) -> String:
	var hexadecimal := entity.begins_with("#x")
	var digits := entity.substr(2 if hexadecimal else 1)
	if digits.is_empty(): return ""
	var alphabet := "0123456789abcdef" if hexadecimal else "0123456789"
	for digit: String in digits:
		if not alphabet.contains(digit): return ""
	var value := digits.hex_to_int() if hexadecimal else int(digits)
	if value <= 0 or value > 0x10ffff or (value >= 0xd800 and value <= 0xdfff):
		return ""
	return String.chr(value)


## One attribute off a tag's body. Flash writes them as `name="value"`, and the search is anchored
## to a word start so that `size` cannot match inside some longer attribute's name.
static func _tag_attr(tag: String, attribute: String) -> String:
	var lowered := tag.to_lower()
	var at := lowered.find(attribute + "=")
	while at > 0 and lowered[at - 1] != " " and lowered[at - 1] != "\t":
		at = lowered.find(attribute + "=", at + 1)
	if at < 0:
		return ""
	var value := tag.substr(at + attribute.length() + 1).strip_edges()
	if value.begins_with("\"") or value.begins_with("'"):
		var quote := value[0]
		var end := value.find(quote, 1)
		return value.substr(1) if end < 0 else value.substr(1, end - 1)
	var words := value.split(" ", false, 1)
	return words[0] if not words.is_empty() else ""


## Flash's four alignment values against BBCode's: `justify` is the one spelled differently, and
## `left` is the default a paragraph only names to leave behind.
static func _body_align(tag: String) -> String:
	match _tag_attr(tag, "align"):
		"center":
			return "center"
		"right":
			return "right"
		"justify":
			return "fill"
	return ""


## A colour the way Flash writes one: `#rrggbb`, `0xrrggbb`, or the three-digit shorthand.
## Anything else -- a CSS name, most often -- is dropped rather than handed to a parser that would
## have to guess at it.
static func _body_colour(value: String) -> String:
	var digits := value.strip_edges().to_lower()
	if digits.begins_with("0x"):
		digits = digits.substr(2)
	elif digits.begins_with("#"):
		digits = digits.substr(1)
	if digits.length() == 3:
		digits = digits[0] + digits[0] + digits[1] + digits[1] + digits[2] + digits[2]
	if digits.length() != 6:
		return ""
	for index in range(digits.length()):
		if not "0123456789abcdef".contains(digits[index]):
			return ""
	return "#" + digits
