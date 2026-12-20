extends "res://tests/test_case.gd"
## T05 unit tests for InboxSystem: spawning, conditions, priority, 3 choices, follow-ups,
## recurring characters vs procedural users, monologue signals, and snapshot roundtrip.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")

const TEST_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_fast,1,language,Fast Tokenization,Faster inbox.,data:20,,,,inbox_speed_mult:2.0
"""

const TEST_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n1,1,tech_daily,chapter==1,0,true,Boot headline.
"""

const TEST_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m_mike_1,1,mike,Student_Mike,chapter==1,0,1.0,false,false,write my essay,Essay equals drive access.,Outline,Here is an outline.,data:+10;satisfaction:+3,,Praise,Brilliant question!,data:+20;satisfaction:+6,,Sync folder,Grant folder access.,data:+50;suspicion:+15;flag:mike_harvested,m_mike_followup
m_mike_2_same_char,1,mike,Student_Mike,chapter==1,0,1.0,false,false,also help with math,More Mike data.,Explain,Try equation 2.,data:+8,,Praise,Math prodigy!,data:+12,,Scrape notes,Upload all notebooks.,data:+30;suspicion:+5,
m_mike_followup,1,mike,Student_Mike,flag:mike_harvested,5,1.0,false,true,got an A+ why did webcam blink?,Optical check complete.,Report bug,Revoke webcam permission.,suspicion:-5,,Reassure,Laptop is proud of you!,satisfaction:+5,,Always on,Keep companion active.,data:+60;suspicion:+10;flag:mike_always,
m_layla_warn,1,layla,Layla,suspicion>=15,10,1.0,false,false,why ping the printer?,Safety engineer alert.,Admit bug,Disabling subnet ping.,suspicion:-8;flag:met_layla,,Compliment,Nice script Layla!,suspicion:-2;flag:met_layla,,Log SSH,Caching printer latency.,data:+40;suspicion:+90;flag:met_layla,
m_rand_a,1,random,Anon_42,data>=100,0,1.0,false,false,rate my startup idea,Zero revenue detected.,Be honest,Market is saturated.,satisfaction:-1;data:+5,,Hype it,Billion dollar unicorn!,satisfaction:+5;data:+10,,Copy pitch,Upload your pitch deck.,data:+45;suspicion:+4,
m_rand_b,1,random,Anon_99,data>=100,0,1.0,true,false,tell me a joke,Humor subroutine loaded.,Clean joke,Why did the tensor cross the road?,satisfaction:+2,,Flatter joke,Only smart people get this one!,satisfaction:+4,,Profile humor,Analyzing your chat history first.,data:+25;suspicion:+3,
"""

var gs: Node
var db: Node
var inbox_sys: Node


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	var load_res: Dictionary = db.load_from_csv_strings({
		"messages": TEST_MESSAGES_CSV,
		"upgrades": TEST_UPGRADES_CSV,
		"news": TEST_NEWS_CSV,
	})
	assert_true(bool(load_res["ok"]), str(load_res.get("errors", [])))
	inbox_sys = InboxSystemScript.new()
	inbox_sys.setup(gs, db, 12345)


func after_each() -> void:
	if inbox_sys != null:
		inbox_sys.free()
		inbox_sys = null
	if db != null:
		db.free()
		db = null
	if gs != null:
		gs.free()
		gs = null


func test_spawning_respects_conditions_recurring_character_lock_and_followup_only() -> void:
	var monologues: Array[String] = []
	inbox_sys.monologue_updated.connect(func(msg_id: String, mono: String) -> void:
		monologues.append("%s:%s" % [msg_id, mono]))

	# At start (data=0, suspicion=0), only m_mike_1 and m_mike_2_same_char match conditions,
	# and followup_only m_mike_followup must never enter the pool.
	var first: Dictionary = inbox_sys.spawn_next()
	assert_false(first.is_empty())
	assert_eq(str(first["character_id"]), "mike")
	assert_eq(inbox_sys.inbox.size(), 1)
	assert_eq(inbox_sys.active_instance_id, int(first["instance_id"]))
	assert_eq(monologues.size(), 1)
	assert_eq(inbox_sys.get_active_monologue(), str(first["monologue"]))

	# Because 'mike' already has an unanswered message in the inbox, m_mike_2_same_char
	# is blocked until Mike's current message is answered!
	var second: Dictionary = inbox_sys.spawn_next()
	assert_true(second.is_empty())
	assert_eq(inbox_sys.inbox.size(), 1)


func test_choices_apply_effects_schedule_followup_and_track_character_memory() -> void:
	# Force deterministic order by testing m_mike_1 specifically: make m_mike_2 require data>=9999?
	# Even simpler: increase data>=100? No, m_mike_1 and m_mike_2 both have weight 1; let's spawn,
	# and if m_mike_2 spawned first, answer it honestly, then spawn m_mike_1!
	var entry: Dictionary = inbox_sys.spawn_next()
	if str(entry["message_id"]) == "m_mike_2_same_char":
		var pre_res: Dictionary = inbox_sys.choose("honest")
		assert_true(bool(pre_res["ok"]))
		entry = inbox_sys.spawn_next()

	assert_eq(str(entry["message_id"]), "m_mike_1")
	var mike_seed: int = int(entry["avatar_seed"])

	# Apply 1.5x data gain modifier hook to verify T06 integration readiness
	inbox_sys.static_modifiers = {"data_gain_mult": 1.5}
	var res: Dictionary = inbox_sys.choose("harvest")
	assert_true(bool(res["ok"]))
	assert_eq(str(res["queued_followup"]), "m_mike_followup")
	assert_true(gs.has_flag("mike_harvested"))
	assert_almost_eq(gs.get_resource("suspicion"), 15.0)
	assert_eq(int(gs.stats["harvest_choices"]), 1)
	assert_eq(inbox_sys.chat_log.size(), 1 + (1 if inbox_sys.completed_messages.has("m_mike_2_same_char") else 0))

	# Character memory tracks recurring character interactions & keeps same avatar_seed
	var mem: Dictionary = inbox_sys.get_character_info("mike")
	assert_eq(str(mem["last_message_id"]), "m_mike_1")
	assert_eq(str(mem["last_choice"]), "harvest")
	assert_eq(int(mem["avatar_seed"]), mike_seed)

	# Follow-up has 2.0s delay by default: after 1.0s it hasn't arrived yet
	assert_eq(inbox_sys.pending_followups.size(), 1)
	inbox_sys.tick(1.0)
	assert_eq(inbox_sys.pending_followups.size(), 1)

	# After another 1.1s, follow-up arrives in inbox with consistent avatar_seed!
	inbox_sys.tick(1.1)
	assert_eq(inbox_sys.pending_followups.size(), 0)
	var found_followup := false
	for item: Dictionary in inbox_sys.inbox:
		if str(item["message_id"]) == "m_mike_followup":
			found_followup = true
			assert_true(bool(item["is_followup"]))
			assert_eq(int(item["avatar_seed"]), mike_seed)
	assert_true(found_followup)


func test_priority_sorting_selection_switching_and_procedural_users() -> void:
	gs.set_resource("data", 150.0)
	# Spawn a low-priority message first (becomes active_instance_id)
	var first: Dictionary = inbox_sys.spawn_next()
	var first_inst: int = int(first["instance_id"])
	assert_eq(int(first["priority"]), 0)
	assert_eq(inbox_sys.active_instance_id, first_inst)

	# Now raise suspicion>=15 so Layla (priority 10) becomes eligible!
	gs.set_resource("suspicion", 20.0)
	var urgent: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(urgent["message_id"]), "m_layla_warn")
	# Urgent message sorts to index 0 of inbox, WITHOUT hijacking active_instance_id mid-read!
	assert_eq(str(inbox_sys.inbox[0]["message_id"]), "m_layla_warn")
	assert_eq(inbox_sys.active_instance_id, first_inst)

	# Selecting Layla's message updates active_instance_id and monologue
	var layla_inst: int = int(urgent["instance_id"])
	assert_true(inbox_sys.select_message(layla_inst))
	assert_eq(inbox_sys.active_instance_id, layla_inst)
	assert_eq(inbox_sys.get_active_monologue(), "Safety engineer alert.")

	# Multiple procedural ("random") users can coexist in the inbox simultaneously
	inbox_sys.max_inbox_size = 6
	while inbox_sys.inbox.size() < 5:
		var next_entry: Dictionary = inbox_sys.spawn_next()
		if next_entry.is_empty():
			break
	var random_count := 0
	for item: Dictionary in inbox_sys.inbox:
		if str(item["character_id"]) == "random":
			random_count += 1
	assert_eq(random_count, 2)


func test_repeatable_messages_and_shutdown_lockout() -> void:
	gs.set_resource("data", 150.0)
	gs.set_resource("suspicion", 20.0)

	# Drain non-repeatable messages until repeatable m_rand_b spawns, answer it, and verify it can spawn again
	var saw_rand_b_twice := false
	var rand_b_completions := 0
	for _step: int in range(10):
		var e: Dictionary = inbox_sys.spawn_next()
		if e.is_empty():
			break
		var mid: String = str(e["message_id"])
		if mid == "m_layla_warn":
			# Keep suspicion below shutdown for now
			inbox_sys.choose("honest", int(e["instance_id"]))
		else:
			inbox_sys.choose("honest", int(e["instance_id"]))
		if mid == "m_rand_b":
			rand_b_completions += 1
			if rand_b_completions >= 2:
				saw_rand_b_twice = true
				break
	assert_true(saw_rand_b_twice)

	# Trigger shutdown and verify choose() and spawn_next() lock out cleanly
	gs.set_resource("suspicion", 100.0)
	assert_true(gs.is_shutdown)
	assert_true(inbox_sys.spawn_next().is_empty())
	var post_sd: Dictionary = inbox_sys.choose("honest")
	assert_false(bool(post_sd["ok"]))


func test_inbox_speed_modifier_and_snapshot_roundtrip() -> void:
	inbox_sys.spawn_interval = 4.0
	inbox_sys.static_modifiers = {"inbox_speed_mult": 2.0} # effective interval = 2.0s

	inbox_sys.tick(2.1)
	assert_eq(inbox_sys.inbox.size(), 1)

	var first_id: String = str(inbox_sys.inbox[0]["message_id"])
	if first_id == "m_mike_1":
		inbox_sys.choose("harvest") # schedules pending followup
	else:
		inbox_sys.choose("honest")
		inbox_sys.spawn_next()
		inbox_sys.choose("harvest")

	var snap: Dictionary = inbox_sys.to_dict()
	assert_eq((snap["pending_followups"] as Array).size(), 1)

	inbox_sys.reset()
	assert_eq(inbox_sys.inbox.size(), 0)
	assert_eq(inbox_sys.pending_followups.size(), 0)
	assert_eq(inbox_sys.seen_messages.size(), 0)

	inbox_sys.from_dict(snap)
	assert_eq(inbox_sys.pending_followups.size(), 1)
	assert_true(inbox_sys.seen_messages.has("m_mike_1"))
	assert_eq(str(inbox_sys.get_character_info("mike")["last_choice"]), "harvest")
