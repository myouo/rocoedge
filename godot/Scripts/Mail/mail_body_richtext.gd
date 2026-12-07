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
	var out := ""
	# Every tag BBCode renders is a pair, so what this opens is remembered and a closing tag closes
	# back to its own opening. That is also how the client's field treats `<p>`, whose `</p>` is
	# optional: an unclosed block runs to the next paragraph or to the end of the text either way.
	var opened: Array[OpenTag] = []
	var index := 0
	while index < html.length():
		var bracket := html.find("<", index)
		if bracket < 0:
			out += _body_text(html.substr(index))
			break
		out += _body_text(html.substr(index, bracket - index))
		var end := html.find(">", bracket)
		if end < 0:
			# A `<` with no `>` after it is text the body happens to contain.
			out += _body_text(html.substr(bracket))
			break
		var tag := html.substr(bracket + 1, end - bracket - 1).strip_edges()
		index = end + 1
		if tag.is_empty():
			continue
		var closing := tag.begins_with("/")
		var name := tag.lstrip("/!").split(" ", false, 1)[0].to_lower().trim_suffix("/")
		if closing:
			name = "/" + name
		match name:
			"br":
				out += "\n"
			"p":
				# A paragraph is this dialect's line break, and opening one ends the last.
				out += _body_close(opened, "p")
				if not out.is_empty() and not out.ends_with("\n"):
					out += "\n"
				var align := _body_align(tag)
				if not align.is_empty():
					out += "[%s]" % align
					opened.append(OpenTag.new("p", "[/%s]" % align))
			"/p":
				out += _body_close(opened, "p")
			"b", "i", "u":
				out += "[%s]" % name
				opened.append(OpenTag.new(name, "[/%s]" % name))
			"/b", "/i", "/u":
				out += _body_close(opened, name.substr(1))
			"font":
				var size := _tag_attr(tag, "size")
				if size.is_valid_float():
					out += "[font_size=%d]" % roundi(size.to_float() * FLASH_SCALE)
					opened.append(OpenTag.new("font", "[/font_size]"))
				var ink := _body_colour(_tag_attr(tag, "color"))
				if not ink.is_empty():
					out += "[color=%s]" % ink
					opened.append(OpenTag.new("font", "[/color]"))
			"/font":
				out += _body_close(opened, "font")
			"a":
				out += "[color=%s][u]" % LINK_INK
				opened.append(OpenTag.new("a", "[/u][/color]"))
			"/a":
				out += _body_close(opened, "a")
	while not opened.is_empty():
		var entry: OpenTag = opened.pop_back()
		out += entry.close
	return out


## Close back to the block a closing tag names, innermost first, and report what that wrote. A
## closing tag with nothing open to match it -- which a hand-written body has plenty of -- writes
## nothing rather than closing somebody else's block.
static func _body_close(opened: Array[OpenTag], key: String) -> String:
	var found := false
	for entry: OpenTag in opened:
		if entry.key == key:
			found = true
			break
	if not found:
		return ""
	var out := ""
	while not opened.is_empty():
		var entry: OpenTag = opened.pop_back()
		out += entry.close
		if entry.key == key:
			break
	return out


## One run of the body's own text: the entities the client's field understands are decoded, and
## then the two brackets BBCode reserves are written out as its literals -- in that order, so a
## mail about an `&lt;b&gt;` reads as the tag it typed rather than turning into one. The brackets
## are rewritten one at a time because BBCode has no escape character to double: a pair of
## replacements would rewrite the brackets it had just written.
static func _body_text(text: String) -> String:
	var decoded := _body_entities(text)
	# The two brackets are the whole of what this translation touches, so a body carrying neither
	# of them -- which is nearly every body -- is already the BBCode it has to be. Translating one
	# character at a time is also what keeps a bracket this adds from being translated again, so
	# the escape cannot be two `replace` calls.
	if not decoded.contains("[") and not decoded.contains("]"):
		return decoded
	var out := ""
	for index in range(decoded.length()):
		match decoded[index]:
			"[":
				out += "[lb]"
			"]":
				out += "[rb]"
			_:
				out += decoded[index]
	return out


static func _body_entities(text: String) -> String:
	var out := ""
	var index := 0
	while index < text.length():
		var at := text.find("&", index)
		if at < 0:
			out += text.substr(index)
			break
		out += text.substr(index, at - index)
		var end := text.find(";", at)
		# The body is something a person typed, so a lone `&` is an `&` and not the head of an
		# entity that never ends; the ten-character bound is what keeps a stray one from eating the
		# rest of the line up to some later semicolon.
		var name := "" if end < 0 or end - at > 10 else text.substr(at + 1, end - at - 1)
		var decoded: String = BODY_ENTITIES.get(name.to_lower(), "")
		if decoded.is_empty() and name.begins_with("#"):
			decoded = _body_codepoint(name)
		if decoded.is_empty():
			out += "&"
			index = at + 1
			continue
		out += decoded
		index = end + 1
	return out


## `&#20013;` or `&#x4e2d;`. An entity that is neither, or a code point that is not one, reads
## back empty and leaves the ampersand where it was found.
static func _body_codepoint(entity: String) -> String:
	var digits := entity.substr(1).to_lower()
	var value := digits.substr(1).hex_to_int() if digits.begins_with("x") else int(digits)
	if value <= 0 or value > 0x10ffff:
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
