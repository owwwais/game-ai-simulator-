extends "res://tests/test_case.gd"
## T03 unit tests for Effects and Conditions mini-languages.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")

var gs: Node


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()


func after_each() -> void:
	if gs != null:
		gs.free()
		gs = null


func test_effects_empty_and_whitespace_are_valid_noops() -> void:
	for empty_expr: String in ["", "   ", "; ; "]:
		var parsed: Dictionary = EffectsScript.parse(empty_expr)
		assert_true(bool(parsed["ok"]))
		assert_eq((parsed["ops"] as Array).size(), 0)
		var res: Dictionary = EffectsScript.apply(empty_expr, gs)
		assert_true(bool(res["ok"]))
		assert_almost_eq(gs.get_resource("data"), 0.0)


func test_effects_resources_rates_flags_and_chapter() -> void:
	var expr := "data:+50; satisfaction:-4; compute:2; money:=120; rate.data:+3.5; flag:mike_harvested; chapter:+1;"
	var errs: Array[String] = EffectsScript.validate(expr)
	assert_eq(errs.size(), 0)

	var res: Dictionary = EffectsScript.apply(expr, gs)
	assert_true(bool(res["ok"]))
	assert_almost_eq(gs.get_resource("data"), 50.0)
	assert_almost_eq(gs.get_resource("satisfaction"), 6.0)
	assert_almost_eq(gs.get_resource("compute"), 3.0)
	assert_almost_eq(gs.get_resource("money"), 120.0)
	assert_almost_eq(gs.get_passive_rate("data"), 3.5)
	assert_true(gs.has_flag("mike_harvested"))
	assert_eq(gs.chapter, 2)

	# Unflag, chapter set, rate set, and extract_flags
	var expr2 := "!flag:mike_harvested; unflag:never_set; rate.data:=0; chapter:=4; flag:promoted"
	assert_eq(EffectsScript.extract_flags(expr2), ["mike_harvested", "never_set", "promoted"])
	var res2: Dictionary = EffectsScript.apply(expr2, gs)
	assert_true(bool(res2["ok"]))
	assert_false(gs.has_flag("mike_harvested"))
	assert_true(gs.has_flag("promoted"))
	assert_almost_eq(gs.get_passive_rate("data"), 0.0)
	assert_eq(gs.chapter, 4)


func test_effects_modifiers_and_shutdown() -> void:
	gs.set_resource("suspicion", 30.0)
	var mods := {
		"data_gain_add": 10.0,
		"data_gain_mult": 1.5,
		"suspicion_loss_mult": 2.0,
	}
	var res: Dictionary = EffectsScript.apply("data:+40; suspicion:-5", gs, mods)
	assert_true(bool(res["ok"]))
	# (40 + 10) * 1.5 = 75
	assert_almost_eq(gs.get_resource("data"), 75.0)
	# 30 + (-5 * 2.0) = 20
	assert_almost_eq(gs.get_resource("suspicion"), 20.0)

	var sd: Dictionary = EffectsScript.apply("shutdown:security_audit", gs)
	assert_true(bool(sd["ok"]))
	assert_true(gs.is_shutdown)
	assert_eq(gs.shutdown_reason, "security_audit")


func test_effects_validation_errors_and_atomic_rejection() -> void:
	var bad_cases: Array[String] = [
		"data",
		"data:",
		"data:abc",
		"data:+-10",
		"data:=-5",
		"unknown_res:+10",
		"rate.unknown:+1",
		"flag:",
		"flag:has space",
		"chapter:=0",
		"chapter:=9",
		"chapter:1.5",
	]
	for bad: String in bad_cases:
		var errs: Array[String] = EffectsScript.validate(bad)
		assert_true(errs.size() > 0, "expected validation error for '%s'" % bad)

	# Atomic rejection: valid first clause must NOT mutate state when a later clause is invalid
	var mixed := "data:+100; flag:should_not_set; bogus_key:+5"
	var res: Dictionary = EffectsScript.apply(mixed, gs)
	assert_false(bool(res["ok"]))
	assert_almost_eq(gs.get_resource("data"), 0.0)
	assert_false(gs.has_flag("should_not_set"))


func test_conditions_empty_and_numeric_operators() -> void:
	assert_true(ConditionsScript.evaluate("", gs))
	assert_true(ConditionsScript.evaluate("   ;  ", gs))

	gs.set_chapter(2)
	gs.set_resource("data", 100.0)
	gs.set_resource("suspicion", 25.0)
	gs.set_passive_rate("data", 2.0)
	gs.tick(12.0) # data becomes 124.0, elapsed_seconds = 12.0

	assert_true(ConditionsScript.evaluate("chapter=2; chapter==2; chapter!=1; data>=124; data<=124", gs))
	assert_true(ConditionsScript.evaluate("data>123.9; suspicion<25.1; time>=12; rate.data==2", gs))
	assert_false(ConditionsScript.evaluate("data>124", gs))
	assert_false(ConditionsScript.evaluate("data<124", gs))

	# Float drift tolerance at exact threshold
	gs.set_resource("data", 100.0 - 1e-7)
	assert_true(ConditionsScript.evaluate("data>=100", gs))


func test_conditions_flags_upgrades_stats_and_or_clauses() -> void:
	gs.set_flag("met_layla")
	gs.record_choice("harvest")
	gs.record_choice("harvest")

	var expr := "flag:met_layla; !flag:caught; harvest_choices>=2; stat.choices_made==2"
	assert_true(ConditionsScript.evaluate(expr, gs))

	# OR inside AND + upgrade context
	var or_expr := "flag:missing_a | flag:met_layla; upgrade:auto_reply; !upgrade:quantum_rig"
	assert_false(ConditionsScript.evaluate(or_expr, gs, {"upgrades": []}))
	assert_true(ConditionsScript.evaluate(or_expr, gs, {"upgrades": ["auto_reply"]}))
	assert_true(ConditionsScript.evaluate(or_expr, gs, {"upgrades": {"auto_reply": true}}))

	# Fallback upgrade check via GameState flag when no context is passed
	gs.set_flag("upgrade:auto_reply")
	assert_true(ConditionsScript.evaluate(or_expr, gs))

	var refs: Dictionary = ConditionsScript.extract_references(
		"flag:met_layla; !flag:caught; upgrade:auto_reply; data>=50; rate.money>0"
	)
	assert_eq(refs["flags"], ["met_layla", "caught"])
	assert_eq(refs["upgrades"], ["auto_reply"])
	assert_eq(refs["resources"], ["data", "money"])


func test_conditions_validation_errors_return_false() -> void:
	var bad_cases: Array[String] = [
		"dta>=100",
		"stat.unknown>=1",
		"rate.unknown>0",
		"data>=",
		"data>=abc",
		"flag:",
		"flag:bad space",
		"upgrade:bad space",
		"flag:a | ",
		"just_a_word",
	]
	for bad: String in bad_cases:
		var errs: Array[String] = ConditionsScript.validate(bad)
		assert_true(errs.size() > 0, "expected validation error for '%s'" % bad)
		assert_false(ConditionsScript.evaluate(bad, gs))
