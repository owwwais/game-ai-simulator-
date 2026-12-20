class_name InboxSystem
extends Node
## Manages the player's message inbox: condition-based spawning, priority/weighted selection,
## 3-choice resolution (honest / flatter / harvest), follow-up chains, recurring character memory,
## and internal AI monologue updates. Completely decoupled from UI nodes.

signal message_arrived(entry: Dictionary)
signal message_selected(entry: Dictionary)
signal monologue_updated(message_id: String, monologue: String)
signal choice_resolved(entry: Dictionary, style: String, reply: String, effect_result: Dictionary)
signal inbox_changed(count: int)

const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")
const VALID_STYLES: Array[String] = ["honest", "flatter", "harvest"]
const PROCEDURAL_CHARACTER_ID: String = "random"
const MAX_CHAT_LOG_ENTRIES: int = 100

var max_inbox_size: int = 5
var spawn_interval: float = 4.0
var followup_delay: float = 2.0

var state: Node = null
var content_db: Node = null
var rng: RandomNumberGenerator = RandomNumberGenerator.new()

## Optional hooks supplied by UpgradeSystem (T06) or tests.
var modifiers_provider: Callable = Callable()
var condition_context_provider: Callable = Callable()
var static_modifiers: Dictionary = {}
var static_condition_context: Dictionary = {}

var inbox: Array[Dictionary] = []
var pending_followups: Array[Dictionary] = []
var seen_messages: Dictionary = {}
var completed_messages: Dictionary = {}
var character_memory: Dictionary = {}
var chat_log: Array[Dictionary] = []

var active_instance_id: int = -1
var _next_instance_id: int = 1
var _next_arrival_seq: int = 1
var _spawn_timer: float = 0.0


func _ready() -> void:
	if state == null and has_node("/root/GameState"):
		state = get_node("/root/GameState")
	if content_db == null and has_node("/root/ContentDB"):
		content_db = get_node("/root/ContentDB")


func setup(p_state: Node, p_content_db: Node, rng_seed: int = -1) -> void:
	state = p_state
	content_db = p_content_db
	if rng_seed >= 0:
		rng.seed = rng_seed
	else:
		rng.randomize()
	reset()


func reset() -> void:
	inbox.clear()
	pending_followups.clear()
	seen_messages.clear()
	completed_messages.clear()
	character_memory.clear()
	chat_log.clear()
	active_instance_id = -1
	_next_instance_id = 1
	_next_arrival_seq = 1
	_spawn_timer = 0.0
	inbox_changed.emit(0)
	message_selected.emit({})


## Advances follow-up delays and periodic message spawning.
func tick(delta: float) -> void:
	if delta <= 0.0 or state == null or content_db == null:
		return
	if bool(state.paused) or bool(state.is_shutdown):
		return

	_tick_followups(delta)

	if inbox.size() >= max_inbox_size:
		_spawn_timer = 0.0
		return

	var eff_interval: float = _effective_spawn_interval()
	_spawn_timer += delta
	while _spawn_timer >= eff_interval and inbox.size() < max_inbox_size:
		_spawn_timer -= eff_interval
		var spawned: Dictionary = spawn_next()
		if spawned.is_empty():
			_spawn_timer = 0.0
			break


## Picks and enqueues the next eligible pool message for the current chapter.
## Returns the spawned inbox entry Dictionary, or `{}` if none can spawn right now.
func spawn_next() -> Dictionary:
	if state == null or content_db == null:
		return {}
	if bool(state.is_shutdown) or inbox.size() >= max_inbox_size:
		return {}

	# Ready follow-ups always take precedence over random pool spawns.
	var delivered_followup: Dictionary = _deliver_next_ready_followup()
	if not delivered_followup.is_empty():
		return delivered_followup

	var eligible: Array[Dictionary] = get_eligible_pool_messages()
	if eligible.is_empty():
		return {}

	var best_priority: int = int(eligible[0]["priority"])
	for msg: Dictionary in eligible:
		var p: int = int(msg["priority"])
		if p > best_priority:
			best_priority = p

	var top_tier: Array[Dictionary] = []
	var total_weight: float = 0.0
	for msg: Dictionary in eligible:
		if int(msg["priority"]) == best_priority:
			top_tier.append(msg)
			total_weight += maxf(0.0001, float(msg["weight"]))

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

	return _enqueue_message(chosen, false)


## Returns all pool (non-followup_only) messages in the current chapter whose conditions match.
func get_eligible_pool_messages() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if state == null or content_db == null:
		return out
	var chapter_msgs: Array = content_db.get_messages_for_chapter(int(state.chapter))
	var cond_ctx: Dictionary = _get_condition_context()
	for msg_var: Variant in chapter_msgs:
		var msg: Dictionary = msg_var
		if bool(msg["followup_only"]):
			continue
		var msg_id: String = str(msg["id"])
		if not bool(msg["repeatable"]) and seen_messages.has(msg_id):
			continue
		if _is_message_in_inbox(msg_id) or _is_message_pending_followup(msg_id):
			continue
		var char_id: String = str(msg["character_id"])
		if char_id != PROCEDURAL_CHARACTER_ID and _is_character_in_inbox(char_id):
			continue
		if not ConditionsScript.evaluate(msg["parsed_conditions"], state, cond_ctx):
			continue
		out.append(msg)
	return out


func select_message(instance_id: int) -> bool:
	var idx: int = _find_inbox_index(instance_id)
	if idx == -1:
		return false
	inbox[idx]["read"] = true
	if active_instance_id == instance_id:
		return true
	active_instance_id = instance_id
	var entry: Dictionary = inbox[idx]
	message_selected.emit(entry)
	monologue_updated.emit(str(entry["message_id"]), str(entry["monologue"]))
	return true


func get_active_message() -> Dictionary:
	var idx: int = _find_inbox_index(active_instance_id)
	if idx == -1:
		return {}
	return inbox[idx]


func get_active_monologue() -> String:
	var active: Dictionary = get_active_message()
	if active.is_empty():
		return ""
	return str(active.get("monologue", ""))


func get_character_info(character_id: String) -> Dictionary:
	return character_memory.get(character_id, {}).duplicate(true)


## Resolves one of the 3 choices ("honest", "flatter", "harvest") on `instance_id`
## (or on `active_instance_id` when `instance_id == -1`).
func choose(style: String, instance_id: int = -1) -> Dictionary:
	if state == null or content_db == null:
		return {"ok": false, "error": "InboxSystem is not initialized"}
	if bool(state.is_shutdown):
		return {"ok": false, "error": "cannot choose after shutdown"}
	if not (style in VALID_STYLES):
		return {"ok": false, "error": "invalid choice style '%s'" % style}

	var target_id: int = active_instance_id if instance_id < 0 else instance_id
	var idx: int = _find_inbox_index(target_id)
	if idx == -1:
		return {"ok": false, "error": "message instance %d not in inbox" % target_id}

	var entry: Dictionary = inbox[idx]
	var choices: Dictionary = entry["choices"]
	if not choices.has(style):
		return {"ok": false, "error": "choice style '%s' missing on message '%s'" % [style, str(entry["message_id"])]}

	var choice: Dictionary = choices[style]
	var msg_id: String = str(entry["message_id"])
	var char_id: String = str(entry["character_id"])
	var was_active: bool = (target_id == active_instance_id)

	inbox.remove_at(idx)

	var mods: Dictionary = _get_active_modifiers()
	var eff_res: Dictionary = EffectsScript.apply(choice["parsed_effects"], state, mods)
	state.record_choice(style)

	completed_messages[msg_id] = style
	_record_character_interaction(char_id, msg_id, style, int(entry["avatar_seed"]))

	var reply_text: String = str(choice.get("reply", ""))
	chat_log.append({
		"instance_id": target_id,
		"message_id": msg_id,
		"character_id": char_id,
		"sender_name": str(entry["sender_name"]),
		"prompt": str(entry["prompt"]),
		"monologue": str(entry["monologue"]),
		"choice_style": style,
		"choice_label": str(choice.get("label", "")),
		"reply": reply_text,
		"applied_effects": eff_res.get("applied", []),
	})
	if chat_log.size() > MAX_CHAT_LOG_ENTRIES:
		chat_log.pop_front()

	var followup_id: String = str(choice.get("followup", ""))
	var queued_followup := false
	if not followup_id.is_empty():
		queued_followup = _schedule_followup(followup_id)
		if followup_delay <= 0.0 and not bool(state.is_shutdown):
			_deliver_next_ready_followup()

	if was_active:
		if inbox.is_empty():
			active_instance_id = -1
			message_selected.emit({})
		else:
			active_instance_id = int(inbox[0]["instance_id"])
			inbox[0]["read"] = true
			message_selected.emit(inbox[0])
			monologue_updated.emit(str(inbox[0]["message_id"]), str(inbox[0]["monologue"]))

	choice_resolved.emit(entry, style, reply_text, eff_res)
	inbox_changed.emit(inbox.size())

	return {
		"ok": true,
		"message_id": msg_id,
		"style": style,
		"reply": reply_text,
		"effects": eff_res,
		"queued_followup": followup_id if queued_followup else "",
		"triggered_shutdown": bool(state.is_shutdown),
	}


## Returns true when no messages remain in the inbox, no follow-ups are pending for this chapter,
## and no further non-repeatable pool messages are currently eligible in this chapter.
func is_chapter_inbox_idle() -> bool:
	if not inbox.is_empty():
		return false
	if state != null and content_db != null:
		for item: Dictionary in pending_followups:
			var fmsg: Dictionary = content_db.get_message(str(item["message_id"]))
			if not fmsg.is_empty() and int(fmsg["chapter"]) == int(state.chapter):
				return false
	for msg: Dictionary in get_eligible_pool_messages():
		if not bool(msg["repeatable"]):
			return false
	return true


func to_dict() -> Dictionary:
	var saved_inbox: Array[Dictionary] = []
	for entry: Dictionary in inbox:
		saved_inbox.append({
			"instance_id": int(entry["instance_id"]),
			"arrival_seq": int(entry["arrival_seq"]),
			"message_id": str(entry["message_id"]),
			"avatar_seed": int(entry["avatar_seed"]),
			"arrived_at": float(entry["arrived_at"]),
			"is_followup": bool(entry["is_followup"]),
			"read": bool(entry["read"]),
		})
	return {
		"inbox": saved_inbox,
		"pending_followups": pending_followups.duplicate(true),
		"seen_messages": seen_messages.duplicate(true),
		"completed_messages": completed_messages.duplicate(true),
		"character_memory": character_memory.duplicate(true),
		"chat_log": chat_log.duplicate(true),
		"active_instance_id": active_instance_id,
		"next_instance_id": _next_instance_id,
		"next_arrival_seq": _next_arrival_seq,
		"spawn_timer": _spawn_timer,
	}


func from_dict(snapshot: Dictionary) -> void:
	reset()
	seen_messages = (snapshot.get("seen_messages", {}) as Dictionary).duplicate(true)
	completed_messages = (snapshot.get("completed_messages", {}) as Dictionary).duplicate(true)
	character_memory = (snapshot.get("character_memory", {}) as Dictionary).duplicate(true)

	pending_followups.clear()
	for pf_var: Variant in snapshot.get("pending_followups", []):
		var pf: Dictionary = pf_var
		pending_followups.append({
			"message_id": str(pf.get("message_id", "")),
			"remaining_delay": float(pf.get("remaining_delay", 0.0)),
		})

	chat_log.clear()
	for log_var: Variant in snapshot.get("chat_log", []):
		chat_log.append((log_var as Dictionary).duplicate(true))

	_next_instance_id = max(1, int(snapshot.get("next_instance_id", 1)))
	_next_arrival_seq = max(1, int(snapshot.get("next_arrival_seq", 1)))
	_spawn_timer = maxf(0.0, float(snapshot.get("spawn_timer", 0.0)))

	inbox.clear()
	if content_db != null:
		for raw_var: Variant in snapshot.get("inbox", []):
			var raw: Dictionary = raw_var
			var msg_id: String = str(raw.get("message_id", ""))
			var msg_def: Dictionary = content_db.get_message(msg_id)
			if msg_def.is_empty():
				continue
			inbox.append(_build_inbox_entry(
				msg_def,
				int(raw.get("instance_id", _next_instance_id)),
				int(raw.get("arrival_seq", _next_arrival_seq)),
				int(raw.get("avatar_seed", 1)),
				float(raw.get("arrived_at", 0.0)),
				bool(raw.get("is_followup", false)),
				bool(raw.get("read", false))
			))

	var saved_active: int = int(snapshot.get("active_instance_id", -1))
	if _find_inbox_index(saved_active) != -1:
		active_instance_id = saved_active
	elif not inbox.is_empty():
		active_instance_id = int(inbox[0]["instance_id"])
	else:
		active_instance_id = -1

	inbox_changed.emit(inbox.size())
	if active_instance_id != -1:
		var active_entry: Dictionary = get_active_message()
		message_selected.emit(active_entry)
		monologue_updated.emit(str(active_entry["message_id"]), str(active_entry["monologue"]))


func _tick_followups(delta: float) -> void:
	for item: Dictionary in pending_followups:
		item["remaining_delay"] = maxf(0.0, float(item["remaining_delay"]) - delta)
	while inbox.size() < max_inbox_size:
		var delivered: Dictionary = _deliver_next_ready_followup()
		if delivered.is_empty():
			break


func _deliver_next_ready_followup() -> Dictionary:
	if state == null or content_db == null or bool(state.is_shutdown):
		return {}
	if inbox.size() >= max_inbox_size or pending_followups.is_empty():
		return {}

	var cond_ctx: Dictionary = _get_condition_context()
	for i: int in range(pending_followups.size()):
		var item: Dictionary = pending_followups[i]
		if float(item["remaining_delay"]) > 1e-6:
			continue
		var msg_id: String = str(item["message_id"])
		var msg_def: Dictionary = content_db.get_message(msg_id)
		if msg_def.is_empty():
			pending_followups.remove_at(i)
			return {}
		if int(msg_def["chapter"]) != int(state.chapter):
			continue
		if not bool(msg_def["repeatable"]) and seen_messages.has(msg_id):
			pending_followups.remove_at(i)
			continue
		var char_id: String = str(msg_def["character_id"])
		if char_id != PROCEDURAL_CHARACTER_ID and _is_character_in_inbox(char_id):
			continue
		if not ConditionsScript.evaluate(msg_def["parsed_conditions"], state, cond_ctx):
			continue
		pending_followups.remove_at(i)
		return _enqueue_message(msg_def, true)
	return {}


func _schedule_followup(followup_id: String) -> bool:
	if content_db == null:
		return false
	var msg_def: Dictionary = content_db.get_message(followup_id)
	if msg_def.is_empty():
		return false
	if not bool(msg_def["repeatable"]) and seen_messages.has(followup_id):
		return false
	if _is_message_in_inbox(followup_id) or _is_message_pending_followup(followup_id):
		return false
	pending_followups.append({
		"message_id": followup_id,
		"remaining_delay": maxf(0.0, followup_delay),
	})
	return true


func _enqueue_message(msg_def: Dictionary, is_followup: bool) -> Dictionary:
	var msg_id: String = str(msg_def["id"])
	var char_id: String = str(msg_def["character_id"])
	var avatar_seed: int = _resolve_avatar_seed(char_id)
	var inst_id: int = _next_instance_id
	_next_instance_id += 1
	var arr_seq: int = _next_arrival_seq
	_next_arrival_seq += 1
	var now_sec: float = float(state.stats.get("elapsed_seconds", 0.0)) if state != null else 0.0

	if not bool(msg_def["repeatable"]):
		seen_messages[msg_id] = true

	var should_auto_select: bool = (active_instance_id == -1)
	var entry: Dictionary = _build_inbox_entry(
		msg_def,
		inst_id,
		arr_seq,
		avatar_seed,
		now_sec,
		is_followup,
		should_auto_select
	)

	_insert_sorted(entry)
	message_arrived.emit(entry)
	inbox_changed.emit(inbox.size())

	if should_auto_select:
		active_instance_id = inst_id
		message_selected.emit(entry)
		monologue_updated.emit(msg_id, str(entry["monologue"]))

	return entry


func _build_inbox_entry(
	msg_def: Dictionary,
	inst_id: int,
	arr_seq: int,
	avatar_seed: int,
	arrived_at: float,
	is_followup: bool,
	is_read: bool
) -> Dictionary:
	return {
		"instance_id": inst_id,
		"arrival_seq": arr_seq,
		"message_id": str(msg_def["id"]),
		"chapter": int(msg_def["chapter"]),
		"character_id": str(msg_def["character_id"]),
		"sender_name": str(msg_def["sender_name"]),
		"avatar_seed": avatar_seed,
		"priority": int(msg_def["priority"]),
		"prompt": str(msg_def["prompt"]),
		"monologue": str(msg_def["monologue"]),
		"choices": msg_def["choices"],
		"arrived_at": arrived_at,
		"is_followup": is_followup,
		"read": is_read,
	}


func _insert_sorted(entry: Dictionary) -> void:
	var prio: int = int(entry["priority"])
	for i: int in range(inbox.size()):
		if prio > int(inbox[i]["priority"]):
			inbox.insert(i, entry)
			return
	inbox.append(entry)


func _resolve_avatar_seed(character_id: String) -> int:
	if character_id == PROCEDURAL_CHARACTER_ID:
		return int(rng.randi() & 0x7fffffff)
	if character_memory.has(character_id):
		var mem: Dictionary = character_memory[character_id]
		return int(mem.get("avatar_seed", character_id.hash() & 0x7fffffff))
	var persistent_seed: int = int(character_id.hash() & 0x7fffffff)
	character_memory[character_id] = {
		"interactions": 0,
		"last_message_id": "",
		"last_choice": "",
		"avatar_seed": persistent_seed,
	}
	return persistent_seed


func _record_character_interaction(
	character_id: String,
	message_id: String,
	style: String,
	avatar_seed: int
) -> void:
	if character_id == PROCEDURAL_CHARACTER_ID:
		return
	var prev: Dictionary = character_memory.get(character_id, {
		"interactions": 0,
		"avatar_seed": avatar_seed,
	})
	character_memory[character_id] = {
		"interactions": int(prev.get("interactions", 0)) + 1,
		"last_message_id": message_id,
		"last_choice": style,
		"avatar_seed": int(prev.get("avatar_seed", avatar_seed)),
	}


func _effective_spawn_interval() -> float:
	var mods: Dictionary = _get_active_modifiers()
	var speed_mult: float = float(mods.get("inbox_speed_mult", 1.0))
	if speed_mult <= 0.001:
		speed_mult = 1.0
	return maxf(0.1, spawn_interval / speed_mult)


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


func _find_inbox_index(instance_id: int) -> int:
	if instance_id < 0:
		return -1
	for i: int in range(inbox.size()):
		if int(inbox[i]["instance_id"]) == instance_id:
			return i
	return -1


func _is_message_in_inbox(message_id: String) -> bool:
	for entry: Dictionary in inbox:
		if str(entry["message_id"]) == message_id:
			return true
	return false


func _is_message_pending_followup(message_id: String) -> bool:
	for item: Dictionary in pending_followups:
		if str(item["message_id"]) == message_id:
			return true
	return false


func _is_character_in_inbox(character_id: String) -> bool:
	for entry: Dictionary in inbox:
		if str(entry["character_id"]) == character_id:
			return true
	return false
