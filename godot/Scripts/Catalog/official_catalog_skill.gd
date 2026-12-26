extends RefCounted
class_name RocoEdgeCatalogSkill

## One official skill. `power_text` keeps the official free text as its single source; the
## display label never comes from a second independently mutable numeric field. Speed keeps an
## explicit presence flag because zero is a meaningful value for some status moves.

var found := false
var id := 0
var name := ""
## Zero is never a valid effect asset id; `has_resource_id` distinguishes genuine absence
## from a present asset route.
var has_resource_id := false
var resource_id := 0
var damage_type := 0
var attack_type := 0
var has_speed := false
var speed := 0
var pp_max := 0
var description := ""
var element_id := 0
var power_text := ""


func _init(
	skill_found: bool,
	skill_id: int,
	skill_name: String,
	skill_resource_id: int,
	skill_damage_type: int,
	skill_attack_type: int,
	skill_has_speed: bool,
	skill_speed: int,
	skill_pp_max: int,
	skill_description: String,
	skill_element_id: int,
	skill_power_text: String = ""
) -> void:
	found = skill_found
	id = skill_id
	name = skill_name
	has_resource_id = skill_resource_id > 0
	resource_id = skill_resource_id
	damage_type = skill_damage_type
	attack_type = skill_attack_type
	has_speed = skill_has_speed
	speed = skill_speed
	pp_max = skill_pp_max
	description = skill_description
	element_id = skill_element_id
	power_text = skill_power_text


func power_label() -> String:
	return power_text if not power_text.is_empty() else "--"


static func empty() -> RocoEdgeCatalogSkill:
	return RocoEdgeCatalogSkill.new(false, 0, "", 0, 0, 0, false, 0, 0, "", 0, "")
