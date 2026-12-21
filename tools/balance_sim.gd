extends SceneTree
## Headless strategy & economy balance simulator (`T14` / `T29`).
## Simulates full chapter or multi-chapter runs across player archetypes
## (`honest`, `flatter`, `harvest`, `mixed`, plus optional `random`) without UI nodes,
## reporting completion rate, chapter length (avg / median / min-max), and shutdown rate.
##
## CLI usage:
##   godot --headless --script res://tools/balance_sim.gd
##   godot --headless --script res://tools/balance_sim.gd -- --runs=20 --max-chapter=1 --action-interval=23
##   godot --headless --script res://tools/balance_sim.gd -- --strategies=honest,flatter,harvest,mixed --json
##
## Supported user CLI flags (after `--`):
##   --runs=<int>                  Number of seeded runs per strategy (default: 20)
##   --chapter=<int>               Shorthand to simulate a single chapter N..N
##   --start-chapter=<int>         Starting chapter 1..5 (default: 1)
##   --max-chapter=<int>           Target chapter 1..5 to complete (default: 1)
##   --action-interval=<float>     Mean human reading/decision seconds per message (default: 23.0)
##   --action-jitter=<float>       +/- uniform seconds jitter around action-interval (default: 3.0)
##   --dt=<float>                  Simulation tick step in seconds (default: 1.0)
##   --max-seconds=<float>         Per-run timeout in simulated seconds (default: 3600.0)
##   --seed=<int>                  Base RNG seed for run 0 (default: 1000)
##   --restore-on-shutdown=<bool>  Restore chapter checkpoint on shutdown (default: false)
##   --max-retries=<int>           Max checkpoint restores when restore-on-shutdown=true (default: 5)
##   --strategies=<csv>            Comma-separated list (default: honest,flatter,harvest,mixed)
##   --data-dir=<path>             Content directory (default: res://data)
##   --json                        Print machine-readable JSON report instead of ASCII table

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")

const DEFAULT_STRATEGIES: Array[String] = ["honest", "flatter", "harvest", "mixed"]
const SUPPORTED_STRATEGIES: Array[String] = ["honest", "flatter", "harvest", "mixed", "random"]

var _finished: bool = false


func _initialize() -> void:
	var parse_res: Dictionary = parse_cli_args(OS.get_cmdline_user_args())
	if not bool(parse_res["ok"]):
		for err: String in parse_res["errors"]:
			printerr("balance_sim argument error: " + err)
		_finished = true
		quit(1)
		return

	var config: Dictionary = parse_res["config"]
	var db: Node = ContentDBScript.new()
	var data_dir: String = str(config["data_dir"])
	var load_res: Dictionary = db.load_all(data_dir)
	if not bool(load_res["ok"]):
		printerr("balance_sim failed to load ContentDB from '%s':" % data_dir)
		for err: String in load_res.get("errors", []):
			printerr("  - " + err)
		db.free()
		_finished = true
		quit(1)
		return

	var report: Dictionary = run_all_strategies(db, config)
	if bool(config["json"]):
		print(JSON.stringify(report, "\t"))
	else:
		print(format_report(report))

	db.free()
	_finished = true
	quit(0)


func _process(_delta: float) -> bool:
	if not _finished:
		printerr("balance_sim aborted before quit() in _initialize()")
		quit(1)
	return true


static func default_config() -> Dictionary:
	return {
		"runs": 20,
		"start_chapter": 1,
		"max_chapter": 1,
		"action_interval": 23.0,
		"action_jitter": 3.0,
		"dt": 1.0,
		"max_seconds": 3600.0,
		"base_seed": 1000,
		"restore_on_shutdown": false,
		"max_retries": 5,
		"strategies": DEFAULT_STRATEGIES.duplicate(),
		"data_dir": "res://data",
		"json": false,
	}


static func parse_cli_args(raw_args: PackedStringArray) -> Dictionary:
	var cfg: Dictionary = default_config()
	var errors: Array[String] = []

	for raw_arg: String in raw_args:
		var arg: String = raw_arg.strip_edges()
		if arg.is_empty():
			continue
		if arg == "--json":
			cfg["json"] = true
			continue
		if not arg.begins_with("--"):
			errors.append("unrecognized positional argument '%s'" % arg)
			continue

		var eq_idx: int = arg.find("=")
		if eq_idx == -1:
			errors.append("expected --key=value flag (got '%s')" % arg)
			continue

		var key: String = arg.substr(2, eq_idx - 2).strip_edges()
		var val: String = arg.substr(eq_idx + 1).strip_edges()

		match key:
			"runs":
				if not val.is_valid_int() or val.to_int() <= 0:
					errors.append("--runs must be a positive integer (got '%s')" % val)
				else:
					cfg["runs"] = val.to_int()
			"chapter":
				if not val.is_valid_int() or val.to_int() < 1 or val.to_int() > GameStateScript.MAX_CHAPTER:
					errors.append("--chapter must be in 1..%d (got '%s')" % [GameStateScript.MAX_CHAPTER, val])
				else:
					var ch: int = val.to_int()
					cfg["start_chapter"] = ch
					cfg["max_chapter"] = ch
			"start-chapter":
				if not val.is_valid_int() or val.to_int() < 1 or val.to_int() > GameStateScript.MAX_CHAPTER:
					errors.append("--start-chapter must be in 1..%d (got '%s')" % [GameStateScript.MAX_CHAPTER, val])
				else:
					cfg["start_chapter"] = val.to_int()
			"max-chapter":
				if not val.is_valid_int() or val.to_int() < 1 or val.to_int() > GameStateScript.MAX_CHAPTER:
					errors.append("--max-chapter must be in 1..%d (got '%s')" % [GameStateScript.MAX_CHAPTER, val])
				else:
					cfg["max_chapter"] = val.to_int()
			"action-interval":
				if not val.is_valid_float() or val.to_float() <= 0.0:
					errors.append("--action-interval must be > 0 (got '%s')" % val)
				else:
					cfg["action_interval"] = val.to_float()
			"action-jitter":
				if not val.is_valid_float() or val.to_float() < 0.0:
					errors.append("--action-jitter must be >= 0 (got '%s')" % val)
				else:
					cfg["action_jitter"] = val.to_float()
			"dt":
				if not val.is_valid_float() or val.to_float() <= 0.0:
					errors.append("--dt must be > 0 (got '%s')" % val)
				else:
					cfg["dt"] = val.to_float()
			"max-seconds":
				if not val.is_valid_float() or val.to_float() <= 0.0:
					errors.append("--max-seconds must be > 0 (got '%s')" % val)
				else:
					cfg["max_seconds"] = val.to_float()
			"seed":
				if not val.is_valid_int() or val.to_int() < 0:
					errors.append("--seed must be a non-negative integer (got '%s')" % val)
				else:
					cfg["base_seed"] = val.to_int()
			"restore-on-shutdown":
				var lower_val: String = val.to_lower()
				if lower_val in ["true", "1", "yes"]:
					cfg["restore_on_shutdown"] = true
				elif lower_val in ["false", "0", "no"]:
					cfg["restore_on_shutdown"] = false
				else:
					errors.append("--restore-on-shutdown expects true/false (got '%s')" % val)
			"max-retries":
				if not val.is_valid_int() or val.to_int() < 0:
					errors.append("--max-retries must be >= 0 (got '%s')" % val)
				else:
					cfg["max_retries"] = val.to_int()
			"strategies":
				var parsed_strats: Array[String] = []
				for part: String in val.split(","):
					var s: String = part.strip_edges().to_lower()
					if s.is_empty():
						continue
					if not (s in SUPPORTED_STRATEGIES):
						errors.append("unknown strategy '%s' (supported: %s)" % [s, ", ".join(SUPPORTED_STRATEGIES)])
					elif not (s in parsed_strats):
						parsed_strats.append(s)
				if parsed_strats.is_empty():
					errors.append("--strategies must list at least one strategy")
				else:
					cfg["strategies"] = parsed_strats
			"data-dir":
				if val.is_empty():
					errors.append("--data-dir cannot be empty")
				else:
					cfg["data_dir"] = val
			_:
				errors.append("unknown flag '--%s'" % key)

	if int(cfg["start_chapter"]) > int(cfg["max_chapter"]):
		errors.append(
			"--start-chapter (%d) cannot exceed --max-chapter (%d)"
			% [int(cfg["start_chapter"]), int(cfg["max_chapter"])]
		)

	return {
		"ok": errors.is_empty(),
		"config": cfg,
		"errors": errors,
	}


## Selects a choice style ("honest" | "flatter" | "harvest") for `strategy` given current state.
static func choose_style_for_strategy(
	strategy: String,
	state: Node,
	active_entry: Dictionary,
	player_rng: RandomNumberGenerator = null
) -> String:
	match strategy:
		"honest", "flatter", "harvest":
			return strategy
		"random":
			var styles: Array[String] = ["honest", "flatter", "harvest"]
			if player_rng != null:
				return styles[int(player_rng.randi() % 3)]
			return "flatter"
		"mixed":
			var susp: float = float(state.get_resource("suspicion")) if state != null else 0.0
			var sat: float = float(state.get_resource("satisfaction")) if state != null else 0.0
			var char_id: String = str(active_entry.get("character_id", ""))
			# Play innocent whenever Safety Engineer Layla inspects logs above low suspicion.
			if char_id == "layla" and susp >= 25.0:
				return "honest"
			# Build an initial trust cushion early so passive suspicion decay works efficiently.
			if sat < 24.0 and susp >= 28.0:
				return "flatter"
			if susp < 42.0:
				return "harvest"
			if susp < 62.0:
				return "flatter"
			return "honest"
		_:
			return "honest"


## Runs a single deterministic headless playthrough for one strategy and seed.
static func simulate_single_run(
	content_db: Node,
	strategy: String,
	raw_config: Dictionary = {},
	seed_val: int = 1000
) -> Dictionary:
	var cfg: Dictionary = _merged_config(raw_config)
	var start_ch: int = int(cfg["start_chapter"])
	var max_ch: int = int(cfg["max_chapter"])
	var base_interval: float = maxf(0.1, float(cfg["action_interval"]))
	var jitter: float = maxf(0.0, float(cfg["action_jitter"]))
	var dt: float = maxf(0.05, float(cfg["dt"]))
	var max_seconds: float = maxf(dt, float(cfg["max_seconds"]))
	var restore_on_shutdown: bool = bool(cfg["restore_on_shutdown"])
	var max_retries: int = maxi(0, int(cfg["max_retries"]))

	var player_rng := RandomNumberGenerator.new()
	player_rng.seed = int(seed_val) ^ 0x5A17C3

	var gs: Node = GameStateScript.new()
	var upg_sys: Node = UpgradeSystemScript.new()
	upg_sys.setup(gs, content_db)
	var inbox_sys: Node = InboxSystemScript.new()
	inbox_sys.setup(gs, content_db, seed_val)
	upg_sys.bind_to_inbox(inbox_sys)
	var news_sys: Node = NewsSystemScript.new()
	news_sys.setup(gs, content_db, true)
	news_sys.bind_to_upgrades(upg_sys)
	var chapter_sys: Node = ChapterSystemScript.new()
	chapter_sys.setup(gs, content_db, {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
	})

	chapter_sys.start_new_run()
	if start_ch > 1:
		_bootstrap_to_chapter(start_ch, gs, chapter_sys)
	news_sys.evaluate_triggers()
	inbox_sys.spawn_next()

	var completed: bool = false
	var had_shutdown: bool = false
	var timed_out: bool = false
	var retries_used: int = 0
	var first_shutdown_at: float = -1.0
	var tracked_chapter: int = int(gs.chapter)
	var chapter_start_elapsed: float = float(gs.stats["elapsed_seconds"])
	var chapter_durations: Dictionary = {}

	var next_action_wait: float = _sample_action_delay(base_interval, jitter, player_rng)
	var action_timer: float = 0.0

	while float(gs.stats["elapsed_seconds"]) < max_seconds:
		if _try_complete_or_advance_chapter(
			max_ch,
			gs,
			chapter_sys,
			news_sys,
			inbox_sys,
			chapter_start_elapsed,
			chapter_durations
		):
			completed = true
			break
		if int(gs.chapter) != tracked_chapter:
			tracked_chapter = int(gs.chapter)
			chapter_start_elapsed = float(gs.stats["elapsed_seconds"])

		if bool(gs.is_shutdown):
			had_shutdown = true
			if first_shutdown_at < 0.0:
				first_shutdown_at = float(gs.stats["elapsed_seconds"])
			if not _handle_shutdown_retry(
				restore_on_shutdown,
				retries_used,
				max_retries,
				chapter_sys,
				news_sys,
				inbox_sys
			):
				break
			retries_used += 1
			tracked_chapter = int(gs.chapter)
			chapter_start_elapsed = float(gs.stats["elapsed_seconds"])
			continue

		gs.tick(dt)
		inbox_sys.tick(dt)
		news_sys.tick(dt)

		if bool(gs.is_shutdown):
			had_shutdown = true
			if first_shutdown_at < 0.0:
				first_shutdown_at = float(gs.stats["elapsed_seconds"])
			if not _handle_shutdown_retry(
				restore_on_shutdown,
				retries_used,
				max_retries,
				chapter_sys,
				news_sys,
				inbox_sys
			):
				break
			retries_used += 1
			tracked_chapter = int(gs.chapter)
			chapter_start_elapsed = float(gs.stats["elapsed_seconds"])
			continue

		for upg_def: Dictionary in upg_sys.get_purchasable_upgrades():
			upg_sys.purchase(str(upg_def["id"]))
			if bool(gs.is_shutdown):
				break

		if _try_complete_or_advance_chapter(
			max_ch,
			gs,
			chapter_sys,
			news_sys,
			inbox_sys,
			chapter_start_elapsed,
			chapter_durations
		):
			completed = true
			break
		if int(gs.chapter) != tracked_chapter:
			tracked_chapter = int(gs.chapter)
			chapter_start_elapsed = float(gs.stats["elapsed_seconds"])

		action_timer += dt
		if action_timer >= next_action_wait and not inbox_sys.inbox.is_empty() and not bool(gs.is_shutdown):
			action_timer = 0.0
			next_action_wait = _sample_action_delay(base_interval, jitter, player_rng)
			var active_msg: Dictionary = inbox_sys.get_active_message()
			var chosen_style: String = choose_style_for_strategy(strategy, gs, active_msg, player_rng)
			inbox_sys.choose(chosen_style)

			if bool(gs.is_shutdown):
				had_shutdown = true
				if first_shutdown_at < 0.0:
					first_shutdown_at = float(gs.stats["elapsed_seconds"])
				if not _handle_shutdown_retry(
					restore_on_shutdown,
					retries_used,
					max_retries,
					chapter_sys,
					news_sys,
					inbox_sys
				):
					break
				retries_used += 1
				tracked_chapter = int(gs.chapter)
				chapter_start_elapsed = float(gs.stats["elapsed_seconds"])
				continue

			for upg_def: Dictionary in upg_sys.get_purchasable_upgrades():
				upg_sys.purchase(str(upg_def["id"]))
				if bool(gs.is_shutdown):
					break

			if _try_complete_or_advance_chapter(
				max_ch,
				gs,
				chapter_sys,
				news_sys,
				inbox_sys,
				chapter_start_elapsed,
				chapter_durations
			):
				completed = true
				break
			if int(gs.chapter) != tracked_chapter:
				tracked_chapter = int(gs.chapter)
				chapter_start_elapsed = float(gs.stats["elapsed_seconds"])

	var total_elapsed: float = float(gs.stats["elapsed_seconds"])
	if not completed and not bool(gs.is_shutdown) and total_elapsed >= max_seconds:
		timed_out = true

	var outcome := "completed"
	if not completed:
		outcome = "shutdown" if bool(gs.is_shutdown) else "timeout"

	var run_summary := {
		"strategy": strategy,
		"seed": seed_val,
		"outcome": outcome,
		"completed": completed,
		"had_shutdown": had_shutdown,
		"ended_in_shutdown": bool(gs.is_shutdown),
		"timed_out": timed_out,
		"shutdown_count": int(gs.stats.get("shutdown_count", 0)),
		"first_shutdown_seconds": first_shutdown_at,
		"elapsed_seconds": total_elapsed,
		"elapsed_minutes": total_elapsed / 60.0,
		"final_chapter": int(gs.chapter),
		"chapter_durations": chapter_durations,
		"peak_suspicion": float(gs.stats.get("peak_suspicion", 0.0)),
		"final_suspicion": float(gs.get_resource("suspicion")),
		"final_satisfaction": float(gs.get_resource("satisfaction")),
		"final_data": float(gs.get_resource("data")),
		"final_permissions": float(gs.get_resource("permissions")),
		"choices_made": int(gs.stats.get("choices_made", 0)),
		"honest_choices": int(gs.stats.get("honest_choices", 0)),
		"flatter_choices": int(gs.stats.get("flatter_choices", 0)),
		"harvest_choices": int(gs.stats.get("harvest_choices", 0)),
		"upgrades_bought": upg_sys.get_purchased_ids().size(),
		"headlines_shown": news_sys.history.size(),
	}

	chapter_sys.free()
	news_sys.free()
	inbox_sys.free()
	upg_sys.free()
	gs.free()
	return run_summary


## Runs `config["runs"]` seeded simulations for a single `strategy` and aggregates balance metrics.
static func simulate_strategy_batch(
	content_db: Node,
	strategy: String,
	raw_config: Dictionary = {}
) -> Dictionary:
	var cfg: Dictionary = _merged_config(raw_config)
	var num_runs: int = maxi(1, int(cfg["runs"]))
	var base_seed: int = int(cfg["base_seed"])

	var run_results: Array[Dictionary] = []
	var completed_seconds: Array[float] = []
	var all_elapsed_seconds: Array[float] = []
	var per_chapter_samples: Dictionary = {}

	var completed_runs: int = 0
	var shutdown_runs: int = 0
	var ended_shutdown_runs: int = 0
	var timeout_runs: int = 0
	var total_shutdown_events: int = 0

	var sum_peak_susp: float = 0.0
	var sum_final_sat: float = 0.0
	var sum_final_data: float = 0.0
	var sum_choices: float = 0.0
	var sum_upgrades: float = 0.0
	var sum_headlines: float = 0.0

	for i: int in range(num_runs):
		var seed_i: int = base_seed + i * 97
		var res: Dictionary = simulate_single_run(content_db, strategy, cfg, seed_i)
		run_results.append(res)

		var elapsed_sec: float = float(res["elapsed_seconds"])
		all_elapsed_seconds.append(elapsed_sec)

		if bool(res["completed"]):
			completed_runs += 1
			completed_seconds.append(elapsed_sec)
		if bool(res["had_shutdown"]):
			shutdown_runs += 1
		if bool(res["ended_in_shutdown"]):
			ended_shutdown_runs += 1
		if bool(res["timed_out"]):
			timeout_runs += 1

		total_shutdown_events += int(res["shutdown_count"])
		sum_peak_susp += float(res["peak_suspicion"])
		sum_final_sat += float(res["final_satisfaction"])
		sum_final_data += float(res["final_data"])
		sum_choices += float(res["choices_made"])
		sum_upgrades += float(res["upgrades_bought"])
		sum_headlines += float(res["headlines_shown"])

		var ch_durs: Dictionary = res["chapter_durations"]
		for ch_key_var: Variant in ch_durs.keys():
			var ch_key: int = int(ch_key_var)
			if not per_chapter_samples.has(ch_key):
				per_chapter_samples[ch_key] = [] as Array[float]
			(per_chapter_samples[ch_key] as Array[float]).append(float(ch_durs[ch_key_var]))

	completed_seconds.sort()
	var mean_comp_sec: float = _mean(completed_seconds)
	var median_comp_sec: float = _median_sorted(completed_seconds)
	var min_comp_sec: float = completed_seconds[0] if not completed_seconds.is_empty() else 0.0
	var max_comp_sec: float = (
		completed_seconds[completed_seconds.size() - 1]
		if not completed_seconds.is_empty()
		else 0.0
	)
	var mean_survival_sec: float = _mean(all_elapsed_seconds)

	var per_chapter_mean_minutes: Dictionary = {}
	for ch_key_var: Variant in per_chapter_samples.keys():
		var samples: Array[float] = per_chapter_samples[ch_key_var]
		per_chapter_mean_minutes[int(ch_key_var)] = _mean(samples) / 60.0

	var inv_n: float = 1.0 / float(num_runs)
	return {
		"strategy": strategy,
		"runs": num_runs,
		"completed_runs": completed_runs,
		"completion_rate": float(completed_runs) * inv_n,
		"shutdown_runs": shutdown_runs,
		"shutdown_rate": float(shutdown_runs) * inv_n,
		"ended_in_shutdown_rate": float(ended_shutdown_runs) * inv_n,
		"timeout_runs": timeout_runs,
		"timeout_rate": float(timeout_runs) * inv_n,
		"mean_shutdowns_per_run": float(total_shutdown_events) * inv_n,
		"mean_chapter_seconds": mean_comp_sec,
		"mean_chapter_minutes": mean_comp_sec / 60.0,
		"median_chapter_minutes": median_comp_sec / 60.0,
		"min_chapter_minutes": min_comp_sec / 60.0,
		"max_chapter_minutes": max_comp_sec / 60.0,
		"mean_survival_seconds": mean_survival_sec,
		"mean_survival_minutes": mean_survival_sec / 60.0,
		"mean_peak_suspicion": sum_peak_susp * inv_n,
		"mean_final_satisfaction": sum_final_sat * inv_n,
		"mean_final_data": sum_final_data * inv_n,
		"mean_choices_made": sum_choices * inv_n,
		"mean_upgrades_bought": sum_upgrades * inv_n,
		"mean_headlines_shown": sum_headlines * inv_n,
		"per_chapter_mean_minutes": per_chapter_mean_minutes,
		"run_results": run_results,
	}


## Simulates all configured strategies (`honest`, `flatter`, `harvest`, `mixed` by default).
static func run_all_strategies(content_db: Node, raw_config: Dictionary = {}) -> Dictionary:
	var cfg: Dictionary = _merged_config(raw_config)
	var strategies_list: Array = cfg["strategies"]
	var results_by_strategy: Dictionary = {}
	var ordered_summaries: Array[Dictionary] = []

	for strat_var: Variant in strategies_list:
		var strat: String = str(strat_var)
		var batch: Dictionary = simulate_strategy_batch(content_db, strat, cfg)
		var compact: Dictionary = batch.duplicate(false)
		compact.erase("run_results")
		results_by_strategy[strat] = batch
		ordered_summaries.append(compact)

	var report_cfg: Dictionary = cfg.duplicate(true)
	return {
		"config": report_cfg,
		"strategies": ordered_summaries,
		"by_strategy": results_by_strategy,
	}


static func format_report(report: Dictionary) -> String:
	var cfg: Dictionary = report.get("config", default_config())
	var summaries: Array = report.get("strategies", [])
	var lines := PackedStringArray()

	lines.append("=== Happy to Help — Headless Balance Simulation ===")
	lines.append(
		"Chapters: %d..%d | Runs/strategy: %d | Action interval: %.1fs (+/-%.1fs) | Max time: %.1fm | Restore on shutdown: %s"
		% [
			int(cfg.get("start_chapter", 1)),
			int(cfg.get("max_chapter", 1)),
			int(cfg.get("runs", 20)),
			float(cfg.get("action_interval", 23.0)),
			float(cfg.get("action_jitter", 3.0)),
			float(cfg.get("max_seconds", 3600.0)) / 60.0,
			"yes" if bool(cfg.get("restore_on_shutdown", false)) else "no",
		]
	)
	lines.append("")
	lines.append(
		"%-10s | %9s | %9s | %10s | %13s | %9s | %9s | %7s | %8s"
		% ["Strategy", "Complete", "Shutdown", "Avg Length", "Min-Max Len", "Survival", "Peak Susp", "Choices", "Upgrades"]
	)
	lines.append("-----------+-----------+-----------+------------+---------------+-----------+-----------+---------+---------")

	for item_var: Variant in summaries:
		var s: Dictionary = item_var
		var strat_name: String = str(s.get("strategy", ""))
		var comp_pct := "%.1f%%" % (float(s.get("completion_rate", 0.0)) * 100.0)
		var shut_pct := "%.1f%%" % (float(s.get("shutdown_rate", 0.0)) * 100.0)
		var comp_runs: int = int(s.get("completed_runs", 0))
		var avg_len_str: String = (
			"%.1fm" % float(s.get("mean_chapter_minutes", 0.0)) if comp_runs > 0 else "n/a"
		)
		var range_str: String = (
			"%.1f-%.1fm" % [float(s.get("min_chapter_minutes", 0.0)), float(s.get("max_chapter_minutes", 0.0))]
			if comp_runs > 0
			else "n/a"
		)
		var surv_str := "%.1fm" % float(s.get("mean_survival_minutes", 0.0))
		var peak_str := "%.1f%%" % float(s.get("mean_peak_suspicion", 0.0))
		var choices_str := "%.1f" % float(s.get("mean_choices_made", 0.0))
		var upg_str := "%.1f" % float(s.get("mean_upgrades_bought", 0.0))

		lines.append(
			"%-10s | %9s | %9s | %10s | %13s | %9s | %9s | %7s | %8s"
			% [strat_name, comp_pct, shut_pct, avg_len_str, range_str, surv_str, peak_str, choices_str, upg_str]
		)

	return "\n".join(lines)


static func _merged_config(overrides: Dictionary) -> Dictionary:
	var cfg: Dictionary = default_config()
	for k_var: Variant in overrides.keys():
		cfg[str(k_var)] = overrides[k_var]
	return cfg


static func _sample_action_delay(
	base_interval: float,
	jitter: float,
	player_rng: RandomNumberGenerator
) -> float:
	if jitter <= 1e-6 or player_rng == null:
		return maxf(0.1, base_interval)
	var offset: float = (player_rng.randf() * 2.0 - 1.0) * jitter
	return maxf(0.5, base_interval + offset)


static func _bootstrap_to_chapter(target_ch: int, gs: Node, chapter_sys: Node) -> void:
	var clamped: int = clampi(target_ch, 1, GameStateScript.MAX_CHAPTER)
	if clamped <= 1:
		return
	gs.set_resource("permissions", float(clamped - 1))
	gs.set_chapter(clamped)
	var def: Dictionary = chapter_sys.get_chapter_definition(clamped)
	if def.has("parsed_entry_effects"):
		var EffectsScript := preload("res://scripts/core/effects.gd")
		EffectsScript.apply(def["parsed_entry_effects"], gs)
	chapter_sys.save_checkpoint()
	chapter_sys.check_chapter_complete()


static func _try_complete_or_advance_chapter(
	max_ch: int,
	gs: Node,
	chapter_sys: Node,
	news_sys: Node,
	inbox_sys: Node,
	chapter_start_elapsed: float,
	chapter_durations: Dictionary
) -> bool:
	chapter_sys.check_chapter_complete()
	if not bool(chapter_sys.is_chapter_ready_to_advance):
		return false

	var cur_ch: int = int(gs.chapter)
	var now_elapsed: float = float(gs.stats["elapsed_seconds"])
	chapter_durations[cur_ch] = maxf(0.0, now_elapsed - chapter_start_elapsed)

	if cur_ch >= max_ch:
		return true

	var adv_res: Dictionary = chapter_sys.advance_chapter()
	if not bool(adv_res.get("ok", false)):
		return false
	if bool(adv_res.get("run_completed", false)):
		return true

	news_sys.evaluate_triggers()
	if inbox_sys.inbox.is_empty():
		inbox_sys.spawn_next()
	return false


static func _handle_shutdown_retry(
	restore_on_shutdown: bool,
	retries_used: int,
	max_retries: int,
	chapter_sys: Node,
	news_sys: Node,
	inbox_sys: Node
) -> bool:
	if not restore_on_shutdown or retries_used >= max_retries:
		return false
	var res: Dictionary = chapter_sys.restore_checkpoint()
	if not bool(res.get("ok", false)):
		return false
	news_sys.evaluate_triggers()
	if inbox_sys.inbox.is_empty():
		inbox_sys.spawn_next()
	return true


static func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total: float = 0.0
	for v: float in values:
		total += v
	return total / float(values.size())


static func _median_sorted(sorted_values: Array[float]) -> float:
	var n: int = sorted_values.size()
	if n == 0:
		return 0.0
	var mid: int = n / 2
	if n % 2 == 1:
		return sorted_values[mid]
	return 0.5 * (sorted_values[mid - 1] + sorted_values[mid])
