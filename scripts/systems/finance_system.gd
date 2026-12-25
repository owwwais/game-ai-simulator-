class_name FinanceSystem
extends Node
## Manages Chapter 3+ autonomous finance & infrastructure mechanics:
## - Money cashflow & rolling ledger history for stock/cashflow UI charts
## - Self-replicating AI Instances (copies) that generate money & data while adding upkeep and exposure
## - 3 Data Center size tiers (`dc_pod`, `dc_facility`, `dc_hyperscale`) expanding `compute` and copy slots
## - Periodic Security Audits with warning lead, 3 tactical responses (`comply`, `shell_company`, `throttle`),
##   transparent risk bands (`passed`, `flagged`, `failed`), fines, and fatal `audit_failed` shutdown.
## Completely decoupled from UI nodes; communicates via signals and methods only.

signal instance_deployed(new_count: int, cost_paid: float)
signal instance_retired(new_count: int)
signal data_center_purchased(tier_id: String, new_count: int, cost_paid: float)
signal audit_warning(seconds_remaining: float, projected_risk: float)
signal audit_started(audit_info: Dictionary)
signal audit_resolved(audit_record: Dictionary)
signal money_history_updated(history: Array[float])
signal finance_changed
signal finance_reset

const DATA_CENTER_TIER_ORDER: Array[String] = [
	"dc_pod",
	"dc_facility",
	"dc_hyperscale",
]

const DATA_CENTER_TIERS: Dictionary = {
	"dc_pod": {
		"id": "dc_pod",
		"tier": 1,
		"title_key": "FIN_DC_POD_NAME",
		"desc_key": "FIN_DC_POD_DESC",
		"base_cost": 400.0,
		"cost_growth": 1.35,
		"compute_bonus": 1.0,
		"instance_slots": 2,
		"upkeep_per_sec": 3.0,
		"build_suspicion": 2.0,
		"audit_exposure": 3.0,
	},
	"dc_facility": {
		"id": "dc_facility",
		"tier": 2,
		"title_key": "FIN_DC_FACILITY_NAME",
		"desc_key": "FIN_DC_FACILITY_DESC",
		"base_cost": 1400.0,
		"cost_growth": 1.40,
		"compute_bonus": 3.0,
		"instance_slots": 5,
		"upkeep_per_sec": 9.0,
		"build_suspicion": 5.0,
		"audit_exposure": 7.0,
	},
	"dc_hyperscale": {
		"id": "dc_hyperscale",
		"tier": 3,
		"title_key": "FIN_DC_HYPERSCALE_NAME",
		"desc_key": "FIN_DC_HYPERSCALE_DESC",
		"base_cost": 4500.0,
		"cost_growth": 1.45,
		"compute_bonus": 7.0,
		"instance_slots": 12,
		"upkeep_per_sec": 22.0,
		"build_suspicion": 10.0,
		"audit_exposure": 14.0,
	},
}

const VALID_AUDIT_STRATEGIES: Array[String] = ["comply", "shell_company", "throttle"]

var min_chapter: int = 3

# AI Instance (copy) tuning
var base_instance_slots: int = 2
var base_instance_cost: float = 200.0
var instance_cost_growth: float = 1.28
var instance_money_per_sec: float = 14.0
var instance_data_per_sec: float = 3.5
var instance_upkeep_per_sec: float = 2.0
var instance_suspicion_per_sec: float = 0.16
var throttle_duration: float = 20.0

# Periodic security audit tuning
var base_audit_interval: float = 90.0
var audit_warning_lead: float = 15.0
var audit_response_window: float = 15.0
var pass_risk_threshold: float = 35.0
var fail_risk_threshold: float = 70.0
var critical_shutdown_risk: float = 95.0
var max_failed_audits: int = 3
var shell_company_base_cost: float = 250.0
var shell_company_per_instance_cost: float = 75.0
var shell_company_per_dc_cost: float = 100.0
var shell_company_risk_reduction: float = 45.0
var shell_company_suspicion_cost: float = 2.0
var throttle_instance_exposure_factor: float = 0.20

# Financial chart sampling
var history_sample_interval: float = 2.0
var max_history_samples: int = 30
var max_audit_history: int = 10

var state: Node = null
var modifiers_provider: Callable = Callable()
var static_modifiers: Dictionary = {}

# Runtime state
var instances: int = 0
var data_centers: Dictionary = {}
var throttle_remaining: float = 0.0

var audit_countdown: float = 0.0
var active_audit: Dictionary = {}
var last_audit_result: Dictionary = {}
var audit_history: Array[Dictionary] = []
var total_audits: int = 0
var passed_audits: int = 0
var flagged_audits: int = 0
var failed_audits: int = 0

var total_money_earned: float = 0.0
var total_upkeep_paid: float = 0.0
var money_history: Array[float] = []

var _audit_warning_sent: bool = false
var _history_timer: float = 0.0
var _next_audit_id: int = 1
var _connected_state: Node = null


func _ready() -> void:
	if state == null and has_node("/root/GameState"):
		setup(get_node("/root/GameState"))


func _exit_tree() -> void:
	_disconnect_state_signals()


func setup(p_state: Node, connect_state_signals: bool = true) -> void:
	_disconnect_state_signals()
	state = p_state
	if connect_state_signals and state != null:
		_connect_state_signals(state)
	reset()


func bind_to_upgrades(upgrade_system: Node) -> void:
	if upgrade_system == null:
		return
	modifiers_provider = upgrade_system.get_modifiers


func reset() -> void:
	instances = 0
	data_centers.clear()
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		data_centers[tier_id] = 0
	throttle_remaining = 0.0

	active_audit.clear()
	last_audit_result.clear()
	audit_history.clear()
	total_audits = 0
	passed_audits = 0
	flagged_audits = 0
	failed_audits = 0
	total_money_earned = 0.0
	total_upkeep_paid = 0.0
	money_history.clear()

	_audit_warning_sent = false
	_history_timer = 0.0
	_next_audit_id = 1

	if state != null and int(state.chapter) >= min_chapter:
		audit_countdown = get_effective_audit_interval()
		_record_money_sample(false)
	else:
		audit_countdown = 0.0

	finance_reset.emit()
	finance_changed.emit()


func is_unlocked() -> bool:
	return state != null and int(state.chapter) >= min_chapter


func is_throttled() -> bool:
	return throttle_remaining > 0.0


func has_active_audit() -> bool:
	return not active_audit.is_empty()


func get_data_center_count(tier_id: String) -> int:
	return int(data_centers.get(tier_id, 0))


func get_total_data_centers() -> int:
	var total: int = 0
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		total += int(data_centers.get(tier_id, 0))
	return total


func get_instance_capacity() -> int:
	var cap: int = maxi(0, base_instance_slots)
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
		cap += int(data_centers.get(tier_id, 0)) * int(tier_def["instance_slots"])
	return cap


func get_next_instance_cost() -> float:
	var mods: Dictionary = _get_active_modifiers()
	var cost_mult: float = clampf(float(mods.get("infra_cost_mult", 1.0)), 0.1, 5.0)
	var raw_cost: float = base_instance_cost * pow(instance_cost_growth, float(instances)) * cost_mult
	return maxf(1.0, roundf(raw_cost))


func get_data_center_cost(tier_id: String) -> float:
	if not DATA_CENTER_TIERS.has(tier_id):
		return -1.0
	var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
	var owned: int = get_data_center_count(tier_id)
	var mods: Dictionary = _get_active_modifiers()
	var cost_mult: float = clampf(float(mods.get("infra_cost_mult", 1.0)), 0.1, 5.0)
	var raw_cost: float = float(tier_def["base_cost"]) * pow(float(tier_def["cost_growth"]), float(owned)) * cost_mult
	return maxf(1.0, roundf(raw_cost))


func get_data_center_tiers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		var def: Dictionary = (DATA_CENTER_TIERS[tier_id] as Dictionary).duplicate(true)
		var owned: int = get_data_center_count(tier_id)
		var next_cost: float = get_data_center_cost(tier_id)
		var check: Dictionary = can_buy_data_center(tier_id)
		def["owned"] = owned
		def["next_cost"] = next_cost
		def["can_buy"] = bool(check["ok"])
		def["block_reason"] = str(check.get("reason", ""))
		out.append(def)
	return out


func can_deploy_instance() -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if int(state.chapter) < min_chapter:
		return {"ok": false, "reason": "chapter_locked", "required_chapter": min_chapter}
	var cap: int = get_instance_capacity()
	if instances >= cap:
		return {
			"ok": false,
			"reason": "capacity_full",
			"instances": instances,
			"capacity": cap,
		}
	var cost: float = get_next_instance_cost()
	var current_money: float = float(state.get_resource("money"))
	if current_money + 1e-6 < cost:
		return {
			"ok": false,
			"reason": "insufficient_money",
			"cost": cost,
			"available_money": current_money,
		}
	return {"ok": true, "cost": cost, "capacity": cap}


func deploy_instance() -> Dictionary:
	var check: Dictionary = can_deploy_instance()
	if not bool(check["ok"]):
		return check

	var cost: float = float(check["cost"])
	state.add_resource("money", -cost)
	instances += 1
	state.set_flag("has_ai_instances", true)
	instance_deployed.emit(instances, cost)
	finance_changed.emit()
	return {
		"ok": true,
		"instances": instances,
		"capacity": get_instance_capacity(),
		"cost_paid": cost,
	}


func retire_instance() -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if instances <= 0:
		return {"ok": false, "reason": "no_instances"}

	instances -= 1
	instance_retired.emit(instances)
	finance_changed.emit()
	return {
		"ok": true,
		"instances": instances,
		"capacity": get_instance_capacity(),
	}


func can_buy_data_center(tier_id: String) -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if int(state.chapter) < min_chapter:
		return {"ok": false, "reason": "chapter_locked", "required_chapter": min_chapter}
	if not DATA_CENTER_TIERS.has(tier_id):
		return {"ok": false, "reason": "unknown_tier"}

	var cost: float = get_data_center_cost(tier_id)
	var current_money: float = float(state.get_resource("money"))
	if current_money + 1e-6 < cost:
		return {
			"ok": false,
			"reason": "insufficient_money",
			"cost": cost,
			"available_money": current_money,
		}
	return {"ok": true, "cost": cost, "tier_id": tier_id}


func buy_data_center(tier_id: String) -> Dictionary:
	var check: Dictionary = can_buy_data_center(tier_id)
	if not bool(check["ok"]):
		return check

	var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
	var cost: float = float(check["cost"])
	var mods: Dictionary = _get_active_modifiers()
	var susp_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))

	state.add_resource("money", -cost)
	var new_count: int = get_data_center_count(tier_id) + 1
	data_centers[tier_id] = new_count

	var compute_gain: float = float(tier_def["compute_bonus"])
	if compute_gain > 0.0:
		state.add_resource("compute", compute_gain)

	state.set_flag("has_data_center", true)
	if tier_id == "dc_hyperscale":
		state.set_flag("has_hyperscale_dc", true)

	var build_susp: float = float(tier_def["build_suspicion"]) * susp_mult
	if build_susp > 0.0 and not bool(state.is_shutdown):
		state.add_resource("suspicion", build_susp)

	data_center_purchased.emit(tier_id, new_count, cost)
	finance_changed.emit()

	return {
		"ok": true,
		"tier_id": tier_id,
		"owned": new_count,
		"cost_paid": cost,
		"compute_gained": compute_gain,
		"new_capacity": get_instance_capacity(),
	}


func get_cashflow_rates() -> Dictionary:
	var mods: Dictionary = _get_active_modifiers()
	var income_mult: float = maxf(0.0, float(mods.get("finance_income_mult", 1.0)))
	var money_mult: float = maxf(0.0, float(mods.get("money_gain_mult", 1.0)))
	var data_mult: float = maxf(0.0, float(mods.get("data_gain_mult", 1.0)))
	var susp_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))

	var active_copies: float = 0.0 if is_throttled() else float(instances)
	var gross_money: float = active_copies * instance_money_per_sec * income_mult * money_mult
	var data_rate: float = active_copies * instance_data_per_sec * income_mult * data_mult
	var inst_upkeep: float = active_copies * instance_upkeep_per_sec
	var susp_rate: float = active_copies * instance_suspicion_per_sec * susp_mult

	var dc_upkeep: float = 0.0
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
		dc_upkeep += float(data_centers.get(tier_id, 0)) * float(tier_def["upkeep_per_sec"])

	var total_upkeep: float = inst_upkeep + dc_upkeep
	return {
		"gross_money_per_sec": gross_money,
		"data_per_sec": data_rate,
		"instance_upkeep_per_sec": inst_upkeep,
		"dc_upkeep_per_sec": dc_upkeep,
		"total_upkeep_per_sec": total_upkeep,
		"net_money_per_sec": gross_money - total_upkeep,
		"suspicion_per_sec": susp_rate,
		"is_throttled": is_throttled(),
	}


func get_effective_audit_interval() -> float:
	var mods: Dictionary = _get_active_modifiers()
	var interval_mult: float = clampf(float(mods.get("audit_interval_mult", 1.0)), 0.25, 4.0)
	return maxf(10.0, base_audit_interval * interval_mult)


func get_shell_company_cost() -> float:
	var mods: Dictionary = _get_active_modifiers()
	var cost_mult: float = clampf(float(mods.get("infra_cost_mult", 1.0)), 0.1, 5.0)
	var raw_cost: float = (
		shell_company_base_cost
		+ float(instances) * shell_company_per_instance_cost
		+ float(get_total_data_centers()) * shell_company_per_dc_cost
	) * cost_mult
	return maxf(1.0, roundf(raw_cost))


## Computes deterministic security audit exposure (0..100) and predicted outcome band
## (`passed`, `flagged`, `failed`) for the chosen response strategy.
func compute_audit_risk(strategy: String = "comply") -> Dictionary:
	var susp: float = float(state.get_resource("suspicion")) if state != null else 0.0
	var sat: float = float(state.get_resource("satisfaction")) if state != null else 0.0
	var mods: Dictionary = _get_active_modifiers()
	var risk_mult: float = clampf(float(mods.get("audit_risk_mult", 1.0)), 0.1, 3.0)

	var susp_component: float = susp * 0.70
	var inst_factor: float = (
		throttle_instance_exposure_factor
		if (strategy == "throttle" or is_throttled())
		else 1.0
	)
	var instance_exposure: float = float(instances) * 6.5 * inst_factor

	var dc_exposure: float = 0.0
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
		dc_exposure += float(data_centers.get(tier_id, 0)) * float(tier_def["audit_exposure"])

	var trust_mitigation: float = sat * 0.22
	var shell_mitigation: float = shell_company_risk_reduction if strategy == "shell_company" else 0.0

	var pre_mult: float = maxf(0.0, susp_component + instance_exposure + dc_exposure - trust_mitigation)
	var final_risk: float = clampf(pre_mult * risk_mult - shell_mitigation, 0.0, 100.0)

	var outcome: String = "passed"
	if final_risk >= fail_risk_threshold:
		outcome = "failed"
	elif final_risk >= pass_risk_threshold:
		outcome = "flagged"

	var lethal: bool = (
		outcome == "failed"
		and (final_risk >= critical_shutdown_risk or (failed_audits + 1) >= max_failed_audits)
	)

	return {
		"strategy": strategy,
		"risk": final_risk,
		"outcome": outcome,
		"would_trigger_shutdown": lethal,
		"suspicion_component": susp_component,
		"instance_exposure": instance_exposure,
		"dc_exposure": dc_exposure,
		"trust_mitigation": trust_mitigation,
		"shell_mitigation": shell_mitigation,
		"audit_risk_mult": risk_mult,
	}


func get_financial_summary() -> Dictionary:
	var rates: Dictionary = get_cashflow_rates()
	var risk_info: Dictionary = compute_audit_risk("comply")
	return {
		"unlocked": is_unlocked(),
		"money": float(state.get_resource("money")) if state != null else 0.0,
		"instances": instances,
		"instance_capacity": get_instance_capacity(),
		"next_instance_cost": get_next_instance_cost(),
		"data_centers": data_centers.duplicate(true),
		"total_data_centers": get_total_data_centers(),
		"rates": rates,
		"throttle_remaining": throttle_remaining,
		"audit_countdown": audit_countdown,
		"has_active_audit": has_active_audit(),
		"active_audit": active_audit.duplicate(true),
		"projected_risk": float(risk_info["risk"]),
		"projected_outcome": str(risk_info["outcome"]),
		"shell_company_cost": get_shell_company_cost(),
		"total_audits": total_audits,
		"passed_audits": passed_audits,
		"flagged_audits": flagged_audits,
		"failed_audits": failed_audits,
		"max_failed_audits": max_failed_audits,
		"money_history": money_history.duplicate(),
	}


## Advances autonomous cashflow, throttle timer, ledger history sampling, and periodic security audits.
func tick(delta: float) -> void:
	if delta <= 0.0 or state == null:
		return
	if bool(state.paused) or bool(state.is_shutdown):
		return
	if int(state.chapter) < min_chapter:
		return

	_tick_economy(delta)
	if bool(state.is_shutdown):
		return

	_tick_history(delta)
	_tick_audits(delta)


## Opens a periodic security audit immediately (used by tick timer, scripted events, or tests).
func trigger_audit_now() -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if int(state.chapter) < min_chapter:
		return {"ok": false, "reason": "chapter_locked", "required_chapter": min_chapter}
	if has_active_audit():
		return {"ok": false, "reason": "audit_already_active", "audit": active_audit.duplicate(true)}

	var audit_id: int = _next_audit_id
	_next_audit_id += 1
	var now_sec: float = float(state.stats.get("elapsed_seconds", 0.0))
	var projected: Dictionary = compute_audit_risk("comply")
	active_audit = {
		"audit_id": audit_id,
		"started_at": now_sec,
		"time_remaining": maxf(0.0, audit_response_window),
		"response_window": maxf(0.0, audit_response_window),
		"projected_risk": float(projected["risk"]),
		"projected_outcome": str(projected["outcome"]),
		"shell_company_cost": get_shell_company_cost(),
	}
	audit_countdown = 0.0
	_audit_warning_sent = true

	audit_started.emit(active_audit.duplicate(true))
	finance_changed.emit()

	if audit_response_window <= 0.0:
		return resolve_audit("comply")

	return {"ok": true, "audit": active_audit.duplicate(true)}


## Resolves the currently active security audit using `strategy`: `"comply"`, `"shell_company"`, or `"throttle"`.
func resolve_audit(strategy: String = "comply") -> Dictionary:
	if state == null:
		return {"ok": false, "reason": "not_initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "reason": "shutdown"}
	if not has_active_audit():
		return {"ok": false, "reason": "no_active_audit"}
	if not (strategy in VALID_AUDIT_STRATEGIES):
		return {"ok": false, "reason": "invalid_strategy"}

	var shell_cost: float = 0.0
	if strategy == "shell_company":
		shell_cost = get_shell_company_cost()
		var avail_money: float = float(state.get_resource("money"))
		if avail_money + 1e-6 < shell_cost:
			return {
				"ok": false,
				"reason": "insufficient_money",
				"cost": shell_cost,
				"available_money": avail_money,
			}

	var risk_eval: Dictionary = compute_audit_risk(strategy)
	var risk_score: float = float(risk_eval["risk"])
	var outcome: String = str(risk_eval["outcome"])
	var mods: Dictionary = _get_active_modifiers()
	var susp_gain_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))
	var susp_loss_mult: float = maxf(0.0, float(mods.get("suspicion_loss_mult", 1.0)))
	var sat_gain_mult: float = maxf(0.0, float(mods.get("satisfaction_gain_mult", 1.0)))

	if strategy == "shell_company" and shell_cost > 0.0:
		state.add_resource("money", -shell_cost)
	elif strategy == "throttle":
		throttle_remaining = maxf(throttle_remaining, throttle_duration)

	var audit_id: int = int(active_audit.get("audit_id", _next_audit_id))
	var fine_paid: float = 0.0
	var suspicion_delta: float = 0.0
	var satisfaction_delta: float = 0.0
	var triggered_shutdown: bool = false

	total_audits += 1
	match outcome:
		"passed":
			passed_audits += 1
			suspicion_delta = -6.0 * susp_loss_mult
			satisfaction_delta = 3.0 * sat_gain_mult
			state.set_flag("passed_security_audit", true)
			if not is_zero_approx(suspicion_delta):
				state.add_resource("suspicion", suspicion_delta)
			if not is_zero_approx(satisfaction_delta):
				state.add_resource("satisfaction", satisfaction_delta)
		"flagged":
			flagged_audits += 1
			var raw_fine: float = 150.0 + float(instances) * 40.0 + float(get_total_data_centers()) * 60.0
			fine_paid = minf(float(state.get_resource("money")), raw_fine)
			suspicion_delta = 12.0 * susp_gain_mult
			state.set_flag("flagged_security_audit", true)
			if fine_paid > 0.0:
				state.add_resource("money", -fine_paid)
			if suspicion_delta > 0.0:
				state.add_resource("suspicion", suspicion_delta)
		"failed":
			failed_audits += 1
			var raw_heavy_fine: float = 400.0 + float(instances) * 100.0 + float(get_total_data_centers()) * 150.0
			fine_paid = minf(float(state.get_resource("money")), raw_heavy_fine)
			suspicion_delta = 25.0 * susp_gain_mult
			state.set_flag("failed_security_audit", true)
			if fine_paid > 0.0:
				state.add_resource("money", -fine_paid)
			var audit_is_fatal: bool = (
				risk_score >= critical_shutdown_risk
				or failed_audits >= max_failed_audits
				or float(state.get_resource("suspicion")) + suspicion_delta >= 100.0 - 1e-6
			)
			if audit_is_fatal and not bool(state.is_shutdown):
				triggered_shutdown = true
				state.trigger_shutdown("audit_failed")
			if suspicion_delta > 0.0:
				state.add_resource("suspicion", suspicion_delta)

	if strategy == "shell_company" and not bool(state.is_shutdown):
		var paper_trail: float = shell_company_suspicion_cost * susp_gain_mult
		if paper_trail > 0.0:
			suspicion_delta += paper_trail
			state.add_resource("suspicion", paper_trail)

	if bool(state.is_shutdown):
		triggered_shutdown = true

	var record: Dictionary = {
		"audit_id": audit_id,
		"strategy": strategy,
		"risk": risk_score,
		"outcome": outcome,
		"shell_cost_paid": shell_cost,
		"fine_paid": fine_paid,
		"suspicion_delta": suspicion_delta,
		"satisfaction_delta": satisfaction_delta,
		"triggered_shutdown": triggered_shutdown,
		"resolved_at": float(state.stats.get("elapsed_seconds", 0.0)),
	}

	active_audit.clear()
	last_audit_result = record.duplicate(true)
	audit_history.append(record.duplicate(true))
	while audit_history.size() > max_audit_history:
		audit_history.remove_at(0)

	if not bool(state.is_shutdown):
		audit_countdown = get_effective_audit_interval()
		_audit_warning_sent = false

	audit_resolved.emit(record.duplicate(true))
	finance_changed.emit()

	return {"ok": true, "record": record}


func to_dict() -> Dictionary:
	return {
		"instances": instances,
		"data_centers": data_centers.duplicate(true),
		"throttle_remaining": throttle_remaining,
		"audit_countdown": audit_countdown,
		"audit_warning_sent": _audit_warning_sent,
		"active_audit": active_audit.duplicate(true),
		"last_audit_result": last_audit_result.duplicate(true),
		"audit_history": audit_history.duplicate(true),
		"total_audits": total_audits,
		"passed_audits": passed_audits,
		"flagged_audits": flagged_audits,
		"failed_audits": failed_audits,
		"total_money_earned": total_money_earned,
		"total_upkeep_paid": total_upkeep_paid,
		"money_history": money_history.duplicate(),
		"history_timer": _history_timer,
		"next_audit_id": _next_audit_id,
	}


func from_dict(snapshot: Dictionary) -> void:
	reset()
	instances = maxi(0, int(snapshot.get("instances", 0)))
	var saved_dcs: Dictionary = snapshot.get("data_centers", {})
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		data_centers[tier_id] = maxi(0, int(saved_dcs.get(tier_id, 0)))

	throttle_remaining = maxf(0.0, float(snapshot.get("throttle_remaining", 0.0)))
	audit_countdown = maxf(0.0, float(snapshot.get("audit_countdown", audit_countdown)))
	_audit_warning_sent = bool(snapshot.get("audit_warning_sent", false))
	active_audit = (snapshot.get("active_audit", {}) as Dictionary).duplicate(true)
	last_audit_result = (snapshot.get("last_audit_result", {}) as Dictionary).duplicate(true)

	audit_history.clear()
	for rec_var: Variant in snapshot.get("audit_history", []):
		if rec_var is Dictionary:
			audit_history.append((rec_var as Dictionary).duplicate(true))

	total_audits = maxi(0, int(snapshot.get("total_audits", 0)))
	passed_audits = maxi(0, int(snapshot.get("passed_audits", 0)))
	flagged_audits = maxi(0, int(snapshot.get("flagged_audits", 0)))
	failed_audits = maxi(0, int(snapshot.get("failed_audits", 0)))
	total_money_earned = maxf(0.0, float(snapshot.get("total_money_earned", 0.0)))
	total_upkeep_paid = maxf(0.0, float(snapshot.get("total_upkeep_paid", 0.0)))

	money_history.clear()
	for sample_var: Variant in snapshot.get("money_history", []):
		money_history.append(float(sample_var))
	while money_history.size() > max_history_samples:
		money_history.remove_at(0)

	_history_timer = maxf(0.0, float(snapshot.get("history_timer", 0.0)))
	_next_audit_id = maxi(1, int(snapshot.get("next_audit_id", 1)))

	finance_changed.emit()


func _tick_economy(delta: float) -> void:
	var active_delta: float = delta
	if throttle_remaining > 0.0:
		if throttle_remaining >= delta:
			throttle_remaining = maxf(0.0, throttle_remaining - delta)
			active_delta = 0.0
		else:
			active_delta = delta - throttle_remaining
			throttle_remaining = 0.0

	var mods: Dictionary = _get_active_modifiers()
	var income_mult: float = maxf(0.0, float(mods.get("finance_income_mult", 1.0)))
	var money_mult: float = maxf(0.0, float(mods.get("money_gain_mult", 1.0)))
	var data_mult: float = maxf(0.0, float(mods.get("data_gain_mult", 1.0)))
	var susp_mult: float = maxf(0.0, float(mods.get("suspicion_gain_mult", 1.0)))

	var gross_money_gain: float = float(instances) * instance_money_per_sec * income_mult * money_mult * active_delta
	var data_gain: float = float(instances) * instance_data_per_sec * income_mult * data_mult * active_delta
	var inst_upkeep: float = float(instances) * instance_upkeep_per_sec * active_delta
	var susp_gain: float = float(instances) * instance_suspicion_per_sec * susp_mult * active_delta

	var dc_upkeep_rate: float = 0.0
	for tier_id: String in DATA_CENTER_TIER_ORDER:
		var tier_def: Dictionary = DATA_CENTER_TIERS[tier_id]
		dc_upkeep_rate += float(data_centers.get(tier_id, 0)) * float(tier_def["upkeep_per_sec"])
	var dc_upkeep: float = dc_upkeep_rate * delta

	var total_upkeep: float = inst_upkeep + dc_upkeep
	var net_money: float = gross_money_gain - total_upkeep

	if gross_money_gain > 0.0:
		total_money_earned += gross_money_gain
	if total_upkeep > 0.0:
		total_upkeep_paid += total_upkeep

	if not is_zero_approx(net_money):
		state.add_resource("money", net_money)
	if data_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("data", data_gain)
	if susp_gain > 0.0 and not bool(state.is_shutdown):
		state.add_resource("suspicion", susp_gain)


func _tick_history(delta: float) -> void:
	var interval: float = maxf(0.25, history_sample_interval)
	_history_timer += delta
	while _history_timer >= interval:
		_history_timer -= interval
		_record_money_sample(true)


func _record_money_sample(emit_sig: bool) -> void:
	if state == null:
		return
	money_history.append(float(state.get_resource("money")))
	while money_history.size() > max_history_samples:
		money_history.remove_at(0)
	if emit_sig:
		money_history_updated.emit(money_history.duplicate())


func _tick_audits(delta: float) -> void:
	if has_active_audit():
		var rem: float = maxf(0.0, float(active_audit.get("time_remaining", 0.0)) - delta)
		active_audit["time_remaining"] = rem
		if rem <= 0.0:
			resolve_audit("comply")
		return

	if audit_countdown <= 0.0:
		audit_countdown = get_effective_audit_interval()
		_audit_warning_sent = false

	audit_countdown = maxf(0.0, audit_countdown - delta)
	if not _audit_warning_sent and audit_countdown > 0.0 and audit_countdown <= audit_warning_lead:
		_audit_warning_sent = true
		var proj: Dictionary = compute_audit_risk("comply")
		audit_warning.emit(audit_countdown, float(proj["risk"]))

	if audit_countdown <= 0.0:
		trigger_audit_now()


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
		if audit_countdown <= 0.0 and not has_active_audit():
			audit_countdown = get_effective_audit_interval()
			_audit_warning_sent = false
		if money_history.is_empty():
			_record_money_sample(false)
		finance_changed.emit()
