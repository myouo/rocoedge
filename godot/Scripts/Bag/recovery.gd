extends RefCounted
class_name RocoEdgeBagRecovery


## 背包的恢复状态：自动恢复和单只宠物恢复各有一张在途票据，报价在确认前由这里
## 保管。宿主命令、弹窗文案和刷新顺序仍由 `official_bag.gd` 负责。

enum QuoteOutcome { IGNORED, AUTO_CONFIRM, CONFIRM, NOT_NEEDED }

var _quote: RocoEdgeSpiritRecoveryQuote
var _quote_ticket: RocoEdgeRequestTicket
var _auto_ticket: RocoEdgeRequestTicket


func auto_pending() -> bool:
	return _auto_ticket != null


func set_auto(ticket: RocoEdgeRequestTicket) -> void:
	_auto_ticket = ticket


func clear_auto() -> void:
	_auto_ticket = null


func busy() -> bool:
	return _quote_ticket != null


func cancel() -> void:
	_quote_ticket = null
	_quote = null


func clear_quote() -> void:
	_quote = null


func accept_auto(request_id: int) -> bool:
	if _auto_ticket == null or request_id != _auto_ticket.request_id():
		return false
	_auto_ticket = null
	return true


func preview(ticket: RocoEdgeRequestTicket) -> void:
	_quote = null
	_quote_ticket = ticket


func quote() -> RocoEdgeSpiritRecoveryQuote:
	return _quote


## 关闭的窗口不消费报价：票据留着，下一次打开仍然可以确认。
func accepts_quote(request_id: int, is_visible: bool) -> bool:
	if not is_visible or _quote_ticket == null or request_id != _quote_ticket.request_id():
		return false
	_quote_ticket = null
	return true


func take_quote(value: RocoEdgeSpiritRecoveryQuote) -> QuoteOutcome:
	_quote = value
	match value.method():
		RocoEdgeSpiritRecoveryQuote.VIP_ALL:
			return QuoteOutcome.AUTO_CONFIRM
		RocoEdgeSpiritRecoveryQuote.COIN_SINGLE:
			return QuoteOutcome.CONFIRM
		_:
			_quote = null
			return QuoteOutcome.NOT_NEEDED


func can_confirm() -> bool:
	return _quote != null and _quote_ticket == null


func begin_confirm(ticket: RocoEdgeRequestTicket) -> void:
	_quote_ticket = ticket
	_quote = null


## `recover_all` 的完成回执可能从 roster 或 command-completed 两条路到达。
func complete(request_id: int) -> bool:
	if _quote_ticket == null or request_id != _quote_ticket.request_id():
		return false
	_quote_ticket = null
	_quote = null
	return true


func fail(operation: int, request_id: int) -> bool:
	var ticket := _auto_ticket if operation == RocoEdgeRequestOperation.AUTO_RECOVER else _quote_ticket
	if ticket == null or request_id != ticket.request_id():
		return false
	if operation == RocoEdgeRequestOperation.AUTO_RECOVER:
		_auto_ticket = null
	else:
		_quote_ticket = null
	_quote = null
	return true
