extends RefCounted
class_name RocoEdgeRuntimeErrorText

## Shared diagnostic formatting for a received runtime error. Raw message and
## code stay visible together; callers choose their own fallback when both are
## empty instead of guessing from the code or the message language.


static func detail(error: RocoEdgeRuntimeError) -> String:
	if error == null:
		return ""
	var message := str(error.message()).strip_edges()
	var code := str(error.code()).strip_edges()
	if not message.is_empty() and not code.is_empty():
		return "%s（%s）" % [message, code]
	if not message.is_empty():
		return message
	return code
