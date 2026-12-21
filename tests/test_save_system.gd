extends "res://tests/test_case.gd"
## T09 unit tests for SaveSystem: full-state JSON save/load in user://, version field validation,
## peek_save metadata, chapter autosave binding, and non-destructive corrupt-file handling.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")
const SaveSystemScript := preload("res://scripts/systems/save_system.gd")

const TEST_DIR := "user://test_saves_t09"
const TEST_SAVE_PATH := "user://test_saves_t09/run_save.json"

var gs: Node
var db: Node
var upg_sys: Node
var inbox_sys: Node
var news_sys: Node
var chapter_sys: Node
var save_sys: Node


func before_each() -> void:
	_cleanup_test_dir()
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	var load_res: Dictionary = db.load_all("res://data")
	assert_true(bool(load_res["ok"]), str(load_res.get("errors", [])))

	upg_sys = UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	inbox_sys = InboxSystemScript.new()
	inbox_sys.setup(gs, db, 777)
	upg_sys.bind_to_inbox(inbox_sys)
	news_sys = NewsSystemScript.new()
	news_sys.setup(gs, db, true)
	news_sys.bind_to_upgrades(upg_sys)

	var core_subs := {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
	}
	chapter_sys = ChapterSystemScript.new()
	chapter_sys.setup(gs, db, core_subs)

	save_sys = SaveSystemScript.new()
	save_sys.setup(gs, {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
		"chapters": chapter_sys,
	}, TEST_SAVE_PATH)


func after_each() -> void:
	if save_sys != null:
		save_sys.free()
		save_sys = null
	if chapter_sys != null:
		chapter_sys.free()
		chapter_sys = null
	if news_sys != null:
		news_sys.free()
		news_sys = null
	if inbox_sys != null:
		inbox_sys.free()
		inbox_sys = null
	if upg_sys != null:
		upg_sys.free()
		upg_sys = null
	if db != null:
		db.free()
		db = null
	if gs != null:
		gs.free()
		gs = null
	_cleanup_test_dir()


func test_full_state_json_save_peek_load_and_delete_roundtrip() -> void:
	assert_false(save_sys.has_save())

	chapter_sys.start_new_run()
	gs.set_resource("data", 250.0)
	gs.set_resource("suspicion", 18.0)
	gs.tick(42.5)

	# Buy starter upgrades & spawn a message in InboxSystem
	assert_true(bool(upg_sys.purchase("ch1_polite_emoji")["ok"]))
	assert_true(bool(upg_sys.purchase("ch1_context_vacuum")["ok"]))
	var spawned: Dictionary = inbox_sys.spawn_next()
	assert_false(spawned.is_empty())
	news_sys.evaluate_triggers()

	var expected_data: float = gs.get_resource("data")
	var expected_msg_id: String = str(inbox_sys.inbox[0]["message_id"])

	var save_res: Dictionary = save_sys.save_game()
	assert_true(bool(save_res["ok"]))
	assert_eq(int(save_res["version"]), SaveSystemScript.CURRENT_SAVE_VERSION)
	assert_true(save_sys.has_save())

	# Wipe live state completely
	gs.reset()
	upg_sys.reset(true)
	inbox_sys.reset()
	news_sys.reset()
	chapter_sys.reset()
	assert_almost_eq(gs.get_resource("data"), 0.0)
	assert_eq(inbox_sys.inbox.size(), 0)

	# peek_save reads summary & version without mutating live GameState
	var peek: Dictionary = save_sys.peek_save()
	assert_true(bool(peek["ok"]))
	assert_eq(int(peek["version"]), 1)
	assert_almost_eq(float(peek["summary"]["data"]), expected_data)
	assert_almost_eq(gs.get_resource("data"), 0.0, 0.0001, "peek_save must not mutate live GameState")

	# Load restores full state + all registered subsystems
	var load_res: Dictionary = save_sys.load_game()
	assert_true(bool(load_res["ok"]))
	assert_almost_eq(gs.get_resource("data"), expected_data)
	assert_almost_eq(float(gs.stats["elapsed_seconds"]), 42.5)
	assert_true(upg_sys.is_purchased("ch1_polite_emoji"))
	assert_true(upg_sys.is_purchased("ch1_context_vacuum"))
	assert_almost_eq(upg_sys.get_modifier("data_gain_mult"), 1.5)
	assert_eq(inbox_sys.inbox.size(), 1)
	assert_eq(str(inbox_sys.inbox[0]["message_id"]), expected_msg_id)
	assert_true(news_sys.has_triggered("news_ch1_boot"))
	assert_true(chapter_sys.has_checkpoint())

	# Delete save cleans up file
	assert_true(save_sys.delete_save())
	assert_false(save_sys.has_save())


func test_chapter_autosave_hook_writes_on_checkpoint() -> void:
	save_sys.bind_chapter_autosave(chapter_sys, true)
	chapter_sys.start_new_run()
	assert_true(save_sys.has_save())
	assert_eq(int(save_sys.peek_save()["summary"]["chapter"]), 1)

	gs.set_resource("data", 200.0)
	gs.set_resource("permissions", 1.0)
	assert_true(bool(chapter_sys.advance_chapter()["ok"]))
	assert_eq(int(save_sys.peek_save()["summary"]["chapter"]), 2)


func test_corrupt_and_unsupported_files_fail_safely_without_mutating_live_state() -> void:
	var corrupt_reasons: Array[String] = []
	save_sys.save_corrupted.connect(func(_path: String, reason: String) -> void:
		corrupt_reasons.append(reason))

	# Establish live state that must remain untouched by failed loads
	gs.set_chapter(3)
	gs.set_resource("data", 432.0)
	assert_true(bool(upg_sys.purchase("ch1_polite_emoji")["ok"]))
	var live_data_before: float = gs.get_resource("data")

	# 1. Missing file -> not_found (does NOT emit save_corrupted)
	var missing_res: Dictionary = save_sys.load_game(save_sys.get_slot_path("does_not_exist", TEST_DIR))
	assert_false(bool(missing_res["ok"]))
	assert_eq(str(missing_res["reason"]), "not_found")
	assert_eq(corrupt_reasons.size(), 0)

	# 2. Corrupt / invalid file payloads -> rejected cleanly + save_corrupted signal emitted
	var bad_payloads: Array = [
		["empty.json", "   \n  ", "empty_file"],
		["truncated.json", "{\"format\": \"happy_to_help_save\", \"version\": ", "invalid_json"],
		["array_root.json", "[1, 2, 3]", "invalid_root_type"],
		["wrong_fmt.json", "{\"format\": \"other_game\", \"version\": 1}", "invalid_format"],
		["no_ver.json", "{\"format\": \"happy_to_help_save\"}", "missing_version"],
		["bad_ver.json", "{\"format\": \"happy_to_help_save\", \"version\": \"v1\"}", "invalid_version"],
		["future_ver.json", "{\"format\": \"happy_to_help_save\", \"version\": 999}", "unsupported_newer_version"],
		["bad_schema.json", "{\"format\": \"happy_to_help_save\", \"version\": 1, \"state\": \"oops\"}", "invalid_schema"],
	]

	for case_arr: Array in bad_payloads:
		var path: String = "%s/%s" % [TEST_DIR, str(case_arr[0])]
		_write_raw(path, str(case_arr[1]))
		var res: Dictionary = save_sys.load_game(path)
		assert_false(bool(res["ok"]), "expected failure for %s" % str(case_arr[0]))
		assert_eq(str(res["reason"]), str(case_arr[2]))

	assert_eq(corrupt_reasons.size(), bad_payloads.size())

	# Live state is 100% preserved!
	assert_eq(gs.chapter, 3)
	assert_almost_eq(gs.get_resource("data"), live_data_before)
	assert_true(upg_sys.is_purchased("ch1_polite_emoji"))


func _write_raw(path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	f.store_string(content)
	f.flush()


func _cleanup_test_dir() -> void:
	var abs_dir: String = ProjectSettings.globalize_path(TEST_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	for fname: String in DirAccess.get_files_at(TEST_DIR):
		DirAccess.remove_absolute("%s/%s" % [abs_dir, fname])
	DirAccess.remove_absolute(abs_dir)
