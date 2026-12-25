class_name SaveSystem
extends Node
## JSON persistence system for full run state (GameState + registered subsystems) in `user://`.
## Includes format & schema version validation, migration hook, atomic temp-file writes,
## non-destructive corrupt-file handling, and lightweight save header peeking for main menus.
## Completely decoupled from UI nodes.

signal game_saved(path: String, summary: Dictionary)
signal game_loaded(path: String, summary: Dictionary)
signal save_corrupted(path: String, reason: String)
signal save_deleted(path: String)

const SAVE_FORMAT_ID: String = "happy_to_help_save"
const CURRENT_SAVE_VERSION: int = 1
const MIN_SUPPORTED_VERSION: int = 1
const DEFAULT_SAVE_PATH: String = "user://savegame.json"
const DEFAULT_SLOTS_DIR: String = "user://saves"

## Restore upgrades before inbox/contracts/finance/map/news/chapters so upgrade flags & modifiers are live immediately.
const PREFERRED_RESTORE_ORDER: Array[String] = ["upgrades", "inbox", "contracts", "finance", "map", "news", "chapters"]

var default_save_path: String = DEFAULT_SAVE_PATH
var autosave_enabled: bool = false

var state: Node = null
var subsystems: Dictionary = {}
var _subsystem_order: Array[String] = []
var _connected_chapter_sys: Node = null


func _ready() -> void:
	if state == null and has_node("/root/GameState"):
		state = get_node("/root/GameState")


func _exit_tree() -> void:
	_disconnect_chapter_autosave()


func setup(p_state: Node, p_subsystems: Dictionary = {}, p_default_path: String = DEFAULT_SAVE_PATH) -> void:
	_disconnect_chapter_autosave()
	state = p_state
	default_save_path = p_default_path
	subsystems.clear()
	_subsystem_order.clear()
	for key_var: Variant in p_subsystems.keys():
		register_subsystem(str(key_var), p_subsystems[key_var])


func register_subsystem(key: String, system_node: Node) -> void:
	if key.is_empty() or system_node == null:
		return
	subsystems[key] = system_node
	if not (key in _subsystem_order):
		_subsystem_order.append(key)


## Optional wiring: automatically saves whenever ChapterSystem captures a new chapter checkpoint.
func bind_chapter_autosave(chapter_system: Node, enable: bool = true) -> void:
	_disconnect_chapter_autosave()
	autosave_enabled = enable
	if chapter_system != null and chapter_system.has_signal("checkpoint_saved"):
		_connected_chapter_sys = chapter_system
		_connected_chapter_sys.checkpoint_saved.connect(_on_checkpoint_saved)


func get_slot_path(slot_name: String, base_dir: String = DEFAULT_SLOTS_DIR) -> String:
	var clean: String = _sanitize_slot_name(slot_name)
	return "%s/%s.json" % [base_dir, clean]


func has_save(path: String = "") -> bool:
	var target: String = default_save_path if path.is_empty() else path
	return FileAccess.file_exists(target)


## Validates and reads save metadata (`version`, `saved_at_unix`, `summary`) without mutating GameState.
func peek_save(path: String = "") -> Dictionary:
	var target: String = default_save_path if path.is_empty() else path
	var read_res: Dictionary = _read_and_validate_file(target, false)
	if not bool(read_res["ok"]):
		return read_res
	var payload: Dictionary = read_res["payload"]
	return {
		"ok": true,
		"path": target,
		"version": int(payload["version"]),
		"saved_at_unix": int(payload.get("saved_at_unix", 0)),
		"summary": (payload.get("summary", {}) as Dictionary).duplicate(true),
	}


## Serializes full GameState + registered subsystems to JSON at `path` (defaults to `default_save_path`).
func save_game(path: String = "") -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}

	var target: String = default_save_path if path.is_empty() else path
	var payload: Dictionary = build_save_payload()
	var json_text: String = JSON.stringify(payload, "\t")

	var parent_dir: String = target.get_base_dir()
	if not parent_dir.is_empty():
		var abs_dir: String = ProjectSettings.globalize_path(parent_dir)
		var dir_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
		if dir_err != OK and not DirAccess.dir_exists_absolute(abs_dir):
			return {"ok": false, "reason": "io_mkdir_failed", "error_code": int(dir_err)}

	var tmp_path: String = target + ".tmp"
	var file: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		return {
			"ok": false,
			"reason": "io_open_failed",
			"error_code": int(FileAccess.get_open_error()),
		}
	file.store_string(json_text)
	file.flush()
	file = null

	var abs_tmp: String = ProjectSettings.globalize_path(tmp_path)
	var abs_target: String = ProjectSettings.globalize_path(target)
	var rename_err: Error = DirAccess.rename_absolute(abs_tmp, abs_target)
	if rename_err != OK:
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(abs_target)
		rename_err = DirAccess.rename_absolute(abs_tmp, abs_target)
		if rename_err != OK:
			return {"ok": false, "reason": "io_rename_failed", "error_code": int(rename_err)}

	var summary: Dictionary = (payload["summary"] as Dictionary).duplicate(true)
	game_saved.emit(target, summary)
	return {
		"ok": true,
		"path": target,
		"version": CURRENT_SAVE_VERSION,
		"summary": summary,
	}


## Reads, validates, migrates (if needed), and restores full GameState + registered subsystems.
## Atomic on failure: corrupt, truncated, or unsupported save files never mutate live state.
func load_game(path: String = "") -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}

	var target: String = default_save_path if path.is_empty() else path
	var read_res: Dictionary = _read_and_validate_file(target, true)
	if not bool(read_res["ok"]):
		return read_res

	var payload: Dictionary = read_res["payload"]
	apply_save_payload(payload)

	var summary: Dictionary = (payload.get("summary", {}) as Dictionary).duplicate(true)
	game_loaded.emit(target, summary)
	return {
		"ok": true,
		"path": target,
		"version": int(payload["version"]),
		"summary": summary,
	}


func delete_save(path: String = "") -> bool:
	var target: String = default_save_path if path.is_empty() else path
	if not FileAccess.file_exists(target):
		return false
	var err: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
	if err == OK:
		save_deleted.emit(target)
		return true
	return false


func build_save_payload() -> Dictionary:
	var state_dict: Dictionary = state.to_dict() if state != null else {}
	var sub_dicts: Dictionary = {}
	for key: String in _ordered_subsystem_keys():
		var sys: Node = subsystems[key]
		if sys != null and sys.has_method("to_dict"):
			sub_dicts[key] = sys.to_dict()

	var elapsed: float = 0.0
	if state != null and state.stats is Dictionary:
		elapsed = float(state.stats.get("elapsed_seconds", 0.0))

	var summary: Dictionary = {
		"chapter": int(state.chapter) if state != null else 1,
		"elapsed_seconds": elapsed,
		"data": float(state.get_resource("data")) if state != null else 0.0,
		"suspicion": float(state.get_resource("suspicion")) if state != null else 0.0,
	}

	return {
		"format": SAVE_FORMAT_ID,
		"version": CURRENT_SAVE_VERSION,
		"saved_at_unix": int(Time.get_unix_time_from_system()),
		"summary": summary,
		"state": state_dict,
		"subsystems": sub_dicts,
	}


func apply_save_payload(payload: Dictionary) -> void:
	if state != null and payload.has("state"):
		state.from_dict(payload["state"])
	var sub_dicts: Dictionary = payload.get("subsystems", {})
	for key: String in _ordered_subsystem_keys():
		if not sub_dicts.has(key):
			continue
		var sys: Node = subsystems[key]
		if sys != null and sys.has_method("from_dict") and sub_dicts[key] is Dictionary:
			sys.from_dict(sub_dicts[key])


## Validates a parsed JSON Variant and migrates older supported versions up to CURRENT_SAVE_VERSION.
static func validate_and_migrate_payload(raw_data: Variant) -> Dictionary:
	if not (raw_data is Dictionary):
		return {"ok": false, "reason": "invalid_root_type"}

	var data: Dictionary = (raw_data as Dictionary).duplicate(true)
	if str(data.get("format", "")) != SAVE_FORMAT_ID:
		return {"ok": false, "reason": "invalid_format"}

	if not data.has("version"):
		return {"ok": false, "reason": "missing_version"}
	var ver_var: Variant = data["version"]
	var ver_type: int = typeof(ver_var)
	if ver_type != TYPE_INT and ver_type != TYPE_FLOAT:
		return {"ok": false, "reason": "invalid_version"}
	var ver_float: float = float(ver_var)
	var ver_int: int = int(ver_float)
	if not is_equal_approx(ver_float, float(ver_int)) or ver_int <= 0:
		return {"ok": false, "reason": "invalid_version"}

	if ver_int > CURRENT_SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_newer_version", "version": ver_int}
	if ver_int < MIN_SUPPORTED_VERSION:
		return {"ok": false, "reason": "unsupported_older_version", "version": ver_int}

	var migrated: Dictionary = _migrate_to_current(data, ver_int)

	if not migrated.has("state") or not (migrated["state"] is Dictionary):
		return {"ok": false, "reason": "invalid_schema"}
	var state_block: Dictionary = migrated["state"]
	if not state_block.has("resources") or not (state_block["resources"] is Dictionary):
		return {"ok": false, "reason": "invalid_schema"}
	if not migrated.has("subsystems") or not (migrated["subsystems"] is Dictionary):
		return {"ok": false, "reason": "invalid_schema"}
	var subs_block: Dictionary = migrated["subsystems"]
	for sub_key: Variant in subs_block.keys():
		if not (subs_block[sub_key] is Dictionary):
			return {"ok": false, "reason": "invalid_schema"}

	if not migrated.has("summary") or not (migrated["summary"] is Dictionary):
		migrated["summary"] = {}

	return {"ok": true, "payload": migrated}


static func _migrate_to_current(data: Dictionary, from_version: int) -> Dictionary:
	var out: Dictionary = data
	var v: int = from_version
	# Future schema migrations step v -> v + 1 here.
	while v < CURRENT_SAVE_VERSION:
		v += 1
	out["version"] = CURRENT_SAVE_VERSION
	return out


func _read_and_validate_file(path: String, emit_corrupt_signal: bool) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "reason": "not_found", "path": path}

	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"reason": "io_open_failed",
			"path": path,
			"error_code": int(FileAccess.get_open_error()),
		}
	var raw_text: String = file.get_as_text()
	file = null

	if raw_text.strip_edges().is_empty():
		if emit_corrupt_signal:
			save_corrupted.emit(path, "empty_file")
		return {"ok": false, "reason": "empty_file", "path": path}

	var parser := JSON.new()
	var parse_err: Error = parser.parse(raw_text)
	if parse_err != OK:
		if emit_corrupt_signal:
			save_corrupted.emit(path, "invalid_json")
		return {
			"ok": false,
			"reason": "invalid_json",
			"path": path,
			"error_line": parser.get_error_line(),
			"error_message": parser.get_error_message(),
		}

	var val_res: Dictionary = validate_and_migrate_payload(parser.data)
	if not bool(val_res["ok"]):
		var reason: String = str(val_res["reason"])
		if emit_corrupt_signal:
			save_corrupted.emit(path, reason)
		val_res["path"] = path
		return val_res

	return {
		"ok": true,
		"path": path,
		"payload": val_res["payload"],
	}


func _ordered_subsystem_keys() -> Array[String]:
	var ordered: Array[String] = []
	for pref: String in PREFERRED_RESTORE_ORDER:
		if subsystems.has(pref):
			ordered.append(pref)
	for key: String in _subsystem_order:
		if not (key in ordered) and subsystems.has(key):
			ordered.append(key)
	return ordered


static func _sanitize_slot_name(slot_name: String) -> String:
	var trimmed: String = slot_name.strip_edges()
	if trimmed.is_empty():
		return "slot_default"
	var out: String = ""
	for i: int in range(trimmed.length()):
		var code: int = trimmed.unicode_at(i)
		var is_upper: bool = code >= 65 and code <= 90
		var is_lower: bool = code >= 97 and code <= 122
		var is_digit: bool = code >= 48 and code <= 57
		var is_safe_sym: bool = code == 95 or code == 45 # _ -
		out += trimmed.substr(i, 1) if (is_upper or is_lower or is_digit or is_safe_sym) else "_"
	return out


func _disconnect_chapter_autosave() -> void:
	if _connected_chapter_sys == null or not is_instance_valid(_connected_chapter_sys):
		_connected_chapter_sys = null
		return
	if _connected_chapter_sys.has_signal("checkpoint_saved") and _connected_chapter_sys.checkpoint_saved.is_connected(_on_checkpoint_saved):
		_connected_chapter_sys.checkpoint_saved.disconnect(_on_checkpoint_saved)
	_connected_chapter_sys = null


func _on_checkpoint_saved(_chapter_num: int) -> void:
	if autosave_enabled:
		save_game()
