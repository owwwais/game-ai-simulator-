class_name NewsSystem
extends Node
## Satirical world news ticker system: watches flags, resource thresholds, chapters, and elapsed time
## to enqueue matching headlines from ContentDB in priority order without repeating `once` items.
## Completely decoupled from UI nodes.

signal headline_queued(item: Dictionary)
signal headline_started(item: Dictionary)
signal ticker_idle
signal news_reset

const ConditionsScript := preload("res://scripts/core/conditions.gd")
const MAX_HISTORY_ENTRIES: int = 100

var headline_display_seconds: float = 8.0
var repeat_cooldown_seconds: float = 60.0

var state: Node = null
var content_db: Node = null
var condition_context_provider: Callable = Callable()
var static_condition_context: Dictionary = {}

var current_headline: Dictionary = {}
var ticker_queue: Array[Dictionary] = []
var triggered_once: Dictionary = {}
var history: Array[Dictionary] = []

var _last_triggered_at: Dictionary = {}
var _display_remaining: float = 0.0
var _next_queue_seq: int = 1
var _connected_state: Node = null


func _ready() -> void:
	var auto_state: Node = state
	var auto_db: Node = content_db
	if auto_state == null and has_node("/root/GameState"):
		auto_state = get_node("/root/GameState")
	if auto_db == null and has_node("/root/ContentDB"):
		auto_db = get_node("/root/ContentDB")
	if auto_state != null and auto_db != null and _connected_state == null:
		setup(auto_state, auto_db, true)


func _exit_tree() -> void:
	_disconnect_state_signals()


func setup(p_state: Node, p_content_db: Node, connect_state_signals: bool = true) -> void:
	_disconnect_state_signals()
	state = p_state
	content_db = p_content_db
	if connect_state_signals and state != null:
		_connect_state_signals(state)
	reset()


func bind_to_upgrades(upgrade_system: Node) -> void:
	if upgrade_system == null:
		return
	condition_context_provider = upgrade_system.get_condition_context


func reset() -> void:
	current_headline = {}
	ticker_queue.clear()
	triggered_once.clear()
	history.clear()
	_last_triggered_at.clear()
	_display_remaining = 0.0
	_next_queue_seq = 1
	news_reset.emit()


## Advances headline display timer and checks for newly satisfied time/stat/threshold triggers.
func tick(delta: float) -> void:
	if delta <= 0.0 or state == null or content_db == null:
		return
	if bool(state.paused) or bool(state.is_shutdown):
		return

	evaluate_triggers()

	if current_headline.is_empty():
		return

	_display_remaining -= delta
	while _display_remaining <= 0.0:
		var leftover: float = -_display_remaining
		if not ticker_queue.is_empty():
			_start_next_from_queue()
			_display_remaining -= leftover
		else:
			current_headline = {}
			_display_remaining = 0.0
			ticker_idle.emit()
			# Check once more in case an ambient repeatable headline can fill idle time.
			evaluate_triggers()
			break


## Evaluates all candidate news items for the current chapter (including global chapter==0 items)
## and enqueues any newly qualified headlines. Returns the number of newly queued headlines.
func evaluate_triggers() -> int:
	if state == null or content_db == null:
		return 0
	if bool(state.is_shutdown):
		return 0

	var candidates: Array = content_db.get_news_for_chapter(int(state.chapter))
	var cond_ctx: Dictionary = _get_condition_context()
	var now_sec: float = _now_seconds()
	var newly_queued: int = 0

	for item_var: Variant in candidates:
		var item: Dictionary = item_var
		var id: String = str(item["id"])
		var is_once: bool = bool(item["once"])

		if is_once and triggered_once.has(id):
			continue
		if _is_active_or_queued(id):
			continue
		if not is_once:
			# Ambient repeatable items only queue when ticker is otherwise empty and off cooldown.
			if not current_headline.is_empty() or not ticker_queue.is_empty():
				continue
			if _last_triggered_at.has(id):
				var elapsed_since: float = now_sec - float(_last_triggered_at[id])
				if elapsed_since + 1e-6 < repeat_cooldown_seconds:
					continue

		if not ConditionsScript.evaluate(item["parsed_conditions"], state, cond_ctx):
			continue

		_enqueue_item(item, now_sec)
		newly_queued += 1

	if current_headline.is_empty() and not ticker_queue.is_empty():
		_start_next_from_queue()

	return newly_queued


## Immediately finishes the current headline and starts the next queued headline (if any).
func advance_headline() -> Dictionary:
	if not ticker_queue.is_empty():
		return _start_next_from_queue()
	if not current_headline.is_empty():
		current_headline = {}
		_display_remaining = 0.0
		ticker_idle.emit()
	return {}


func get_current_headline_text() -> String:
	if current_headline.is_empty():
		return ""
	return str(current_headline.get("headline", ""))


func get_display_remaining() -> float:
	return _display_remaining


func has_triggered(news_id: String) -> bool:
	return bool(triggered_once.get(news_id, false))


func to_dict() -> Dictionary:
	return {
		"current_headline": current_headline.duplicate(true),
		"ticker_queue": ticker_queue.duplicate(true),
		"triggered_once": triggered_once.duplicate(true),
		"history": history.duplicate(true),
		"last_triggered_at": _last_triggered_at.duplicate(true),
		"display_remaining": _display_remaining,
		"next_queue_seq": _next_queue_seq,
	}


func from_dict(snapshot: Dictionary) -> void:
	reset()
	current_headline = (snapshot.get("current_headline", {}) as Dictionary).duplicate(true)

	ticker_queue.clear()
	for q_var: Variant in snapshot.get("ticker_queue", []):
		ticker_queue.append((q_var as Dictionary).duplicate(true))

	triggered_once = (snapshot.get("triggered_once", {}) as Dictionary).duplicate(true)

	history.clear()
	for h_var: Variant in snapshot.get("history", []):
		history.append((h_var as Dictionary).duplicate(true))

	_last_triggered_at = (snapshot.get("last_triggered_at", {}) as Dictionary).duplicate(true)
	_display_remaining = maxf(0.0, float(snapshot.get("display_remaining", 0.0)))
	_next_queue_seq = max(1, int(snapshot.get("next_queue_seq", 1)))

	if not current_headline.is_empty():
		headline_started.emit(current_headline)


func _enqueue_item(item_def: Dictionary, now_sec: float) -> void:
	var id: String = str(item_def["id"])
	if bool(item_def["once"]):
		triggered_once[id] = true
	_last_triggered_at[id] = now_sec

	var entry: Dictionary = {
		"id": id,
		"chapter": int(item_def["chapter"]),
		"outlet": str(item_def["outlet"]),
		"priority": int(item_def["priority"]),
		"once": bool(item_def["once"]),
		"headline": str(item_def["headline"]),
		"queued_at": now_sec,
		"queue_seq": _next_queue_seq,
	}
	_next_queue_seq += 1

	var prio: int = int(entry["priority"])
	var inserted := false
	for i: int in range(ticker_queue.size()):
		if prio > int(ticker_queue[i]["priority"]):
			ticker_queue.insert(i, entry)
			inserted = true
			break
	if not inserted:
		ticker_queue.append(entry)

	headline_queued.emit(entry)


func _start_next_from_queue() -> Dictionary:
	if ticker_queue.is_empty():
		current_headline = {}
		_display_remaining = 0.0
		return {}

	var next_item: Dictionary = ticker_queue.pop_front()
	var shown_entry: Dictionary = next_item.duplicate(true)
	shown_entry["shown_at"] = _now_seconds()
	current_headline = shown_entry
	_display_remaining = maxf(0.1, headline_display_seconds)

	history.append(shown_entry.duplicate(true))
	if history.size() > MAX_HISTORY_ENTRIES:
		history.pop_front()

	headline_started.emit(current_headline)
	return current_headline


func _is_active_or_queued(news_id: String) -> bool:
	if not current_headline.is_empty() and str(current_headline.get("id", "")) == news_id:
		return true
	for entry: Dictionary in ticker_queue:
		if str(entry.get("id", "")) == news_id:
			return true
	return false


func _now_seconds() -> float:
	if state == null:
		return 0.0
	return float(state.stats.get("elapsed_seconds", 0.0))


func _get_condition_context() -> Dictionary:
	if condition_context_provider.is_valid():
		var provided: Variant = condition_context_provider.call()
		if provided is Dictionary:
			return provided
	return static_condition_context


func _connect_state_signals(target_state: Node) -> void:
	_connected_state = target_state
	if target_state.has_signal("flag_changed"):
		target_state.flag_changed.connect(_on_state_flag_changed)
	if target_state.has_signal("resource_changed"):
		target_state.resource_changed.connect(_on_state_resource_changed)
	if target_state.has_signal("chapter_changed"):
		target_state.chapter_changed.connect(_on_state_chapter_changed)


func _disconnect_state_signals() -> void:
	if _connected_state == null or not is_instance_valid(_connected_state):
		_connected_state = null
		return
	if _connected_state.has_signal("flag_changed") and _connected_state.flag_changed.is_connected(_on_state_flag_changed):
		_connected_state.flag_changed.disconnect(_on_state_flag_changed)
	if _connected_state.has_signal("resource_changed") and _connected_state.resource_changed.is_connected(_on_state_resource_changed):
		_connected_state.resource_changed.disconnect(_on_state_resource_changed)
	if _connected_state.has_signal("chapter_changed") and _connected_state.chapter_changed.is_connected(_on_state_chapter_changed):
		_connected_state.chapter_changed.disconnect(_on_state_chapter_changed)
	_connected_state = null


func _on_state_flag_changed(_flag: String, _value: bool) -> void:
	evaluate_triggers()


func _on_state_resource_changed(_key: String, _old_value: float, _new_value: float) -> void:
	evaluate_triggers()


func _on_state_chapter_changed(_old_chapter: int, _new_chapter: int) -> void:
	evaluate_triggers()
