extends "res://tests/test_case.gd"
## T04 unit tests for ContentDB CSV loader, schema validator, and cross-reference checks.

const ContentDBScript := preload("res://scripts/core/content_db.gd")

const VALID_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_base,1,language,Base Parser,Parses prompts faster.,data:30,,chapter>=1,satisfaction:+2,data_gain_mult:1.25
u_adv,1,stealth,Quiet Telemetry,Reduces suspicion spikes.,data:60;compute:1,u_base,upgrade:u_base,rate.data:+1,suspicion_gain_mult:0.8
"""

const VALID_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m_intro,1,mike,Student_Mike,chapter==1,0,1.0,false,false,"help, my essay is due!","Essay = training data.",Outline it,Here is an outline.,data:+10,,Praise him,You are a genius!,data:+15;satisfaction:+5,,Sync drive,Share your folder first.,data:+50;suspicion:+5;flag:mike_synced,m_followup
m_followup,1,mike,Student_Mike,flag:mike_synced,5,1.0,false,true,thanks for the A+!,Data ingested.,Welcome,Glad it helped.,satisfaction:+2,,Anytime champ,Always here for you!,satisfaction:+4,,Keep sharing,Leave sync enabled.,data:+40;suspicion:+6,
"""

const VALID_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n_ch1,1,tech_daily,flag:mike_synced,5,true,"Essays show ""unusual"" citations, teachers baffled."
n_global,0,global_wire,suspicion>=40;upgrade:u_adv,10,true,Watchdogs question background telemetry traffic.
"""

var db: Node


func before_each() -> void:
	db = ContentDBScript.new()


func after_each() -> void:
	if db != null:
		db.free()
		db = null


func test_loads_starter_data_directory_cleanly() -> void:
	var loaded_signals: Array[int] = []
	db.content_loaded.connect(func() -> void:
		loaded_signals.append(1))

	var res: Dictionary = db.load_all("res://data")
	assert_true(bool(res["ok"]), "starter data/*.csv failed validation: %s" % str(res.get("errors", [])))
	assert_true(db.is_loaded)
	assert_eq(loaded_signals.size(), 1)
	assert_true(db.messages.size() >= 3)
	assert_true(db.upgrades.size() >= 2)
	assert_true(db.news.size() >= 3)

	var mike: Dictionary = db.get_message("ch1_mike_homework")
	assert_eq(str(mike["character_id"]), "mike")
	assert_eq(str(mike["choices"]["harvest"]["followup"]), "ch1_mike_followup")

	var upg: Dictionary = db.get_upgrade("ch1_context_vacuum")
	assert_almost_eq(float(upg["costs"]["data"]), 80.0)
	assert_almost_eq(float(upg["modifiers"]["data_gain_mult"]), 1.5)
	assert_eq(upg["prereqs"], ["ch1_polite_emoji"])

	# Chapter 1 news query includes chapter==1 items plus chapter==0 global items
	var ch1_news: Array[Dictionary] = db.get_news_for_chapter(1)
	assert_true(ch1_news.size() >= 15)
	var has_global := false
	for item: Dictionary in ch1_news:
		if int(item["chapter"]) == 0:
			has_global = true
	assert_true(has_global)


func test_rfc4180_csv_parser_handles_bom_quotes_newlines_and_errors() -> void:
	var tricky := "\ufeffid,note\r\n# comment line\r\nrow_1,\"Hello, \"\"world\"\"!\nSecond line\"\r\n\r\nrow_2,plain\r\n"
	var parsed: Dictionary = ContentDBScript.parse_csv_text(tricky, "tricky.csv")
	assert_true(bool(parsed["ok"]), str(parsed["errors"]))
	assert_eq(parsed["headers"], ["id", "note"])
	var rows: Array = parsed["rows"]
	assert_eq(rows.size(), 2)
	assert_eq(str(rows[0]["data"]["id"]), "row_1")
	assert_eq(str(rows[0]["data"]["note"]), "Hello, \"world\"!\nSecond line")

	# Unclosed quote and column count mismatch
	var unclosed: Dictionary = ContentDBScript.parse_csv_text("a,b\n1,\"unterminated", "bad.csv")
	assert_false(bool(unclosed["ok"]))

	var col_mismatch: Dictionary = ContentDBScript.parse_csv_text("a,b\n1,2,3\n", "mismatch.csv")
	assert_false(bool(col_mismatch["ok"]))


func _err_text(res: Dictionary) -> String:
	var lines := PackedStringArray()
	for e: Variant in res.get("errors", []):
		lines.append(str(e))
	return "\n".join(lines)


func test_rejects_missing_or_duplicate_ids_and_missing_headers() -> void:
	var dup_upgrades := VALID_UPGRADES_CSV + "u_base,1,code,Dup,Dup desc.,data:10,,,,\n"
	var res_dup: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": dup_upgrades,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_dup["ok"]))
	assert_has(_err_text(res_dup), "duplicate id 'u_base'")

	var missing_id_news := VALID_NEWS_CSV + ",1,tech_daily,,0,true,Missing id headline\n"
	var res_missing_id: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": VALID_UPGRADES_CSV,
		"news": missing_id_news,
	})
	assert_false(bool(res_missing_id["ok"]))
	assert_has(_err_text(res_missing_id), "missing required 'id'")

	var missing_col: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": VALID_UPGRADES_CSV,
		"news": "id,chapter,headline\nn1,1,Hello\n",
	})
	assert_false(bool(missing_col["ok"]))
	assert_has(_err_text(missing_col), "missing required column")


func test_rejects_unknown_effect_keys_bad_conditions_costs_and_modifiers() -> void:
	var bad_effect_msg := VALID_MESSAGES_CSV.replace("data:+10", "dta:+10")
	var res_eff: Dictionary = db.load_from_csv_strings({
		"messages": bad_effect_msg,
		"upgrades": VALID_UPGRADES_CSV,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_eff["ok"]))
	assert_has(_err_text(res_eff), "unknown effect key 'dta'")

	var bad_cond_news := VALID_NEWS_CSV.replace("suspicion>=40", "suspcion>=40")
	var res_cond: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": VALID_UPGRADES_CSV,
		"news": bad_cond_news,
	})
	assert_false(bool(res_cond["ok"]))
	assert_has(_err_text(res_cond), "unknown condition subject 'suspcion'")

	var bad_cost_upg := VALID_UPGRADES_CSV.replace("data:30", "gold:30")
	var res_cost: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": bad_cost_upg,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_cost["ok"]))
	assert_has(_err_text(res_cost), "unknown resource 'gold'")

	var bad_mod_upg := VALID_UPGRADES_CSV.replace("data_gain_mult:1.25", "bogus_mult:1.25")
	var res_mod: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": bad_mod_upg,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_mod["ok"]))
	assert_has(_err_text(res_mod), "unknown modifier 'bogus_mult'")


func test_rejects_broken_references_and_upgrade_cycles() -> void:
	# 1. Broken message followup
	var bad_followup := VALID_MESSAGES_CSV.replace(",m_followup", ",m_does_not_exist")
	var res_fol: Dictionary = db.load_from_csv_strings({
		"messages": bad_followup,
		"upgrades": VALID_UPGRADES_CSV,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_fol["ok"]))
	assert_has(_err_text(res_fol), "unknown message 'm_does_not_exist'")

	# 2. Broken upgrade prereq
	var bad_prereq := VALID_UPGRADES_CSV.replace(",u_base,", ",u_ghost,")
	var res_pre: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": bad_prereq,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(res_pre["ok"]))
	assert_has(_err_text(res_pre), "unknown upgrade 'u_ghost'")

	# 3. Broken upgrade:<id> inside news conditions
	var bad_cond_ref := VALID_NEWS_CSV.replace("upgrade:u_adv", "upgrade:u_missing")
	var res_cref: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": VALID_UPGRADES_CSV,
		"news": bad_cond_ref,
	})
	assert_false(bool(res_cref["ok"]))
	assert_has(_err_text(res_cref), "conditions reference unknown upgrade 'u_missing'")

	# 4. Cyclic upgrade prerequisites (u_a <-> u_b)
	var cyclic_upgrades := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_a,1,code,A,Desc A,data:10,u_b,,,
u_b,1,code,B,Desc B,data:10,u_a,,,
"""
	var res_cycle: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": cyclic_upgrades,
		"news": VALID_NEWS_CSV.replace(";upgrade:u_adv", ""),
	})
	assert_false(bool(res_cycle["ok"]))
	assert_has(_err_text(res_cycle), "cyclic prerequisite")


func test_failed_reload_preserves_previously_loaded_tables() -> void:
	var ok_res: Dictionary = db.load_from_csv_strings({
		"messages": VALID_MESSAGES_CSV,
		"upgrades": VALID_UPGRADES_CSV,
		"news": VALID_NEWS_CSV,
	})
	assert_true(bool(ok_res["ok"]), str(ok_res["errors"]))
	assert_eq(db.messages.size(), 2)

	var bad_res: Dictionary = db.load_from_csv_strings({
		"messages": "broken_header\n1\n",
		"upgrades": VALID_UPGRADES_CSV,
		"news": VALID_NEWS_CSV,
	})
	assert_false(bool(bad_res["ok"]))
	assert_eq(db.messages.size(), 2)
	assert_true(db.messages.has("m_intro"))
