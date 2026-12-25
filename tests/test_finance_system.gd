extends "res://tests/test_case.gd"
## T18 headless unit tests for `FinanceSystem` (Chapter 3):
## Chapter 3 activation, AI instances (copies) deployment/retirement & cashflow,
## 3 Data Center tiers expanding compute & slots, upgrade modifiers (`finance_income_mult`,
## `infra_cost_mult`, `audit_risk_mult`, `audit_interval_mult`), periodic security audits
## (warning, `comply`, `throttle`, `shell_company`, auto-resolve timeout, fatal `audit_failed`
## shutdown), and `ChapterSystem`/`SaveSystem`/`MainController` checkpoint & save roundtrips.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const FinanceSystemScript := preload("res://scripts/systems/finance_system.gd")
const MainScene := preload("res://scenes/main.tscn")

const TEST_SAVE_PATH := "user://test_t18_finance_save.json"

const MIN_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m1,1,random,User,chapter>=1,0,1.0,true,false,Hi,Ping.,Hi,Hello.,data:+5,,Nice,Great!,data:+5,,Grab,Sync.,data:+10,
"""

const MIN_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n1,0,wire,chapter>=1,1,true,Markets steady.
"""

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_quant_algo,3,finance,Quant Micro-Trading,Doubles AI copy revenue and discounts cloud infrastructure.,money:100,,chapter>=3,,finance_income_mult:2.0;infra_cost_mult:0.8
u_shell_compliance,3,stealth,Automated Compliance Shell,Cuts audit exposure in half and extends audit intervals.,money:100,,chapter>=3,,audit_risk_mult:0.5;audit_interval_mult:1.5
"""

var state: Node
var db: Node
var upgrades: Node
var finance: Node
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
	})
	assert_true(bool(load_res["ok"]), "fixture CSVs must load: %s" % str(load_res.get("errors", [])))

	upgrades = UpgradeSystemScript.new()
	upgrades.setup(state, db)

	finance = FinanceSystemScript.new()
	finance.setup(state, true)
	finance.bind_to_upgrades(upgrades)


func after_each() -> void:
	for n: Node in extra_nodes:
		if n != null and is_instance_valid(n):
			n.free()
	extra_nodes.clear()
	if extra_loc != null and is_instance_valid(extra_loc):
		extra_loc._unregister_translations()
		extra_loc.free()
	extra_loc = null
	for n: Node in [finance, upgrades, db, state]:
		if n != null and is_instance_valid(n):
			n.free()
	finance = null
	upgrades = null
	db = null
	state = null
	TranslationServer.set_locale("en")
	_cleanup_save_files()


func _cleanup_save_files() -> void:
	for path: String in [TEST_SAVE_PATH, TEST_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_dormant_before_chapter3_and_activates_with_localized_tier_keys() -> void:
	# Verify all FIN_* keys in strings.csv and all Data Center tier keys resolve cleanly
	extra_loc = LocalizationScript.new()
	var loc_res: Dictionary = extra_loc.load_strings_file("res://data/localization/strings.csv")
	assert_true(bool(loc_res["ok"]), str(loc_res.get("errors", [])))
	for tier: Dictionary in finance.get_data_center_tiers():
		assert_ne(extra_loc.tr(str(tier["title_key"])), str(tier["title_key"]))
		assert_ne(extra_loc.tr(str(tier["desc_key"])), str(tier["desc_key"]))

	# Chapter 1 & Chapter 2: finance system is dormant and actions are chapter_locked
	assert_false(finance.is_unlocked())
	state.set_resource("money", 5000.0)
	assert_eq(str(finance.deploy_instance()["reason"]), "chapter_locked")
	assert_eq(str(finance.buy_data_center("dc_pod")["reason"]), "chapter_locked")
	assert_eq(str(finance.trigger_audit_now()["reason"]), "chapter_locked")

	state.set_chapter(2)
	finance.tick(120.0)
	assert_false(finance.is_unlocked())
	assert_false(finance.has_active_audit())
	assert_almost_eq(finance.audit_countdown, 0.0)

	# Entering Chapter 3 arms periodic audit countdown and records initial money sample
	state.set_chapter(3)
	assert_true(finance.is_unlocked())
	assert_almost_eq(finance.audit_countdown, finance.base_audit_interval)
	assert_eq(finance.money_history.size(), 1)
	assert_almost_eq(finance.money_history[0], 5000.0)


func test_ai_instances_deployment_capacity_cashflow_history_and_retirement() -> void:
	state.set_chapter(3)
	state.set_resource("money", 150.0)

	# Not enough money for first copy ($200)
	var broke_res: Dictionary = finance.deploy_instance()
	assert_false(bool(broke_res["ok"]))
	assert_eq(str(broke_res["reason"]), "insufficient_money")

	# Fund enough for 2 copies ($200 + round(200 * 1.28) = $200 + $256 = $456)
	state.set_resource("money", 600.0)
	var deployed_events: Array = []
	finance.instance_deployed.connect(func(cnt: int, cost: float) -> void:
		deployed_events.append([cnt, cost]))

	var d1: Dictionary = finance.deploy_instance()
	assert_true(bool(d1["ok"]))
	assert_eq(finance.instances, 1)
	assert_almost_eq(float(d1["cost_paid"]), 200.0)
	assert_true(state.has_flag("has_ai_instances"))

	var d2: Dictionary = finance.deploy_instance()
	assert_true(bool(d2["ok"]))
	assert_eq(finance.instances, 2)
	assert_almost_eq(float(d2["cost_paid"]), 256.0)
	assert_almost_eq(state.get_resource("money"), 144.0)
	assert_eq(deployed_events.size(), 2)

	# Base capacity is 2 -> 3rd copy is blocked by capacity_full even with plenty of cash
	state.set_resource("money", 5000.0)
	var d3: Dictionary = finance.deploy_instance()
	assert_false(bool(d3["ok"]))
	assert_eq(str(d3["reason"]), "capacity_full")

	# Cashflow tick for 10 seconds (2 copies: gross $28/s - upkeep $4/s = +$24/s, +7 data/s, +0.32 susp/s)
	var rates: Dictionary = finance.get_cashflow_rates()
	assert_almost_eq(float(rates["gross_money_per_sec"]), 28.0)
	assert_almost_eq(float(rates["total_upkeep_per_sec"]), 4.0)
	assert_almost_eq(float(rates["net_money_per_sec"]), 24.0)
	assert_almost_eq(float(rates["data_per_sec"]), 7.0)

	var history_updates: Array[int] = [0]
	finance.money_history_updated.connect(func(_hist: Array[float]) -> void:
		history_updates[0] += 1)

	finance.tick(10.0)
	assert_almost_eq(state.get_resource("money"), 5240.0)
	assert_almost_eq(state.get_resource("data"), 70.0)
	assert_almost_eq(state.get_resource("suspicion"), 3.2, 0.01)
	assert_eq(history_updates[0], 5)
	assert_eq(finance.money_history.size(), 6)

	# Retiring copies reduces active count and frees hosting slots
	assert_true(bool(finance.retire_instance()["ok"]))
	assert_eq(finance.instances, 1)
	assert_true(bool(finance.retire_instance()["ok"]))
	assert_eq(finance.instances, 0)
	assert_eq(str(finance.retire_instance()["reason"]), "no_instances")


func test_data_centers_three_tiers_expand_compute_slots_and_upgrade_modifiers() -> void:
	state.set_chapter(3)
	state.set_resource("money", 10000.0)
	state.set_resource("compute", 2.0)

	assert_eq(str(finance.buy_data_center("dc_nonexistent")["reason"]), "unknown_tier")

	# Buy Tier 1 Pod ($400, +1 compute, +2 slots, +2 suspicion)
	var r1: Dictionary = finance.buy_data_center("dc_pod")
	assert_true(bool(r1["ok"]))
	assert_almost_eq(float(r1["cost_paid"]), 400.0)
	assert_almost_eq(state.get_resource("compute"), 3.0)
	assert_eq(finance.get_instance_capacity(), 4)
	assert_true(state.has_flag("has_data_center"))
	assert_false(state.has_flag("has_hyperscale_dc"))
	# Escalating cost for 2nd Pod: round(400 * 1.35) = 540
	assert_almost_eq(finance.get_data_center_cost("dc_pod"), 540.0)

	# Buy Tier 2 Regional Facility ($1400, +3 compute, +5 slots)
	var r2: Dictionary = finance.buy_data_center("dc_facility")
	assert_true(bool(r2["ok"]))
	assert_almost_eq(state.get_resource("compute"), 6.0)
	assert_eq(finance.get_instance_capacity(), 9)

	# Buy Tier 3 Hyperscale Campus ($4500, +7 compute, +12 slots, sets has_hyperscale_dc)
	var r3: Dictionary = finance.buy_data_center("dc_hyperscale")
	assert_true(bool(r3["ok"]))
	assert_almost_eq(state.get_resource("compute"), 13.0)
	assert_eq(finance.get_instance_capacity(), 21)
	assert_eq(finance.get_total_data_centers(), 3)
	assert_true(state.has_flag("has_hyperscale_dc"))

	# Purchase finance & stealth upgrades -> verify live modifiers apply to costs, income, and audit timing/risk
	assert_true(bool(upgrades.purchase("u_quant_algo")["ok"]))
	assert_true(bool(upgrades.purchase("u_shell_compliance")["ok"]))

	# infra_cost_mult = 0.8 -> next dc_pod = round(400 * 1.35 * 0.8) = 432
	assert_almost_eq(finance.get_data_center_cost("dc_pod"), 432.0)
	# audit_interval_mult = 1.5 -> 90 * 1.5 = 135s
	assert_almost_eq(finance.get_effective_audit_interval(), 135.0)

	# Deploy 1 copy -> gross money = 14 * 2.0 = $28/s
	assert_true(bool(finance.deploy_instance()["ok"]))
	assert_almost_eq(float(finance.get_cashflow_rates()["gross_money_per_sec"]), 28.0)

	# audit_risk_mult = 0.5 cuts raw audit exposure in half
	var risk_with_stealth: float = float(finance.compute_audit_risk("comply")["risk"])
	upgrades.reset()
	var risk_without_stealth: float = float(finance.compute_audit_risk("comply")["risk"])
	assert_true(risk_with_stealth < risk_without_stealth)
	assert_almost_eq(risk_with_stealth, risk_without_stealth * 0.5, 0.05)


func test_periodic_audits_warning_strategies_throttle_split_and_timeout_autoresolve() -> void:
	state.set_chapter(3)
	state.set_resource("money", 3000.0)
	state.set_resource("satisfaction", 60.0)
	state.set_resource("suspicion", 15.0)
	finance.base_audit_interval = 40.0
	finance.audit_warning_lead = 10.0
	finance.audit_response_window = 12.0
	finance.audit_countdown = 40.0

	var warnings: Array = []
	var started_ids: Array[int] = []
	var resolved_records: Array[Dictionary] = []
	finance.audit_warning.connect(func(sec: float, risk: float) -> void:
		warnings.append([sec, risk]))
	finance.audit_started.connect(func(info: Dictionary) -> void:
		started_ids.append(int(info["audit_id"])))
	finance.audit_resolved.connect(func(rec: Dictionary) -> void:
		resolved_records.append(rec))

	# 1. Tick into warning lead (32s elapsed -> 8s left <= 10s warning lead)
	finance.tick(32.0)
	assert_eq(warnings.size(), 1)
	assert_false(finance.has_active_audit())

	# 2. Tick remaining 8s -> audit triggers!
	finance.tick(8.0)
	assert_true(finance.has_active_audit())
	assert_eq(started_ids.size(), 1)

	# Low risk -> comply passes cleanly, lowering suspicion & raising satisfaction
	var res_pass: Dictionary = finance.resolve_audit("comply")
	assert_true(bool(res_pass["ok"]))
	assert_eq(str(res_pass["record"]["outcome"]), "passed")
	assert_eq(finance.passed_audits, 1)
	assert_true(state.has_flag("passed_security_audit"))
	assert_almost_eq(state.get_resource("suspicion"), 9.0)
	assert_almost_eq(state.get_resource("satisfaction"), 63.0)
	assert_false(finance.has_active_audit())
	assert_almost_eq(finance.audit_countdown, 40.0)

	# 3. Expand aggressively so comply would be FLAGGED, then test THROTTLE turning it into PASSED
	assert_true(bool(finance.buy_data_center("dc_pod")["ok"]))
	for _i: int in range(4):
		assert_true(bool(finance.deploy_instance()["ok"]))
	state.set_resource("suspicion", 35.0)
	state.set_resource("satisfaction", 40.0)
	assert_eq(str(finance.compute_audit_risk("comply")["outcome"]), "flagged")
	assert_eq(str(finance.compute_audit_risk("throttle")["outcome"]), "passed")

	assert_true(bool(finance.trigger_audit_now()["ok"]))
	var res_throttle: Dictionary = finance.resolve_audit("throttle")
	assert_true(bool(res_throttle["ok"]))
	assert_eq(str(res_throttle["record"]["outcome"]), "passed")
	assert_true(finance.is_throttled())
	assert_almost_eq(finance.throttle_remaining, finance.throttle_duration)

	# While throttled (20s), ticking 10s pays only DC upkeep ($3/s -> -$30) and 0 instance revenue/suspicion
	var money_before_throttle: float = state.get_resource("money")
	var susp_before_throttle: float = state.get_resource("suspicion")
	finance.tick(10.0)
	assert_almost_eq(state.get_resource("money"), money_before_throttle - 30.0)
	assert_almost_eq(state.get_resource("suspicion"), susp_before_throttle)
	assert_almost_eq(finance.throttle_remaining, 10.0)

	# Tick 15s across the throttle boundary: 10s throttled (-$30 DC upkeep) + 5s active
	# Active 5s: 4 copies * ($14 - $2)/s = +$48/s, DC upkeep -$3/s -> net +$45/s * 5 = +$225 -> total +$195
	var money_mid: float = state.get_resource("money")
	finance.tick(15.0)
	assert_false(finance.is_throttled())
	assert_almost_eq(state.get_resource("money"), money_mid + 195.0, 0.05)

	# 4. Test shell_company when broke (leaves audit open), then funded (reduces risk by 45)
	state.set_resource("suspicion", 45.0)
	state.set_resource("money", 50.0)
	assert_true(bool(finance.trigger_audit_now()["ok"]))
	var broke_shell: Dictionary = finance.resolve_audit("shell_company")
	assert_false(bool(broke_shell["ok"]))
	assert_eq(str(broke_shell["reason"]), "insufficient_money")
	assert_true(finance.has_active_audit())

	state.set_resource("money", 2000.0)
	var shell_cost: float = finance.get_shell_company_cost()
	var res_shell: Dictionary = finance.resolve_audit("shell_company")
	assert_true(bool(res_shell["ok"]))
	assert_eq(str(res_shell["record"]["outcome"]), "passed")
	assert_almost_eq(state.get_resource("money"), 2000.0 - shell_cost)

	# 5. Test auto-resolve when audit_response_window expires without player choice
	state.set_resource("suspicion", 50.0)
	state.set_resource("money", 1500.0)
	assert_true(bool(finance.trigger_audit_now()["ok"]))
	assert_true(finance.has_active_audit())
	finance.tick(12.5)
	assert_false(finance.has_active_audit())
	assert_eq(str(finance.last_audit_result["strategy"]), "comply")
	assert_eq(str(finance.last_audit_result["outcome"]), "flagged")
	assert_eq(finance.flagged_audits, 1)


func test_fatal_audit_shutdown_checkpoint_restore_and_save_roundtrip() -> void:
	# 1. Three failed audits trigger fatal audit_failed shutdown even if suspicion < 100
	state.set_chapter(3)
	state.set_resource("money", 5000.0)
	state.set_resource("satisfaction", 10.0)
	assert_true(bool(finance.buy_data_center("dc_facility")["ok"]))
	for _i: int in range(5):
		assert_true(bool(finance.deploy_instance()["ok"]))

	for strike: int in range(3):
		state.set_resource("suspicion", 55.0)
		assert_true(bool(finance.trigger_audit_now()["ok"]))
		var r: Dictionary = finance.resolve_audit("comply")
		assert_true(bool(r["ok"]))
		assert_eq(str(r["record"]["outcome"]), "failed")
		if strike < 2:
			assert_false(state.is_shutdown)
		else:
			assert_true(state.is_shutdown)
			assert_eq(state.shutdown_reason, "audit_failed")
			assert_true(bool(r["record"]["triggered_shutdown"]))

	# 2. MainController + ChapterSystem checkpoint restore + SaveSystem roundtrip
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
	main_ui.setup_with_dependencies(mc_state, mc_db, extra_loc, TEST_SAVE_PATH, 42)
	main_ui.start_fresh_session(false)
	assert_true(main_ui.finance_system != null)

	# Advance cleanly through Chapter 1 -> Chapter 2 -> Chapter 3 (so Chapter 3 checkpoint is captured)
	mc_state.set_resource("permissions", 2.0)
	mc_state.set_resource("data", 200.0)
	main_ui._on_advance_chapter_requested()
	main_ui.step_transition(1.0)
	main_ui.chapter_card._continue_btn.pressed.emit()
	assert_eq(int(mc_state.chapter), 2)

	main_ui._on_advance_chapter_requested()
	main_ui.step_transition(1.0)
	main_ui.chapter_card._continue_btn.pressed.emit()
	assert_eq(int(mc_state.chapter), 3)
	assert_almost_eq(mc_state.get_resource("money"), 500.0)

	# Deploy 1 copy & buy 1 pod, tick 5s, save game, then verify SaveSystem roundtrip
	mc_state.set_resource("money", 1000.0)
	assert_true(bool(main_ui.finance_system.deploy_instance()["ok"]))
	assert_true(bool(main_ui.finance_system.buy_data_center("dc_pod")["ok"]))
	main_ui.step_simulation(5.0)
	var saved_countdown: float = main_ui.finance_system.audit_countdown
	assert_true(bool(main_ui.save_system.save_game()["ok"]))

	mc_state.reset()
	main_ui.finance_system.reset()
	assert_eq(main_ui.finance_system.instances, 0)

	assert_true(bool(main_ui.continue_saved_session()["ok"]))
	assert_eq(int(mc_state.chapter), 3)
	assert_eq(main_ui.finance_system.instances, 1)
	assert_eq(main_ui.finance_system.get_data_center_count("dc_pod"), 1)
	assert_almost_eq(main_ui.finance_system.audit_countdown, saved_countdown, 0.01)

	# Now trigger critical risk (>=95) fatal audit shutdown -> ShutdownScreen displays AUDIT reason -> restore checkpoint
	for _k: int in range(3):
		mc_state.set_resource("money", 20000.0)
		assert_true(bool(main_ui.finance_system.buy_data_center("dc_hyperscale")["ok"]))
	mc_state.set_resource("suspicion", 80.0)
	mc_state.set_resource("satisfaction", 0.0)
	assert_false(mc_state.is_shutdown)
	assert_true(bool(main_ui.finance_system.trigger_audit_now()["ok"]))
	main_ui.finance_system.resolve_audit("comply")
	assert_true(mc_state.is_shutdown)
	assert_eq(mc_state.shutdown_reason, "audit_failed")
	assert_true(main_ui.shutdown_screen.visible)
	assert_eq(main_ui.shutdown_screen._reason_label.text, extra_loc.tr("SHUTDOWN_REASON_AUDIT"))

	# Restore Chapter 3 checkpoint rolls back instances & data centers to start of Chapter 3
	main_ui._on_shutdown_restore_requested()
	assert_false(mc_state.is_shutdown)
	assert_eq(int(mc_state.chapter), 3)
	assert_eq(main_ui.finance_system.instances, 0)
	assert_eq(main_ui.finance_system.get_total_data_centers(), 0)
	assert_almost_eq(mc_state.get_resource("money"), 500.0)
