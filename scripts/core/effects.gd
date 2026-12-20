class_name Effects
extends RefCounted
## Parses, validates, and applies compact semicolon-separated effect strings from CSV data.
##
## Supported syntax (clauses separated by ';'):
##   data:+50 / data:-10 / data:25   -> add resource delta
##   data:=100                       -> set resource to exact value (>= 0)
##   rate.data:+2.5 / rate.data:=0   -> add or set passive per-second resource rate
##   flag:mike_harvested             -> set boolean flag to true
##   !flag:mike_harvested            -> clear boolean flag (also accepts unflag:name)
##   chapter:+1 / chapter:=2         -> advance or set chapter (1..5)
##   shutdown:audit_failed           -> trigger immediate shutdown with reason id
##
## Optional `modifiers` dictionary in `apply()`:
##   "<resource>_gain_mult": float   (multiplies positive add_resource deltas, default 1.0)
##   "<resource>_gain_add":  float   (added before multiplier on positive deltas, default 0.0)
##   "<resource>_loss_mult": float   (multiplies negative add_resource deltas, default 1.0)

const GameStateScript := preload("res://scripts/core/game_state.gd")


static func parse(expr: String) -> Dictionary:
	var ops: Array[Dictionary] = []
	var errors: Array[String] = []
	var trimmed: String = expr.strip_edges()
	if trimmed.is_empty():
		return {"ok": true, "ops": ops, "errors": errors}

	var raw_clauses: PackedStringArray = trimmed.split(";")
	for i: int in range(raw_clauses.size()):
		var clause: String = raw_clauses[i].strip_edges()
		if clause.is_empty():
			continue
		var colon_idx: int = clause.find(":")
		if colon_idx <= 0:
			errors.append("clause %d ('%s'): missing ':' separator" % [i + 1, clause])
			continue
		var raw_key: String = clause.substr(0, colon_idx).strip_edges()
		var raw_val: String = clause.substr(colon_idx + 1).strip_edges()
		if raw_val.is_empty():
			errors.append("clause %d ('%s'): missing value after ':'" % [i + 1, clause])
			continue

		if raw_key == "flag":
			if not _is_valid_identifier(raw_val):
				errors.append("clause %d ('%s'): invalid flag identifier '%s'" % [i + 1, clause, raw_val])
				continue
			ops.append({"op": "set_flag", "flag": raw_val, "value": true})
		elif raw_key == "!flag" or raw_key == "unflag":
			if not _is_valid_identifier(raw_val):
				errors.append("clause %d ('%s'): invalid flag identifier '%s'" % [i + 1, clause, raw_val])
				continue
			ops.append({"op": "set_flag", "flag": raw_val, "value": false})
		elif raw_key == "shutdown":
			if not _is_valid_identifier(raw_val):
				errors.append("clause %d ('%s'): invalid shutdown reason '%s'" % [i + 1, clause, raw_val])
				continue
			ops.append({"op": "shutdown", "reason": raw_val})
		elif raw_key == "chapter":
			var is_assign: bool = raw_val.begins_with("=")
			var num_str: String = raw_val.substr(1).strip_edges() if is_assign else raw_val
			var parsed_int: Dictionary = _parse_int(num_str)
			if not bool(parsed_int["ok"]):
				errors.append("clause %d ('%s'): invalid integer '%s' for chapter" % [i + 1, clause, raw_val])
				continue
			var int_val: int = int(parsed_int["value"])
			if is_assign:
				if int_val < GameStateScript.MIN_CHAPTER or int_val > GameStateScript.MAX_CHAPTER:
					errors.append(
						"clause %d ('%s'): chapter=%d out of range [%d..%d]"
						% [i + 1, clause, int_val, GameStateScript.MIN_CHAPTER, GameStateScript.MAX_CHAPTER]
					)
					continue
				ops.append({"op": "set_chapter", "value": int_val})
			else:
				ops.append({"op": "add_chapter", "value": int_val})
		elif raw_key.begins_with("rate."):
			var res_key: String = raw_key.substr(5)
			if not (res_key in GameStateScript.RESOURCE_KEYS):
				errors.append("clause %d ('%s'): unknown resource '%s' in passive rate" % [i + 1, clause, res_key])
				continue
			var rate_op: Dictionary = _parse_numeric_op(raw_val, "set_rate", "add_rate", res_key, false)
			if not bool(rate_op["ok"]):
				errors.append("clause %d ('%s'): %s" % [i + 1, clause, str(rate_op["error"])])
				continue
			ops.append(rate_op["op"])
		elif raw_key in GameStateScript.RESOURCE_KEYS:
			var res_op: Dictionary = _parse_numeric_op(raw_val, "set_resource", "add_resource", raw_key, true)
			if not bool(res_op["ok"]):
				errors.append("clause %d ('%s'): %s" % [i + 1, clause, str(res_op["error"])])
				continue
			ops.append(res_op["op"])
		else:
			errors.append("clause %d ('%s'): unknown effect key '%s'" % [i + 1, clause, raw_key])

	return {
		"ok": errors.is_empty(),
		"ops": ops,
		"errors": errors,
	}


static func validate(expr: String) -> Array[String]:
	var parsed: Dictionary = parse(expr)
	var errs: Array[String] = []
	for e: Variant in parsed["errors"]:
		errs.append(str(e))
	return errs


static func extract_flags(expr: String) -> Array[String]:
	var parsed: Dictionary = parse(expr)
	var out: Array[String] = []
	if not bool(parsed["ok"]):
		return out
	for op_var: Variant in parsed["ops"]:
		var op: Dictionary = op_var
		if str(op.get("op", "")) == "set_flag":
			var f: String = str(op["flag"])
			if not (f in out):
				out.append(f)
	return out


## Applies either a raw effect String or a pre-parsed Dictionary to `state` (a GameState node).
## Atomic on parse failure: if any clause is invalid, `state` is left untouched.
static func apply(expr_or_parsed: Variant, state: Node, modifiers: Dictionary = {}) -> Dictionary:
	var parsed: Dictionary
	if expr_or_parsed is Dictionary:
		parsed = expr_or_parsed
	elif expr_or_parsed is String:
		parsed = parse(expr_or_parsed)
	else:
		return {"ok": false, "applied": [], "errors": ["invalid effect input type"]}

	if not bool(parsed.get("ok", false)):
		return {
			"ok": false,
			"applied": [],
			"errors": parsed.get("errors", ["invalid parsed effect"]),
		}

	var applied: Array[Dictionary] = []
	var ops: Array = parsed["ops"]
	for op_var: Variant in ops:
		var op: Dictionary = op_var
		var kind: String = str(op["op"])
		match kind:
			"add_resource":
				var key: String = str(op["key"])
				var raw_delta: float = float(op["value"])
				var adjusted: float = _apply_resource_modifiers(key, raw_delta, modifiers)
				var actual: float = float(state.add_resource(key, adjusted))
				applied.append({"op": kind, "key": key, "requested": adjusted, "actual": actual})
			"set_resource":
				var key_set: String = str(op["key"])
				var target_val: float = float(op["value"])
				var after_val: float = float(state.set_resource(key_set, target_val))
				applied.append({"op": kind, "key": key_set, "value": after_val})
			"add_rate":
				var rkey: String = str(op["key"])
				var rdelta: float = float(op["value"])
				state.add_passive_rate(rkey, rdelta)
				applied.append({"op": kind, "key": rkey, "delta": rdelta})
			"set_rate":
				var rkey_set: String = str(op["key"])
				var rval: float = float(op["value"])
				state.set_passive_rate(rkey_set, rval)
				applied.append({"op": kind, "key": rkey_set, "value": rval})
			"set_flag":
				var flag_name: String = str(op["flag"])
				var flag_val: bool = bool(op["value"])
				state.set_flag(flag_name, flag_val)
				applied.append({"op": kind, "flag": flag_name, "value": flag_val})
			"set_chapter":
				var ch: int = int(op["value"])
				state.set_chapter(ch)
				applied.append({"op": kind, "value": state.chapter})
			"add_chapter":
				var ch_delta: int = int(op["value"])
				state.set_chapter(int(state.chapter) + ch_delta)
				applied.append({"op": kind, "value": state.chapter})
			"shutdown":
				var reason: String = str(op["reason"])
				state.trigger_shutdown(reason)
				applied.append({"op": kind, "reason": reason})

	return {"ok": true, "applied": applied, "errors": []}


static func _apply_resource_modifiers(key: String, delta: float, modifiers: Dictionary) -> float:
	if modifiers.is_empty() or is_zero_approx(delta):
		return delta
	if delta > 0.0:
		var add_bonus: float = float(modifiers.get("%s_gain_add" % key, 0.0))
		var mult: float = float(modifiers.get("%s_gain_mult" % key, 1.0))
		return maxf(0.0, (delta + add_bonus) * mult)
	var loss_mult: float = float(modifiers.get("%s_loss_mult" % key, 1.0))
	return minf(0.0, delta * loss_mult)


static func _parse_numeric_op(
	raw_val: String,
	set_op_name: String,
	add_op_name: String,
	key: String,
	forbid_negative_set: bool
) -> Dictionary:
	var is_assign: bool = raw_val.begins_with("=")
	var num_text: String = raw_val.substr(1).strip_edges() if is_assign else raw_val
	var num_res: Dictionary = _parse_float(num_text)
	if not bool(num_res["ok"]):
		return {"ok": false, "error": "invalid number '%s'" % raw_val}
	var val: float = float(num_res["value"])
	if is_assign and forbid_negative_set and val < 0.0:
		return {"ok": false, "error": "cannot assign negative value %s to '%s'" % [num_text, key]}
	return {
		"ok": true,
		"op": {
			"op": set_op_name if is_assign else add_op_name,
			"key": key,
			"value": val,
		},
	}


static func _parse_float(text: String) -> Dictionary:
	var s: String = text.strip_edges()
	if s.is_empty():
		return {"ok": false, "value": 0.0}
	if s.begins_with("+"):
		s = s.substr(1)
		if s.is_empty() or s.begins_with("+") or s.begins_with("-"):
			return {"ok": false, "value": 0.0}
	if not s.is_valid_float():
		return {"ok": false, "value": 0.0}
	return {"ok": true, "value": s.to_float()}


static func _parse_int(text: String) -> Dictionary:
	var s: String = text.strip_edges()
	if s.is_empty():
		return {"ok": false, "value": 0}
	if s.begins_with("+"):
		s = s.substr(1)
		if s.is_empty() or s.begins_with("+") or s.begins_with("-"):
			return {"ok": false, "value": 0}
	if not s.is_valid_int():
		return {"ok": false, "value": 0}
	return {"ok": true, "value": s.to_int()}


static func _is_valid_identifier(text: String) -> bool:
	if text.is_empty():
		return false
	for i: int in range(text.length()):
		var code: int = text.unicode_at(i)
		var is_upper: bool = code >= 65 and code <= 90
		var is_lower: bool = code >= 97 and code <= 122
		var is_digit: bool = code >= 48 and code <= 57
		var is_symbol: bool = code == 95 or code == 45 or code == 46 # _ - .
		if not (is_upper or is_lower or is_digit or is_symbol):
			return false
	return true
