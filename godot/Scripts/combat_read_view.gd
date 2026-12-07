extends RefCounted
class_name RocoEdgeCombatReadView

## Typed display projection of one combat read or replay frame.
##
## The native host DTOs remain the authority for control plans, tickets and
## media. This view only carries what the combat UI renders, with the same
## record shape as the Rust read model. Every instance is built through
## `from_read` / `from_replay`; fixtures either import a native fixture and use
## the same factories or construct the records directly.


## The live phase, one terminal fact and one presentation, each as its own typed
## record. A phase is absent on a replay frame that has not completed; a finish
## reason and a presentation are absent whenever the host carries none.
class Phase:
	var kind: int

	func _init(value_kind := RocoEdgeCombatPhase.IDLE) -> void:
		kind = value_kind


class Finish:
	var kind: int

	func _init(value_kind: int) -> void:
		kind = value_kind


class Presentation:
	var serial: int

	func _init(p_serial: int) -> void:
		serial = p_serial


class Status:
	var phase: Phase
	var round: int
	var finish: Finish
	var presentation: Presentation

	func _init(
		p_phase: Phase,
		p_round: int,
		p_finish: Finish,
		p_presentation: Presentation
	) -> void:
		phase = p_phase
		round = p_round
		finish = p_finish
		presentation = p_presentation


class ActionState:
	var can_confirm_ready: bool
	var can_use_skill: bool
	var can_capture: bool
	var can_recover: bool
	var can_change_spirit: bool
	var can_escape: bool

	func _init(
		p_can_confirm_ready: bool,
		p_can_use_skill: bool,
		p_can_capture: bool,
		p_can_recover: bool,
		p_can_change_spirit: bool,
		p_can_escape: bool
	) -> void:
		can_confirm_ready = p_can_confirm_ready
		can_use_skill = p_can_use_skill
		can_capture = p_can_capture
		can_recover = p_can_recover
		can_change_spirit = p_can_change_spirit
		can_escape = p_can_escape

	static func neutral() -> ActionState:
		return ActionState.new(false, false, false, false, false, false)


class ViewControls:
	enum ForcedReplacement {
		UNKNOWN,
		NOT_REQUIRED,
		REQUIRED,
	}

	var forced_replacement: ForcedReplacement

	func _init(p_forced_replacement: ForcedReplacement) -> void:
		forced_replacement = p_forced_replacement


class Property:
	var id: int
	var name: String

	func _init(p_id: int, p_name: String) -> void:
		id = p_id
		name = p_name


class EquipmentEffect:
	var attr: int
	var attr_name: String
	var value: int

	func _init(p_attr: int, p_attr_name: String, p_value: int) -> void:
		attr = p_attr
		attr_name = p_attr_name
		value = p_value

	static func empty() -> EquipmentEffect:
		return EquipmentEffect.new(0, "", 0)


class Equipment:
	var equipment_type: int
	var equipment_id: int
	var name: String
	var quality: int
	var base_effect: EquipmentEffect
	var special_effect: EquipmentEffect

	func _init(
		p_equipment_type: int,
		p_equipment_id: int,
		p_name: String,
		p_quality: int,
		p_base_effect: EquipmentEffect,
		p_special_effect: EquipmentEffect
	) -> void:
		equipment_type = p_equipment_type
		equipment_id = p_equipment_id
		name = p_name
		quality = p_quality
		base_effect = p_base_effect
		special_effect = p_special_effect


class Bloodline:
	var id: int
	var name: String
	var description: String
	var has_description: bool
	var raw_level: int

	func _init(
		p_id: int,
		p_name: String,
		p_description: String,
		p_has_description: bool,
		p_raw_level: int
	) -> void:
		id = p_id
		name = p_name
		description = p_description
		has_description = p_has_description
		raw_level = p_raw_level


class GuardianStats:
	var energy: int
	var attack: int
	var defend: int
	var ma: int
	var md: int

	func _init(p_energy: int, p_attack: int, p_defend: int, p_ma: int, p_md: int) -> void:
		energy = p_energy
		attack = p_attack
		defend = p_defend
		ma = p_ma
		md = p_md


class PropertyStages:
	var pa: int
	var pd: int
	var ma: int
	var md: int
	var ve: int
	var sp: int
	var dp: int
	var crit: int

	func _init(
		p_pa: int,
		p_pd: int,
		p_ma: int,
		p_md: int,
		p_ve: int,
		p_sp: int,
		p_dp: int,
		p_crit: int
	) -> void:
		pa = p_pa
		pd = p_pd
		ma = p_ma
		md = p_md
		ve = p_ve
		sp = p_sp
		dp = p_dp
		crit = p_crit

	static func none() -> PropertyStages:
		return PropertyStages.new(0, 0, 0, 0, 0, 0, 0, 0)


## The native intimacy variants. `kind` is the native history kind; only the
## progress and unknown variants carry their own payload, as they do on the wire.
class Intimacy:
	var kind: int

	func _init(value_kind: int) -> void:
		kind = value_kind


class IntimacyProgress extends Intimacy:
	var closeness: int

	func _init(p_closeness: int) -> void:
		super(RocoEdgeCombatHistoryIntimacy.PROGRESS)
		closeness = p_closeness


class IntimacyUnknown extends Intimacy:
	var closeness: int
	var affiliation: int

	func _init(p_closeness: int, p_affiliation: int) -> void:
		super(RocoEdgeCombatHistoryIntimacy.UNKNOWN)
		closeness = p_closeness
		affiliation = p_affiliation


class AbnormalState:
	var kind: int
	var name: String

	func _init(p_kind: int, p_name: String) -> void:
		kind = p_kind
		name = p_name


class FieldStatus:
	var kind: int
	var abnormal_states: Array[int]
	var name: String

	func _init(p_kind: int, p_abnormal_states: Array[int], p_name: String) -> void:
		kind = p_kind
		abnormal_states = p_abnormal_states
		name = p_name


## A named remaining-round count. Null on `Weather` means the host carries no such
## fact; zero is a real count that the HUD already treats as expired.
class RemainingRounds:
	var value: int

	func _init(p_value: int) -> void:
		value = p_value


class Weather:
	var effect: int
	var asset_id: int
	var name: String
	var description: String
	var remaining: RemainingRounds

	func _init(
		p_effect: int,
		p_asset_id: int,
		p_name: String,
		p_description: String,
		p_remaining: RemainingRounds
	) -> void:
		effect = p_effect
		asset_id = p_asset_id
		name = p_name
		description = p_description
		remaining = p_remaining


class Skill:
	var skill_id: int
	var name: String
	var pp_left: int
	var pp_max: int
	var power: String
	var speed: int
	var property: Property
	var damage_type: int
	var description: String
	var description2: String

	func _init(
		p_skill_id: int,
		p_name: String,
		p_pp_left: int,
		p_pp_max: int,
		p_power: String,
		p_speed: int,
		p_property: Property,
		p_damage_type: int,
		p_description: String,
		p_description2: String
	) -> void:
		skill_id = p_skill_id
		name = p_name
		pp_left = p_pp_left
		pp_max = p_pp_max
		power = p_power
		speed = p_speed
		property = p_property
		damage_type = p_damage_type
		description = p_description
		description2 = p_description2


class Spirit:
	var spirit_id: int
	var skin_id: int
	var name: String
	var level: int
	var sex: int
	var current_hp: int
	var max_hp: int
	var properties: Array[Property]
	var intimacy: Intimacy
	var intimacy_label: String
	var intimacy_add_plan: int
	var bloodline: Bloodline
	var equipments: Array[Equipment]
	var abnormal_states: Array[AbnormalState]
	var property_stages: PropertyStages
	var skills: Array[Skill]
	var marks: Array[RocoEdgeCombatReadMark]

	func _init(
		p_spirit_id: int,
		p_skin_id: int,
		p_name: String,
		p_level: int,
		p_sex: int,
		p_current_hp: int,
		p_max_hp: int,
		p_properties: Array[Property],
		p_intimacy: Intimacy,
		p_intimacy_label: String,
		p_intimacy_add_plan: int,
		p_bloodline: Bloodline,
		p_equipments: Array[Equipment],
		p_abnormal_states: Array[AbnormalState],
		p_property_stages: PropertyStages,
		p_skills: Array[Skill],
		p_marks: Array[RocoEdgeCombatReadMark] = []
	) -> void:
		spirit_id = p_spirit_id
		skin_id = p_skin_id
		name = p_name
		level = p_level
		sex = p_sex
		current_hp = p_current_hp
		max_hp = p_max_hp
		properties = p_properties
		intimacy = p_intimacy
		intimacy_label = p_intimacy_label
		intimacy_add_plan = p_intimacy_add_plan
		bloodline = p_bloodline
		equipments = p_equipments
		abnormal_states = p_abnormal_states
		property_stages = p_property_stages
		skills = p_skills
		marks = p_marks


class SideDisplay:
	var guardian_pet: GuardianStats
	var shield_value: int
	var recovery_effect_percent: int
	var locked_enhances: Array[String]
	var field_statuses: Array[FieldStatus]
	var capture_rate_source: RocoEdgeCombatCaptureRateSource

	func _init(
		p_guardian_pet: GuardianStats,
		p_shield_value: int,
		p_recovery_effect_percent: int,
		p_locked_enhances: Array[String],
		p_field_statuses: Array[FieldStatus],
		p_capture_rate_source: RocoEdgeCombatCaptureRateSource = null
	) -> void:
		guardian_pet = p_guardian_pet
		shield_value = p_shield_value
		recovery_effect_percent = p_recovery_effect_percent
		locked_enhances = p_locked_enhances
		field_statuses = p_field_statuses
		capture_rate_source = p_capture_rate_source

	static func empty() -> SideDisplay:
		var locked: Array[String] = []
		var statuses: Array[FieldStatus] = []
		return SideDisplay.new(null, 0, 0, locked, statuses)


class ReadSide:
	var uin: int
	var participant_type: String
	var nickname: String
	var active_position: int
	var spirits: Array[Spirit]
	var display: SideDisplay

	func _init(
		p_uin: int,
		p_participant_type: String,
		p_nickname: String,
		p_active_position: int,
		p_spirits: Array[Spirit],
		p_display: SideDisplay
	) -> void:
		uin = p_uin
		participant_type = p_participant_type
		nickname = p_nickname
		active_position = p_active_position
		spirits = p_spirits
		display = p_display


## Display-only wrapper: the playback projection may override the active
## spirit's HP and abnormal states without mutating the read record.
class ActiveSpirit:
	var position: int
	var spirit: Spirit
	var current_hp: int
	var abnormal_states: Array[AbnormalState]

	func _init(
		p_position: int,
		p_spirit: Spirit,
		p_current_hp: int,
		p_abnormal_states: Array[AbnormalState]
	) -> void:
		position = p_position
		spirit = p_spirit
		current_hp = p_current_hp
		abnormal_states = p_abnormal_states


## Display-only buff row. Not a Rust read-model counterpart.
class BuffRow:
	var name: String
	var icon: String
	var description: String

	func _init(p_name: String, p_icon: String, p_description: String) -> void:
		name = p_name
		icon = p_icon
		description = p_description

	func same_content(other: BuffRow) -> bool:
		return (
			other != null
			and name == other.name
			and icon == other.icon
			and description == other.description
		)


var status: Status
var my_side: ReadSide
var rival_side: ReadSide
var actions: ActionState
var weather: Weather
var view_controls: ViewControls

func _init(
	p_status: Status,
	p_my_side: ReadSide,
	p_rival_side: ReadSide,
	p_actions: ActionState,
	p_weather: Weather,
	p_view_controls: ViewControls
) -> void:
	status = p_status
	my_side = p_my_side
	rival_side = p_rival_side
	actions = p_actions
	weather = p_weather
	view_controls = p_view_controls


static func empty() -> RocoEdgeCombatReadView:
	var no_side: ReadSide = null
	var no_weather: Weather = null
	var no_controls: ViewControls = null
	return new(
		Status.new(Phase.new(RocoEdgeCombatPhase.IDLE), 0, null, null),
		no_side,
		no_side,
		ActionState.neutral(),
		no_weather,
		no_controls
	)


## Production boundary: one immutable native read becomes one display view.
static func from_read(snapshot: RocoEdgeCombatReadSnapshot) -> RocoEdgeCombatReadView:
	if snapshot == null:
		return null
	return new(
		_status_from_native(snapshot.status()),
		_side_from_native(snapshot.my_side()),
		_side_from_native(snapshot.rival_side()),
		_action_state_from_native(snapshot.actions()),
		weather_from_native(snapshot.weather()),
		_view_controls_from_native(snapshot.view_controls())
	)


## Replay frames expose rosters and weather but no decisions.
static func from_replay(frame: RocoEdgeReplayStageView) -> RocoEdgeCombatReadView:
	if frame == null:
		return null
	var finish := frame.finish_reason()
	var phase: Phase = Phase.new(RocoEdgeCombatPhase.FINISHED) if frame.completed() else null
	var terminal: Finish = Finish.new(finish.kind()) if finish != null else null
	var no_controls: ViewControls = null
	return new(
		Status.new(phase, frame.round(), terminal, null),
		_side_from_native(frame.own_side()),
		_side_from_native(frame.rival_side()),
		ActionState.neutral(),
		weather_from_native(frame.weather()),
		no_controls
	)


static func phase_name(value: RocoEdgeCombatPhase) -> String:
	match value.kind():
		RocoEdgeCombatPhase.IDLE: return "idle"
		RocoEdgeCombatPhase.WAITING_START_REPLY: return "waiting_start_reply"
		RocoEdgeCombatPhase.WAITING_FRONTEND_READY: return "waiting_frontend_ready"
		RocoEdgeCombatPhase.WAITING_SERVER_OPENING_RELEASE: return "waiting_server_opening_release"
		RocoEdgeCombatPhase.PLAYING_OPENING: return "playing_opening"
		RocoEdgeCombatPhase.WAITING_PLAYER_ACTION: return "waiting_player_action"
		RocoEdgeCombatPhase.WAITING_ROUND_RESULT: return "waiting_round_result"
		RocoEdgeCombatPhase.PLAYING_ROUND_RESULT: return "playing_round_result"
		RocoEdgeCombatPhase.WAITING_ROUND_RELEASE: return "waiting_round_release"
		RocoEdgeCombatPhase.WAITING_MY_EXTRA_SWITCH: return "waiting_my_extra_switch"
		RocoEdgeCombatPhase.WAITING_OPPONENT_EXTRA_SWITCH: return "waiting_opponent_extra_switch"
		RocoEdgeCombatPhase.FINISHED: return "finished"
		RocoEdgeCombatPhase.ABORTED: return "aborted"
	assert(false, "Unknown typed combat phase")
	return ""


static func weather_from_native(value: RocoEdgeCombatReadWeather) -> Weather:
	if value == null:
		return null
	var remaining := value.remaining_rounds()
	return Weather.new(
		value.effect().kind(),
		value.asset_id(),
		value.name(),
		value.description(),
		RemainingRounds.new(remaining.value()) if remaining != null else null
	)


static func abnormal_state_from_native(value: RocoEdgeCombatReadStatus) -> AbnormalState:
	if value == null:
		return null
	return AbnormalState.new(value.kind().kind(), value.name())


static func participant_type_name(value: RocoEdgeCombatHistoryParticipantType) -> String:
	match value.kind():
		RocoEdgeCombatHistoryParticipantType.PLAYER: return "player"
		RocoEdgeCombatHistoryParticipantType.OBJECT: return "object"
		RocoEdgeCombatHistoryParticipantType.BOSS: return "boss"
		RocoEdgeCombatHistoryParticipantType.NON_PLAYER: return "non_player"
		RocoEdgeCombatHistoryParticipantType.HOME_SPIRIT: return "home_spirit"
		RocoEdgeCombatHistoryParticipantType.NON_PLAYER8: return "non_player8"
		RocoEdgeCombatHistoryParticipantType.NON_PLAYER9: return "non_player9"
		RocoEdgeCombatHistoryParticipantType.NON_PLAYER17: return "non_player17"
		RocoEdgeCombatHistoryParticipantType.NON_PLAYER21: return "non_player21"
	assert(false, "Unknown typed combat participant type")
	return ""


static func locked_enhance_name(value: RocoEdgeCombatHistoryLockedEnhance) -> String:
	match value.kind():
		RocoEdgeCombatHistoryLockedEnhance.PHYSICAL_ATTACK: return "physical_attack"
		RocoEdgeCombatHistoryLockedEnhance.PHYSICAL_DEFENSE: return "physical_defense"
		RocoEdgeCombatHistoryLockedEnhance.MAGIC_ATTACK: return "magic_attack"
		RocoEdgeCombatHistoryLockedEnhance.MAGIC_DEFENSE: return "magic_defense"
		RocoEdgeCombatHistoryLockedEnhance.SPEED: return "speed"
		RocoEdgeCombatHistoryLockedEnhance.ACCURACY: return "accuracy"
		RocoEdgeCombatHistoryLockedEnhance.EVASION: return "evasion"
		RocoEdgeCombatHistoryLockedEnhance.CRITICAL: return "critical"
	assert(false, "Unknown typed combat locked enhance")
	return ""


static func _status_from_native(value: RocoEdgeCombatStatusSnapshot) -> Status:
	var presentation := value.presentation()
	var finish := value.finish_reason()
	return Status.new(
		Phase.new(value.phase().kind()),
		value.round(),
		Finish.new(finish.kind()) if finish != null else null,
		Presentation.new(presentation.serial()) if presentation != null else null
	)


static func _action_state_from_native(value: RocoEdgeCombatReadActionState) -> ActionState:
	if value == null:
		return ActionState.neutral()
	return ActionState.new(
		value.can_confirm_ready(),
		value.can_use_skill(),
		value.can_capture(),
		value.can_recover(),
		value.can_change_spirit(),
		value.can_escape()
	)


static func _view_controls_from_native(value: RocoEdgeCombatReadViewControls) -> ViewControls:
	if value == null:
		return null
	return ViewControls.new(
		ViewControls.ForcedReplacement.REQUIRED if value.forced_replacement() else ViewControls.ForcedReplacement.NOT_REQUIRED
	)


static func _side_from_native(value: RocoEdgeCombatReadSide) -> ReadSide:
	if value == null:
		var no_side: ReadSide = null
		return no_side
	var spirits: Array[Spirit] = []
	for item: RocoEdgeCombatReadSpirit in value.spirits():
		var spirit: Spirit = _spirit_from_native(item) if item != null else null
		spirits.append(spirit)
	return ReadSide.new(
		value.uin(),
		participant_type_name(value.participant_type()),
		value.nickname(),
		value.active_position(),
		spirits,
		_side_display_from_native(value.display())
	)


static func _side_display_from_native(value: RocoEdgeCombatReadSideDisplay) -> SideDisplay:
	if value == null:
		return SideDisplay.empty()
	var locked: Array[String] = []
	for item: RocoEdgeCombatHistoryLockedEnhance in value.locked_enhances():
		locked.append(locked_enhance_name(item))
	var statuses: Array[FieldStatus] = []
	for item: RocoEdgeCombatReadFieldStatus in value.field_statuses():
		statuses.append(_field_status_from_native(item))
	var guardian := value.guardian_pet()
	var guardian_stats: GuardianStats = _guardian_from_native(guardian) if guardian != null else null
	var capture_source: RocoEdgeCombatCaptureRateSource = value.capture_rate_source()
	return SideDisplay.new(
		guardian_stats,
		value.shield_value(),
		value.recovery_effect_percent(),
		locked,
		statuses,
		capture_source
	)


static func _field_status_from_native(value: RocoEdgeCombatReadFieldStatus) -> FieldStatus:
	var states: Array[int] = []
	for item: RocoEdgeCombatHistoryAbnormalState in value.abnormal_states():
		states.append(item.kind())
	return FieldStatus.new(value.kind().kind(), states, value.name())


static func _guardian_from_native(value: RocoEdgeCombatHistoryGuardianPetStats) -> GuardianStats:
	return GuardianStats.new(
		value.energy(),
		value.attack(),
		value.defend(),
		value.ma(),
		value.md()
	)


static func _spirit_from_native(value: RocoEdgeCombatReadSpirit) -> Spirit:
	if value == null:
		var no_spirit: Spirit = null
		return no_spirit
	var properties: Array[Property] = []
	for item: RocoEdgeCombatReadProperty in value.properties():
		properties.append(_property_from_native(item))
	var equipments: Array[Equipment] = []
	for item: RocoEdgeCombatReadEquipment in value.equipments():
		var equipment: Equipment = _equipment_from_native(item) if item != null else null
		equipments.append(equipment)
	var states: Array[AbnormalState] = []
	for item: RocoEdgeCombatReadStatus in value.abnormal_states():
		states.append(abnormal_state_from_native(item))
	var skills: Array[Skill] = []
	for item: RocoEdgeCombatReadSkill in value.skills():
		skills.append(_skill_from_native(item))
	var bloodline := value.bloodline()
	var stages := value.property_stages()
	var bloodline_value: Bloodline = _bloodline_from_native(bloodline) if bloodline != null else null
	var stages_value: PropertyStages = _property_stages_from_native(stages) if stages != null else null
	return Spirit.new(
		value.spirit_id(),
		value.skin_id(),
		value.name(),
		value.level(),
		int(value.sex().kind()),
		value.current_hp(),
		value.max_hp(),
		properties,
		_intimacy_from_native(value.intimacy()),
		value.intimacy_label(),
		value.intimacy_add_plan(),
		bloodline_value,
		equipments,
		states,
		stages_value,
		skills,
		value.marks()
	)


static func _property_from_native(value: RocoEdgeCombatReadProperty) -> Property:
	return Property.new(value.id(), value.name())


static func _equipment_from_native(value: RocoEdgeCombatReadEquipment) -> Equipment:
	var special := value.special_effect()
	var special_effect: EquipmentEffect = _equipment_effect_from_native(special) if special != null else null
	return Equipment.new(
		value.equipment_type(),
		value.equipment_id(),
		value.name(),
		value.quality(),
		_equipment_effect_from_native(value.base_effect()),
		special_effect
	)


static func _equipment_effect_from_native(value: RocoEdgeCombatReadEquipmentEffect) -> EquipmentEffect:
	if value == null:
		return EquipmentEffect.empty()
	return EquipmentEffect.new(value.attr(), value.attr_name(), value.value())


static func _bloodline_from_native(value: RocoEdgeCombatReadBloodline) -> Bloodline:
	var description := value.description()
	return Bloodline.new(
		value.id(),
		value.name(),
		description.value() if description != null else "",
		description != null,
		value.raw_level()
	)


static func _property_stages_from_native(value: RocoEdgeCombatHistorySpiritPropertyStages) -> PropertyStages:
	return PropertyStages.new(
		value.pa(),
		value.pd(),
		value.ma(),
		value.md(),
		value.ve(),
		value.sp(),
		value.dp(),
		value.crit()
	)


static func _intimacy_from_native(value: RocoEdgeCombatHistoryIntimacy) -> Intimacy:
	if value == null:
		return null
	match value.kind():
		RocoEdgeCombatHistoryIntimacy.PROGRESS:
			return IntimacyProgress.new(value.progress_payload().closeness())
		RocoEdgeCombatHistoryIntimacy.CLOSE:
			return Intimacy.new(RocoEdgeCombatHistoryIntimacy.CLOSE)
		RocoEdgeCombatHistoryIntimacy.NEVER_LEAVE:
			return Intimacy.new(RocoEdgeCombatHistoryIntimacy.NEVER_LEAVE)
		RocoEdgeCombatHistoryIntimacy.INSEPARABLE:
			return Intimacy.new(RocoEdgeCombatHistoryIntimacy.INSEPARABLE)
		RocoEdgeCombatHistoryIntimacy.SOULMATE:
			return Intimacy.new(RocoEdgeCombatHistoryIntimacy.SOULMATE)
		RocoEdgeCombatHistoryIntimacy.FRIENDLY:
			return Intimacy.new(RocoEdgeCombatHistoryIntimacy.FRIENDLY)
		RocoEdgeCombatHistoryIntimacy.UNKNOWN:
			var unknown := value.unknown_payload()
			return IntimacyUnknown.new(unknown.closeness(), unknown.affiliation())
	assert(false, "Unknown typed combat intimacy")
	return null


static func _skill_from_native(value: RocoEdgeCombatReadSkill) -> Skill:
	var property := value.property()
	var skill_property: Property = _property_from_native(property) if property != null else null
	return Skill.new(
		value.skill_id(),
		value.name(),
		value.pp_left(),
		value.pp_max(),
		value.power(),
		value.speed(),
		skill_property,
		value.damage_type(),
		value.description(),
		value.description2()
	)
