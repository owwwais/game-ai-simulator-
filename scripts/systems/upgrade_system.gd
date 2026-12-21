class_name UpgradeSystem
extends Node
## Manages the upgrade tree: resource costs, prerequisites, chapter/condition gates,
## one-time purchase effects, and persistent stacked modifiers (e.g. data_gain_mult * 1.5).
## Completely decoupled from UI nodes.

signal upgrade_purchased(upgrade_id: String, upgrade_def: Dictionary, effect_result: Dictionary)
signal modifiers_changed(modifiers: Dictionary)
signal upgrades_reset

const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")

var state: Node = null
var content_db: Node = null

var purchased: Dictionary = {}
var purchase_order: Array[String] = []
var _combined_modifiers: Dictionary = {}


func _ready() -> void:
	if state == null and has_node("/root/GameState"):
		state = get_node("/root/GameState")
	if content_db == null and has_node("/root/ContentDB"):
		content_db = get_node("/root/ContentDB")


func setup(p_state: Node, p_content_db: Node) -> void:
	state = p_state
	content_db = p_content_db
	reset()


## Wires this UpgradeSystem's live modifiers and owned-upgrade condition context into an InboxSystem.
func bind_to_inbox(inbox_system: Node) -> void:
	if inbox_system == null:
		return
	inbox_system.modifiers_provider = get_modifiers
	inbox_system.condition_context_provider = get_condition_context


func reset(clear_state_flags: bool = false) -> void:
	if clear_state_flags and state != null:
		for id_var: Variant in purchased.keys():
			state.clear_flag("upgrade:" + str(id_var))
	purchased.clear()
	purchase_order.clear()
	_combined_modifiers.clear()
	modifiers_changed.emit({})
	upgrades_reset.emit()


func is_purchased(upgrade_id: String) -> bool:
	return bool(purchased.get(upgrade_id, false))


func get_purchased_ids() -> Array[String]:
	return purchase_order.duplicate()


func get_modifiers() -> Dictionary:
	return _combined_modifiers.duplicate(true)


func get_modifier(key: String, default_value: float = 1.0) -> float:
	if _combined_modifiers.has(key):
		return float(_combined_modifiers[key])
	if key.ends_with("_add"):
		return 0.0
	return default_value


func get_condition_context() -> Dictionary:
	return {"upgrades": purchased.duplicate()}


func are_prereqs_met(upgrade_id: String) -> bool:
	if content_db == null or not content_db.upgrades.has(upgrade_id):
		return false
	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	for pid_var: Variant in upg["prereqs"]:
		if not is_purchased(str(pid_var)):
			return false
	return true


func get_missing_prereqs(upgrade_id: String) -> Array[String]:
	var missing: Array[String] = []
	if content_db == null or not content_db.upgrades.has(upgrade_id):
		return missing
	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	for pid_var: Variant in upg["prereqs"]:
		var pid: String = str(pid_var)
		if not is_purchased(pid):
			missing.append(pid)
	return missing


## True when the upgrade exists, belongs to the current or an earlier chapter,
## has all prerequisite upgrades purchased, and passes its condition expression.
func is_unlocked(upgrade_id: String) -> bool:
	if state == null or content_db == null or not content_db.upgrades.has(upgrade_id):
		return false
	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	if int(upg["chapter"]) > int(state.chapter):
		return false
	if not are_prereqs_met(upgrade_id):
		return false
	return ConditionsScript.evaluate(upg["parsed_conditions"], state, get_condition_context())


func can_purchase(upgrade_id: String) -> bool:
	if state == null or content_db == null:
		return false
	if bool(state.is_shutdown) or is_purchased(upgrade_id):
		return false
	if not is_unlocked(upgrade_id):
		return false
	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	return bool(state.can_afford(upg["costs"]))


## Returns full UI/simulation inspection status for an upgrade node:
## state is one of "purchased", "available", or "locked".
func get_upgrade_status(upgrade_id: String) -> Dictionary:
	if state == null or content_db == null or not content_db.upgrades.has(upgrade_id):
		return {
			"exists": false,
			"state": "locked",
			"can_afford": false,
			"can_purchase": false,
			"missing_prereqs": [] as Array[String],
			"chapter_locked": true,
			"conditions_met": false,
		}
	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	var owned: bool = is_purchased(upgrade_id)
	var chapter_locked: bool = int(upg["chapter"]) > int(state.chapter)
	var missing: Array[String] = get_missing_prereqs(upgrade_id)
	var cond_ok: bool = ConditionsScript.evaluate(upg["parsed_conditions"], state, get_condition_context())
	var affordable: bool = bool(state.can_afford(upg["costs"]))
	var unlocked: bool = (not chapter_locked) and missing.is_empty() and cond_ok
	var node_state: String = "locked"
	if owned:
		node_state = "purchased"
	elif unlocked:
		node_state = "available"
	return {
		"exists": true,
		"state": node_state,
		"can_afford": affordable,
		"can_purchase": (not owned) and unlocked and affordable and (not bool(state.is_shutdown)),
		"missing_prereqs": missing,
		"chapter_locked": chapter_locked,
		"conditions_met": cond_ok,
	}


func get_upgrades_up_to_chapter(max_chapter: int = -1) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if content_db == null:
		return out
	var limit: int = max_chapter
	if limit < 0:
		limit = int(state.chapter) if state != null else 1
	for id: String in content_db.upgrade_order:
		var upg: Dictionary = content_db.upgrades[id]
		if int(upg["chapter"]) <= limit:
			out.append(upg)
	return out


func get_purchasable_upgrades() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if content_db == null:
		return out
	for id: String in content_db.upgrade_order:
		if can_purchase(id):
			out.append(content_db.upgrades[id])
	return out


## Attempts to purchase `upgrade_id`: validates gates & costs, deducts resources atomically,
## records ownership, updates persistent stacked modifiers, and applies one-time effects.
func purchase(upgrade_id: String) -> Dictionary:
	if state == null or content_db == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if not content_db.upgrades.has(upgrade_id):
		return {"ok": false, "reason": "unknown_upgrade"}
	if is_purchased(upgrade_id):
		return {"ok": false, "reason": "already_purchased"}

	var upg: Dictionary = content_db.get_upgrade(upgrade_id)
	if int(upg["chapter"]) > int(state.chapter):
		return {"ok": false, "reason": "chapter_locked"}
	if not are_prereqs_met(upgrade_id):
		return {"ok": false, "reason": "missing_prereqs", "missing": get_missing_prereqs(upgrade_id)}
	if not ConditionsScript.evaluate(upg["parsed_conditions"], state, get_condition_context()):
		return {"ok": false, "reason": "conditions_not_met"}

	var costs: Dictionary = upg["costs"]
	if not bool(state.spend(costs)):
		return {"ok": false, "reason": "cannot_afford"}

	purchased[upgrade_id] = true
	purchase_order.append(upgrade_id)
	state.set_flag("upgrade:" + upgrade_id, true)

	_recompute_modifiers()
	var eff_res: Dictionary = EffectsScript.apply(upg["parsed_effects"], state)
	var mods_copy: Dictionary = get_modifiers()

	modifiers_changed.emit(mods_copy)
	upgrade_purchased.emit(upgrade_id, upg, eff_res)

	return {
		"ok": true,
		"id": upgrade_id,
		"effects": eff_res,
		"modifiers": mods_copy,
	}


func to_dict() -> Dictionary:
	return {
		"purchase_order": purchase_order.duplicate(),
	}


func from_dict(snapshot: Dictionary) -> void:
	reset(true)
	var saved_order: Array = snapshot.get("purchase_order", [])
	for id_var: Variant in saved_order:
		var id: String = str(id_var)
		if id.is_empty() or purchased.has(id):
			continue
		if content_db != null and not content_db.upgrades.has(id):
			continue
		purchased[id] = true
		purchase_order.append(id)
		if state != null:
			state.set_flag("upgrade:" + id, true)
	_recompute_modifiers()
	modifiers_changed.emit(get_modifiers())


func _recompute_modifiers() -> void:
	_combined_modifiers.clear()
	if content_db == null:
		return
	for id: String in purchase_order:
		if not content_db.upgrades.has(id):
			continue
		var upg: Dictionary = content_db.upgrades[id]
		var mods: Dictionary = upg["modifiers"]
		for k_var: Variant in mods.keys():
			var key: String = str(k_var)
			var val: float = float(mods[k_var])
			if key.ends_with("_mult"):
				var prev_mult: float = float(_combined_modifiers.get(key, 1.0))
				_combined_modifiers[key] = prev_mult * val
			elif key.ends_with("_add"):
				var prev_add: float = float(_combined_modifiers.get(key, 0.0))
				_combined_modifiers[key] = prev_add + val
			else:
				_combined_modifiers[key] = val
