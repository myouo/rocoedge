extends RefCounted
class_name RocoEdgeSpiritBookChain


## The 图鉴 evolution chain's rules and field geometry: the family as a main run plus the runs
## that fork off its end, and where `ComplexLink` places each row. It reads no node and no host;
## the caller hands over the evolution table through `targets`.
##
## `ComplexLink` lays a family out as the main row -- the run of forms that each have exactly one
## successor -- followed by one row per branch at the fork, and slides the whole thing left as the
## family grows: `x = (330 - 60*level - 30*(level-1) + 60) / 2 - 10`, where `level` is the main
## row's own count plus the longest branch's, which is what `SpiritLinkVO.updataState` adds up.
const LINK_FIELD_WIDTH := 330.0
const LINK_FIELD_HEIGHT := 260.0
const LINK_SLOT := 60.0
const LINK_GUTTER := 30.0
const LINK_PITCH := LINK_SLOT + LINK_GUTTER
const LINK_MAIN_Y := 100.0
const LINK_BRANCH_INSET := 30.0
const LINK_CONNECTOR_X := -45.0
## A cycle in the species table would otherwise never end a run along the chain. The widest
## family in the table is four forms, and the field itself is authored wider than that.
const MAX_FAMILY_FORMS := 16


## The family as a main run plus the rows that fork off its end.
class Runs:
	var main: PackedInt32Array
	var branches: Array[PackedInt32Array]

	func _init(runs_main: PackedInt32Array, runs_branches: Array[PackedInt32Array]) -> void:
		main = runs_main
		branches = runs_branches


## The family as a main run plus the runs that fork off its end, which is the shape
## `DataProxy.getLinkByID` hands `ComplexLink`. `targets` answers one species' evolution ids.
static func runs(root_id: int, targets: Callable) -> Runs:
	var main := PackedInt32Array()
	var branches: Array[PackedInt32Array] = []
	if root_id > 0:
		main = _linear_run(root_id, targets)
		for target: int in targets.call(main[main.size() - 1]):
			branches.append(_linear_run(target, targets))
	return Runs.new(main, branches)


## The run of forms from `spirit_id` that each have exactly one successor. It stops on the
## first form that has none or several, which is where a branch row would start.
static func _linear_run(spirit_id: int, targets: Callable) -> PackedInt32Array:
	var run := PackedInt32Array()
	var node_id := spirit_id
	while node_id > 0 and run.size() < MAX_FAMILY_FORMS:
		run.append(node_id)
		var next: Array[int] = targets.call(node_id)
		if next.size() != 1:
			break
		node_id = next[0]
	return run


## Where `ComplexLink` puts branch row `row` of `rows`: `(row+1) * CON_Heigh / (rows+1)`, kept
## in the `int` the client keeps it in.
static func branch_row_origin(row: int, rows: int) -> float:
	return float(int((row + 1) * (LINK_FIELD_HEIGHT / (rows + 1))))
