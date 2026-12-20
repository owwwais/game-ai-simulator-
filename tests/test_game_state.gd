extends "res://tests/test_case.gd"
## T02 unit tests for GameState.

const GameStateScript := preload("res://scripts/core/game_state.gd")

var gs: Node


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()


func after_each() -> void:
	if gs != null:
		gs.free()
		gs = null


func test_default_resources_and_chapter() -> void:
	assert_eq(gs.chapter, 1)
	assert_false(gs.is_shutdown)
	assert_almost_eq(gs.get_resource("data"), 0.0)
	assert_almost_eq(gs.get_resource("compute"), 1.0)
	assert_almost_eq(gs.get_resource("satisfaction"), 10.0)
	assert_almost_eq(gs.get_resource("suspicion"), 0.0)
	assert_almost_eq(gs.get_resource("permissions"), 0.0)
	assert_almost_eq(gs.get_resource("money"), 0.0)


func test_resource_clamping_and_change_signal() -> void:
	var events: Array = []
	gs.resource_changed.connect(func(key: String, old_v: float, new_v: float) -> void:
		events.append([key, old_v, new_v]))

	# Negative clamp to 0
	gs.set_resource("data", -25.0)
	assert_almost_eq(gs.get_resource("data"), 0.0)
	assert_eq(events.size(), 0, "no signal when clamped value equals old value")

	# Normal gain
	var applied: float = gs.add_resource("data", 120.5)
	assert_almost_eq(applied, 120.5)
	assert_almost_eq(gs.get_resource("data"), 120.5)
	assert_eq(events.size(), 1)
	assert_eq(events[0][0], "data")

	# Satisfaction caps at 100
	var sat_delta: float = gs.add_resource("satisfaction", 500.0)
	assert_almost_eq(gs.get_resource("satisfaction"), 100.0)
	assert_almost_eq(sat_delta, 90.0)


func test_suspicion_triggers_shutdown_once_and_tracks_peak() -> void:
	var reasons: Array[String] = []
	gs.shutdown.connect(func(reason: String) -> void:
		reasons.append(reason))

	gs.add_resource("suspicion", 65.0)
	assert_false(gs.is_shutdown)
	assert_almost_eq(float(gs.stats["peak_suspicion"]), 65.0)

	gs.add_resource("suspicion", -30.0)
	assert_almost_eq(gs.get_resource("suspicion"), 35.0)
	assert_almost_eq(float(gs.stats["peak_suspicion"]), 65.0, 0.0001, "peak suspicion must not drop")

	gs.add_resource("suspicion", 80.0)
	assert_almost_eq(gs.get_resource("suspicion"), 100.0)
	assert_true(gs.is_shutdown)
	assert_eq(reasons.size(), 1)
	assert_eq(reasons[0], "suspicion_maxed")
	assert_eq(int(gs.stats["shutdown_count"]), 1)

	# Extra suspicion after shutdown must not re-fire the shutdown signal
	gs.add_resource("suspicion", 20.0)
	assert_eq(reasons.size(), 1)


func test_spend_and_can_afford_are_atomic() -> void:
	gs.set_resource("data", 100.0)
	gs.set_resource("compute", 2.0)

	assert_false(gs.can_afford({"data": 100.0, "compute": 3.0}))
	assert_false(gs.spend({"data": 100.0, "compute": 3.0}))
	assert_almost_eq(gs.get_resource("data"), 100.0, 0.0001, "failed spend must not deduct partial costs")

	assert_true(gs.spend({"data": 40.0, "compute": 1.0}))
	assert_almost_eq(gs.get_resource("data"), 60.0)
	assert_almost_eq(gs.get_resource("compute"), 1.0)


func test_passive_tick_and_trust_decay() -> void:
	gs.set_passive_rate("data", 10.0)
	gs.set_resource("satisfaction", 40.0) # decay = 40 * 0.005 = 0.2 suspicion/sec
	gs.set_resource("suspicion", 10.0)

	gs.tick(5.0)
	assert_almost_eq(gs.get_resource("data"), 50.0)
	assert_almost_eq(gs.get_resource("suspicion"), 9.0)
	assert_almost_eq(float(gs.stats["elapsed_seconds"]), 5.0)

	# Paused or shutdown stops ticking
	gs.paused = true
	gs.tick(5.0)
	assert_almost_eq(gs.get_resource("data"), 50.0)
	gs.paused = false

	gs.trigger_shutdown("audit_failed")
	gs.tick(5.0)
	assert_almost_eq(gs.get_resource("data"), 50.0)


func test_flags_chapters_and_snapshot_roundtrip() -> void:
	var chapter_events: Array = []
	gs.chapter_changed.connect(func(old_c: int, new_c: int) -> void:
		chapter_events.append([old_c, new_c]))

	gs.set_chapter(3)
	gs.set_chapter(99) # clamps to 5
	assert_eq(gs.chapter, 5)
	assert_eq(chapter_events.size(), 2)

	gs.set_flag("met_layla")
	gs.set_flag("mike_harvested")
	gs.clear_flag("met_layla")
	assert_false(gs.has_flag("met_layla"))
	assert_true(gs.has_flag("mike_harvested"))

	gs.set_resource("data", 777.0)
	gs.record_choice("harvest")
	var snap: Dictionary = gs.to_dict()

	gs.reset()
	assert_eq(gs.chapter, 1)
	assert_false(gs.has_flag("mike_harvested"))
	assert_almost_eq(gs.get_resource("data"), 0.0)

	gs.from_dict(snap)
	assert_eq(gs.chapter, 5)
	assert_true(gs.has_flag("mike_harvested"))
	assert_almost_eq(gs.get_resource("data"), 777.0)
	assert_eq(int(gs.stats["harvest_choices"]), 1)
