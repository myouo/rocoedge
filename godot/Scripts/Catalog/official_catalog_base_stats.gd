extends RefCounted
class_name RocoEdgeCatalogBaseStats

## The six official base stats a species page prints by name. The shared definition answers
## them individually, so a zero here is a real value rather than a missing block.

var present := false
var hp := 0.0
var attack := 0.0
var defense := 0.0
var magic_attack := 0.0
var magic_defense := 0.0
var speed := 0.0


func _init(
	stats_present: bool,
	stats_hp: float,
	stats_attack: float,
	stats_defense: float,
	stats_magic_attack: float,
	stats_magic_defense: float,
	stats_speed: float
) -> void:
	present = stats_present
	hp = stats_hp
	attack = stats_attack
	defense = stats_defense
	magic_attack = stats_magic_attack
	magic_defense = stats_magic_defense
	speed = stats_speed


static func empty() -> RocoEdgeCatalogBaseStats:
	return RocoEdgeCatalogBaseStats.new(false, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
