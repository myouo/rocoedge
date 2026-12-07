extends RefCounted
class_name RocoEdgeOfficialStorageRoster


## A storage pet's identity is the pair the server uses to name one instance. It travels
## as one value so a selection, a pending transfer and a confirmation cannot disagree
## about which pet they mean, and so no caller has to rebuild a textual key.
class SpiritIdentity:
	var id: int
	var caught_time: int

	func _init(spirit_id: int, spirit_caught_time: int) -> void:
		id = spirit_id
		caught_time = spirit_caught_time

	func matches(other: SpiritIdentity) -> bool:
		return other != null and id == other.id and caught_time == other.caught_time

	func _to_string() -> String:
		return "%d:%d" % [id, caught_time]


## The fields every storage snapshot shares. The normal and cloud snapshots are distinct
## responsibilities -- a cloud row carries no storage time, skin or bloodline -- so they
## subclass this common projection rather than pretending the missing fields are zero.
class Row:
	var identity: SpiritIdentity
	var level: int
	var sex: int

	func _init(row_identity: SpiritIdentity, row_level: int, row_sex: int) -> void:
		identity = row_identity
		level = row_level
		sex = row_sex

	func matches(other: SpiritIdentity) -> bool:
		return identity != null and identity.matches(other)


## A normal storage or abandoned-storage row. Both snapshots use the same native DTO and
## expose the same responsibilities, so this one record owns them.
class SpiritRow:
	extends Row
	var storage_time: int
	var skin_flag: int
	var talent_type: int
	var talent_level: int

	func _init(
		row_identity: SpiritIdentity, row_storage_time: int, row_level: int, row_sex: int,
		row_skin_flag: int, row_talent_type: int, row_talent_level: int
	) -> void:
		super(row_identity, row_level, row_sex)
		storage_time = row_storage_time
		skin_flag = row_skin_flag
		talent_type = row_talent_type
		talent_level = row_talent_level

	func visual_id() -> int:
		return RocoEdgeResourceKey.spirit_visual_id(identity.id, skin_flag)


## A 云仓 row: identity, level, sex and the one extra field that snapshot carries. It is
## not a normal row with empty values; the detail presenter branches on this type.
class CloudSpiritRow:
	extends Row
	var temperament: int

	func _init(row_identity: SpiritIdentity, row_level: int, row_sex: int, row_temperament: int) -> void:
		super(row_identity, row_level, row_sex)
		temperament = row_temperament


class StorageSortRow:
	var spirit: Row
	var ordinal: int
	var level: int
	var storage_time: int
	var height: float
	var weight: float

	func _init(value: Row, source_ordinal: int, source_storage_time: int, measured_height: float, measured_weight: float) -> void:
		spirit = value
		ordinal = source_ordinal
		level = value.level
		storage_time = source_storage_time
		height = measured_height
		weight = measured_weight


## The record factories stay at file scope rather than on the inner classes they build.
## As inner-class static factories they kept the presenter scripts that statically
## reference these records alive until shutdown; the file-scope form does not.
static func spirit_identity(spirit_id: int, spirit_caught_time: int) -> SpiritIdentity:
	# A row without a species id names no pet; reject it at this boundary rather than
	# letting a zero id flow into selection or a host mutation.
	if spirit_id <= 0:
		return null
	return SpiritIdentity.new(spirit_id, spirit_caught_time)


static func spirit_row(
	row_id: int, row_caught_time: int, row_storage_time: int, row_level: int,
	row_sex: int, row_skin_flag: int, row_talent_type: int, row_talent_level: int
) -> SpiritRow:
	var row_identity := spirit_identity(row_id, row_caught_time)
	if row_identity == null:
		return null
	return SpiritRow.new(
		row_identity, row_storage_time, row_level, row_sex, row_skin_flag,
		row_talent_type, row_talent_level)


static func cloud_spirit_row(
	row_id: int, row_caught_time: int, row_level: int, row_sex: int, row_temperament: int
) -> CloudSpiritRow:
	var row_identity := spirit_identity(row_id, row_caught_time)
	if row_identity == null:
		return null
	return CloudSpiritRow.new(row_identity, row_level, row_sex, row_temperament)


## The normal and abandoned snapshots use the same native DTO. One conversion keeps every
## later index typed and rejects a DTO the server could not legitimately send.
static func normal_row(value: RocoEdgeStorageSpirit) -> SpiritRow:
	var row := spirit_row(
		int(value.id()), int(value.caught_time()), int(value.storage_time()), int(value.level()),
		int(value.sex()), int(value.skin_flag()), int(value.talent_type()), int(value.talent_level()))
	if row == null:
		push_error("Storage snapshot contained a row without a species id")
	return row


static func normal_rows(values: Array[RocoEdgeStorageSpirit]) -> Array[Row]:
	var result: Array[Row] = []
	for value: RocoEdgeStorageSpirit in values:
		var row := normal_row(value)
		if row != null:
			result.append(row)
	return result


static func cloud_row(value: RocoEdgeCloudStorageSpirit) -> CloudSpiritRow:
	var row := cloud_spirit_row(
		int(value.id()), int(value.caught_time()), int(value.level()), int(value.sex()),
		int(value.temperament()))
	if row == null:
		push_error("Cloud storage snapshot contained a row without a species id")
	return row


static func cloud_rows(values: Array[RocoEdgeCloudStorageSpirit]) -> Array[Row]:
	var result: Array[Row] = []
	for value: RocoEdgeCloudStorageSpirit in values:
		var row := cloud_row(value)
		if row != null:
			result.append(row)
	return result


static func find(rows: Array[Row], wanted: SpiritIdentity) -> Row:
	if wanted == null:
		return null
	for row: Row in rows:
		if row != null and row.matches(wanted):
			return row
	return null


static func sort(rows: Array[StorageSortRow], mode: int) -> void:
	# An already ordered source needs no re-sort. Check it with the same total
	# comparator so tie ordering and missing measurements remain unchanged.
	for index in range(1, rows.size()):
		if row_before(rows[index], rows[index - 1], mode):
			rows.sort_custom(row_before.bind(mode))
			return


static func row_before(left: StorageSortRow, right: StorageSortRow, mode: int) -> bool:
	match mode:
		2:
			if left.level != right.level: return left.level > right.level
		4:
			if left.height != right.height: return left.height > right.height
		5:
			if left.weight != right.weight: return left.weight > right.weight
		_:
			if left.storage_time != right.storage_time: return left.storage_time > right.storage_time
	return left.ordinal < right.ordinal
