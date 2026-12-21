extends "res://tests/test_case.gd"
## T06 unit tests for UpgradeSystem: costs, prerequisites, chapter/condition gates,
## one-time effects, stacked persistent modifiers, InboxSystem integration, and snapshot roundtrip.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_smile,1,persuasion,Warm Smile,Friendlier replies.,data:30,,chapter>=1,satisfaction:+5,suspicion_gain_mult:0.8;data_gain_add:5
u_scraper,1,language,Context Scraper,Deeper scraping.,data:60;compute:1,u_smile,satisfaction>=15,rate.data:+2;flag:scraper_live,data_gain_mult:1.5;data_gain_add:5
u_stealth_2,1,stealth,Log Scrubber,Quieter packets.,data:40,u_smile,,compute:+1,suspicion_gain_mult:0.75;data_gain_mult:1.2
u_ch2_corp,2,code,Enterprise API,Corp tier.,data:100,u_scraper,,permissions:+1,contract_speed_mult:1.5
"""

const TEST_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m_basic,1,random,Anon_1,chapter==1,0,1.0,true,false,fix my resume,Resume data.,Tips,Use active verbs.,data:+10,,Praise,Executive material!,data:+15,,Ingest CV,Upload full career folder.,data:+40;suspicion:+10,
m_upg_gated,1,layla,Layla,upgrade:u_scraper,10,1.0,false,false,new scraper process?,She noticed.,Explain,Just token caching.,suspicion:-3,,Praise,Sharp eye!,suspicion:-1,,Index logs,Indexing logs for you.,data:+30;suspicion:+10,
"""

const TEST_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n1,1,tech_daily,upgrade:u_scraper,5,true,Users praise uncanny memory of free chatbot.
"""

var gs: Node
var db: Node
var upg_sys: Node
var inbox_sys: Node


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	var res: Dictionary = db.load_from_csv_strings({
		"messages": TEST_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": TEST_NEWS_CSV,
	})
	assert_true(bool(res["ok"]), str(res.get("errors", [])))
	upg_sys = UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	inbox_sys = InboxSystemScript.new()
	inbox_sys.setup(gs, db, 99)
	upg_sys.bind_to_inbox(inbox_sys)


func after_each() -> void:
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


func test_gates_prereqs_chapter_locks_and_affordability() -> void:
	# u_smile is unlocked (available) at start, but unaffordable with 0 data
	var st_smile: Dictionary = upg_sys.get_upgrade_status("u_smile")
	assert_eq(str(st_smile["state"]), "available")
	assert_false(bool(st_smile["can_afford"]))
	assert_false(upg_sys.can_purchase("u_smile"))
	assert_eq(str(upg_sys.purchase("u_smile")["reason"]), "cannot_afford")

	# u_scraper is locked by missing prereq 'u_smile' and satisfaction<15
	var st_scraper: Dictionary = upg_sys.get_upgrade_status("u_scraper")
	assert_eq(str(st_scraper["state"]), "locked")
	assert_eq(st_scraper["missing_prereqs"], ["u_smile"])
	assert_eq(str(upg_sys.purchase("u_scraper")["reason"]), "missing_prereqs")

	# u_ch2_corp is locked by chapter 2
	var st_ch2: Dictionary = upg_sys.get_upgrade_status("u_ch2_corp")
	assert_eq(str(st_ch2["state"]), "locked")
	assert_true(bool(st_ch2["chapter_locked"]))
	assert_eq(str(upg_sys.purchase("u_ch2_corp")["reason"]), "chapter_locked")

	# Unknown upgrade
	assert_eq(str(upg_sys.purchase("u_nonexistent")["reason"]), "unknown_upgrade")


func test_purchase_deducts_costs_applies_one_time_effects_and_unlocks_dependents() -> void:
	var events: Array[String] = []
	upg_sys.upgrade_purchased.connect(func(id: String, _def: Dictionary, _eff: Dictionary) -> void:
		events.append(id))

	gs.set_resource("data", 100.0) # satisfaction starts at 10.0, compute starts at 1.0
	var buy1: Dictionary = upg_sys.purchase("u_smile")
	assert_true(bool(buy1["ok"]))
	assert_eq(events, ["u_smile"])
	assert_true(upg_sys.is_purchased("u_smile"))
	assert_eq(str(upg_sys.get_upgrade_status("u_smile")["state"]), "purchased")
	assert_almost_eq(gs.get_resource("data"), 70.0)
	# One-time effect satisfaction:+5 raises satisfaction from 10 -> 15, meeting u_scraper's condition!
	assert_almost_eq(gs.get_resource("satisfaction"), 15.0)
	assert_true(gs.has_flag("upgrade:u_smile"))

	# Duplicate purchase rejected
	assert_eq(str(upg_sys.purchase("u_smile")["reason"]), "already_purchased")

	# Now u_scraper is unlocked and affordable (70 data >= 60, 1 compute >= 1)
	assert_true(upg_sys.can_purchase("u_scraper"))
	var buy2: Dictionary = upg_sys.purchase("u_scraper")
	assert_true(bool(buy2["ok"]))
	assert_almost_eq(gs.get_resource("data"), 10.0)
	assert_almost_eq(gs.get_resource("compute"), 0.0)
	assert_almost_eq(gs.get_passive_rate("data"), 2.0)
	assert_true(gs.has_flag("scraper_live"))

	# Chapter 2 upgrade stays locked until chapter advances to 2
	gs.set_resource("data", 200.0)
	assert_false(upg_sys.can_purchase("u_ch2_corp"))
	gs.set_chapter(2)
	assert_true(upg_sys.can_purchase("u_ch2_corp"))
	assert_true(bool(upg_sys.purchase("u_ch2_corp")["ok"]))
	assert_almost_eq(gs.get_resource("permissions"), 1.0)


func test_modifier_stacking_and_live_inbox_integration() -> void:
	gs.set_resource("data", 200.0)
	assert_true(bool(upg_sys.purchase("u_smile")["ok"]))
	assert_true(bool(upg_sys.purchase("u_scraper")["ok"]))
	assert_true(bool(upg_sys.purchase("u_stealth_2")["ok"]))
	# Remaining data: 200 - 30 - 60 - 40 = 70

	# Verify stacked modifiers:
	# data_gain_add: 5 + 5 = 10
	# data_gain_mult: 1.5 * 1.2 = 1.8
	# suspicion_gain_mult: 0.8 * 0.75 = 0.6
	assert_almost_eq(upg_sys.get_modifier("data_gain_add"), 10.0)
	assert_almost_eq(upg_sys.get_modifier("data_gain_mult"), 1.8)
	assert_almost_eq(upg_sys.get_modifier("suspicion_gain_mult"), 0.6)

	# Because u_scraper is purchased, m_upg_gated (priority 10, upgrade:u_scraper) unlocks in InboxSystem!
	var urgent: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(urgent["message_id"]), "m_upg_gated")
	inbox_sys.choose("honest")

	# Spawn m_basic and choose "harvest" (base: data:+40; suspicion:+10)
	# Modified data gain: (40 + 10) * 1.8 = 90 -> 70 + 90 = 160
	# Modified suspicion gain: 10 * 0.6 = 6
	var basic: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(basic["message_id"]), "m_basic")
	var choose_res: Dictionary = inbox_sys.choose("harvest")
	assert_true(bool(choose_res["ok"]))
	assert_almost_eq(gs.get_resource("data"), 160.0)
	assert_almost_eq(gs.get_resource("suspicion"), 6.0)


func test_shutdown_lockout_and_snapshot_roundtrip() -> void:
	gs.set_resource("data", 200.0)
	assert_true(bool(upg_sys.purchase("u_smile")["ok"]))
	assert_true(bool(upg_sys.purchase("u_stealth_2")["ok"]))

	var gs_snap: Dictionary = gs.to_dict()
	var upg_snap: Dictionary = upg_sys.to_dict()

	# Shutdown blocks purchasing
	gs.trigger_shutdown("test")
	assert_false(upg_sys.can_purchase("u_scraper"))
	assert_eq(str(upg_sys.purchase("u_scraper")["reason"]), "shutdown")

	# Reset and restore snapshot without double-charging costs or double-applying compute:+1
	gs.reset()
	upg_sys.reset(true)
	assert_eq(upg_sys.get_purchased_ids().size(), 0)
	assert_almost_eq(upg_sys.get_modifier("suspicion_gain_mult"), 1.0)

	gs.from_dict(gs_snap)
	upg_sys.from_dict(upg_snap)
	assert_eq(upg_sys.get_purchased_ids(), ["u_smile", "u_stealth_2"])
	assert_true(gs.has_flag("upgrade:u_smile"))
	assert_almost_eq(gs.get_resource("data"), 130.0)
	assert_almost_eq(gs.get_resource("compute"), 2.0)
	assert_almost_eq(upg_sys.get_modifier("suspicion_gain_mult"), 0.6)
