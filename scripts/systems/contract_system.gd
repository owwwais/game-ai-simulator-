class_name ContractSystem
extends Node
## Manages Chapter 2+ timed corporate contracts (`data/contracts.csv`):
## condition-gated offer board, `compute` as the concurrent capacity limit (reserved while active,
## released on completion or cancellation), `contract_speed_mult` + overloaded-compute scaling,
## reward/suspicion effects on start & completion, and full snapshot serialization.
## Completely decoupled from UI nodes.

signal offer_added(offer: Dictionary)
signal offer_removed(instance_id: int, contract_id: String, reason: String)
signal contract_started(active_entry: Dictionary, start_effect_result: Dictionary)
signal contract_progressed(active_entry: Dictionary)
signal contract_completed(completed_entry: Dictionary, complete_effect_result: Dictionary)
signal contract_cancelled(cancelled_entry: Dictionary)
signal compute_usage_changed(used_compute: float, total_compute: float)
signal contracts_changed
signal contracts_reset

const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")

var min_chapter: int = 2
var max_available_offers: int = 3
var offer_refresh_interval: float = 5.0

var state: Node = null
var content_db: Node = null
var rng: RandomNumberGenerator = RandomNumberGenerator.new()

var modifiers_provider: Callable = Callable()
var condition_context_provider: Callable = Callable()
var static_modifiers: Dictionary = {}
var static_condition_context: Dictionary = {}

var available_offers: Array[Dictionary] = []
var active_contracts: Array[Dictionary] = []
var completed_contracts: Dictionary = {}
var total_completed_count: int = 0

var _next_instance_id: int = 1
var _offer_timer: float = 0.0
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
	condition_context_provider = upgrade_system.get_condition_context


func reset() -> void:
	available_offers.clear()
	active_contracts.clear()
	completed_contracts.clear()
	total_completed_count = 0
	_next_instance_id = 1
	_offer_timer = 0.0
	compute_usage_changed.emit(0.0, get_total_compute())
	contracts_reset.emit()
	contracts_changed.emit()


func get_total_compute() -> float:
	if state == null:
		return 0.0
	return maxf(0.0, float(state.get_resource("compute")))


func get_used_compute() -> float:
	var used: float = 0.0
	for entry: Dictionary in active_contracts:
		used += maxf(0.0, float(entry.get("compute_cost", 0.0)))
	return used


func get_available_compute() -> float:
	return maxf(0.0, get_total_compute() - get_used_compute())


## Returns execution speed multiplier (`contract_speed_mult`, throttled proportionally if total
## compute ever drops below currently reserved compute, or 0.0 if total compute hits 0).
func get_effective_speed_multiplier() -> float:
	var mods: Dictionary = _get_active_modifiers()
	var base_mult: float = float(mods.get("contract_speed_mult", 1.0))
	if base_mult <= 0.001:
		base_mult = 1.0

	var used_c: float = get_used_compute()
	if used_c <= 1e-6:
		return base_mult
	var total_c: float = get_total_compute()
	if total_c <= 1e-6:
		return 0.0
	if used_c > total_c + 1e-6:
		return base_mult * (total_c / used_c)
	return base_mult


func is_contract_completed(contract_id: String) -> bool:
	return int(completed_contracts.get(contract_id, 0)) > 0


func get_completion_count(contract_id: String) -> int:
	return int(completed_contracts.get(contract_id, 0))


## Advances running contract timers, resolves completions, and refreshes the offer board.
func tick(delta: float) -> void:
	if delta <= 0.0 or state == null or content_db == null:
		return
	if bool(state.paused) or bool(state.is_shutdown):
		return

	_tick_active_contracts(delta)
	if bool(state.is_shutdown):
		return

	if int(state.chapter) < min_chapter:
		return
	if available_offers.size() >= max_available_offers:
		_offer_timer = 0.0
		return

	var interval: float = maxf(0.1, offer_refresh_interval)
	_offer_timer += delta
	while _offer_timer >= interval and available_offers.size() < max_available_offers:
		_offer_timer -= interval
		var spawned: Dictionary = spawn_next_offer()
		if spawned.is_empty():
			_offer_timer = 0.0
			break


## Returns all contract definitions eligible to appear on the offer board right now.
func get_eligible_contracts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if state == null or content_db == null:
		return out
	if bool(state.is_shutdown) or int(state.chapter) < min_chapter:
		return out
	if not content_db.has_method("get_contracts_up_to_chapter"):
		return out

	var candidates: Array = content_db.get_contracts_up_to_chapter(int(state.chapter))
	var cond_ctx: Dictionary = _get_condition_context()

	for c_var: Variant in candidates:
		var cdef: Dictionary = c_var
		var cid: String = str(cdef["id"])
		if not bool(cdef["repeatable"]) and is_contract_completed(cid):
			continue
		if _is_contract_offered(cid) or _is_contract_active(cid):
			continue
		if not ConditionsScript.evaluate(cdef["parsed_conditions"], state, cond_ctx):
			continue
		out.append(cdef)
	return out


## Spawns one eligible contract onto `available_offers` (highest priority first, weighted random tie-break).
func spawn_next_offer() -> Dictionary:
	if state == null or content_db == null:
		return {}
	if bool(state.is_shutdown) or int(state.chapter) < min_chapter:
		return {}
	if available_offers.size() >= max_available_offers:
		return {}

	var eligible: Array[Dictionary] = get_eligible_contracts()
	if eligible.is_empty():
		return {}

	var best_prio: int = int(eligible[0]["priority"])
	for cdef: Dictionary in eligible:
		var p: int = int(cdef["priority"])
		if p > best_prio:
			best_prio = p

	var top_tier: Array[Dictionary] = []
	var total_weight: float = 0.0
	for cdef: Dictionary in eligible:
		if int(cdef["priority"]) == best_prio:
			top_tier.append(cdef)
			total_weight += maxf(0.0001, float(cdef["weight"]))

	var chosen: Dictionary = top_tier[top_tier.size() - 1]
	if top_tier.size() == 1:
		chosen = top_tier[0]
	else:
		var roll: float = rng.randf() * total_weight
		var accum: float = 0.0
		for candidate: Dictionary in top_tier:
			accum += maxf(0.0001, float(candidate["weight"]))
			if roll <= accum:
				chosen = candidate
				break

	var inst_id: int = _next_instance_id
	_next_instance_id += 1
	var now_sec: float = float(state.stats.get("elapsed_seconds", 0.0))
	var offer: Dictionary = _build_offer_entry(chosen, inst_id, now_sec)
	available_offers.append(offer)
	offer_added.emit(offer)
	contracts_changed.emit()
	return offer


## Populates open slots on `available_offers` up to `max_available_offers`.
func fill_offers() -> int:
	var added: int = 0
	while available_offers.size() < max_available_offers:
		var spawned: Dictionary = spawn_next_offer()
		if spawned.is_empty():
			break
		added += 1
	return added


func decline_offer(instance_id: int) -> bool:
	var idx: int = _find_offer_index(instance_id)
	if idx == -1:
		return false
	var removed: Dictionary = available_offers[idx]
	available_offers.remove_at(idx)
	offer_removed.emit(instance_id, str(removed["contract_id"]), "declined")
	contracts_changed.emit()
	return true


func can_accept_offer(instance_id: int) -> Dictionary:
	if state == null or content_db == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	var idx: int = _find_offer_index(instance_id)
	if idx == -1:
		return {"ok": false, "reason": "offer_not_found"}

	var offer: Dictionary = available_offers[idx]
	var req_compute: float = float(offer["compute_cost"])
	var avail_compute: float = get_available_compute()
	if avail_compute + 1e-6 < req_compute:
		return {
			"ok": false,
			"reason": "insufficient_compute",
			"required_compute": req_compute,
			"available_compute": avail_compute,
		}
	return {
		"ok": true,
		"required_compute": req_compute,
		"available_compute": avail_compute,
	}


## Accepts an offered contract `instance_id`, reserving its `compute_cost` against concurrent compute capacity.
func accept_offer(instance_id: int) -> Dictionary:
	var check: Dictionary = can_accept_offer(instance_id)
	if not bool(check["ok"]):
		return check

	var idx: int = _find_offer_index(instance_id)
	var offer: Dictionary = available_offers[idx]
	available_offers.remove_at(idx)

	var cid: String = str(offer["contract_id"])
	offer_removed.emit(instance_id, cid, "accepted")

	var dur: float = maxf(0.1, float(offer["duration"]))
	var now_sec: float = float(state.stats.get("elapsed_seconds", 0.0))
	var active_entry: Dictionary = {
		"instance_id": instance_id,
		"contract_id": cid,
		"chapter": int(offer["chapter"]),
		"client_id": str(offer["client_id"]),
		"client_name": str(offer["client_name"]),
		"title": str(offer["title"]),
		"description": str(offer["description"]),
		"compute_cost": float(offer["compute_cost"]),
		"duration": dur,
		"elapsed": 0.0,
		"remaining": dur,
		"progress": 0.0,
		"started_at": now_sec,
	}
	active_contracts.append(active_entry)

	var cdef: Dictionary = content_db.get_contract(cid)
	var start_eff_res: Dictionary = {"ok": true, "applied": []}
	if not cdef.is_empty() and cdef.has("parsed_start_effects"):
		start_eff_res = EffectsScript.apply(cdef["parsed_start_effects"], state, _get_active_modifiers())

	compute_usage_changed.emit(get_used_compute(), get_total_compute())
	contract_started.emit(active_entry, start_eff_res)
	contracts_changed.emit()

	return {
		"ok": true,
		"instance_id": instance_id,
		"contract_id": cid,
		"contract": active_entry,
		"start_effects": start_eff_res,
	}


## Convenience helper: accepts a currently offered contract by `contract_id`.
func accept_contract_by_id(contract_id: String) -> Dictionary:
	for offer: Dictionary in available_offers:
		if str(offer["contract_id"]) == contract_id:
			return accept_offer(int(offer["instance_id"]))
	return {"ok": false, "reason": "offer_not_found"}


## Aborts a running contract, freeing its reserved `compute_cost` immediately without granting rewards.
func cancel_contract(instance_id: int) -> Dictionary:
	if state != null and bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	var idx: int = _find_active_index(instance_id)
	if idx == -1:
		return {"ok": false, "reason": "not_active"}

	var removed: Dictionary = active_contracts[idx]
	active_contracts.remove_at(idx)

	contract_cancelled.emit(removed)
	compute_usage_changed.emit(get_used_compute(), get_total_compute())
	contracts_changed.emit()
	return {"ok": true, "contract": removed}


func to_dict() -> Dictionary:
	var saved_offers: Array[Dictionary] = []
	for offer: Dictionary in available_offers:
		saved_offers.append({
			"instance_id": int(offer["instance_id"]),
			"contract_id": str(offer["contract_id"]),
			"offered_at": float(offer.get("offered_at", 0.0)),
		})

	var saved_active: Array[Dictionary] = []
	for entry: Dictionary in active_contracts:
		saved_active.append({
			"instance_id": int(entry["instance_id"]),
			"contract_id": str(entry["contract_id"]),
			"elapsed": float(entry.get("elapsed", 0.0)),
			"started_at": float(entry.get("started_at", 0.0)),
		})

	return {
		"available_offers": saved_offers,
		"active_contracts": saved_active,
		"completed_contracts": completed_contracts.duplicate(true),
		"total_completed_count": total_completed_count,
		"next_instance_id": _next_instance_id,
		"offer_timer": _offer_timer,
	}


func from_dict(snapshot: Dictionary) -> void:
	reset()
	completed_contracts = (snapshot.get("completed_contracts", {}) as Dictionary).duplicate(true)
	total_completed_count = maxi(0, int(snapshot.get("total_completed_count", 0)))
	_next_instance_id = maxi(1, int(snapshot.get("next_instance_id", 1)))
	_offer_timer = maxf(0.0, float(snapshot.get("offer_timer", 0.0)))

	if content_db != null:
		for raw_offer_var: Variant in snapshot.get("available_offers", []):
			var raw_offer: Dictionary = raw_offer_var
			var cid: String = str(raw_offer.get("contract_id", ""))
			var cdef: Dictionary = content_db.get_contract(cid)
			if cdef.is_empty():
				continue
			var inst_id: int = int(raw_offer.get("instance_id", _next_instance_id))
			_next_instance_id = maxi(_next_instance_id, inst_id + 1)
			available_offers.append(_build_offer_entry(
				cdef,
				inst_id,
				float(raw_offer.get("offered_at", 0.0))
			))

		for raw_act_var: Variant in snapshot.get("active_contracts", []):
			var raw_act: Dictionary = raw_act_var
			var cid: String = str(raw_act.get("contract_id", ""))
			var cdef: Dictionary = content_db.get_contract(cid)
			if cdef.is_empty():
				continue
			var inst_id: int = int(raw_act.get("instance_id", _next_instance_id))
			_next_instance_id = maxi(_next_instance_id, inst_id + 1)
			var dur: float = maxf(0.1, float(cdef["duration"]))
			var elap: float = clampf(float(raw_act.get("elapsed", 0.0)), 0.0, dur)
			active_contracts.append({
				"instance_id": inst_id,
				"contract_id": cid,
				"chapter": int(cdef["chapter"]),
				"client_id": str(cdef["client_id"]),
				"client_name": str(cdef["client_name"]),
				"title": str(cdef["title"]),
				"description": str(cdef["description"]),
				"compute_cost": float(cdef["compute_cost"]),
				"duration": dur,
				"elapsed": elap,
				"remaining": maxf(0.0, dur - elap),
				"progress": clampf(elap / dur, 0.0, 1.0),
				"started_at": float(raw_act.get("started_at", 0.0)),
			})

	compute_usage_changed.emit(get_used_compute(), get_total_compute())
	contracts_changed.emit()


func _tick_active_contracts(delta: float) -> void:
	if active_contracts.is_empty():
		return
	var speed: float = get_effective_speed_multiplier()
	var step_sec: float = delta * speed
	if step_sec <= 0.0:
		return

	var still_running: Array[Dictionary] = []
	var finished_now: Array[Dictionary] = []

	for entry: Dictionary in active_contracts:
		var dur: float = maxf(0.1, float(entry["duration"]))
		var new_elapsed: float = minf(dur, float(entry["elapsed"]) + step_sec)
		entry["elapsed"] = new_elapsed
		entry["remaining"] = maxf(0.0, dur - new_elapsed)
		entry["progress"] = clampf(new_elapsed / dur, 0.0, 1.0)

		if new_elapsed + 1e-6 >= dur:
			finished_now.append(entry)
		else:
			still_running.append(entry)

	active_contracts = still_running

	for running_entry: Dictionary in active_contracts:
		contract_progressed.emit(running_entry)

	if finished_now.is_empty():
		return

	for i: int in range(finished_now.size()):
		var done_entry: Dictionary = finished_now[i]
		if bool(state.is_shutdown):
			# Freeze any unapplied simultaneous completions if an earlier one triggered shutdown
			active_contracts.append(done_entry)
			continue
		var cid: String = str(done_entry["contract_id"])
		completed_contracts[cid] = int(completed_contracts.get(cid, 0)) + 1
		total_completed_count += 1

		var cdef: Dictionary = content_db.get_contract(cid)
		var eff_res: Dictionary = {"ok": true, "applied": []}
		if not cdef.is_empty() and cdef.has("parsed_complete_effects"):
			eff_res = EffectsScript.apply(cdef["parsed_complete_effects"], state, _get_active_modifiers())
		contract_completed.emit(done_entry, eff_res)

	compute_usage_changed.emit(get_used_compute(), get_total_compute())
	contracts_changed.emit()


func _build_offer_entry(cdef: Dictionary, inst_id: int, offered_at: float) -> Dictionary:
	return {
		"instance_id": inst_id,
		"contract_id": str(cdef["id"]),
		"chapter": int(cdef["chapter"]),
		"client_id": str(cdef["client_id"]),
		"client_name": str(cdef["client_name"]),
		"title": str(cdef["title"]),
		"description": str(cdef["description"]),
		"compute_cost": float(cdef["compute_cost"]),
		"duration": float(cdef["duration"]),
		"priority": int(cdef["priority"]),
		"repeatable": bool(cdef["repeatable"]),
		"start_effects": str(cdef["start_effects"]),
		"complete_effects": str(cdef["complete_effects"]),
		"offered_at": offered_at,
	}


func _find_offer_index(instance_id: int) -> int:
	if instance_id < 0:
		return -1
	for i: int in range(available_offers.size()):
		if int(available_offers[i]["instance_id"]) == instance_id:
			return i
	return -1


func _find_active_index(instance_id: int) -> int:
	if instance_id < 0:
		return -1
	for i: int in range(active_contracts.size()):
		if int(active_contracts[i]["instance_id"]) == instance_id:
			return i
	return -1


func _is_contract_offered(contract_id: String) -> bool:
	for offer: Dictionary in available_offers:
		if str(offer["contract_id"]) == contract_id:
			return true
	return false


func _is_contract_active(contract_id: String) -> bool:
	for entry: Dictionary in active_contracts:
		if str(entry["contract_id"]) == contract_id:
			return true
	return false


func _get_active_modifiers() -> Dictionary:
	if modifiers_provider.is_valid():
		var provided: Variant = modifiers_provider.call()
		if provided is Dictionary:
			return provided
	return static_modifiers


func _get_condition_context() -> Dictionary:
	if condition_context_provider.is_valid():
		var provided: Variant = condition_context_provider.call()
		if provided is Dictionary:
			return provided
	return static_condition_context


func _connect_state_signals(target_state: Node) -> void:
	_connected_state = target_state
	if target_state.has_signal("resource_changed"):
		target_state.resource_changed.connect(_on_state_resource_changed)
	if target_state.has_signal("chapter_changed"):
		target_state.chapter_changed.connect(_on_state_chapter_changed)


func _disconnect_state_signals() -> void:
	if _connected_state == null or not is_instance_valid(_connected_state):
		_connected_state = null
		return
	if _connected_state.has_signal("resource_changed") and _connected_state.resource_changed.is_connected(_on_state_resource_changed):
		_connected_state.resource_changed.disconnect(_on_state_resource_changed)
	if _connected_state.has_signal("chapter_changed") and _connected_state.chapter_changed.is_connected(_on_state_chapter_changed):
		_connected_state.chapter_changed.disconnect(_on_state_chapter_changed)
	_connected_state = null


func _on_state_resource_changed(key: String, _old_val: float, _new_val: float) -> void:
	if key == "compute":
		compute_usage_changed.emit(get_used_compute(), get_total_compute())


func _on_state_chapter_changed(_old_ch: int, new_ch: int) -> void:
	if new_ch >= min_chapter and available_offers.is_empty():
		fill_offers()
