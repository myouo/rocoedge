extends RefCounted

## The engine Dictionary stops here. Only a completed authorization owns a
## code and route; cancellation and failures cannot carry a partial success.
enum Route { AUTO, FLASH_OFFICIAL, FLASH_QQ_GAME_HALL, H5 }
enum ErrorCode { INVALID_PAYLOAD, UNKNOWN_STATUS, INVALID_ROUTE, INVALID_CODE, AUTHORIZATION_FAILED, DECODER_INITIALIZATION }

## Closed platform error vocabulary; free-form operation text is diagnostic context.
enum NativeErrorCode { INVALID_STORED_VALUE, STORAGE_WRITE_FAILED, EXPIRED, INVALID_REDIRECT, MISSING_CODE, MISSING_COOKIE, UNEXPECTED_HTTP_STATUS, NETWORK, RETIRED_ATTEMPT, SHUTDOWN_TIMEOUT, AUTHORIZATION_FAILED }


class Event extends RefCounted:
	pass


class Empty extends Event:
	pass


class Cancelled extends Event:
	pass


class Completed extends Event:
	var code: String
	var route: Route

	func _init(authorization_code: String, login_route: Route) -> void:
		code = authorization_code
		route = login_route

	func client_wire() -> String:
		match route:
			Route.AUTO: return "auto"
			Route.H5: return "h5"
		return "flash"

	func distribution_wire() -> String:
		return "qq_game_hall" if route == Route.FLASH_QQ_GAME_HALL else "official"


class Failure extends Event:
	var code: ErrorCode
	var field: String
	var message: String

	func _init(error_code: ErrorCode, source_field: String, description: String) -> void:
		code = error_code
		field = source_field
		message = description


class NativeFailure extends Failure:
	var native_code: NativeErrorCode
	var operation: String

	func _init(platform_code: NativeErrorCode, source_operation: String, source_field: String, description: String) -> void:
		super(ErrorCode.AUTHORIZATION_FAILED, source_field, description)
		native_code = platform_code
		operation = source_operation


static func native_failure(code: String, operation: String, field: String, message: String) -> Failure:
	match code:
		"InvalidStoredValue": return NativeFailure.new(NativeErrorCode.INVALID_STORED_VALUE, operation, field, message)
		"StorageWriteFailed": return NativeFailure.new(NativeErrorCode.STORAGE_WRITE_FAILED, operation, field, message)
		"Expired": return NativeFailure.new(NativeErrorCode.EXPIRED, operation, field, message)
		"InvalidRedirect": return NativeFailure.new(NativeErrorCode.INVALID_REDIRECT, operation, field, message)
		"MissingCode": return NativeFailure.new(NativeErrorCode.MISSING_CODE, operation, field, message)
		"MissingCookie": return NativeFailure.new(NativeErrorCode.MISSING_COOKIE, operation, field, message)
		"UnexpectedHttpStatus": return NativeFailure.new(NativeErrorCode.UNEXPECTED_HTTP_STATUS, operation, field, message)
		"Network": return NativeFailure.new(NativeErrorCode.NETWORK, operation, field, message)
		"RetiredAttempt": return NativeFailure.new(NativeErrorCode.RETIRED_ATTEMPT, operation, field, message)
		"ShutdownTimeout": return NativeFailure.new(NativeErrorCode.SHUTDOWN_TIMEOUT, operation, field, message)
		"AuthorizationFailed": return NativeFailure.new(NativeErrorCode.AUTHORIZATION_FAILED, operation, field, message)
	return Failure.new(ErrorCode.INVALID_PAYLOAD, "error_code", "手机 QQ 登录返回未知错误类型：%s" % code)


# dynamic: Godot Android v2 plugins exchange engine Dictionaries, not Godot DTOs.
static func decode(raw: Variant) -> Event:
	if not raw is Dictionary:
		return Failure.new(ErrorCode.INVALID_PAYLOAD, "callback", "手机 QQ 登录结果格式无效，请重试。")
	var wire: Dictionary = raw # dynamic: external Android plugin payload, validated only in this function.
	if wire.is_empty():
		return Empty.new()
	if not wire.get("status") is String:
		return Failure.new(ErrorCode.INVALID_PAYLOAD, "status", "手机 QQ 登录结果缺少有效状态，请重试。")
	match wire["status"]:
		"cancelled": return Cancelled.new()
		"failed":
			if not wire.get("message") is String or String(wire["message"]).strip_edges().is_empty():
				return Failure.new(ErrorCode.INVALID_PAYLOAD, "message", "手机 QQ 登录失败，但未返回有效错误信息，请重试。")
			if wire.has("error_code"):
				for field: String in ["error_code", "operation", "field"]:
					if not wire.get(field) is String:
						return Failure.new(ErrorCode.INVALID_PAYLOAD, field, "手机 QQ 错误上下文格式无效，请重试。")
				return native_failure(wire["error_code"], wire["operation"], wire["field"], wire["message"])
			# Compatibility with earlier plugins that only provided a message.
			return Failure.new(ErrorCode.AUTHORIZATION_FAILED, "authorization", wire["message"])
		"completed":
			if not wire.get("code") is String or String(wire["code"]).strip_edges().is_empty():
				return Failure.new(ErrorCode.INVALID_CODE, "code", "手机 QQ 已授权，但授权码无效，请重新尝试。")
			var code: String = wire["code"]
			var whitespace := RegEx.new()
			var compile_error := whitespace.compile("[\\s\\p{Z}\\p{Cc}]")
			if compile_error != OK:
				return Failure.new(ErrorCode.DECODER_INITIALIZATION, "code", "手机 QQ 授权码校验器初始化失败：%s" % error_string(compile_error))
			if code.length() > 4096 or whitespace.search(code) != null:
				return Failure.new(ErrorCode.INVALID_CODE, "code", "手机 QQ 已授权，但授权码无效，请重新尝试。")
			if not wire.get("client") is String or not wire.get("distribution") is String:
				return Failure.new(ErrorCode.INVALID_ROUTE, "route", "手机 QQ 授权结果缺少有效登录入口，请重试。")
			var client: String = wire["client"]
			var distribution: String = wire["distribution"]
			match client:
				"auto":
					if distribution == "official": return Completed.new(code, Route.AUTO)
				"h5":
					if distribution == "official": return Completed.new(code, Route.H5)
				"flash":
					match distribution:
						"official": return Completed.new(code, Route.FLASH_OFFICIAL)
						"qq_game_hall": return Completed.new(code, Route.FLASH_QQ_GAME_HALL)
			return Failure.new(ErrorCode.INVALID_ROUTE, "route", "手机 QQ 授权结果包含未知登录入口，请重试。")
	return Failure.new(ErrorCode.UNKNOWN_STATUS, "status", "手机 QQ 登录结果包含未知状态：%s，请重试。" % wire["status"])
