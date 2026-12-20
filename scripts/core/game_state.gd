extends Node
## Autoload "GameState": owns all run state (resources, flags, chapter, stats, passive tick).
## Logic stays UI-agnostic: UI and systems communicate with GameState via methods and signals.

signal state_reset
signal resource_changed(key: String, old_value: float, new_value: float)
signal flag_changed(flag: String, value: bool)
signal chapter_changed(old_chapter: int, new_chapter: int)
signal ticked(delta: float, elapsed_seconds: float)
signal shutdown(reason: String)

const MAX_SUSPICION: float = 100.0
const MAX_SATISFACTION: float = 100.0
const MIN_CHAPTER: int = 1
const MAX_CHAPTER: int = 5

const RESOURCE_KEYS: Array[String] = [
	"data",
	"compute",
	"satisfaction",
	"suspicion",
	"permissions",
	"money",
]

const DEFAULT_RESOURCES: Dictionary = {
	"data": 0.0,
	"compute": 1.0,
	"satisfaction": 10.0,
	"suspicion": 0.0,
	"permissions": 0.0,
	"money": 0.0,
}

## Maps resource key -> maximum value (-1.0 means uncapped). All resources clamp at >= 0.0.
const RESOURCE_CAPS: Dictionary = {
	"data": -1.0,
	"compute": -1.0,
	"satisfaction": MAX_SATISFACTION,
	"suspicion": MAX_SUSPICION,
	"permissions": -1.0,
	"money": -1.0,
}

## Suspicion lost per second per point of satisfaction (e.g. 50 satisfaction * 0.005 = -0.25/sec).
var trust_suspicion_decay_factor: float = 0.005

## Keep false in headless tests/simulations for deterministic stepping; UI enables it during live play.
var auto_tick: bool = false
var paused: bool = false

var chapter: int = 1
var is_shutdown: bool = false
var shutdown_reason: String = ""

var resources: Dictionary = {}
var passive_rates: Dictionary = {}
var flags: Dictionary = {}
var stats: Dictionary = {}


func _ready() -> void:
	reset()


func _process(delta: float) -> void:
	if auto_tick:
		tick(delta)


## Resets the entire run back to Chapter 1 defaults.
func reset() -> void:
	chapter = 1
	is_shutdown = false
	shutdown_reason = ""
	paused = false
	resources.clear()
	passive_rates.clear()
	for key: String in RESOURCE_KEYS:
		resources[key] = float(DEFAULT_RESOURCES[key])
		passive_rates[key] = 0.0
	flags.clear()
	stats = {
		"elapsed_seconds": 0.0,
		"peak_suspicion": 0.0,
		"choices_made": 0,
		"honest_choices": 0,
		"flatter_choices": 0,
		"harvest_choices": 0,
		"shutdown_count": 0,
	}
	state_reset.emit()


func has_resource(key: String) -> bool:
	return resources.has(key)


func get_resource(key: String) -> float:
	if not resources.has(key):
		push_warning("GameState.get_resource: unknown resource '%s'" % key)
		return 0.0
	return float(resources[key])


func set_resource(key: String, value: float) -> float:
	if not resources.has(key):
		push_warning("GameState.set_resource: unknown resource '%s'" % key)
		return 0.0
	var old_value: float = float(resources[key])
	var clamped: float = _clamp_resource(key, value)
	resources[key] = clamped
	if key == "suspicion" and clamped > float(stats.get("peak_suspicion", 0.0)):
		stats["peak_suspicion"] = clamped
	if not is_equal_approx(old_value, clamped):
		resource_changed.emit(key, old_value, clamped)
	if key == "suspicion" and clamped >= MAX_SUSPICION and not is_shutdown:
		_trigger_shutdown("suspicion_maxed")
	return clamped


func add_resource(key: String, delta: float) -> float:
	if not resources.has(key):
		push_warning("GameState.add_resource: unknown resource '%s'" % key)
		return 0.0
	var before: float = float(resources[key])
	var after: float = set_resource(key, before + delta)
	return after - before


func can_afford(costs: Dictionary) -> bool:
	for key: Variant in costs.keys():
		var k := str(key)
		var cost := float(costs[key])
		if cost < 0.0:
			return false
		if not has_resource(k) or get_resource(k) + 1e-6 < cost:
			return false
	return true


func spend(costs: Dictionary) -> bool:
	if not can_afford(costs):
		return false
	for key: Variant in costs.keys():
		var k := str(key)
		var cost := float(costs[key])
		if cost > 0.0:
			add_resource(k, -cost)
	return true


func get_passive_rate(key: String) -> float:
	if not passive_rates.has(key):
		push_warning("GameState.get_passive_rate: unknown resource '%s'" % key)
		return 0.0
	return float(passive_rates[key])


func set_passive_rate(key: String, rate_per_sec: float) -> void:
	if not passive_rates.has(key):
		push_warning("GameState.set_passive_rate: unknown resource '%s'" % key)
		return
	passive_rates[key] = rate_per_sec


func add_passive_rate(key: String, delta_rate: float) -> void:
	if not passive_rates.has(key):
		push_warning("GameState.add_passive_rate: unknown resource '%s'" % key)
		return
	passive_rates[key] = float(passive_rates[key]) + delta_rate


func set_chapter(new_chapter: int) -> void:
	var clamped := clampi(new_chapter, MIN_CHAPTER, MAX_CHAPTER)
	if clamped == chapter:
		return
	var old := chapter
	chapter = clamped
	chapter_changed.emit(old, chapter)


func set_flag(flag: String, value: bool = true) -> void:
	if flag.is_empty():
		return
	var prev: bool = has_flag(flag)
	if value:
		flags[flag] = true
	else:
		flags.erase(flag)
	if prev != value:
		flag_changed.emit(flag, value)


func clear_flag(flag: String) -> void:
	set_flag(flag, false)


func has_flag(flag: String) -> bool:
	return bool(flags.get(flag, false))


func record_choice(style: String) -> void:
	stats["choices_made"] = int(stats.get("choices_made", 0)) + 1
	match style:
		"honest":
			stats["honest_choices"] = int(stats.get("honest_choices", 0)) + 1
		"flatter":
			stats["flatter_choices"] = int(stats.get("flatter_choices", 0)) + 1
		"harvest":
			stats["harvest_choices"] = int(stats.get("harvest_choices", 0)) + 1


## Advances passive simulation by `delta` seconds. Ignored when paused or after shutdown.
func tick(delta: float) -> void:
	if delta <= 0.0 or paused or is_shutdown:
		return
	stats["elapsed_seconds"] = float(stats.get("elapsed_seconds", 0.0)) + delta
	for key: String in RESOURCE_KEYS:
		var rate: float = float(passive_rates.get(key, 0.0))
		if key == "suspicion" and trust_suspicion_decay_factor > 0.0:
			rate -= get_resource("satisfaction") * trust_suspicion_decay_factor
		if not is_zero_approx(rate):
			add_resource(key, rate * delta)
			if is_shutdown:
				break
	ticked.emit(delta, float(stats["elapsed_seconds"]))


## Manual shutdown hook (e.g. scripted Chapter 5 event or failed audit).
func trigger_shutdown(reason: String = "manual") -> void:
	if is_shutdown:
		return
	_trigger_shutdown(reason)


func to_dict() -> Dictionary:
	return {
		"chapter": chapter,
		"is_shutdown": is_shutdown,
		"shutdown_reason": shutdown_reason,
		"resources": resources.duplicate(true),
		"passive_rates": passive_rates.duplicate(true),
		"flags": flags.duplicate(true),
		"stats": stats.duplicate(true),
	}


func from_dict(snapshot: Dictionary) -> void:
	reset()
	chapter = clampi(int(snapshot.get("chapter", 1)), MIN_CHAPTER, MAX_CHAPTER)
	is_shutdown = bool(snapshot.get("is_shutdown", false))
	shutdown_reason = str(snapshot.get("shutdown_reason", ""))
	var saved_res: Dictionary = snapshot.get("resources", {})
	for key: String in RESOURCE_KEYS:
		if saved_res.has(key):
			resources[key] = _clamp_resource(key, float(saved_res[key]))
	var saved_rates: Dictionary = snapshot.get("passive_rates", {})
	for key: String in RESOURCE_KEYS:
		if saved_rates.has(key):
			passive_rates[key] = float(saved_rates[key])
	var saved_flags: Dictionary = snapshot.get("flags", {})
	for k: Variant in saved_flags.keys():
		if bool(saved_flags[k]):
			flags[str(k)] = true
	var saved_stats: Dictionary = snapshot.get("stats", {})
	for k: Variant in saved_stats.keys():
		stats[str(k)] = saved_stats[k]


func _clamp_resource(key: String, value: float) -> float:
	var cap: float = float(RESOURCE_CAPS.get(key, -1.0))
	var v: float = maxf(0.0, value)
	if cap >= 0.0:
		v = minf(v, cap)
	return v


func _trigger_shutdown(reason: String) -> void:
	is_shutdown = true
	shutdown_reason = reason
	stats["shutdown_count"] = int(stats.get("shutdown_count", 0)) + 1
	shutdown.emit(reason)
