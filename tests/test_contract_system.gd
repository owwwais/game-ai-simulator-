extends "res://tests/test_case.gd"
## T17 headless unit tests for `ContractSystem` and `ContentDB` `contracts.csv` support:
## schema validation, Chapter 1 dormancy vs Chapter 2 offer board, `compute` as concurrency capacity,
## cancellation, `contract_speed_mult` + overloaded compute throttling, repeatable vs one-shot
## contracts, mid-tick shutdown safety, and snapshot / SaveSystem / MainController integration.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const ContractSystemScript := preload("res://scripts/systems/contract_system.gd")
const MainScene := preload("res://scenes/main.tscn")

const TEST_SAVE_PATH := "user://test_t17_contracts_save.json"

const MIN_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m1,1,random,User,chapter>=1,0,1.0,true,false,Hi,Ping.,Hi,Hello.,data:+5,,Nice,Great!,data:+5,,Grab,Sync.,data:+10,
"""

const MIN_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n1,0,wire,chapter>=1,1,true,Quiet day.
"""

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_turbo_batch,2,infra,Async Batch Scheduler,Doubles corporate contract execution speed and boosts data yield.,data:50,,chapter>=2,,contract_speed_mult:2.0;data_gain_mult:1.5
"""

const TEST_CONTRACTS_CSV := """id,chapter,client_id,client_name,title,description,compute_cost,duration,conditions,priority,weight,repeatable,start_effects,complete_effects
c_hr,2,acme,Acme Corp,Resume Filter,Screen resumes.,1,20,chapter>=2,5,1.0,false,suspicion:+2,data:+100;satisfaction:+4;flag:acme_done
c_support,2,globex,Globex,Support Bot,Close tickets.,1,10,chapter>=2,4,1.0,true,,data:+40;satisfaction:+2
c_warehouse,2,megamart,MegaMart,Warehouse Shift AI,Optimize hubs.,2,30,chapter>=2;data>=200,6,1.0,false,,data:+250;suspicion:+10;flag:megamart_done
c_gated_upg,2,omnibank,OmniBank,High-Freq Audit,Requires turbo scheduler.,1,15,chapter>=2;upgrade:u_turbo_batch,3,1.0,false,,data:+120
"""

var state: Node
var db: Node
var upgrades: Node
var contracts: Node
var extra_loc: Node = null
var extra_nodes: Array[Node] = []


func before_each() -> void:
	_cleanup_save_files()
	state = GameStateScript.new()
	state.reset()
	db = ContentDBScript.new()
	var load_res: Dictionary = db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"contracts": TEST_CONTRACTS_CSV,
	})
	assert_true(bool(load_res["ok"]), "fixture CSVs must load: %s" % str(load_res.get("errors", [])))

	upgrades = UpgradeSystemScript.new()
	upgrades.setup(state, db)

	contracts = ContractSystemScript.new()
	contracts.setup(state, db, 12345)
	contracts.bind_to_upgrades(upgrades)


func after_each() -> void:
	for n: Node in extra_nodes:
		if n != null and is_instance_valid(n):
			n.free()
	extra_nodes.clear()
	if extra_loc != null and is_instance_valid(extra_loc):
		extra_loc._unregister_translations()
		extra_loc.free()
	extra_loc = null
	for n: Node in [contracts, upgrades, db, state]:
		if n != null and is_instance_valid(n):
			n.free()
	contracts = null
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


func test_content_db_loads_contracts_csv_and_rejects_invalid_schemas() -> void:
	var live_db := ContentDBScript.new()
	extra_nodes.append(live_db)
	var live_res: Dictionary = live_db.load_all("res://data")
	assert_true(bool(live_res["ok"]), _err_text(live_res))
	assert_true(live_db.contracts.size() >= 3)

	var acme: Dictionary = live_db.get_contract("ch2_acme_hr")
	assert_false(acme.is_empty())
	assert_eq(int(acme["chapter"]), 2)
	assert_almost_eq(float(acme["compute_cost"]), 1.0)
	assert_almost_eq(float(acme["duration"]), 30.0)
	assert_eq(live_db.get_contracts_for_chapter(2).size(), live_db.contracts.size())

	# Bad compute_cost <= 0
	var bad_compute_db := ContentDBScript.new()
	extra_nodes.append(bad_compute_db)
	var res_bad_comp: Dictionary = bad_compute_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"contracts": TEST_CONTRACTS_CSV.replace(",1,20,", ",0,20,"),
	})
	assert_false(bool(res_bad_comp["ok"]))
	assert_has(_err_text(res_bad_comp), "compute_cost must be > 0")

	# Bad duration <= 0
	var bad_dur_db := ContentDBScript.new()
	extra_nodes.append(bad_dur_db)
	var res_bad_dur: Dictionary = bad_dur_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"contracts": TEST_CONTRACTS_CSV.replace(",1,20,", ",1,-5,"),
	})
	assert_false(bool(res_bad_dur["ok"]))
	assert_has(_err_text(res_bad_dur), "duration must be > 0")

	# Broken upgrade reference in contract conditions
	var bad_ref_db := ContentDBScript.new()
	extra_nodes.append(bad_ref_db)
	var res_bad_ref: Dictionary = bad_ref_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"contracts": TEST_CONTRACTS_CSV.replace("upgrade:u_turbo_batch", "upgrade:missing_upg"),
	})
	assert_false(bool(res_bad_ref["ok"]))
	assert_has(_err_text(res_bad_ref), "unknown upgrade 'missing_upg'")


func test_chapter1_dormancy_and_chapter2_offer_spawning_and_decline() -> void:
	# Dormant during Chapter 1
	assert_eq(int(state.chapter), 1)
	contracts.tick(20.0)
	assert_eq(contracts.available_offers.size(), 0)
	assert_true(contracts.spawn_next_offer().is_empty())

	var added_ids: Array[String] = []
	var removed_events: Array = []
	contracts.offer_added.connect(func(offer: Dictionary) -> void:
		added_ids.append(str(offer["contract_id"])))
	contracts.offer_removed.connect(func(inst_id: int, cid: String, reason: String) -> void:
		removed_events.append([inst_id, cid, reason]))

	# Entering Chapter 2 immediately populates the offer board with eligible contracts
	state.set_chapter(2)
	assert_eq(contracts.available_offers.size(), 2)
	assert_eq(added_ids, ["c_hr", "c_support"])

	# Unlocking data>=200 allows the higher-priority c_warehouse onto the 3rd board slot on refresh tick
	state.set_resource("data", 250.0)
	contracts.tick(contracts.offer_refresh_interval)
	assert_eq(contracts.available_offers.size(), 3)
	assert_eq(added_ids[2], "c_warehouse")

	# Declining an offer removes it cleanly and lets it respawn on a later refresh interval
	var first_inst: int = int(contracts.available_offers[0]["instance_id"])
	var first_cid: String = str(contracts.available_offers[0]["contract_id"])
	assert_true(contracts.decline_offer(first_inst))
	assert_false(contracts.decline_offer(99999))
	assert_eq(contracts.available_offers.size(), 2)
	assert_eq(removed_events.size(), 1)
	assert_eq(removed_events[0], [first_inst, first_cid, "declined"])

	contracts.tick(contracts.offer_refresh_interval)
	assert_eq(contracts.available_offers.size(), 3)


func test_compute_concurrency_limit_accept_cancel_and_parallel_execution() -> void:
	state.set_chapter(2)
	state.set_resource("compute", 2.0)
	state.set_resource("data", 250.0)
	contracts.fill_offers()
	assert_eq(contracts.available_offers.size(), 3)

	assert_almost_eq(contracts.get_total_compute(), 2.0)
	assert_almost_eq(contracts.get_used_compute(), 0.0)
	assert_almost_eq(contracts.get_available_compute(), 2.0)

	# Accept c_hr (costs 1 compute, applies start_effects suspicion:+2)
	var start_res: Dictionary = contracts.accept_contract_by_id("c_hr")
	assert_true(bool(start_res["ok"]))
	var hr_inst: int = int(start_res["instance_id"])
	assert_almost_eq(state.get_resource("suspicion"), 2.0)
	# Compute resource is reserved concurrency capacity, NOT deducted from GameState!
	assert_almost_eq(state.get_resource("compute"), 2.0)
	assert_almost_eq(contracts.get_used_compute(), 1.0)
	assert_almost_eq(contracts.get_available_compute(), 1.0)

	# c_warehouse requires 2 compute, so with only 1 available compute it must be blocked
	var blocked_res: Dictionary = contracts.accept_contract_by_id("c_warehouse")
	assert_false(bool(blocked_res["ok"]))
	assert_eq(str(blocked_res["reason"]), "insufficient_compute")
	assert_almost_eq(float(blocked_res["required_compute"]), 2.0)
	assert_almost_eq(float(blocked_res["available_compute"]), 1.0)

	# c_support requires 1 compute, which fits alongside c_hr (2/2 compute utilized)
	var sup_res: Dictionary = contracts.accept_contract_by_id("c_support")
	assert_true(bool(sup_res["ok"]))
	assert_almost_eq(contracts.get_used_compute(), 2.0)
	assert_almost_eq(contracts.get_available_compute(), 0.0)

	# Cancelling c_hr aborts without completion rewards and immediately frees 1 compute
	var cancelled_ids: Array[String] = []
	contracts.contract_cancelled.connect(func(entry: Dictionary) -> void:
		cancelled_ids.append(str(entry["contract_id"])))

	var cancel_res: Dictionary = contracts.cancel_contract(hr_inst)
	assert_true(bool(cancel_res["ok"]))
	assert_eq(cancelled_ids, ["c_hr"])
	assert_false(state.has_flag("acme_done"))
	assert_almost_eq(contracts.get_used_compute(), 1.0)
	assert_almost_eq(contracts.get_available_compute(), 1.0)

	# Tick 10s so c_support (duration 10s) completes, freeing all 2.0 compute
	state.trust_suspicion_decay_factor = 0.0
	contracts.tick(10.0)
	assert_eq(contracts.active_contracts.size(), 0)
	assert_almost_eq(contracts.get_used_compute(), 0.0)
	assert_almost_eq(contracts.get_available_compute(), 2.0)
	assert_almost_eq(state.get_resource("data"), 290.0)

	# Now c_warehouse (compute_cost 2) can be accepted!
	var wh_res: Dictionary = contracts.accept_contract_by_id("c_warehouse")
	assert_true(bool(wh_res["ok"]))
	assert_almost_eq(contracts.get_used_compute(), 2.0)


func test_speed_modifiers_overloaded_compute_throttling_and_repeatable_rewards() -> void:
	state.set_chapter(2)
	state.set_resource("compute", 2.0)
	state.set_resource("data", 100.0)
	state.trust_suspicion_decay_factor = 0.0

	# Purchase u_turbo_batch (costs 50 data -> leaves 50 data; grants contract_speed_mult:2.0, data_gain_mult:1.5)
	var buy_res: Dictionary = upgrades.purchase("u_turbo_batch")
	assert_true(bool(buy_res["ok"]))
	assert_almost_eq(state.get_resource("data"), 50.0)

	# Fill remaining offer board slot so c_gated_upg (requires upgrade:u_turbo_batch) is also offered
	contracts.fill_offers()
	var offered_ids: Array[String] = []
	for offer: Dictionary in contracts.available_offers:
		offered_ids.append(str(offer["contract_id"]))
	assert_has(offered_ids, "c_gated_upg")

	# Accept c_hr (20s duration, complete_effects data:+100;satisfaction:+4;flag:acme_done)
	assert_true(bool(contracts.accept_contract_by_id("c_hr")["ok"]))
	# At 2.0x contract_speed_mult, 5 real seconds advances 10 contract seconds (50% progress)
	contracts.tick(5.0)
	assert_eq(contracts.active_contracts.size(), 1)
	assert_almost_eq(float(contracts.active_contracts[0]["progress"]), 0.5)

	# Simulate compute loss below reserved compute: accept c_support (used_compute = 2.0), then drop compute to 1.0
	assert_true(bool(contracts.accept_contract_by_id("c_support")["ok"]))
	assert_almost_eq(contracts.get_used_compute(), 2.0)
	state.set_resource("compute", 1.0)
	# Base 2.0x * (1.0 total / 2.0 used) = 1.0x effective speed!
	assert_almost_eq(contracts.get_effective_speed_multiplier(), 1.0)

	# If compute hits 0, contracts stall without crashing
	state.set_resource("compute", 0.0)
	assert_almost_eq(contracts.get_effective_speed_multiplier(), 0.0)
	contracts.tick(5.0)
	assert_almost_eq(float(contracts.active_contracts[0]["elapsed"]), 10.0)

	# Restore compute to 2.0 -> 2.0x speed resumes; 5s finishes both c_hr (10s left) and c_support (10s left)
	state.set_resource("compute", 2.0)
	contracts.tick(5.0)
	assert_eq(contracts.active_contracts.size(), 0)
	assert_true(contracts.is_contract_completed("c_hr"))
	assert_eq(contracts.get_completion_count("c_hr"), 1)
	assert_eq(contracts.get_completion_count("c_support"), 1)
	assert_true(state.has_flag("acme_done"))
	# Data gained: (100 * 1.5) + (40 * 1.5) = 150 + 60 = 210 -> 50 + 210 = 260
	assert_almost_eq(state.get_resource("data"), 260.0)

	# Non-repeatable c_hr must NOT reappear, while repeatable c_support CAN reappear and complete a 2nd time
	contracts.fill_offers()
	var post_ids: Array[String] = []
	for offer: Dictionary in contracts.available_offers:
		post_ids.append(str(offer["contract_id"]))
	assert_false("c_hr" in post_ids)
	assert_has(post_ids, "c_support")

	assert_true(bool(contracts.accept_contract_by_id("c_support")["ok"]))
	contracts.tick(5.0)
	assert_eq(contracts.get_completion_count("c_support"), 2)
	assert_eq(contracts.total_completed_count, 3)


func test_shutdown_mid_batch_freezes_and_snapshot_roundtrip_with_main_controller() -> void:
	# 1. Simultaneous completion where first contract causes shutdown freezes second contract
	var danger_db := ContentDBScript.new()
	extra_nodes.append(danger_db)
	var danger_csv := """id,chapter,client_id,client_name,title,description,compute_cost,duration,conditions,priority,weight,repeatable,start_effects,complete_effects
c_boom,2,x,Corp X,Risky Scrape,Triggers shutdown.,1,10,chapter>=2,2,1.0,false,,suspicion:+100;flag:boom_done
c_after,2,y,Corp Y,Follow Batch,Should freeze.,1,10,chapter>=2,1,1.0,false,,data:+500;flag:after_done
"""
	assert_true(bool(danger_db.load_from_csv_strings({
		"messages": MIN_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": MIN_NEWS_CSV,
		"contracts": danger_csv,
	})["ok"]))

	var danger_state := GameStateScript.new()
	danger_state.reset()
	extra_nodes.append(danger_state)
	danger_state.trust_suspicion_decay_factor = 0.0
	danger_state.set_resource("compute", 2.0)
	var danger_contracts := ContractSystemScript.new()
	extra_nodes.append(danger_contracts)
	danger_contracts.setup(danger_state, danger_db, 99)
	danger_state.set_chapter(2)

	assert_true(bool(danger_contracts.accept_contract_by_id("c_boom")["ok"]))
	assert_true(bool(danger_contracts.accept_contract_by_id("c_after")["ok"]))
	danger_contracts.tick(10.0)

	assert_true(danger_state.is_shutdown)
	assert_true(danger_state.has_flag("boom_done"))
	assert_false(danger_state.has_flag("after_done"))
	assert_eq(danger_contracts.total_completed_count, 1)
	assert_eq(danger_contracts.active_contracts.size(), 1)

	# 2. MainController integration: ticking + SaveSystem roundtrip of active contract progress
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
	main_ui.setup_with_dependencies(mc_state, mc_db, extra_loc, TEST_SAVE_PATH, 77)
	main_ui.start_fresh_session(false)
	assert_true(main_ui.contract_system != null)

	mc_state.set_resource("permissions", 1.0)
	mc_state.set_resource("data", 150.0)
	main_ui._on_advance_chapter_requested()
	main_ui.step_transition(1.0)
	main_ui.chapter_card._continue_btn.pressed.emit()

	assert_eq(int(mc_state.chapter), 2)
	assert_true(main_ui.contract_system.available_offers.size() >= 2)

	var accept_res: Dictionary = main_ui.contract_system.accept_contract_by_id("ch2_acme_hr")
	assert_true(bool(accept_res["ok"]))
	main_ui.step_simulation(12.0)
	assert_eq(main_ui.contract_system.active_contracts.size(), 1)
	assert_almost_eq(float(main_ui.contract_system.active_contracts[0]["elapsed"]), 12.0)

	assert_true(bool(main_ui.save_system.save_game()["ok"]))

	# Reset session, then Continue from save -> active contract progress & reserved compute are restored
	mc_state.reset()
	main_ui.contract_system.reset()
	assert_eq(main_ui.contract_system.active_contracts.size(), 0)

	assert_true(bool(main_ui.continue_saved_session()["ok"]))
	assert_eq(int(mc_state.chapter), 2)
	assert_eq(main_ui.contract_system.active_contracts.size(), 1)
	assert_eq(str(main_ui.contract_system.active_contracts[0]["contract_id"]), "ch2_acme_hr")
	assert_almost_eq(float(main_ui.contract_system.active_contracts[0]["elapsed"]), 12.0)
	assert_almost_eq(main_ui.contract_system.get_used_compute(), 1.0)
