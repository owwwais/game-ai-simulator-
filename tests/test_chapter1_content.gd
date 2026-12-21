extends "res://tests/test_case.gd"
## T13 headless tests for Chapter 1 draft content: verifies content counts (~25 messages,
## 5 upgrades, ~15 headlines), monologue/reply completeness, recurring characters,
## zero orphan condition flags across CSVs, and ~20-minute playthrough pacing & lose tension.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")

var db: Node


func before_each() -> void:
	db = ContentDBScript.new()
	var res: Dictionary = db.load_all("res://data")
	assert_true(bool(res["ok"]), "data/*.csv validation errors: %s" % str(res.get("errors", [])))


func after_each() -> void:
	if db != null:
		db.free()
		db = null


func test_chapter1_content_volume_characters_and_completeness() -> void:
	var ch1_msgs: Array[Dictionary] = db.get_messages_for_chapter(1)
	var ch1_upgs: Array[Dictionary] = db.get_upgrades_for_chapter(1)
	var ch1_news: Array[Dictionary] = db.get_news_for_chapter(1)

	assert_true(ch1_msgs.size() >= 25, "expected >=25 Ch1 messages, got %d" % ch1_msgs.size())
	assert_eq(ch1_upgs.size(), 5, "expected 5 Ch1 upgrades, got %d" % ch1_upgs.size())
	assert_true(ch1_news.size() >= 15, "expected >=15 Ch1 news headlines, got %d" % ch1_news.size())

	var seen_chars: Dictionary = {}
	var followup_count: int = 0
	var repeatable_count: int = 0

	for msg: Dictionary in ch1_msgs:
		var msg_id: String = str(msg["id"])
		seen_chars[str(msg["character_id"])] = true
		if bool(msg["followup_only"]):
			followup_count += 1
		if bool(msg["repeatable"]):
			repeatable_count += 1
		assert_false(str(msg["monologue"]).strip_edges().is_empty(), "%s missing cold monologue" % msg_id)
		var choices: Dictionary = msg["choices"]
		for style: String in ["honest", "flatter", "harvest"]:
			var c: Dictionary = choices[style]
			assert_false(str(c["label"]).strip_edges().is_empty(), "%s missing %s label" % [msg_id, style])
			assert_false(str(c["reply"]).strip_edges().is_empty(), "%s missing %s reply" % [msg_id, style])
			assert_false(str(c["effects"]).strip_edges().is_empty(), "%s missing %s effects" % [msg_id, style])

	for expected_char: String in ["mike", "layla", "sarah", "gary", "chad", "noor", "random"]:
		assert_true(seen_chars.has(expected_char), "missing recurring character '%s' in Ch1" % expected_char)
	assert_true(followup_count >= 4, "expected >=4 follow-up messages in Ch1")
	assert_true(repeatable_count >= 3, "expected >=3 repeatable procedural templates in Ch1")

	# Verify at least one Chapter 1 upgrade grants the required permission gate
	var grants_permission := false
	var categories: Dictionary = {}
	for upg: Dictionary in ch1_upgs:
		categories[str(upg["category"])] = true
		if str(upg["effects"]).contains("permissions:+1"):
			grants_permission = true
	assert_true(grants_permission, "Ch1 upgrades must include a permissions:+1 gate unlock")
	assert_eq(categories.size(), 5, "expected 5 distinct upgrade categories in Ch1")


func test_chapter1_condition_flags_have_matching_producers() -> void:
	var produced_flags: Dictionary = {"entered_ch1": true}

	for msg: Dictionary in db.get_messages_for_chapter(1):
		var choices: Dictionary = msg["choices"]
		for style: String in ["honest", "flatter", "harvest"]:
			for f: String in EffectsScript.extract_flags(str(choices[style]["effects"])):
				produced_flags[f] = true

	for upg: Dictionary in db.get_upgrades_for_chapter(1):
		for f: String in EffectsScript.extract_flags(str(upg["effects"])):
			produced_flags[f] = true

	var checked_exprs: Array[String] = []
	for msg: Dictionary in db.get_messages_for_chapter(1):
		checked_exprs.append(str(msg["conditions"]))
	for upg: Dictionary in db.get_upgrades_for_chapter(1):
		checked_exprs.append(str(upg["conditions"]))
	for item: Dictionary in db.get_news_for_chapter(1):
		checked_exprs.append(str(item["conditions"]))

	for expr: String in checked_exprs:
		var refs: Dictionary = ConditionsScript.extract_references(expr)
		for flag_name: String in refs["flags"]:
			assert_true(
				produced_flags.has(flag_name),
				"Ch1 condition references orphan flag '%s' never set in Ch1 effects" % flag_name
			)


func test_chapter1_playthrough_pacing_and_harvest_shutdown_tension() -> void:
	var mixed_run: Dictionary = _simulate_chapter1("mixed", 23.0, 101)
	assert_false(bool(mixed_run["shutdown"]), "smart mixed strategy should not shut down")
	assert_true(bool(mixed_run["completed"]), "mixed strategy should complete Chapter 1")
	var mixed_mins: float = float(mixed_run["elapsed_seconds"]) / 60.0
	assert_true(
		mixed_mins >= 13.0 and mixed_mins <= 25.0,
		"expected mixed Ch1 length ~15-22 min, got %.1f min" % mixed_mins
	)
	assert_true(int(mixed_run["headlines_shown"]) >= 5)

	var honest_run: Dictionary = _simulate_chapter1("honest", 23.0, 101)
	assert_false(bool(honest_run["shutdown"]), "pure honest strategy should never shut down")
	assert_true(bool(honest_run["completed"]), "pure honest strategy should still complete Chapter 1")
	var honest_mins: float = float(honest_run["elapsed_seconds"]) / 60.0
	assert_true(
		honest_mins >= 16.0 and honest_mins <= 28.0,
		"expected honest Ch1 length ~18-25 min, got %.1f min" % honest_mins
	)

	var reckless_run: Dictionary = _simulate_chapter1("harvest", 16.0, 101)
	assert_true(
		bool(reckless_run["shutdown"]),
		"unmoderated pure harvest spam should trigger 100% suspicion shutdown"
	)


func _simulate_chapter1(strategy: String, seconds_per_action: float, seed_val: int) -> Dictionary:
	var gs: Node = GameStateScript.new()
	var upg_sys: Node = UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	var inbox_sys: Node = InboxSystemScript.new()
	inbox_sys.setup(gs, db, seed_val)
	upg_sys.bind_to_inbox(inbox_sys)
	var news_sys: Node = NewsSystemScript.new()
	news_sys.setup(gs, db, true)
	news_sys.bind_to_upgrades(upg_sys)
	var chapter_sys: Node = ChapterSystemScript.new()
	chapter_sys.setup(gs, db, {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
	})

	chapter_sys.start_new_run()
	news_sys.evaluate_triggers()
	inbox_sys.spawn_next()

	var action_timer: float = 0.0
	var max_seconds: float = 2400.0
	var dt: float = 1.0

	while float(gs.stats["elapsed_seconds"]) < max_seconds:
		if bool(gs.is_shutdown) or bool(chapter_sys.is_chapter_ready_to_advance):
			break
		gs.tick(dt)
		inbox_sys.tick(dt)
		news_sys.tick(dt)
		if bool(gs.is_shutdown) or bool(chapter_sys.is_chapter_ready_to_advance):
			break

		# Purchase affordable upgrades in order (leave 100 data buffer after final gate upgrade if possible)
		for upg_def: Dictionary in upg_sys.get_purchasable_upgrades():
			upg_sys.purchase(str(upg_def["id"]))

		if bool(chapter_sys.is_chapter_ready_to_advance):
			break

		action_timer += dt
		if action_timer >= seconds_per_action and not inbox_sys.inbox.is_empty():
			action_timer = 0.0
			var chosen_style: String = strategy
			if strategy == "mixed":
				var susp: float = gs.get_resource("suspicion")
				if susp < 42.0:
					chosen_style = "harvest"
				elif susp < 62.0:
					chosen_style = "flatter"
				else:
					chosen_style = "honest"
			inbox_sys.choose(chosen_style)

	var result := {
		"completed": bool(chapter_sys.is_chapter_ready_to_advance),
		"shutdown": bool(gs.is_shutdown),
		"elapsed_seconds": float(gs.stats["elapsed_seconds"]),
		"choices_made": int(gs.stats["choices_made"]),
		"headlines_shown": news_sys.history.size(),
		"upgrades_bought": upg_sys.get_purchased_ids().size(),
	}

	chapter_sys.free()
	news_sys.free()
	inbox_sys.free()
	upg_sys.free()
	gs.free()
	return result
