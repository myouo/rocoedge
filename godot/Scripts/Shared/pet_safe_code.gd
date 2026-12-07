extends RefCounted
class_name RocoEdgePetSafeCode


## Safe codes are exactly six ASCII digits; the host and H5 reject anything else.
static func is_valid_six_digit(value: String) -> bool:
	if value.length() != 6:
		return false
	for index in range(value.length()):
		var digit := value.unicode_at(index)
		if digit < 48 or digit > 57:
			return false
	return true


## Equipment sale lets the player omit an unneeded code, but a supplied code must still
## pass the same six-digit contract.
static func is_valid_optional_six_digit(value: String) -> bool:
	return value.is_empty() or is_valid_six_digit(value)
