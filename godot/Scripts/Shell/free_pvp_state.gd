extends RefCounted
class_name RocoEdgeShellFreePvpState


## 自由对战（绿野擂台）的两条读取、邀请复查与回执协议。两条读取发布同一个玩家视图，
## 所以必须串行：一条在途时另一条排队，完成方负责叫下一次。这里只记状态与
## 「这条回执由谁收尾」，宿主命令与视图仍由 `official_shell.gd` 发出。

## 队列里下一次该发的读取。
enum Next { NONE, SYNC, SNAPSHOT }

## 一条回执该收尾哪条读取。界面文字与命令提交仍在协调器。
enum Effect { NONE, SYNC_FINISHED, SNAPSHOT_FINISHED }

## 宿主回执里的操作号，与 `RocoEdgeRuntimeHost` 的自由对战命令一一对应。
const FREE_PVP_ENTER_ARENA := 0
const FREE_PVP_REFRESH_ARENA := 1
const FREE_PVP_CHALLENGE := 2
const FREE_PVP_ACCEPT_INVITE := 4
const FREE_PVP_READ_INVITE := 3
const FREE_PVP_REJECT_INVITE := 5
const FREE_PVP_REQUEST_ARENA_PLAYERS := 6
const FREE_PVP_CANCEL_WAITING := 7

var sync_in_flight := false
var sync_queued := false
var snapshot_in_flight := false
var snapshot_queued := false
## 上一次同步失败的原因，下一次成功读取才清掉。
var sync_error := ""
## 邀请的名字缺失时要再读一次待处理邀请；这是那次重读的闩。
var invite_recheck := false


func reset() -> void:
	sync_in_flight = false
	sync_queued = false
	snapshot_in_flight = false
	snapshot_queued = false
	sync_error = ""
	invite_recheck = false


## 有读取在途时，新请求只能排队。
func busy() -> bool:
	return sync_in_flight or snapshot_in_flight


## 离开页面时两条队列一起丢，在途请求的回执仍会落到 `_finish_*`。
func drop_queue() -> void:
	sync_queued = false
	snapshot_queued = false


## 取出下一次该发的读取并清掉它的排队位；同步优先，与原来的 if/elif 同序。
func take_next() -> Next:
	if sync_queued:
		sync_queued = false
		return Next.SYNC
	if snapshot_queued:
		snapshot_queued = false
		return Next.SNAPSHOT
	return Next.NONE


## 成功回执：同步完成后总要把权威快照排上，其余命令不动队列。
func completed(operation: int) -> Effect:
	match operation:
		FREE_PVP_REQUEST_ARENA_PLAYERS:
			sync_error = ""
			snapshot_queued = true
			return Effect.SYNC_FINISHED
		FREE_PVP_REFRESH_ARENA:
			return Effect.SNAPSHOT_FINISHED
	return Effect.NONE


## 失败回执：读取失败同样要放行下一条，邀请重读失败则落下闩。
func failed(operation: int) -> Effect:
	match operation:
		FREE_PVP_READ_INVITE:
			invite_recheck = false
		FREE_PVP_REQUEST_ARENA_PLAYERS:
			return Effect.SYNC_FINISHED
		FREE_PVP_REFRESH_ARENA:
			return Effect.SNAPSHOT_FINISHED
	return Effect.NONE
