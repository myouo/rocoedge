extends RefCounted
class_name RocoEdgeCombatDiagnostics

## Bounded, view-owned diagnostic state. No snapshots, actor names or account IDs
## are retained. Formatting is for the external log sink, never a game contract.
enum Slot { READ, READ_PROJECTION, OWN_ROSTER, RIVAL_ROSTER, LAYOUT, REQUEST, MEDIA, FAILURE, OPENING }
const WINDOW_MSEC := 10000
const LIMITS := [4, 4, 12] # failures, lifecycle, opt-in detail, per owning view

class Observation extends RefCounted:
	var signature := ""
	var emitted := false

class Budget extends RefCounted:
	var started := -1
	var count := 0
	var suppressed := 0

var _host_ref: WeakRef
var _view := ""
var _observations: Array[Observation] = []
var _budgets: Array[Budget] = []
var _clock: Callable = Time.get_ticks_msec


func bind(host: Variant, view: String) -> void:
	_host_ref = weakref(host) if is_instance_valid(host) else null
	_view = view
	_observations.clear()
	_budgets.clear()
	for _index in range(Slot.size()): _observations.append(Observation.new())
	for _index in range(LIMITS.size()): _budgets.append(Budget.new())


func enabled(level: int) -> bool:
	var host: Variant = _host_ref.get_ref() if _host_ref != null else null
	return is_instance_valid(host) and host.has_method("combat_diagnostic_enabled") and host.combat_diagnostic_enabled(level)


func changed(slot: Slot, signature: String, level: int, event: String, message: String) -> void:
	if _observations.is_empty(): return
	var observation := _observations[slot]
	signature = signature.left(2048)
	if observation.signature != signature:
		observation.signature = signature
		observation.emitted = false
	if observation.emitted or not enabled(level): return
	# A throttled transition counts once, rather than once per rendering receipt.
	observation.emitted = true
	write(level, event, message)


func write(level: int, event: String, message: String) -> void:
	if not enabled(level) or _budgets.is_empty(): return
	var group := 0 if level <= RocoEdgeRuntimeLogLevel.WARN else (1 if level == RocoEdgeRuntimeLogLevel.INFO else 2)
	var budget := _budgets[group]
	var now := int(_clock.call())
	if budget.started < 0 or now - budget.started >= WINDOW_MSEC:
		budget.started = now
		budget.count = 0
	if budget.count >= LIMITS[group]:
		budget.suppressed += 1
		return
	budget.count += 1
	var suffix := " suppressed=%d" % budget.suppressed if budget.suppressed > 0 else ""
	budget.suppressed = 0
	var host: Variant = _host_ref.get_ref() if _host_ref != null else null
	if is_instance_valid(host):
		host.report_combat_diagnostic(level, "event=%s view=%s %s%s" % [event, _view, message.left(2048).replace("\n", "\\n").replace("\r", "\\r"), suffix])


func roster(snapshot: RocoEdgeCombatInspectorSnapshot, own: bool) -> void:
	var slot := Slot.OWN_ROSTER if own else Slot.RIVAL_ROSTER
	var side := "own" if own else "rival"
	var state := snapshot.state() if snapshot != null else RocoEdgeCombatInspectorSnapshot.EMPTY
	if state == RocoEdgeCombatInspectorSnapshot.FAILED:
		var reason := str(snapshot.error_message())
		changed(slot, "failed:" + reason, RocoEdgeRuntimeLogLevel.WARN, "inspector_failed", "side=%s reason=%s" % [side, reason])
		return
	# Unknown observations are normal evidence gaps, not warnings. Avoid querying
	# every pet's metadata unless the user has explicitly requested detail.
	if not enabled(RocoEdgeRuntimeLogLevel.DEBUG):
		if not _observations.is_empty(): _observations[slot].signature = "healthy"
		return
	var slots: Array[RocoEdgeCombatInspectorSlot] = []
	if snapshot != null:
		slots = snapshot.slots()
	var observed := 0
	var pp_known := 0
	var stages_known := 0
	var active := 0
	for entry: RocoEdgeCombatInspectorSlot in slots:
		if entry.is_active(): active = entry.position()
		var pet: RocoEdgeCombatInspectorPet = entry.pet()
		if pet == null: continue
		observed += 1
		if pet.has_pp_ratio(): pp_known += 1
		if pet.property_stages() != null: stages_known += 1
	var signature := "%d/%d/%d/%d/%d" % [state, observed, active, pp_known, stages_known]
	changed(slot, signature, RocoEdgeRuntimeLogLevel.DEBUG, "inspector_state", "side=%s state=%d observed=%d active=%d ppKnown=%d stagesKnown=%d" % [side, state, observed, active, pp_known, stages_known])
