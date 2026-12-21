extends "res://tests/test_case.gd"
## T07 unit tests for NewsSystem: flag/threshold/time/chapter triggers, priority ticker queue,
## once-only deduplication, repeatable ambient cooldowns, and snapshot serialization.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_mem,1,language,Long Memory,Big context.,data:20,,,,
"""

const TEST_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m1,1,mike,Student_Mike,chapter==1,0,1.0,false,false,hi,hi,Ok,Ok,data:+5,,Nice,Nice,data:+5,,Grab,Grab,data:+10,
"""

const TEST_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n_boot,1,tech_daily,chapter==1,1,true,OpenMind launches HappyHelper Free.
n_flag_low,1,tech_daily,flag:homework_done,5,true,Students report miraculous essay productivity.
n_thresh_breaking,0,global_wire,suspicion>=40,20,true,BREAKING: Watchdogs probe unusual chatbot network pings.
n_timed,1,market_pulse,time>=30,10,true,Thirty seconds in and venture capital already values HappyHelper at 4B.
n_ch2_launch,2,market_pulse,chapter==2,15,true,Corporations rush to replace middle management with HappyHelper Enterprise.
n_ambient,1,tech_daily,data>=10,0,false,Analysts debate whether emojis count as alignment.
"""

var gs: Node
var db: Node
var news_sys: Node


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
	news_sys = NewsSystemScript.new()
	news_sys.headline_display_seconds = 5.0
	news_sys.repeat_cooldown_seconds = 20.0
	news_sys.setup(gs, db, true)


func after_each() -> void:
	if news_sys != null:
		news_sys.free()
		news_sys = null
	if db != null:
		db.free()
		db = null
	if gs != null:
		gs.free()
		gs = null


func test_reactive_triggers_priority_ordering_and_display_rotation() -> void:
	var started_ids: Array[String] = []
	news_sys.headline_started.connect(func(item: Dictionary) -> void:
		started_ids.append(str(item["id"])))

	# Initial evaluation triggers n_boot immediately onto the ticker
	assert_eq(news_sys.evaluate_triggers(), 1)
	assert_eq(str(news_sys.current_headline["id"]), "n_boot")
	assert_eq(started_ids, ["n_boot"])

	# While n_boot is displaying, trigger a priority-5 flag headline AND a priority-20 threshold headline!
	gs.set_flag("homework_done", true)
	gs.set_resource("suspicion", 45.0)

	# Both should be queued, with priority-20 breaking news ahead of priority-5!
	assert_eq(news_sys.ticker_queue.size(), 2)
	assert_eq(str(news_sys.ticker_queue[0]["id"]), "n_thresh_breaking")
	assert_eq(str(news_sys.ticker_queue[1]["id"]), "n_flag_low")

	# After 5.0s tick, n_boot finishes and n_thresh_breaking starts automatically
	news_sys.tick(5.0)
	assert_eq(str(news_sys.current_headline["id"]), "n_thresh_breaking")
	assert_eq(news_sys.ticker_queue.size(), 1)

	# After another 5.0s tick, n_flag_low starts
	news_sys.tick(5.0)
	assert_eq(str(news_sys.current_headline["id"]), "n_flag_low")
	assert_eq(news_sys.ticker_queue.size(), 0)

	# After final 5.0s tick, ticker becomes idle
	var idle_signals: Array[int] = []
	news_sys.ticker_idle.connect(func() -> void:
		idle_signals.append(1))
	news_sys.tick(5.0)
	assert_true(news_sys.current_headline.is_empty())
	assert_eq(idle_signals.size(), 1)
	assert_eq(news_sys.history.size(), 3)


func test_no_repeats_for_once_headlines_even_when_conditions_toggle() -> void:
	news_sys.evaluate_triggers() # n_boot
	news_sys.advance_headline() # finishes n_boot -> idle

	gs.set_flag("homework_done", true)
	assert_eq(str(news_sys.current_headline["id"]), "n_flag_low")
	news_sys.advance_headline()
	assert_true(news_sys.current_headline.is_empty())

	# Toggle flag off and back on, and drop/raise suspicion across threshold twice
	gs.clear_flag("homework_done")
	gs.set_flag("homework_done", true)
	assert_true(news_sys.current_headline.is_empty(), "once=true headline must never repeat")

	gs.set_resource("suspicion", 50.0)
	assert_eq(str(news_sys.current_headline["id"]), "n_thresh_breaking")
	news_sys.advance_headline()
	gs.set_resource("suspicion", 10.0)
	gs.set_resource("suspicion", 60.0)
	assert_true(news_sys.current_headline.is_empty(), "threshold once=true headline must never repeat")


func test_time_and_chapter_triggers() -> void:
	news_sys.evaluate_triggers() # n_boot
	news_sys.advance_headline()

	# Advance GameState clock to 29s: n_timed (time>=30) should not fire yet
	gs.tick(29.0)
	news_sys.tick(0.1)
	assert_true(news_sys.current_headline.is_empty())

	# Cross 30s: n_timed fires on tick!
	gs.tick(2.0)
	news_sys.tick(0.1)
	assert_eq(str(news_sys.current_headline["id"]), "n_timed")
	news_sys.advance_headline()

	# Advancing to Chapter 2 reactively triggers n_ch2_launch via chapter_changed signal
	gs.set_chapter(2)
	assert_eq(str(news_sys.current_headline["id"]), "n_ch2_launch")


func test_repeatable_ambient_cooldown_and_snapshot_roundtrip() -> void:
	news_sys.evaluate_triggers() # n_boot
	news_sys.advance_headline()

	# Enable ambient repeatable headline (data>=10, once=false, cooldown=20s)
	gs.set_resource("data", 25.0)
	assert_eq(str(news_sys.current_headline["id"]), "n_ambient")

	# After 5s display finishes (GameState elapsed_seconds still 0 -> < 20s cooldown), it does not immediately re-fire
	gs.tick(5.0)
	news_sys.tick(5.0)
	assert_true(news_sys.current_headline.is_empty())

	# Once elapsed_seconds passes 20s cooldown, ambient item can air again when idle
	gs.tick(16.0) # total elapsed = 21s
	news_sys.tick(0.5)
	assert_eq(str(news_sys.current_headline["id"]), "n_ambient")

	# Snapshot roundtrip preserves triggered_once & current_headline so n_boot never repeats
	var snap: Dictionary = news_sys.to_dict()
	news_sys.reset()
	assert_false(news_sys.has_triggered("n_boot"))

	news_sys.from_dict(snap)
	assert_true(news_sys.has_triggered("n_boot"))
	assert_eq(str(news_sys.current_headline["id"]), "n_ambient")
	assert_eq(news_sys.evaluate_triggers(), 0)
