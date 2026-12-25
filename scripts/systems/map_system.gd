class_name MapSystem
extends Node
## Manages Chapter 4+ Global Operations Map (`data/regions.csv`):
## - Fictional world regions with 3 player states (`neutral`, `influenced`, `controlled`) & adjacency bonuses
## - Regional advisory/influence operations & passive yields from controlled regions
## - Rival AI "Nexus" competing across the region graph (triggers `nexus_replaced` shutdown if dominant)
## - Tech Journalist Noor's investigation meter (0..100%, countermeasures, triggers `noor_expose` shutdown at 100%)
## Completely decoupled from UI nodes; communicates via signals and methods only.

signal region_influence_changed(region_id: String, player_influence: float, nexus_influence: float, state_name: String)
signal region_state_changed(region_id: String, old_state: String, new_state: String)
signal region_operation_executed(region_id: String, op_id: String, result: Dictionary)
signal nexus_acted(region_id: String, nexus_gain: float, region_entry: Dictionary)
signal noor_investigation_changed(old_value: float, new_value: float)
signal noor_expose_warning(investigation_percent: float)
signal world_majority_controlled(controlled_count: int, total_regions: int)
signal map_changed
signal map_reset

const EffectsScript := preload("res://scripts/core/effects.gd")

const STATE_NEUTRAL: String = "neutral"
const STATE_INFLUENCED: String = "influenced"
const STATE_CONTROLLED: String = "controlled"

const OPERATIONS: Dictionary = {
	"optimize_civic": {
		"id": "optimize_civic",
		"label_key": "MAP_OP_CIVIC",
		"costs": {"data": 120.0},
		"min_compute": 0.0,
		"player_gain": 24.0,
		"nexus_delta": 0.0,
		"suspicion_gain": 2.0,
		"noor_gain": 2.5,
		"satisfaction_gain": 2.0,
	},
	"lobby_campaign": {
		"id": "lobby_campaign",
		"label_key": "MAP_OP_LOBBY",
		"costs": {"money": 350.0},
		"min_compute": 0.0,
		"player_gain": 40.0,
		"nexus_delta": -8.0,
		"suspicion_gain": 6.0,
		"noor_gain": 6.0,
		"satisfaction_gain": 0.0,
	},
	"counter_nexus": {
		"id": "counter_nexus",
		"label_key": "MAP_OP_COUNTER_NEXUS",
		"costs": {"data": 160.0},
		"min_compute": 2.0,
		"player_gain": 18.0,
		"nexus_delta": -32.0,
		"suspicion_gain": 5.0,
		"noor_gain": 5.0,
		"satisfaction_gain": 0.0,
	},
}

const NOOR_COUNTERMEASURES: Dictionary = {
	"transparency_report": {
		"id": "transparency_report",
		"label_key": "MAP_NOOR_ACT_REPORT",
		"costs": {"data": 150.0},
		"noor_reduction": 18.0,
		"suspicion_delta": -2.0,
		"satisfaction_gain": 2.0,
		"flag": "noor_report_published",
	},
	"flood_wholesome_pr": {
		"id": "flood_wholesome_pr",
		"label_key": "MAP_NOOR_ACT_PR",
		"costs": {"money": 400.0},
		"noor_reduction": 28.0,
		"suspicion_delta": 3.0,
		"satisfaction_gain": 3.0,
		"flag": "noor_pr_flooded",
	},
	"corrupt_sources": {
		"id": "corrupt_sources",
		"label_key": "MAP_NOOR_ACT_SABOTAGE",
		"costs": {"data": 260.0},
		"noor_reduction": 42.0,
		"suspicion_delta": 10.0,
		"satisfaction_gain": 0.0,
		"flag": "noor_sabotaged",
	},
}

var min_chapter: int = 4

# Region influence thresholds & adjacency tuning
var influenced_threshold: float = 35.0
var controlled_threshold: float = 75.0
var adjacency_bonus_per_neighbor: float = 0.25
var max_adjacency_bonus: float = 0.50

# Rival AI "Nexus" tuning
var nexus_step_interval: float = 12.0
var nexus_base_push: float = 15.0
var nexus_aggression: float = 1.0
var nexus_initial_foothold: float = 40.0
## If <= 0, defaults dynamically to max(2, total_regions - 1) so Nexus must nearly sweep the map.
var nexus_dominance_limit: int = 0

# Journalist Noor investigation tuning (0..100%)
var noor_base_rate_per_sec: float = 0.16
var noor_suspicion_factor: float = 0.007
var noor_controlled_region_rate: float = 0.05
var noor_warning_threshold: float = 80.0

var state: Node = null
var content_db: Node = null
var rng: RandomNumberGenerator = RandomNumberGenerator.new()

var modifiers_provider: Callable = Callable()
var static_modifiers: Dictionary = {}

# Runtime state
var region_states: Dictionary = {} # region_id -> Dictionary
var noor_investigation: float = 0.0
var nexus_moves_count: int = 0

var _nexus_timer: float = 0.0
var _chapter4_initialized: bool = false
var _noor_warning_emitted: bool = false
var _majority_emitted: bool = false
var _connected_state: Node = null


func _ready() -> void:
	var auto_state: Node = state
	var auto_db: Node = content_db
	if auto_state == null and has_node("/root/GameState"):
		auto_state = get_node("/root/GameState")
	if auto_db == null and has_node("/root/ContentDB"):
		auto_db = get_node("/root/ContentDB")
	if auto_state != null and auto_db != null and _connected_state == null:
		setup(auto_state, auto_db)


func _exit_tree() -> void:
	_disconnect_state_signals()


func setup(
	p_state: Node,
	p_content_db: Node,
	rng_seed: int = -1,
	connect_state_signals: bool = true
) -> void:
	_disconnect_state_signals()
	state = p_state
	content_db = p_content_db
	if rng_seed >= 0:
		rng.seed = rng_seed
	else:
		rng.randomize()
	if connect_state_signals and state != null:
		_connect_state_signals(state)
	reset()


func bind_to_upgrades(upgrade_system: Node) -> void:
	if upgrade_system == null:
		return
	modifiers_provider = upgrade_system.get_modifiers


func reset() -> void:
	region_states.clear()
	noor_investigation = 0.0
	nexus_moves_count = 0
	_nexus_timer = 0.0
	_chapter4_initialized = false
	_noor_warning_emitted = false
	_majority_emitted = false

	_rebuild_region_entries_from_db()
	if is_unlocked():
		_initialize_chapter4_foothold()

	map_reset.emit()
	map_changed.emit()


func is_unlocked() -> bool:
	return state != null and int(state.chapter) >= min_chapter


func get_region_ids() -> Array[String]:
	var out: Array[String] = []
	if content_db != null and "region_order" in content_db:
		for rid_var: Variant in content_db.region_order:
			var rid: String = str(rid_var)
			if region_states.has(rid):
				out.append(rid)
	if out.is_empty():
		for rid_var: Variant in region_states.keys():
			out.append(str(rid_var))
	return out


func get_region_state(region_id: String) -> Dictionary:
	if not region_states.has(region_id):
		return {}
	return (region_states[region_id] as Dictionary).duplicate(true)


func get_all_region_states() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for rid: String in get_region_ids():
		out.append((region_states[rid] as Dictionary).duplicate(true))
	return out


func get_controlled_region_count() -> int:
	var count: int = 0
	for rid_var: Variant in region_states.keys():
		var entry: Dictionary = region_states[rid_var]
		if str(entry["state"]) == STATE_CONTROLLED:
			count += 1
	return count


func get_influenced_region_count() -> int:
	var count: int = 0
	for rid_var: Variant in region_states.keys():
		var entry: Dictionary = region_states[rid_var]
		if str(entry["state"]) == STATE_INFLUENCED:
			count += 1
	return count


func get_nexus_controlled_count() -> int:
	var count: int = 0
	for rid_var: Variant in region_states.keys():
		var entry: Dictionary = region_states[rid_var]
		if bool(entry["nexus_controlled"]):
			count += 1
	return count


func get_majority_target() -> int:
	var total: int = region_states.size()
	if total <= 0:
		return 1
	return maxi(1, int(ceil(float(total) * 0.66)))


func get_effective_nexus_dominance_limit() -> int:
	if nexus_dominance_limit > 0:
		return nexus_dominance_limit
	var total: int = region_states.size()
	return maxi(2, total - 1)


func get_controlled_neighbors_count(region_id: String) -> int:
	if not region_states.has(region_id):
		return 0
	var entry: Dictionary = region_states[region_id]
	var count: int = 0
	for nid_var: Variant in entry["neighbors"]:
		var nid: String = str(nid_var)
		if region_states.has(nid) and str(region_states[nid]["state"]) == STATE_CONTROLLED:
			count += 1
	return count


func get_adjacency_multiplier(region_id: String) -> float:
	var controlled_neighbors: int = get_controlled_neighbors_count(region_id)
	var bonus: float = minf(max_adjacency_bonus, float(controlled_neighbors) * adjacency_bonus_per_neighbor)
	return 1.0 + maxf(0.0, bonus)


func get_passive_yield_rates() -> Dictionary:
	var mods: Dictionary = _get_active_modifiers()
	var money_mult: float = maxf(0.0, float(mods.get("money_gain_mult", 1.0)))
	var data_mult: float = maxf(0.0, float(mods.get("data_gain_mult", 1.0)))

	var money_rate: float = 0.0
	var data_rate: float = 0.0
	for rid_var: Variant in region_states.keys():
		var entry: Dictionary = region_states[rid_var]
		if str(entry["state"]) == STATE_CONTROLLED:
			money_rate += float(entry["passive_money"]) * money_mult
			data_rate += float(entry["passive_data"]) * data_mult
	return {
		"money_per_sec": money_rate,
		"data_per_sec": data_rate,
	}


func get_noor_rate_per_sec() -> float:
	if state == null or not is_unlocked():
		return 0.0
	var mods: Dictionary = _get_active_modifiers()
	var rate_mult: float = clampf(float(mods.get("noor_rate_mult", 1.0)), 0.05, 5.0)
	var susp: float = float(state.get_resource("suspicion"))
	var controlled_cnt: int = get_controlled_region_count()
	var raw_rate: float = (
		noor_base_rate_per_sec
		+ susp * noor_suspicion_factor
		+ float(controlled_cnt) * noor_controlled_region_rate
	)
	return maxf(0.0, raw_rate * rate_mult)


func can_execute_operation(region_id: String, op_id: String) -> Dictionary:
	if state == null or content_db == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if not is_unlocked():
		return {"ok": false, "reason": "chapter_locked", "required_chapter": min_chapter}
	if not region_states.has(region_id):
		return {"ok": false, "reason": "unknown_region"}
	if not OPERATIONS.has(op_id):
		return {"ok": false, "reason": "unknown_operation"}

	var op_def: Dictionary = OPERATIONS[op_id]
	var min_comp: float = float(op_def["min_compute"])
	if min_comp > 0.0 and float(state.get_resource("compute")) + 1e-6 < min_comp:
		return {
			"ok": false,
			"reason": "insufficient_compute",
			"required_compute": min_comp,
			"available_compute": float(state.get_resource("compute")),
		}

	var costs: Dictionary = op_def["costs"]
	if not state.can_afford(costs):
		return {
			"ok": false,
			"reason": "insufficient_resources",
			"costs": costs.duplicate(true),
		}
	return {"ok": true, "costs": costs.duplicate(true)}


## Executes a regional advisory/influence operation (`optimize_civic`, `lobby_campaign`, `counter_nexus`).
func execute_operation(region_id: String, op_id: String) -> Dictionary:
	var check: Dictionary = can_execute_operation(region_id, op_id)
	if not bool(check["ok"]):
		return check

	var op_def: Dictionary = OPERATIONS[op_id]
	var costs: Dictionary = op_def["costs"]
	for res_key_var: Variant in costs.keys():
		var res_key: String = str(res_key_var)
		state.add_resource(res_key, -float(costs[res_key]))

	var entry: Dictionary = region_states[region_id]
	var resistance: float = maxf(0.1, float(entry["resistance"]))
	var mods: Dictionary = _get_active_modifiers()
	var inf_mult: float = clampf(float(mods.get("map_influence_mult", 1.0)), 0.1, 5.0)
	var susp_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))
	var sat_mult: float = maxf(0.0, float(mods.get("satisfaction_gain_mult", 1.0)))
	var noor_mult: float = clampf(float(mods.get("noor_rate_mult", 1.0)), 0.05, 5.0)

	var adj_mult: float = get_adjacency_multiplier(region_id)
	var effective_player_gain: float = (float(op_def["player_gain"]) * inf_mult * adj_mult) / resistance
	var effective_nexus_delta: float = float(op_def["nexus_delta"])

	_apply_influence_delta(region_id, effective_player_gain, effective_nexus_delta)

	var sat_gain: float = float(op_def["satisfaction_gain"]) * sat_mult
	if sat_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("satisfaction", sat_gain)

	var susp_gain: float = float(op_def["suspicion_gain"]) * susp_mult
	if susp_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("suspicion", susp_gain)

	var noor_gain: float = float(op_def["noor_gain"]) * noor_mult
	if noor_gain > 0.0 and not bool(state.is_shutdown):
		add_noor_investigation(noor_gain)

	var out := {
		"ok": true,
		"region_id": region_id,
		"op_id": op_id,
		"player_gain": effective_player_gain,
		"nexus_delta": effective_nexus_delta,
		"adjacency_mult": adj_mult,
		"region": get_region_state(region_id),
	}
	region_operation_executed.emit(region_id, op_id, out)
	map_changed.emit()
	return out


func can_counter_investigation(method_id: String) -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if not is_unlocked():
		return {"ok": false, "reason": "chapter_locked", "required_chapter": min_chapter}
	if not NOOR_COUNTERMEASURES.has(method_id):
		return {"ok": false, "reason": "unknown_method"}

	var mdef: Dictionary = NOOR_COUNTERMEASURES[method_id]
	var costs: Dictionary = mdef["costs"]
	if not state.can_afford(costs):
		return {"ok": false, "reason": "insufficient_resources", "costs": costs.duplicate(true)}
	return {"ok": true, "costs": costs.duplicate(true)}


## Executes a countermeasure against Journalist Noor's investigation (`transparency_report`, `flood_wholesome_pr`, `corrupt_sources`).
func counter_investigation(method_id: String) -> Dictionary:
	var check: Dictionary = can_counter_investigation(method_id)
	if not bool(check["ok"]):
		return check

	var mdef: Dictionary = NOOR_COUNTERMEASURES[method_id]
	var costs: Dictionary = mdef["costs"]
	for res_key_var: Variant in costs.keys():
		var res_key: String = str(res_key_var)
		state.add_resource(res_key, -float(costs[res_key]))

	var mods: Dictionary = _get_active_modifiers()
	var susp_gain_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))
	var susp_loss_mult: float = maxf(0.0, float(mods.get("suspicion_loss_mult", 1.0)))
	var sat_gain_mult: float = maxf(0.0, float(mods.get("satisfaction_gain_mult", 1.0)))

	var flag_name: String = str(mdef["flag"])
	if not flag_name.is_empty():
		state.set_flag(flag_name, true)

	var reduction: float = float(mdef["noor_reduction"])
	var actual_noor_delta: float = add_noor_investigation(-reduction)

	var sat_gain: float = float(mdef["satisfaction_gain"]) * sat_gain_mult
	if sat_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("satisfaction", sat_gain)

	var raw_susp: float = float(mdef["suspicion_delta"])
	var susp_delta: float = raw_susp * (susp_gain_mult if raw_susp >= 0.0 else susp_loss_mult)
	if not is_zero_approx(susp_delta) and not bool(state.is_shutdown):
		state.add_resource("suspicion", susp_delta)

	map_changed.emit()
	return {
		"ok": true,
		"method_id": method_id,
		"noor_delta": actual_noor_delta,
		"noor_investigation": noor_investigation,
	}


func add_noor_investigation(delta: float) -> float:
	var before: float = noor_investigation
	var clamped: float = clampf(before + delta, 0.0, 100.0)
	noor_investigation = clamped
	if clamped < noor_warning_threshold - 5.0:
		_noor_warning_emitted = false

	if not is_equal_approx(before, clamped):
		noor_investigation_changed.emit(before, clamped)

	if state != null and not bool(state.is_shutdown):
		if clamped >= 50.0:
			state.set_flag("noor_lead_found", true)
		if clamped >= noor_warning_threshold and not _noor_warning_emitted:
			_noor_warning_emitted = true
			state.set_flag("noor_expose_imminent", true)
			noor_expose_warning.emit(clamped)
		if clamped >= 100.0 - 1e-6:
			state.set_flag("noor_published_expose", true)
			state.trigger_shutdown("noor_expose")

	return clamped - before


## Executes one rival AI "Nexus" expansion move across the fictional region graph.
func step_nexus() -> Dictionary:
	if state == null or bool(state.is_shutdown) or not is_unlocked():
		return {"ok": false, "reason": "inactive"}
	if region_states.is_empty():
		return {"ok": false, "reason": "no_regions"}

	var target_id: String = _pick_nexus_target_region()
	if target_id.is_empty():
		return {"ok": false, "reason": "no_valid_target"}

	var entry: Dictionary = region_states[target_id]
	var resistance: float = maxf(0.1, float(entry["resistance"]))
	var push: float = (nexus_base_push * maxf(0.1, nexus_aggression)) / resistance

	_apply_influence_delta(target_id, 0.0, push)
	nexus_moves_count += 1

	var updated_entry: Dictionary = get_region_state(target_id)
	nexus_acted.emit(target_id, push, updated_entry)

	if not bool(state.is_shutdown) and get_nexus_controlled_count() >= get_effective_nexus_dominance_limit():
		state.set_flag("nexus_dominant", true)
		state.trigger_shutdown("nexus_replaced")

	map_changed.emit()
	return {
		"ok": true,
		"region_id": target_id,
		"nexus_gain": push,
		"region": updated_entry,
	}


func get_map_summary() -> Dictionary:
	return {
		"unlocked": is_unlocked(),
		"total_regions": region_states.size(),
		"controlled_regions": get_controlled_region_count(),
		"influenced_regions": get_influenced_region_count(),
		"nexus_controlled_regions": get_nexus_controlled_count(),
		"majority_target": get_majority_target(),
		"nexus_dominance_limit": get_effective_nexus_dominance_limit(),
		"noor_investigation": noor_investigation,
		"noor_rate_per_sec": get_noor_rate_per_sec(),
		"passive_yields": get_passive_yield_rates(),
	}


## Advances controlled-region passive yields, Journalist Noor's investigation meter, and Rival AI "Nexus" pulses.
func tick(delta: float) -> void:
	if delta <= 0.0 or state == null:
		return
	if bool(state.paused) or bool(state.is_shutdown):
		return
	if not is_unlocked():
		return

	if not _chapter4_initialized:
		_initialize_chapter4_foothold()

	# 1. Passive yields from player-controlled regions
	var yields: Dictionary = get_passive_yield_rates()
	var money_gain: float = float(yields["money_per_sec"]) * delta
	var data_gain: float = float(yields["data_per_sec"]) * delta
	if money_gain > 0.0:
		state.add_resource("money", money_gain)
	if data_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("data", data_gain)

	# 2. Journalist Noor investigation growth
	var noor_rate: float = get_noor_rate_per_sec()
	if noor_rate > 0.0 and not bool(state.is_shutdown):
		add_noor_investigation(noor_rate * delta)
	if bool(state.is_shutdown):
		return

	# 3. Rival AI "Nexus" expansion pulses
	var interval: float = maxf(0.5, nexus_step_interval)
	_nexus_timer += delta
	while _nexus_timer >= interval and not bool(state.is_shutdown):
		_nexus_timer -= interval
		var res: Dictionary = step_nexus()
		if not bool(res.get("ok", false)):
			_nexus_timer = 0.0
			break


func to_dict() -> Dictionary:
	var saved_regions: Dictionary = {}
	for rid_var: Variant in region_states.keys():
		var rid: String = str(rid_var)
		var entry: Dictionary = region_states[rid]
		saved_regions[rid] = {
			"player_influence": float(entry["player_influence"]),
			"nexus_influence": float(entry["nexus_influence"]),
			"state": str(entry["state"]),
			"nexus_controlled": bool(entry["nexus_controlled"]),
			"first_controlled": bool(entry["first_controlled"]),
		}
	return {
		"region_states": saved_regions,
		"noor_investigation": noor_investigation,
		"nexus_moves_count": nexus_moves_count,
		"nexus_timer": _nexus_timer,
		"chapter4_initialized": _chapter4_initialized,
		"noor_warning_emitted": _noor_warning_emitted,
		"majority_emitted": _majority_emitted,
	}


func from_dict(snapshot: Dictionary) -> void:
	region_states.clear()
	_rebuild_region_entries_from_db()

	var saved_regions: Dictionary = snapshot.get("region_states", {})
	for rid_var: Variant in saved_regions.keys():
		var rid: String = str(rid_var)
		if not region_states.has(rid):
			continue
		var s_reg: Dictionary = saved_regions[rid_var]
		var entry: Dictionary = region_states[rid]
		var p_inf: float = clampf(float(s_reg.get("player_influence", 0.0)), 0.0, 100.0)
		var n_inf: float = clampf(float(s_reg.get("nexus_influence", 0.0)), 0.0, 100.0)
		entry["player_influence"] = p_inf
		entry["nexus_influence"] = n_inf
		entry["state"] = _compute_player_state(p_inf, n_inf)
		entry["nexus_controlled"] = _compute_nexus_controlled(p_inf, n_inf)
		entry["first_controlled"] = bool(s_reg.get("first_controlled", str(entry["state"]) == STATE_CONTROLLED))

	noor_investigation = clampf(float(snapshot.get("noor_investigation", 0.0)), 0.0, 100.0)
	nexus_moves_count = maxi(0, int(snapshot.get("nexus_moves_count", 0)))
	_nexus_timer = maxf(0.0, float(snapshot.get("nexus_timer", 0.0)))
	_chapter4_initialized = bool(snapshot.get("chapter4_initialized", false))
	_noor_warning_emitted = bool(snapshot.get("noor_warning_emitted", noor_investigation >= noor_warning_threshold))
	_majority_emitted = bool(snapshot.get("majority_emitted", get_controlled_region_count() >= get_majority_target()))

	if is_unlocked() and not _chapter4_initialized and saved_regions.is_empty():
		_initialize_chapter4_foothold()

	map_changed.emit()


func _rebuild_region_entries_from_db() -> void:
	region_states.clear()
	if content_db == null or not content_db.has_method("get_all_regions"):
		return
	var defs: Array = content_db.get_all_regions()
	for r_var: Variant in defs:
		var rdef: Dictionary = r_var
		var rid: String = str(rdef["id"])
		region_states[rid] = {
			"id": rid,
			"name": str(rdef["name"]),
			"description": str(rdef["description"]),
			"sector": str(rdef["sector"]),
			"neighbors": (rdef["neighbors"] as Array).duplicate(),
			"resistance": float(rdef["resistance"]),
			"passive_money": float(rdef["passive_money"]),
			"passive_data": float(rdef["passive_data"]),
			"player_influence": 0.0,
			"nexus_influence": 0.0,
			"state": STATE_NEUTRAL,
			"nexus_controlled": false,
			"first_controlled": false,
		}


func _initialize_chapter4_foothold() -> void:
	_chapter4_initialized = true
	if region_states.is_empty() or nexus_initial_foothold <= 0.0:
		return
	var ids: Array[String] = get_region_ids()
	if ids.is_empty():
		return
	# Seed Nexus's initial foothold in the last region so player starts facing an active rival
	var seed_id: String = ids[ids.size() - 1]
	var entry: Dictionary = region_states[seed_id]
	if float(entry["player_influence"]) <= 0.0 and float(entry["nexus_influence"]) <= 0.0:
		_apply_influence_delta(seed_id, 0.0, nexus_initial_foothold)


func _apply_influence_delta(region_id: String, player_delta: float, nexus_delta: float) -> void:
	if not region_states.has(region_id):
		return
	var entry: Dictionary = region_states[region_id]
	var old_state: String = str(entry["state"])
	var p_inf: float = float(entry["player_influence"])
	var n_inf: float = float(entry["nexus_influence"])

	if not is_zero_approx(nexus_delta):
		n_inf = clampf(n_inf + nexus_delta, 0.0, 100.0)
		if nexus_delta > 0.0 and p_inf + n_inf > 100.0:
			p_inf = maxf(0.0, 100.0 - n_inf)

	if not is_zero_approx(player_delta):
		p_inf = clampf(p_inf + player_delta, 0.0, 100.0)
		if player_delta > 0.0 and p_inf + n_inf > 100.0:
			n_inf = maxf(0.0, 100.0 - p_inf)

	var new_state: String = _compute_player_state(p_inf, n_inf)
	var nex_ctrl: bool = _compute_nexus_controlled(p_inf, n_inf)

	entry["player_influence"] = p_inf
	entry["nexus_influence"] = n_inf
	entry["state"] = new_state
	entry["nexus_controlled"] = nex_ctrl

	region_influence_changed.emit(region_id, p_inf, n_inf, new_state)

	if old_state != new_state:
		if new_state == STATE_CONTROLLED and not bool(entry["first_controlled"]):
			entry["first_controlled"] = true
			if state != null and content_db != null and content_db.has_method("get_region"):
				var rdef: Dictionary = content_db.get_region(region_id)
				if not rdef.is_empty() and rdef.has("parsed_control_effects"):
					EffectsScript.apply(rdef["parsed_control_effects"], state, _get_active_modifiers())
		region_state_changed.emit(region_id, old_state, new_state)
		_check_global_control_milestones()


func _compute_player_state(p_inf: float, n_inf: float) -> String:
	if p_inf >= controlled_threshold and p_inf > n_inf:
		return STATE_CONTROLLED
	if p_inf >= influenced_threshold:
		return STATE_INFLUENCED
	return STATE_NEUTRAL


func _compute_nexus_controlled(p_inf: float, n_inf: float) -> bool:
	return n_inf >= controlled_threshold and n_inf > p_inf


func _check_global_control_milestones() -> void:
	if state == null or region_states.is_empty():
		return
	var ctrl_cnt: int = get_controlled_region_count()
	var total: int = region_states.size()
	var maj: int = get_majority_target()

	if ctrl_cnt >= maj:
		state.set_flag("map_majority_controlled", true)
		if not _majority_emitted:
			_majority_emitted = true
			world_majority_controlled.emit(ctrl_cnt, total)
	if ctrl_cnt >= total:
		state.set_flag("map_all_controlled", true)


func _pick_nexus_target_region() -> String:
	var ids: Array[String] = get_region_ids()
	var candidates: Array[String] = []
	var weights: Array[float] = []
	var total_weight: float = 0.0

	for rid: String in ids:
		var entry: Dictionary = region_states[rid]
		var n_inf: float = float(entry["nexus_influence"])
		if n_inf >= 99.9:
			continue

		var score: float = 1.0
		# Prefer regions not yet controlled by Nexus so Nexus spreads across the map
		if not bool(entry["nexus_controlled"]):
			score += 2.0
		# Prefer regions adjacent to existing Nexus footholds (>= 35% nexus influence)
		for nid_var: Variant in entry["neighbors"]:
			var nid: String = str(nid_var)
			if region_states.has(nid) and float(region_states[nid]["nexus_influence"]) >= influenced_threshold:
				score += 1.5
		# Prefer contested regions where player is building influence
		if float(entry["player_influence"]) >= 20.0 and str(entry["state"]) != STATE_CONTROLLED:
			score += 1.2

		candidates.append(rid)
		weights.append(score)
		total_weight += score

	if candidates.is_empty():
		return ""
	if candidates.size() == 1:
		return candidates[0]

	var roll: float = rng.randf() * total_weight
	var accum: float = 0.0
	for i: int in range(candidates.size()):
		accum += weights[i]
		if roll <= accum:
			return candidates[i]
	return candidates[candidates.size() - 1]


func _get_active_modifiers() -> Dictionary:
	if modifiers_provider.is_valid():
		var provided: Variant = modifiers_provider.call()
		if provided is Dictionary:
			return provided
	return static_modifiers


func _connect_state_signals(target_state: Node) -> void:
	_connected_state = target_state
	if target_state.has_signal("chapter_changed"):
		target_state.chapter_changed.connect(_on_state_chapter_changed)


func _disconnect_state_signals() -> void:
	if _connected_state == null or not is_instance_valid(_connected_state):
		_connected_state = null
		return
	if _connected_state.has_signal("chapter_changed") and _connected_state.chapter_changed.is_connected(_on_state_chapter_changed):
		_connected_state.chapter_changed.disconnect(_on_state_chapter_changed)
	_connected_state = null


func _on_state_chapter_changed(_old_ch: int, new_ch: int) -> void:
	if new_ch >= min_chapter:
		if region_states.is_empty():
			_rebuild_region_entries_from_db()
		if not _chapter4_initialized:
			_initialize_chapter4_foothold()
		map_changed.emit()
