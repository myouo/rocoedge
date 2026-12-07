extends RefCounted
class_name RocoEdgeStorageTransfer


## 存储窗口的转移与确认状态：携带、交换、放生、弃养领养和云仓取回共用一条
## 「当前动作」，动作自带它指向的宠物身份。安全码探测和移动回执各有自己的
## 生命周期：探测随动作取消而失效，回执要活过窗口关闭、等延迟回复被消费。
## 这里只保存事实与判断，宿主命令的编排和顺序仍由 `official_storage.gd` 负责。

## 正在做哪种动作。
enum Kind { NONE, TAKE, RELEASE, ABANDONED_ADOPT, CLOUD_RETRIEVE, EXCHANGE }


## 一个动作和它唯一的对象。对象身份只在确认变体里有一份，调用方不再用字符串
## 键重建「当前选中的是谁」。
class Pending:
	var kind: Kind
	var target: RocoEdgeOfficialStorageRoster.SpiritIdentity

	func _init(action_kind: Kind, action_target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> void:
		kind = action_kind
		target = action_target


var pending: Pending = null
## 为当前放生动作发出的安全码探测。它与确认动作分开：超时或选择改变只作废
## 探测，不把尚未确认的放生变成已提交的请求。
var release_probe: RocoEdgeOfficialStorageRoster.SpiritIdentity = null
## Keep the UI receipt pending until the deferred result is consumed, even if
## the view closes. A new Carry click must not steal the previous response.
## The receipt owns the pet the submitted move was about, because the pending
## action is cleared when the request starts; a full-bag answer needs that target
## to offer the replacement picker.
var move_receipt_pending := false
var move_receipt_target: RocoEdgeOfficialStorageRoster.SpiritIdentity = null
## 背包刷新撞上在途请求时置位，等 `bag` 回来再补一次。
var refresh_bag_after_pending := false


func begin(kind: Kind, target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> void:
	pending = Pending.new(kind, target)


func holds(kind: Kind, target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> bool:
	return pending != null and pending.kind == kind and pending.target.matches(target)


func matches_target(target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> bool:
	return pending != null and pending.target.matches(target)


func probe_matches(target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> bool:
	return release_probe != null and release_probe.matches(target)


func clear_probe() -> void:
	release_probe = null


func clear_pending() -> void:
	pending = null


func await_move_receipt(target: RocoEdgeOfficialStorageRoster.SpiritIdentity) -> void:
	move_receipt_pending = true
	move_receipt_target = target


func consume_move_receipt() -> RocoEdgeOfficialStorageRoster.SpiritIdentity:
	var target := move_receipt_target
	move_receipt_pending = false
	move_receipt_target = null
	return target


func clear_move_receipt() -> void:
	move_receipt_pending = false
	move_receipt_target = null


## 取消当前这条确认：动作与安全码探测一起清掉。回执标记不在其中——移动的
## 回执要活过窗口关闭，见 `move_receipt_pending`。
func cancel() -> void:
	pending = null
	release_probe = null


## 安全码探测过期：只收回探测和它对应的未确认放生，不碰在途回执。
func expire_release() -> void:
	if pending != null and pending.kind == Kind.RELEASE:
		pending = null
	release_probe = null
