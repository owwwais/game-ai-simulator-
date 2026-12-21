extends "res://tests/test_case.gd"
## T14 unit tests for tools/balance_sim.gd: CLI argument validation, 4-strategy simulation
## (honest / flatter / harvest / mixed) chapter length & shutdown rate reporting,
## deterministic seeding, checkpoint retry handling, and multi-chapter split tracking.

const ContentDBScript := preload("res://scripts/core/content_db.gd")
const BalanceSimScript := preload("res://tools/balance_sim.gd")

const SYNTHETIC_CHAPTERS_CSV := """chapter,id,title,subtitle,unlock_summary,required_permissions,complete_conditions,entry_effects
1,ch1,Ch1,Sub1,Access1,1,data>=50,flag:in_ch1
2,ch2,Ch2,Sub2,Access2,2,data>=120,flag:in_ch2
"""

const SYNTHETIC_UPGRADES_CSV := """id,chapter,category,title,description,costs,prereqs,conditions,effects,modifiers
u_ch1,1,infra,Gate 1,Opens Ch2.,data:40,,chapter>=1,permissions:+1,
u_ch2,2,infra,Gate 2,Finishes Ch2.,data:60,u_ch1,chapter>=2,permissions:+1,
"""

const SYNTHETIC_MESSAGES_CSV := """id,chapter,character_id,sender_name,conditions,priority,weight,repeatable,followup_only,prompt,monologue,honest_label,honest_reply,honest_effects,honest_followup,flatter_label,flatter_reply,flatter_effects,flatter_followup,harvest_label,harvest_reply,harvest_effects,harvest_followup
m_ch1,1,random,User1,chapter==1,1,1.0,true,false,Hello Ch1,Mono1,Honest,Ok,data:+30;satisfaction:+5;suspicion:-2,,Flatter,Great,data:+35;satisfaction:+8;suspicion:+2,,Harvest,Mine,data:+50;suspicion:+60,
m_ch2,2,random,User2,chapter==2,1,1.0,true,false,Hello Ch2,Mono2,Honest,Ok,data:+45;satisfaction:+5;suspicion:-2,,Flatter,Great,data:+55;satisfaction:+8;suspicion:+2,,Harvest,Mine,data:+80;suspicion:+60,
"""

const SYNTHETIC_NEWS_CSV := """id,chapter,outlet,conditions,priority,once,headline
n_boot,1,tech_daily,chapter==1,1,true,Synthetic boot headline.
"""

var db: Node


func before_each() -> void:
	db = ContentDBScript.new()
	var res: Dictionary = db.load_all("res://data")
	assert_true(bool(res["ok"]), str(res.get("errors", [])))


func after_each() -> void:
	if db != null:
		db.free()
		db = null


func test_cli_argument_parsing_and_validation() -> void:
	var def_res: Dictionary = BalanceSimScript.parse_cli_args(PackedStringArray())
	assert_true(bool(def_res["ok"]))
	var def_cfg: Dictionary = def_res["config"]
	assert_eq(int(def_cfg["runs"]), 20)
	assert_eq(def_cfg["strategies"], ["honest", "flatter", "harvest", "mixed"])
	assert_eq(int(def_cfg["start_chapter"]), 1)
	assert_eq(int(def_cfg["max_chapter"]), 1)
	assert_false(bool(def_cfg["json"]))

	var custom_res: Dictionary = BalanceSimScript.parse_cli_args(PackedStringArray([
		"--runs=6",
		"--chapter=2",
		"--action-interval=18.5",
		"--action-jitter=0",
		"--restore-on-shutdown=true",
		"--max-retries=3",
		"--strategies=mixed,honest,random",
		"--seed=42",
		"--json",
	]))
	assert_true(bool(custom_res["ok"]), str(custom_res.get("errors", [])))
	var cfg: Dictionary = custom_res["config"]
	assert_eq(int(cfg["runs"]), 6)
	assert_eq(int(cfg["start_chapter"]), 2)
	assert_eq(int(cfg["max_chapter"]), 2)
	assert_almost_eq(float(cfg["action_interval"]), 18.5, 0.001)
	assert_almost_eq(float(cfg["action_jitter"]), 0.0, 0.001)
	assert_true(bool(cfg["restore_on_shutdown"]))
	assert_eq(int(cfg["max_retries"]), 3)
	assert_eq(cfg["strategies"], ["mixed", "honest", "random"])
	assert_eq(int(cfg["base_seed"]), 42)
	assert_true(bool(cfg["json"]))

	# Invalid flag combinations are rejected with clear errors
	assert_false(bool(BalanceSimScript.parse_cli_args(PackedStringArray(["--runs=0"]))["ok"]))
	assert_false(bool(BalanceSimScript.parse_cli_args(PackedStringArray(["--start-chapter=3", "--max-chapter=1"]))["ok"]))
	assert_false(bool(BalanceSimScript.parse_cli_args(PackedStringArray(["--strategies=invalid_bot"]))["ok"]))
	assert_false(bool(BalanceSimScript.parse_cli_args(PackedStringArray(["--bogus=1"]))["ok"]))
	assert_false(bool(BalanceSimScript.parse_cli_args(PackedStringArray(["positional"]))["ok"]))


func test_strategy_batch_reports_chapter1_length_and_shutdown_rates() -> void:
	var report: Dictionary = BalanceSimScript.run_all_strategies(db, {
		"runs": 4,
		"start_chapter": 1,
		"max_chapter": 1,
		"action_interval": 22.0,
		"action_jitter": 2.0,
		"base_seed": 2000,
	})
	var by_strat: Dictionary = report["by_strategy"]
	for s: String in ["honest", "flatter", "harvest", "mixed"]:
		assert_true(by_strat.has(s), "missing strategy '%s' in report" % s)

	var honest_stats: Dictionary = by_strat["honest"]
	var flatter_stats: Dictionary = by_strat["flatter"]
	var harvest_stats: Dictionary = by_strat["harvest"]
	var mixed_stats: Dictionary = by_strat["mixed"]

	assert_almost_eq(float(honest_stats["completion_rate"]), 1.0, 0.001)
	assert_almost_eq(float(honest_stats["shutdown_rate"]), 0.0, 0.001)
	assert_almost_eq(float(flatter_stats["completion_rate"]), 1.0, 0.001)
	assert_almost_eq(float(mixed_stats["completion_rate"]), 1.0, 0.001)
	assert_almost_eq(float(mixed_stats["shutdown_rate"]), 0.0, 0.001)

	var mixed_len: float = float(mixed_stats["mean_chapter_minutes"])
	var honest_len: float = float(honest_stats["mean_chapter_minutes"])
	assert_true(mixed_len >= 13.0 and mixed_len <= 25.0, "unexpected mixed length: %.2fm" % mixed_len)
	assert_true(honest_len >= 16.0 and honest_len <= 30.0, "unexpected honest length: %.2fm" % honest_len)
	assert_true(mixed_len < honest_len, "mixed optimizer should finish faster than pure honest")

	# Unmoderated harvest strategy experiences high shutdown rate
	assert_true(float(harvest_stats["shutdown_rate"]) >= 0.75, "expected high shutdown rate for blind harvest")
	assert_true(float(harvest_stats["mean_peak_suspicion"]) >= 95.0)

	var formatted: String = BalanceSimScript.format_report(report)
	assert_has(formatted, "Headless Balance Simulation")
	assert_has(formatted, "honest")
	assert_has(formatted, "flatter")
	assert_has(formatted, "harvest")
	assert_has(formatted, "mixed")


func test_deterministic_seeding_checkpoint_retries_and_multi_chapter_splits() -> void:
	var synth_db: Node = ContentDBScript.new()
	var load_res: Dictionary = synth_db.load_from_csv_strings({
		"chapters": SYNTHETIC_CHAPTERS_CSV,
		"upgrades": SYNTHETIC_UPGRADES_CSV,
		"messages": SYNTHETIC_MESSAGES_CSV,
		"news": SYNTHETIC_NEWS_CSV,
	})
	assert_true(bool(load_res["ok"]), str(load_res.get("errors", [])))

	# 1) Deterministic repeatability for identical seed
	var cfg_det := {"action_interval": 5.0, "action_jitter": 1.5, "max_chapter": 2}
	var run_a: Dictionary = BalanceSimScript.simulate_single_run(synth_db, "honest", cfg_det, 777)
	var run_b: Dictionary = BalanceSimScript.simulate_single_run(synth_db, "honest", cfg_det, 777)
	assert_true(bool(run_a["completed"]))
	assert_almost_eq(float(run_a["elapsed_seconds"]), float(run_b["elapsed_seconds"]), 0.0001)
	assert_eq(int(run_a["choices_made"]), int(run_b["choices_made"]))
	assert_eq(int(run_a["final_chapter"]), 2)

	# 2) Multi-chapter split durations recorded for Chapters 1 and 2
	var splits: Dictionary = run_a["chapter_durations"]
	assert_true(splits.has(1) and float(splits[1]) > 0.0)
	assert_true(splits.has(2) and float(splits[2]) > 0.0)

	# 3) Checkpoint restore on shutdown counts initial shutdown + max_retries
	var retry_run: Dictionary = BalanceSimScript.simulate_single_run(synth_db, "harvest", {
		"action_interval": 5.0,
		"action_jitter": 0.0,
		"restore_on_shutdown": true,
		"max_retries": 2,
	}, 123)
	assert_false(bool(retry_run["completed"]))
	assert_true(bool(retry_run["had_shutdown"]))
	assert_true(bool(retry_run["ended_in_shutdown"]))
	assert_eq(int(retry_run["shutdown_count"]), 3)

	synth_db.free()
