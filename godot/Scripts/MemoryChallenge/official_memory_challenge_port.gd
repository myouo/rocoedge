extends RefCounted
class_name RocoEdgeMemoryChallengePort

## 回忆挑战赛窗口的宿主契约。生产适配器是唯一读到扩展原生记录的 GDScript；检查可以给窗口
## 绑定自己的替身。
##
## 回复保持 `RefCounted`，因为窗口只读投影出来的字段，检查也自己构造同样的记录；在这里再镜像
## 一层 GDScript 记录不会收窄任何东西。失败信号带操作号，窗口按操作区分文案与是否回显。

signal info_ready(info: RefCounted)
signal match_ready(matched: RefCounted)
signal cancel_completed()
signal battle_result_received(result: RefCounted)
signal combat_finished()
signal request_failed(operation: int, error: RocoEdgeRuntimeError)
## 一键恢复复用共享的「恢复全部宠物」命令，完成与失败各自回报，窗口只负责提示。意见反馈
## 不进端口：它由窗口直接交给外壳打开浏览器。
signal recovery_completed()
signal recovery_failed(message: String)


func detach() -> void:
	pass


## 资产适配器（`RocoEdgeOfficialRemoteImage`）要绑的宿主。没有宿主时窗口的六个头像保持空槽。
func assets() -> Object:
	return null


func query_info() -> RocoEdgeRequestAdmission:
	return null


func start_match() -> RocoEdgeRequestAdmission:
	return null


func cancel_match() -> RocoEdgeRequestAdmission:
	return null


func start_battle() -> RocoEdgeRequestAdmission:
	return null


func take_battle_result() -> RocoEdgeRequestAdmission:
	return null


func pending(operation: int) -> bool:
	return false


## 官方 `recoveryButton` 只在 VIP 的第 1 帧带按钮；这个命令与系别赛的是同一条
## `SpiritBagRecoverAllSpiritsSpec`，服务端自己校验 VIP。
func recover_spirits() -> bool:
	return false


## VIP 判断：角色详情优先，名单还没到时退回宠物容量记录。端口存在时总能回答。
func account_vip() -> bool:
	return false


## 禁赛名单的官方名字。空串表示静态资料里没有这个 id，窗口用 `#id` 显示，不猜名字。
func spirit_name(_spirit_id: int) -> String:
	return ""


func skill_name(_skill_id: int) -> String:
	return ""
