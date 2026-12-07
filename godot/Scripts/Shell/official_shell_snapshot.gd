extends RefCounted
class_name RocoEdgeOfficialShellSnapshot

## The account/servers/ladder projection the login screens draw. The shell builds it from the
## host once per render; a screen reads fields, never a string-keyed dictionary.

class ServerDirectory extends RefCounted:
	var rooms: Array[RocoEdgeOfficialServerRoom]
	var page_begin: int
	var total_rooms: int
	var selected_room: int
	var recommendation_id: int
	var recommendation_name: String
	var pending: bool
	var recommendations_pending: bool

	func _init(
		directory_rooms: Array[RocoEdgeOfficialServerRoom],
		directory_page_begin: int,
		directory_total_rooms: int,
		directory_selected_room: int,
		directory_recommendation_id: int,
		directory_recommendation_name: String,
		directory_pending: bool,
		directory_recommendations_pending: bool
	) -> void:
		rooms = directory_rooms
		page_begin = directory_page_begin
		total_rooms = directory_total_rooms
		selected_room = directory_selected_room
		recommendation_id = directory_recommendation_id
		recommendation_name = directory_recommendation_name
		pending = directory_pending
		recommendations_pending = directory_recommendations_pending


## The amount a successful wallet read carries. `WalletBalance.available()` is the only way to
## reach one, so no other state can print or read an amount.
class WalletAmount extends RefCounted:
	var _amount: int

	func _init(value: int) -> void:
		_amount = value

	func amount() -> int:
		return _amount


## The reason a wallet read failed. Its code, message and retryability travel together because
## none of them is meaningful without the failure itself.
class WalletFailure extends RefCounted:
	var _code: String
	var _message: String
	var _retryability: int

	func _init(failure_code: String, failure_message: String, failure_retryability: int) -> void:
		_code = failure_code
		_message = failure_message
		_retryability = failure_retryability

	func code() -> String:
		return _code

	func message() -> String:
		return _message

	func retryability() -> int:
		return _retryability


## The payload of a currency nobody has read yet: there is nothing to carry, and that absence is
## the state rather than a pair of empty strings beside a zero.
class WalletUnread extends RefCounted:
	pass


## One currency as the shell draws it. The balance holds exactly one of the three payloads, so
## "unread", "read as zero" and "failed" cannot share fields or be mixed into a fourth state.
## The state values mirror `RocoEdgeWalletBalance`'s registered enum, so a host object's
## `state()` compares without translation.
class WalletBalance extends RefCounted:
	const UNREAD := RocoEdgeWalletBalance.UNREAD
	const AVAILABLE := RocoEdgeWalletBalance.AVAILABLE
	const UNAVAILABLE := RocoEdgeWalletBalance.UNAVAILABLE
	const RETRY_UNKNOWN := RocoEdgeWalletUnavailable.RETRY_UNKNOWN

	var _payload: RefCounted

	func _init(payload: RefCounted) -> void:
		if payload is WalletAmount or payload is WalletFailure or payload is WalletUnread:
			_payload = payload
			return
		push_error("Wallet balance needs an amount, a failure or an unread payload")
		_payload = WalletUnread.new()

	static func unread() -> WalletBalance:
		return WalletBalance.new(WalletUnread.new())

	static func available(value: int) -> WalletBalance:
		return WalletBalance.new(WalletAmount.new(value))

	static func unavailable(failure_code: String, failure_message: String, failure_retryability := RETRY_UNKNOWN) -> WalletBalance:
		return WalletBalance.new(WalletFailure.new(failure_code, failure_message, failure_retryability))

	## The host's own balance object, or null for a stand-in that carries none.
	static func from_host(balance: Variant) -> WalletBalance:
		if balance == null:
			return unread()
		match int(balance.state()):
			AVAILABLE:
				var read_amount: Variant = balance.available()
				if read_amount == null:
					push_error("Wallet balance is available without an amount")
					return unread()
				return available(int(read_amount.amount()))
			UNAVAILABLE:
				var failure: Variant = balance.unavailable()
				if failure == null:
					push_error("Wallet balance is unavailable without a failure")
					return unread()
				return unavailable(str(failure.code()), str(failure.message()), int(failure.retryability()))
			UNREAD:
				return unread()
		push_error("Unknown wallet balance state: %d" % int(balance.state()))
		return unread()

	func state() -> int:
		if _payload is WalletAmount:
			return AVAILABLE
		if _payload is WalletFailure:
			return UNAVAILABLE
		return UNREAD

	## The read amount, or null in either state that has none.
	func available_payload() -> WalletAmount:
		return _payload as WalletAmount

	## The failed read's reason, or null in either state that has none.
	func unavailable_payload() -> WalletFailure:
		return _payload as WalletFailure

	## A read zero is a real balance and prints as one; anything else has no number to print.
	func text() -> String:
		var read_amount := available_payload()
		return str(read_amount.amount()) if read_amount != null else "—"

	## The label's reason: why there is no number, or the currency's name when the number is
	## there. A failure names the backend's code as well as its message.
	func tooltip(currency_name: String) -> String:
		match state():
			AVAILABLE:
				return currency_name
			UNAVAILABLE:
				var failure := unavailable_payload()
				if failure.message().is_empty():
					return failure.code()
				if failure.code().is_empty():
					return failure.message()
				return "%s（%s）" % [failure.message(), failure.code()]
		return "尚未读取"


class Wallet extends RefCounted:
	var rock_bei: WalletBalance
	var diamonds: WalletBalance

	func _init(wallet_rock_bei: WalletBalance, wallet_diamonds: WalletBalance) -> void:
		rock_bei = wallet_rock_bei
		diamonds = wallet_diamonds


class LadderView extends RefCounted:
	var status: RocoEdgeLadderStatus
	var phase: int
	var match_wait_seconds: int
	var can_match: bool
	var can_cancel: bool
	var cancel_visible: bool

	func _init(
		ladder_status: RocoEdgeLadderStatus,
		ladder_phase: int,
		ladder_match_wait_seconds: int,
		ladder_can_match: bool,
		ladder_can_cancel: bool,
		ladder_cancel_visible: bool
	) -> void:
		status = ladder_status
		phase = ladder_phase
		match_wait_seconds = ladder_match_wait_seconds
		can_match = ladder_can_match
		can_cancel = ladder_can_cancel
		cancel_visible = ladder_cancel_visible


class AccountView extends RefCounted:
	var display_name: String
	var is_vip: bool
	var role: RocoEdgeOfficialRoleSnapshot

	func _init(account_display_name: String, account_is_vip: bool, account_role: RocoEdgeOfficialRoleSnapshot) -> void:
		display_name = account_display_name
		is_vip = account_is_vip
		role = account_role


## The shell's closed page set. The snapshot and the shell share this vocabulary; node
## names and authored actions stay at the scene boundary.
enum Page { LOGIN, ONLINE_CONFLICT, SERVERS, HOME, VERSUS, FREE_PVP, LADDER, SERIES }

var page: int
var status: String
var busy: bool
var directory: ServerDirectory
var wallet: Wallet
var ladder: LadderView
var account: AccountView


func _init(
	snapshot_page: int,
	snapshot_status: String,
	snapshot_busy: bool,
	snapshot_directory: ServerDirectory,
	snapshot_wallet: Wallet,
	snapshot_ladder: LadderView,
	snapshot_account: AccountView
) -> void:
	page = snapshot_page
	status = snapshot_status
	busy = snapshot_busy
	directory = snapshot_directory
	wallet = snapshot_wallet
	ladder = snapshot_ladder
	account = snapshot_account
