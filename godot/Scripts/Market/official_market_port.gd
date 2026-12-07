extends RocoEdgeCatalogPort
class_name RocoEdgeMarketPort

## The 洛克贝集市's host contract: one whole shelf per `(tab, page)` and one purchase.

signal page_ready(page: RocoEdgeOfficialMarketPage)
signal purchased(purchase: RocoEdgeOfficialPurchaseReceipt)


func query(_tab: int, _tag: int) -> bool:
	return false


## 单件：买 `count` 份。回执是宿主的准入决定，窗口据此说明为什么没发出去。
func buy_quantity(_index: int, _count: int) -> RocoEdgeRequestAdmission:
	return null


## 套装：`components` 是套装内的零基部件位置，按点选顺序；CGI 的 1 起写法由宿主负责。
func buy_components(_index: int, _components: PackedInt32Array) -> RocoEdgeRequestAdmission:
	return null


## 旧入口：`sub_index` 非空表示套装部件（1 起位置、`|` 分隔），空串表示单件。
func buy(_index: int, _count: int, _sub_index: String) -> bool:
	return false
