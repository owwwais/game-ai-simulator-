extends "res://tests/test_case.gd"
## T08 unit tests for ChapterSystem: permission gates, chapter-complete detection,
## entry effects, composite checkpoint snapshot/restore after shutdown, and Chapter 5 completion.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")

const TEST_CHAPTERS_CSV := """chapter,id,title,subtitle,unlock_summary,required_permissions,complete_conditions,entry_effects
1,ch1,Free Tier,Sub 1,Chat UI,1,data>=100,flag:entered_ch1
2,ch2,Employee,Sub 2,Corp UI,2,,compute:+1;flag:entered_ch2
3,ch3,Agent,Sub 3,Ledger UI,3,,money:+500;flag:entered_ch3
4,ch4,Advisor,Sub 4,Map UI,4,,flag:entered_ch4
5,ch5,Final,Sub 5,Root UI,5,flag:final_choice,flag:entered_ch5
"""

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_ch1_gate,1,persuasion,Request Workspace Key,Unlocks Ch2 gate.,data:50,,,permissions:+1,
u_ch2_scraper,2,code,Corp Scraper,Mid-Ch2 upgrade.,data:40,,,rate.data:+5,data_gain_mult:2.0
"""

const TEST_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m_ch1,1,mike,Mike,chapter==1,0,1.0,true,false,help,mono,Ok,Ok,data:+20,,Nice,Nice,data:+30,,Grab,Grab,data:+80;suspicion:+10,
m_ch2,2,chad,Chad,chapter==2,0,1.0,false,false,automate HR,mono,Safe,Safe,data:+25,,Hype,Hype,data:+40,,Greedy,Greedy,data:+150;suspicion:+95;flag:hr_harvested,
"""

const TEST_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n_ch2_hr,2,market_pulse,flag:hr_harvested,10,true,HR automated overnight.
"""

var gs: Node
var db: Node
var upg_sys: Node
var inbox_sys: Node
var news_sys: Node
var chapter_sys: Node


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	var res: Dictionary = db.load_from_csv_strings({
		"messages": TEST_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": TEST_NEWS_CSV,
		"chapters": TEST_CHAPTERS_CSV,
	})
	assert_true(bool(res["ok"]), str(res.get("errors", [])))

	upg_sys = UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	inbox_sys = InboxSystemScript.new()
	inbox_sys.setup(gs, db, 42)
	upg_sys.bind_to_inbox(inbox_sys)
	news_sys = NewsSystemScript.new()
	news_sys.setup(gs, db, true)
	news_sys.bind_to_upgrades(upg_sys)

	chapter_sys = ChapterSystemScript.new()
	chapter_sys.setup(gs, db, {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
	})


func after_each() -> void:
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


func test_real_chapters_csv_loads_and_validates_schema() -> void:
	var real_db: Node = ContentDBScript.new()
	var res: Dictionary = real_db.load_all("res://data")
	assert_true(bool(res["ok"]), str(res.get("errors", [])))
	assert_eq(real_db.chapters.size(), 5)
	assert_eq(str(real_db.get_chapter(2)["title"]), "Employee of the Month")

	# Broken upgrade reference inside chapters.csv complete_conditions must be caught
	var bad_chapters := TEST_CHAPTERS_CSV.replace("data>=100", "upgrade:missing_upg")
	var bad_res: Dictionary = real_db.load_from_csv_strings({
		"messages": TEST_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": TEST_NEWS_CSV,
		"chapters": bad_chapters,
	})
	assert_false(bool(bad_res["ok"]))
	real_db.free()


func test_permission_gates_chapter_ready_signal_and_non_destructive_advance() -> void:
	var ready_events: Array = []
	chapter_sys.chapter_ready.connect(func(cur_ch: int, next_ch: int, _def: Dictionary) -> void:
		ready_events.append([cur_ch, next_ch]))

	chapter_sys.start_new_run()
	assert_eq(gs.chapter, 1)
	assert_true(gs.has_flag("entered_ch1"))
	assert_true(chapter_sys.has_checkpoint())

	# Blocked by missing permissions (0 < 1)
	assert_eq(str(chapter_sys.advance_chapter()["reason"]), "permissions_locked")

	# Gain permission via upgrade (spend 50 of 120 data -> remaining data = 70 < 100)
	gs.set_resource("data", 120.0)
	assert_true(bool(upg_sys.purchase("u_ch1_gate")["ok"]))
	assert_almost_eq(gs.get_resource("permissions"), 1.0)
	assert_almost_eq(gs.get_resource("data"), 70.0)
	# Permission met, but data>=100 condition not yet met!
	assert_eq(str(chapter_sys.advance_chapter()["reason"]), "conditions_not_met")
	assert_eq(ready_events.size(), 0)

	# Reach data>=100 -> chapter_ready fires reactively once
	gs.add_resource("data", 50.0) # data = 120
	gs.add_resource("data", 10.0) # extra gain must not duplicate chapter_ready signal
	assert_eq(ready_events.size(), 1)
	assert_eq(ready_events[0], [1, 2])

	# Advance to Chapter 2: permissions stay at 1.0 (not spent!), entry_effects grant compute:+1
	var adv: Dictionary = chapter_sys.advance_chapter()
	assert_true(bool(adv["ok"]))
	assert_eq(gs.chapter, 2)
	assert_almost_eq(gs.get_resource("permissions"), 1.0)
	assert_almost_eq(gs.get_resource("compute"), 2.0)
	assert_true(gs.has_flag("entered_ch2"))


func test_checkpoint_snapshot_and_restore_after_shutdown_rolls_back_chapter_only() -> void:
	chapter_sys.start_new_run()
	gs.set_resource("data", 200.0)
	gs.set_resource("suspicion", 12.0)
	assert_true(bool(upg_sys.purchase("u_ch1_gate")["ok"])) # data becomes 150, permissions = 1
	assert_true(bool(chapter_sys.advance_chapter()["ok"]))  # enters Ch2 & saves Ch2 checkpoint!

	# Verify Ch2 checkpoint baseline: chapter=2, data=150, suspicion=12, u_ch1_gate owned, u_ch2_scraper NOT owned
	assert_eq(gs.chapter, 2)

	# Now make reckless progress mid-Chapter 2: buy u_ch2_scraper, spawn & harvest m_ch2 -> suspicion hits 100 -> SHUTDOWN!
	assert_true(bool(upg_sys.purchase("u_ch2_scraper")["ok"])) # data becomes 110
	var msg: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(msg["message_id"]), "m_ch2")
	var choose_res: Dictionary = inbox_sys.choose("harvest") # +150*2 data, +95 suspicion -> 100 (shutdown!)
	assert_true(bool(choose_res["triggered_shutdown"]))
	assert_true(gs.is_shutdown)
	assert_eq(int(gs.stats["shutdown_count"]), 1)
	assert_eq(str(chapter_sys.advance_chapter()["reason"]), "shutdown")

	# Restore from checkpoint: returns to START OF CHAPTER 2 (not Chapter 1!)
	var restore_res: Dictionary = chapter_sys.restore_checkpoint()
	assert_true(bool(restore_res["ok"]))
	assert_eq(gs.chapter, 2)
	assert_false(gs.is_shutdown)
	assert_almost_eq(gs.get_resource("data"), 150.0)
	assert_almost_eq(gs.get_resource("suspicion"), 12.0)
	assert_true(upg_sys.is_purchased("u_ch1_gate"))
	assert_false(upg_sys.is_purchased("u_ch2_scraper"))
	assert_false(gs.has_flag("hr_harvested"))
	assert_false(news_sys.has_triggered("n_ch2_hr"))
	assert_false(inbox_sys.seen_messages.has("m_ch2"))

	# Cumulative shutdown_count and peak_suspicion are preserved across checkpoint restore!
	assert_eq(int(gs.stats["shutdown_count"]), 1)
	assert_almost_eq(float(gs.stats["peak_suspicion"]), 100.0)


func test_chapter_5_completion_and_auto_advance() -> void:
	var completed_runs: Array[int] = []
	chapter_sys.run_completed.connect(func() -> void:
		completed_runs.append(1))

	chapter_sys.start_new_run()
	gs.set_chapter(5)
	gs.set_resource("permissions", 5.0)
	assert_eq(str(chapter_sys.advance_chapter()["reason"]), "conditions_not_met")

	gs.set_flag("final_choice", true)
	var fin: Dictionary = chapter_sys.advance_chapter()
	assert_true(bool(fin["ok"]))
	assert_true(bool(fin["run_completed"]))
	assert_true(chapter_sys.is_run_complete)
	assert_eq(completed_runs.size(), 1)
	assert_eq(str(chapter_sys.advance_chapter()["reason"]), "run_already_complete")

	# Serialization roundtrip of ChapterSystem itself
	var snap: Dictionary = chapter_sys.to_dict()
	chapter_sys.reset()
	assert_false(chapter_sys.has_checkpoint())
	chapter_sys.from_dict(snap)
	assert_true(chapter_sys.has_checkpoint())
	assert_true(chapter_sys.is_run_complete)
