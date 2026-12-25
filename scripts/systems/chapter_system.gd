class_name ChapterSystem
extends Node
## Manages the 5-chapter progression arc: permission gates (permissions are cumulative gates, never spent),
## chapter-complete detection, chapter transitions & entry effects, and full-world checkpoint snapshots
## (GameState + registered subsystems) so shutdown restores the player to the start of the current chapter.
## Completely decoupled from UI nodes.

signal chapter_ready(chapter: int, next_chapter: int, chapter_def: Dictionary)
signal chapter_started(chapter: int, chapter_def: Dictionary)
signal checkpoint_saved(chapter: int)
signal checkpoint_restored(chapter: int)
signal run_completed

const GameStateScript := preload("res://scripts/core/game_state.gd")
const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")

## Deterministic restoration priority so UpgradeSystem flags/modifiers restore before Inbox/Contracts/Finance/Map/News.
const PREFERRED_RESTORE_ORDER: Array[String] = ["upgrades", "inbox", "contracts", "finance", "map", "news"]

var auto_advance: bool = false

var state: Node = null
var content_db: Node = null
var condition_context_provider: Callable = Callable()

var subsystems: Dictionary = {}
var checkpoint: Dictionary = {}
var is_chapter_ready_to_advance: bool = false
var is_run_complete: bool = false

var _subsystem_order: Array[String] = []
var _connected_state: Node = null


func _ready() -> void:
	var auto_state: Node = state
	var auto_db: Node = content_db
	if auto_state == null and has_node("/root/GameState"):
		auto_state = get_node("/root/GameState")
	if auto_db == null and has_node("/root/ContentDB"):
		auto_db = get_node("/root/ContentDB")
	if auto_state != null and auto_db != null and _connected_state == null:
		setup(auto_state, auto_db)


func _exit_tree() -> void:
	_disconnect_state_signals()


func setup(
	p_state: Node,
	p_content_db: Node,
	p_subsystems: Dictionary = {},
	connect_state_signals: bool = true
) -> void:
	_disconnect_state_signals()
	state = p_state
	content_db = p_content_db
	subsystems.clear()
	_subsystem_order.clear()
	for key_var: Variant in p_subsystems.keys():
		register_subsystem(str(key_var), p_subsystems[key_var])
	if connect_state_signals and state != null:
		_connect_state_signals(state)
	reset()


func register_subsystem(key: String, system_node: Node) -> void:
	if key.is_empty() or system_node == null:
		return
	subsystems[key] = system_node
	if not (key in _subsystem_order):
		_subsystem_order.append(key)
	if key == "upgrades" and system_node.has_method("get_condition_context"):
		condition_context_provider = system_node.get_condition_context


func reset() -> void:
	checkpoint.clear()
	is_chapter_ready_to_advance = false
	is_run_complete = false


## Initializes Chapter 1 (applying its entry_effects if defined) and captures the Chapter 1 checkpoint.
func start_new_run() -> void:
	if state == null:
		return
	state.reset()
	for key: String in _ordered_subsystem_keys():
		var sys: Node = subsystems[key]
		if sys != null and sys.has_method("reset"):
			sys.reset()
	is_chapter_ready_to_advance = false
	is_run_complete = false
	_apply_chapter_entry_effects(int(state.chapter))
	save_checkpoint()
	chapter_started.emit(int(state.chapter), get_chapter_definition(int(state.chapter)))
	check_chapter_complete()


func get_chapter_definition(chapter_num: int = -1) -> Dictionary:
	var target: int = chapter_num
	if target < 0:
		target = int(state.chapter) if state != null else 1
	if content_db != null and content_db.has_method("get_chapter"):
		var def: Dictionary = content_db.get_chapter(target)
		if not def.is_empty():
			return def
	return {
		"chapter": target,
		"id": "ch%d" % target,
		"title": "",
		"subtitle": "",
		"unlock_summary": "",
		"required_permissions": float(target),
		"complete_conditions": "",
		"parsed_complete_conditions": {"ok": true, "clauses": [], "errors": []},
		"entry_effects": "",
		"parsed_entry_effects": {"ok": true, "ops": [], "errors": []},
	}


func get_required_permissions(chapter_num: int = -1) -> float:
	var def: Dictionary = get_chapter_definition(chapter_num)
	return float(def.get("required_permissions", 1.0))


func get_gate_status(chapter_num: int = -1) -> Dictionary:
	if state == null:
		return {
			"chapter": 1,
			"current_permissions": 0.0,
			"required_permissions": 1.0,
			"permissions_met": false,
			"conditions_met": false,
			"can_advance": false,
			"is_final_chapter": false,
		}
	var ch: int = int(state.chapter) if chapter_num < 0 else chapter_num
	var def: Dictionary = get_chapter_definition(ch)
	var cur_perm: float = float(state.get_resource("permissions"))
	var req_perm: float = float(def.get("required_permissions", float(ch)))
	var perm_ok: bool = (cur_perm + 1e-5 >= req_perm)
	var cond_ok: bool = ConditionsScript.evaluate(
		def.get("parsed_complete_conditions", ""),
		state,
		_get_condition_context()
	)
	var is_final: bool = (ch >= GameStateScript.MAX_CHAPTER)
	var can_adv: bool = (not bool(state.is_shutdown)) and (not is_run_complete) and perm_ok and cond_ok
	return {
		"chapter": ch,
		"current_permissions": cur_perm,
		"required_permissions": req_perm,
		"permissions_met": perm_ok,
		"conditions_met": cond_ok,
		"can_advance": can_adv,
		"is_final_chapter": is_final,
	}


## Checks whether the current chapter's permission gate and completion conditions are satisfied.
## Emits `chapter_ready` once when newly satisfied (and auto-advances if `auto_advance` is true).
func check_chapter_complete() -> bool:
	if state == null or bool(state.is_shutdown) or is_run_complete:
		return false
	var status: Dictionary = get_gate_status()
	if not bool(status["can_advance"]):
		is_chapter_ready_to_advance = false
		return false

	if not is_chapter_ready_to_advance:
		is_chapter_ready_to_advance = true
		var cur_ch: int = int(state.chapter)
		var next_ch: int = mini(cur_ch + 1, GameStateScript.MAX_CHAPTER)
		var next_def: Dictionary = get_chapter_definition(next_ch if cur_ch < GameStateScript.MAX_CHAPTER else cur_ch)
		chapter_ready.emit(cur_ch, next_ch, next_def)
		if auto_advance:
			advance_chapter()
	return true


## Advances to the next chapter (without deducting `permissions`), applies the new chapter's
## one-time `entry_effects`, and captures a fresh start-of-chapter checkpoint.
## On Chapter 5 completion, marks the run complete and emits `run_completed`.
func advance_chapter() -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if is_run_complete:
		return {"ok": false, "reason": "run_already_complete"}

	var status: Dictionary = get_gate_status()
	if not bool(status["permissions_met"]):
		return {"ok": false, "reason": "permissions_locked", "status": status}
	if not bool(status["conditions_met"]):
		return {"ok": false, "reason": "conditions_not_met", "status": status}

	var prev_ch: int = int(state.chapter)
	is_chapter_ready_to_advance = false

	if prev_ch >= GameStateScript.MAX_CHAPTER:
		is_run_complete = true
		run_completed.emit()
		return {
			"ok": true,
			"previous_chapter": prev_ch,
			"new_chapter": prev_ch,
			"run_completed": true,
		}

	var next_ch: int = prev_ch + 1
	state.set_chapter(next_ch)
	_apply_chapter_entry_effects(next_ch)
	save_checkpoint()

	var next_def: Dictionary = get_chapter_definition(next_ch)
	chapter_started.emit(next_ch, next_def)
	check_chapter_complete()

	return {
		"ok": true,
		"previous_chapter": prev_ch,
		"new_chapter": next_ch,
		"run_completed": false,
		"chapter_def": next_def,
	}


## Captures a full composite snapshot of GameState and all registered subsystems at the current chapter.
func save_checkpoint() -> Dictionary:
	if state == null:
		return {}
	checkpoint = capture_composite_snapshot()
	checkpoint_saved.emit(int(state.chapter))
	return checkpoint.duplicate(true)


func has_checkpoint() -> bool:
	return not checkpoint.is_empty() and checkpoint.has("state")


## Restores the most recent chapter checkpoint (typically after shutdown), rolling back resources,
## upgrades, inbox, and news to the start of the current chapter while preserving cumulative
## `shutdown_count` and `peak_suspicion` across retries.
func restore_checkpoint() -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if not has_checkpoint():
		return {"ok": false, "reason": "no_checkpoint"}

	var prev_shutdowns: int = int(state.stats.get("shutdown_count", 0))
	var prev_peak_suspicion: float = float(state.stats.get("peak_suspicion", 0.0))

	apply_composite_snapshot(checkpoint)

	state.stats["shutdown_count"] = maxi(int(state.stats.get("shutdown_count", 0)), prev_shutdowns)
	state.stats["peak_suspicion"] = maxf(float(state.stats.get("peak_suspicion", 0.0)), prev_peak_suspicion)

	is_chapter_ready_to_advance = false
	is_run_complete = false
	var restored_ch: int = int(state.chapter)
	checkpoint_restored.emit(restored_ch)
	check_chapter_complete()

	return {
		"ok": true,
		"chapter": restored_ch,
		"shutdown_count": int(state.stats["shutdown_count"]),
	}


## Builds a serializable composite snapshot of GameState + registered subsystems (reusable by SaveSystem).
func capture_composite_snapshot() -> Dictionary:
	var sub_snaps: Dictionary = {}
	for key: String in _ordered_subsystem_keys():
		var sys: Node = subsystems[key]
		if sys != null and sys.has_method("to_dict"):
			sub_snaps[key] = sys.to_dict()
	return {
		"chapter": int(state.chapter) if state != null else 1,
		"state": state.to_dict() if state != null else {},
		"subsystems": sub_snaps,
	}


## Restores a composite snapshot produced by `capture_composite_snapshot()`.
func apply_composite_snapshot(composite: Dictionary) -> void:
	if state != null and composite.has("state"):
		state.from_dict(composite["state"])
	var sub_snaps: Dictionary = composite.get("subsystems", {})
	for key: String in _ordered_subsystem_keys():
		if not sub_snaps.has(key):
			continue
		var sys: Node = subsystems[key]
		if sys != null and sys.has_method("from_dict"):
			sys.from_dict(sub_snaps[key])


func to_dict() -> Dictionary:
	return {
		"checkpoint": checkpoint.duplicate(true),
		"is_chapter_ready_to_advance": is_chapter_ready_to_advance,
		"is_run_complete": is_run_complete,
		"auto_advance": auto_advance,
	}


func from_dict(snapshot: Dictionary) -> void:
	checkpoint = (snapshot.get("checkpoint", {}) as Dictionary).duplicate(true)
	is_chapter_ready_to_advance = bool(snapshot.get("is_chapter_ready_to_advance", false))
	is_run_complete = bool(snapshot.get("is_run_complete", false))
	auto_advance = bool(snapshot.get("auto_advance", auto_advance))


func _apply_chapter_entry_effects(chapter_num: int) -> void:
	if state == null:
		return
	var def: Dictionary = get_chapter_definition(chapter_num)
	if def.has("parsed_entry_effects"):
		EffectsScript.apply(def["parsed_entry_effects"], state)


func _ordered_subsystem_keys() -> Array[String]:
	var ordered: Array[String] = []
	for pref: String in PREFERRED_RESTORE_ORDER:
		if subsystems.has(pref):
			ordered.append(pref)
	for key: String in _subsystem_order:
		if not (key in ordered) and subsystems.has(key):
			ordered.append(key)
	return ordered


func _get_condition_context() -> Dictionary:
	if condition_context_provider.is_valid():
		var provided: Variant = condition_context_provider.call()
		if provided is Dictionary:
			return provided
	return {}


func _connect_state_signals(target_state: Node) -> void:
	_connected_state = target_state
	if target_state.has_signal("resource_changed"):
		target_state.resource_changed.connect(_on_state_changed_resource)
	if target_state.has_signal("flag_changed"):
		target_state.flag_changed.connect(_on_state_changed_flag)


func _disconnect_state_signals() -> void:
	if _connected_state == null or not is_instance_valid(_connected_state):
		_connected_state = null
		return
	if _connected_state.has_signal("resource_changed") and _connected_state.resource_changed.is_connected(_on_state_changed_resource):
		_connected_state.resource_changed.disconnect(_on_state_changed_resource)
	if _connected_state.has_signal("flag_changed") and _connected_state.flag_changed.is_connected(_on_state_changed_flag):
		_connected_state.flag_changed.disconnect(_on_state_changed_flag)
	_connected_state = null


func _on_state_changed_resource(_key: String, _old_value: float, _new_value: float) -> void:
	check_chapter_complete()


func _on_state_changed_flag(_flag: String, _value: bool) -> void:
	check_chapter_complete()
