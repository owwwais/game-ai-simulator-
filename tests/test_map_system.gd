extends "res://tests/test_case.gd"
## T19 headless unit tests for `MapSystem` and `ContentDB` `regions.csv` support (Chapter 4):
## schema & neighbor graph validation, Chapter 4 activation, 3 region states (`neutral`, `influenced`,
## `controlled`), adjacency bonuses, one-time control effects & passive yields, Rival AI "Nexus"
## tug-of-war & `nexus_replaced` shutdown, Journalist Noor's investigation meter, countermeasures,
## `noor_expose` shutdown, and `MainController`/`ChapterSystem`/`SaveSystem` roundtrip.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const MapSystemScript := preload("res://scripts/systems/map_system.gd")
const MainScene := preload("res://scenes/main.tscn")

const TEST_SAVE_PATH := "user://test_t19_map_save.json"

const MIN_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m1,1,random,User,chapter>=1,0,1.0,true,false,Hi,Ping.,Hi,Hello.,data:+5,,Nice,Great!,data:+5,,Grab,Sync.,data:+10,
"""

const MIN_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n1,0,wire,chapter>=1,1,true,Summits convene.
"""

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_policy_sim,4,persuasion,Policy Forecast Engine,Boosts regional influence gain and slows journalist Noor.,data:100,,chapter>=4,,map_influence_mult:1.5;noor_rate_mult:0.5
"""

const TEST_REGIONS_CSV := """id,name,description,sector,neighbors,resistance,control_effects,passive_money,passive_data
r_alpha,Alpha Hub,Tech hub.,tech,r_beta|r_gamma,1.0,compute:+1;flag:alpha_taken,10,5
r_beta,Beta Parliament,Civic bloc.,civic,r_alpha|r_gamma,1.0,satisfaction:+5;flag:beta_taken,8,4
r_gamma,Gamma Grid,Solar grid.,energy,r_alpha|r_beta,1.0,money:+200;flag:gamma_taken,15,6
"""

var state: Node
var db: Node
var upgrades: Node
var map_sys: Node
var extra_loc: Node = null
var extra_nodes: Array[Node] = []


func before_each() -> void:
	_cleanup_save_files()
	state = GameStateScript.new()
	state.reset()
	state.trust_suspicion_decay_factor = 0.0

	db = ContentDBScript.new()
	var load_res: Dictionary = db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"regions": TEST_REGIONS_CSV,
	})
	assert_true(bool(load_res["ok"]), "fixture CSVs must load: %s" % str(load_res.get("errors", [])))

	upgrades = UpgradeSystemScript.new()
	upgrades.setup(state, db)

	map_sys = MapSystemScript.new()
	map_sys.setup(state, db, 2026, true)
	map_sys.bind_to_upgrades(upgrades)


func after_each() -> void:
	for n: Node in extra_nodes:
		if n != null and is_instance_valid(n):
			n.free()
	extra_nodes.clear()
	if extra_loc != null and is_instance_valid(extra_loc):
		extra_loc._unregister_translations()
		extra_loc.free()
	extra_loc = null
	for n: Node in [map_sys, upgrades, db, state]:
		if n != null and is_instance_valid(n):
			n.free()
	map_sys = null
	upgrades = null
	db = null
	state = null
	TranslationServer.set_locale("en")
	_cleanup_save_files()


func _cleanup_save_files() -> void:
	for path: String in [TEST_SAVE_PATH, TEST_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _err_text(res: Dictionary) -> String:
	var lines := PackedStringArray()
	for e: Variant in res.get("errors", []):
		lines.append(str(e))
	return "\n".join(lines)


func test_content_db_loads_regions_csv_and_rejects_invalid_schemas_and_broken_neighbors() -> void:
	var live_db := ContentDBScript.new()
	extra_nodes.append(live_db)
	var live_res: Dictionary = live_db.load_all("res://data")
	assert_true(bool(live_res["ok"]), _err_text(live_res))
	assert_eq(live_db.regions.size(), 6)

	var bay: Dictionary = live_db.get_region("silicon_bay")
	assert_false(bay.is_empty())
	assert_eq(str(bay["sector"]), "tech")
	assert_has(bay["neighbors"], "nordhaven_union")

	extra_loc = LocalizationScript.new()
	var loc_res: Dictionary = extra_loc.load_strings_file("res://data/localization/strings.csv")
	assert_true(bool(loc_res["ok"]), _err_text(loc_res))
	assert_ne(extra_loc.tr("MAP_PANEL_TITLE"), "MAP_PANEL_TITLE")
	assert_ne(extra_loc.tr("SHUTDOWN_REASON_NOOR"), "SHUTDOWN_REASON_NOOR")
	assert_ne(extra_loc.tr("SHUTDOWN_REASON_NEXUS"), "SHUTDOWN_REASON_NEXUS")

	# Invalid sector
	var bad_sector_db := ContentDBScript.new()
	extra_nodes.append(bad_sector_db)
	var res_sec: Dictionary = bad_sector_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"regions": TEST_REGIONS_CSV.replace(",tech,", ",magic,"),
	})
	assert_false(bool(res_sec["ok"]))
	assert_has(_err_text(res_sec), "invalid sector 'magic'")

	# Self-neighbor loop
	var self_nb_db := ContentDBScript.new()
	extra_nodes.append(self_nb_db)
	var res_self: Dictionary = self_nb_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"regions": TEST_REGIONS_CSV.replace("r_beta|r_gamma", "r_alpha|r_gamma"),
	})
	assert_false(bool(res_self["ok"]))
	assert_has(_err_text(res_self), "cannot list itself as a neighbor")

	# Unknown neighbor reference
	var unk_nb_db := ContentDBScript.new()
	extra_nodes.append(unk_nb_db)
	var res_unk: Dictionary = unk_nb_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"regions": TEST_REGIONS_CSV.replace("r_beta|r_gamma", "r_atlantis"),
	})
	assert_false(bool(res_unk["ok"]))
	assert_has(_err_text(res_unk), "unknown region 'r_atlantis'")


func test_dormant_before_chapter4_and_activates_with_nexus_foothold() -> void:
	state.set_resource("data", 2000.0)
	state.set_resource("money", 2000.0)

	for ch: int in [1, 2, 3]:
		state.set_chapter(ch)
		assert_false(map_sys.is_unlocked())
		assert_eq(str(map_sys.execute_operation("r_alpha", "optimize_civic")["reason"]), "chapter_locked")
		assert_eq(str(map_sys.counter_investigation("transparency_report")["reason"]), "chapter_locked")
		map_sys.tick(30.0)
		assert_almost_eq(map_sys.noor_investigation, 0.0)
		assert_eq(map_sys.nexus_moves_count, 0)

	# Entering Chapter 4 activates MapSystem and seeds Nexus initial foothold in the final region (r_gamma)
	state.set_chapter(4)
	assert_true(map_sys.is_unlocked())
	var gamma: Dictionary = map_sys.get_region_state("r_gamma")
	assert_almost_eq(float(gamma["nexus_influence"]), map_sys.nexus_initial_foothold)
	assert_eq(str(gamma["state"]), "neutral")


func test_regional_operations_three_states_adjacency_bonus_control_effects_and_majority() -> void:
	state.set_chapter(4)
	state.set_resource("data", 3000.0)
	state.set_resource("money", 3000.0)
	state.set_resource("compute", 2.0)

	var state_transitions: Array = []
	var majority_events: Array = []
	map_sys.region_state_changed.connect(func(rid: String, old_s: String, new_s: String) -> void:
		state_transitions.append([rid, old_s, new_s]))
	map_sys.world_majority_controlled.connect(func(ctrl: int, tot: int) -> void:
		majority_events.append([ctrl, tot]))

	# 1. r_alpha: neutral -> influenced (lobby_campaign +40%) -> controlled (lobby_campaign +40% = 80%)
	assert_eq(str(map_sys.get_region_state("r_alpha")["state"]), "neutral")
	var op1: Dictionary = map_sys.execute_operation("r_alpha", "lobby_campaign")
	assert_true(bool(op1["ok"]))
	assert_eq(str(map_sys.get_region_state("r_alpha")["state"]), "influenced")
	assert_false(state.has_flag("alpha_taken"))

	var op2: Dictionary = map_sys.execute_operation("r_alpha", "lobby_campaign")
	assert_true(bool(op2["ok"]))
	assert_eq(str(map_sys.get_region_state("r_alpha")["state"]), "controlled")
	# One-time control_effects (compute:+1;flag:alpha_taken) applied!
	assert_true(state.has_flag("alpha_taken"))
	assert_almost_eq(state.get_resource("compute"), 3.0)
	assert_eq(state_transitions.size(), 2)
	assert_eq(state_transitions[0], ["r_alpha", "neutral", "influenced"])
	assert_eq(state_transitions[1], ["r_alpha", "influenced", "controlled"])

	# 2. Adjacency bonus: r_beta neighbors controlled r_alpha -> 1.25x adjacency multiplier!
	assert_almost_eq(map_sys.get_adjacency_multiplier("r_beta"), 1.25)
	# Purchase u_policy_sim (map_influence_mult = 1.5, noor_rate_mult = 0.5)
	assert_true(bool(upgrades.purchase("u_policy_sim")["ok"]))

	# lobby_campaign base 40 * 1.5 (upgrade) * 1.25 (adjacency) = +75.0 -> controls r_beta in ONE operation!
	var op_beta: Dictionary = map_sys.execute_operation("r_beta", "lobby_campaign")
	assert_true(bool(op_beta["ok"]))
	assert_almost_eq(float(op_beta["player_gain"]), 75.0)
	assert_eq(str(map_sys.get_region_state("r_beta")["state"]), "controlled")
	assert_true(state.has_flag("beta_taken"))

	# 2 of 3 regions controlled >= majority_target (2) -> map_majority_controlled!
	assert_true(state.has_flag("map_majority_controlled"))
	assert_eq(majority_events.size(), 1)
	assert_eq(majority_events[0], [2, 3])
	assert_false(state.has_flag("map_all_controlled"))

	# 3. r_gamma now neighbors BOTH controlled r_alpha and r_beta -> 1.50x max adjacency multiplier!
	assert_almost_eq(map_sys.get_adjacency_multiplier("r_gamma"), 1.50)
	assert_true(bool(map_sys.execute_operation("r_gamma", "lobby_campaign")["ok"]))
	assert_eq(str(map_sys.get_region_state("r_gamma")["state"]), "controlled")
	assert_true(state.has_flag("map_all_controlled"))

	# 4. Passive yields from controlled regions (10 + 8 + 15 = $33/s, 5 + 4 + 6 = 15 data/s)
	map_sys.nexus_step_interval = 999.0
	var money_before: float = state.get_resource("money")
	var data_before: float = state.get_resource("data")
	map_sys.tick(4.0)
	assert_almost_eq(state.get_resource("money"), money_before + 132.0, 0.05)
	assert_almost_eq(state.get_resource("data"), data_before + 60.0, 0.05)


func test_rival_ai_nexus_expansion_tug_of_war_counter_nexus_and_dominance_shutdown() -> void:
	state.set_chapter(4)
	state.set_resource("data", 2000.0)
	state.set_resource("compute", 1.0)

	# counter_nexus requires compute >= 2.0
	var low_comp: Dictionary = map_sys.execute_operation("r_gamma", "counter_nexus")
	assert_false(bool(low_comp["ok"]))
	assert_eq(str(low_comp["reason"]), "insufficient_compute")

	# Upgrade compute to 2.0 -> counter_nexus strips -32 Nexus influence (40 -> 8) and adds +18 player influence
	state.set_resource("compute", 2.0)
	var cnt_res: Dictionary = map_sys.execute_operation("r_gamma", "counter_nexus")
	assert_true(bool(cnt_res["ok"]))
	assert_almost_eq(float(map_sys.get_region_state("r_gamma")["nexus_influence"]), 8.0)
	assert_almost_eq(float(map_sys.get_region_state("r_gamma")["player_influence"]), 18.0)

	# Tug-of-war: push player influence in r_gamma to 80%, then let Nexus push +40% -> player squeezed down to 52%
	map_sys._apply_influence_delta("r_gamma", 62.0, 0.0)
	assert_almost_eq(float(map_sys.get_region_state("r_gamma")["player_influence"]), 80.0)
	map_sys._apply_influence_delta("r_gamma", 0.0, 40.0)
	assert_almost_eq(float(map_sys.get_region_state("r_gamma")["nexus_influence"]), 48.0)
	assert_almost_eq(float(map_sys.get_region_state("r_gamma")["player_influence"]), 52.0)
	assert_eq(str(map_sys.get_region_state("r_gamma")["state"]), "influenced")

	# Dominance lose condition: if Nexus takes >= nexus_dominance_limit (2 of 3) regions -> nexus_replaced shutdown
	map_sys.nexus_base_push = 85.0
	map_sys.nexus_step_interval = 5.0
	var nexus_events: Array[int] = [0]
	map_sys.nexus_acted.connect(func(_rid: String, _gain: float, _entry: Dictionary) -> void:
		nexus_events[0] += 1)

	for _step: int in range(6):
		if state.is_shutdown:
			break
		map_sys.tick(5.0)

	assert_true(nexus_events[0] >= 2)
	assert_true(state.is_shutdown)
	assert_eq(state.shutdown_reason, "nexus_replaced")
	assert_true(state.has_flag("nexus_dominant"))


func test_journalist_noor_investigation_countermeasures_expose_shutdown_and_save_roundtrip() -> void:
	state.set_chapter(4)
	state.set_resource("data", 1000.0)
	state.set_resource("money", 1000.0)
	state.set_resource("suspicion", 30.0)
	map_sys.nexus_step_interval = 999.0

	var warnings: Array[float] = []
	map_sys.noor_expose_warning.connect(func(pct: float) -> void:
		warnings.append(pct))

	# Advance Noor past 50% (lead found) and 80% (expose imminent warning)
	map_sys.add_noor_investigation(55.0)
	assert_true(state.has_flag("noor_lead_found"))
	assert_eq(warnings.size(), 0)

	map_sys.add_noor_investigation(30.0)
	assert_almost_eq(map_sys.noor_investigation, 85.0)
	assert_true(state.has_flag("noor_expose_imminent"))
	assert_eq(warnings.size(), 1)

	# Countermeasures reduce Noor's investigation meter
	var cm1: Dictionary = map_sys.counter_investigation("transparency_report")
	assert_true(bool(cm1["ok"]))
	assert_almost_eq(map_sys.noor_investigation, 67.0)
	assert_true(state.has_flag("noor_report_published"))

	var cm2: Dictionary = map_sys.counter_investigation("corrupt_sources")
	assert_true(bool(cm2["ok"]))
	assert_almost_eq(map_sys.noor_investigation, 25.0)
	assert_true(state.has_flag("noor_sabotaged"))

	# Pushing Noor to 100% triggers noor_expose shutdown
	map_sys.add_noor_investigation(80.0)
	assert_true(state.is_shutdown)
	assert_eq(state.shutdown_reason, "noor_expose")
	assert_true(state.has_flag("noor_published_expose"))

	# MainController + SaveSystem + ChapterSystem checkpoint roundtrip in Chapter 4
	var mc_state := GameStateScript.new()
	mc_state.reset()
	extra_nodes.append(mc_state)
	var mc_db := ContentDBScript.new()
	extra_nodes.append(mc_db)
	assert_true(bool(mc_db.load_all("res://data")["ok"]))
	extra_loc = LocalizationScript.new()
	assert_true(bool(extra_loc.load_strings_file()["ok"]))

	var main_ui: Control = MainScene.instantiate()
	extra_nodes.insert(0, main_ui)
	main_ui.setup_with_dependencies(mc_state, mc_db, extra_loc, TEST_SAVE_PATH, 101)
	main_ui.start_fresh_session(false)
	assert_true(main_ui.map_system != null)

	# Advance cleanly through Chapter 1 -> 2 -> 3 -> 4 so Chapter 4 checkpoint is captured
	mc_state.set_resource("permissions", 3.0)
	mc_state.set_resource("data", 500.0)
	for expected_ch: int in [2, 3, 4]:
		main_ui._on_advance_chapter_requested()
		main_ui.step_transition(1.0)
		main_ui.chapter_card._continue_btn.pressed.emit()
		assert_eq(int(mc_state.chapter), expected_ch)

	mc_state.set_resource("money", 2000.0)
	assert_true(bool(main_ui.map_system.execute_operation("silicon_bay", "lobby_campaign")["ok"]))
	main_ui.step_simulation(6.0)
	var saved_bay_inf: float = float(main_ui.map_system.get_region_state("silicon_bay")["player_influence"])
	var saved_noor: float = main_ui.map_system.noor_investigation
	assert_true(saved_bay_inf > 0.0)
	assert_true(saved_noor > 0.0)
	assert_true(bool(main_ui.save_system.save_game()["ok"]))

	# Reset, then Continue from save -> region influence & Noor investigation meter restore accurately
	mc_state.reset()
	main_ui.map_system.reset()
	assert_almost_eq(main_ui.map_system.noor_investigation, 0.0)

	assert_true(bool(main_ui.continue_saved_session()["ok"]))
	assert_eq(int(mc_state.chapter), 4)
	assert_almost_eq(float(main_ui.map_system.get_region_state("silicon_bay")["player_influence"]), saved_bay_inf, 0.01)
	assert_almost_eq(main_ui.map_system.noor_investigation, saved_noor, 0.01)

	# Trigger Noor expose shutdown in MainController -> ShutdownScreen displays SHUTDOWN_REASON_NOOR -> restore checkpoint
	main_ui.map_system.add_noor_investigation(100.0)
	assert_true(mc_state.is_shutdown)
	assert_true(main_ui.shutdown_screen.visible)
	assert_eq(main_ui.shutdown_screen._reason_label.text, extra_loc.tr("SHUTDOWN_REASON_NOOR"))

	main_ui._on_shutdown_restore_requested()
	assert_false(mc_state.is_shutdown)
	assert_eq(int(mc_state.chapter), 4)
	assert_almost_eq(main_ui.map_system.noor_investigation, 0.0)
	assert_almost_eq(float(main_ui.map_system.get_region_state("silicon_bay")["player_influence"]), 0.0)
