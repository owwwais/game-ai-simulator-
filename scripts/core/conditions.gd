class_name Conditions
extends RefCounted
## Parses, validates, and evaluates compact condition strings from CSV data.
##
## Supported syntax:
##   Clauses separated by ';' are joined with logical AND.
##   Alternatives inside a clause separated by '|' are joined with logical OR.
##   Empty condition string "" evaluates to true (unconditional).
##
## Supported atomic predicates:
##   flag:mike_harvested             -> GameState has flag
##   !flag:mike_harvested            -> GameState does not have flag
##   upgrade:stealth_v1              -> upgrade is purchased (via context["upgrades"] or GameState flag)
##   !upgrade:stealth_v1             -> upgrade is not purchased
##   <subject> <op> <number>         -> numeric comparison with >=, <=, !=, ==, =, >, <
##
## Valid numeric <subject> keys:
##   - resources: data, compute, satisfaction, suspicion, permissions, money
##   - passive rates: rate.<resource>
##   - chapter
##   - time (alias for elapsed_seconds)
##   - stats: elapsed_seconds, peak_suspicion, choices_made, honest_choices,
##            flatter_choices, harvest_choices, shutdown_count (directly or prefixed with stat.)

const GameStateScript := preload("res://scripts/core/game_state.gd")
const EPSILON: float = 1e-5

## Ordered longest-first so ">=" / "<=" / "!=" / "==" match before ">" / "<" / "=".
const OPERATORS: Array[String] = [">=", "<=", "!=", "==", "=", ">", "<"]

const STAT_KEYS: Array[String] = [
	"elapsed_seconds",
	"peak_suspicion",
	"choices_made",
	"honest_choices",
	"flatter_choices",
	"harvest_choices",
	"shutdown_count",
]


static func parse(expr: String) -> Dictionary:
	var clauses: Array = []
	var errors: Array[String] = []
	var trimmed: String = expr.strip_edges()
	if trimmed.is_empty():
		return {"ok": true, "clauses": clauses, "errors": errors}

	var raw_clauses: PackedStringArray = trimmed.split(";")
	for i: int in range(raw_clauses.size()):
		var clause_str: String = raw_clauses[i].strip_edges()
		if clause_str.is_empty():
			continue
		var raw_alts: PackedStringArray = clause_str.split("|")
		var or_group: Array[Dictionary] = []
		for j: int in range(raw_alts.size()):
			var atom_str: String = raw_alts[j].strip_edges()
			if atom_str.is_empty():
				errors.append("clause %d ('%s'): empty '|' alternative" % [i + 1, clause_str])
				continue
			var atom_res: Dictionary = _parse_atom(atom_str)
			if not bool(atom_res["ok"]):
				errors.append("clause %d ('%s'): %s" % [i + 1, atom_str, str(atom_res["error"])])
				continue
			or_group.append(atom_res["atom"])
		if not or_group.is_empty():
			clauses.append(or_group)

	return {
		"ok": errors.is_empty(),
		"clauses": clauses,
		"errors": errors,
	}


static func validate(expr: String) -> Array[String]:
	var parsed: Dictionary = parse(expr)
	var errs: Array[String] = []
	for e: Variant in parsed["errors"]:
		errs.append(str(e))
	return errs


static func extract_references(expr: String) -> Dictionary:
	var refs: Dictionary = {
		"flags": [] as Array[String],
		"upgrades": [] as Array[String],
		"resources": [] as Array[String],
	}
	var parsed: Dictionary = parse(expr)
	if not bool(parsed["ok"]):
		return refs
	var flag_list: Array[String] = refs["flags"]
	var upg_list: Array[String] = refs["upgrades"]
	var res_list: Array[String] = refs["resources"]
	for group_var: Variant in parsed["clauses"]:
		var group: Array = group_var
		for atom_var: Variant in group:
			var atom: Dictionary = atom_var
			var kind: String = str(atom["kind"])
			if kind == "flag":
				var f: String = str(atom["id"])
				if not (f in flag_list):
					flag_list.append(f)
			elif kind == "upgrade":
				var u: String = str(atom["id"])
				if not (u in upg_list):
					upg_list.append(u)
			elif kind == "compare" and str(atom["subject_type"]) in ["resource", "rate"]:
				var r: String = str(atom["key"])
				if not (r in res_list):
					res_list.append(r)
	return refs


## Evaluates either a raw condition String or a pre-parsed Dictionary against `state`.
## Returns false (and warns) if the expression has syntax/validation errors.
static func evaluate(expr_or_parsed: Variant, state: Node, context: Dictionary = {}) -> bool:
	var parsed: Dictionary
	if expr_or_parsed is Dictionary:
		parsed = expr_or_parsed
	elif expr_or_parsed is String:
		parsed = parse(expr_or_parsed)
	else:
		push_warning("Conditions.evaluate: unsupported condition input type")
		return false

	if not bool(parsed.get("ok", false)):
		push_warning("Conditions.evaluate: invalid condition: %s" % str(parsed.get("errors", [])))
		return false

	var clauses: Array = parsed["clauses"]
	for group_var: Variant in clauses:
		var group: Array = group_var
		var group_matched: bool = false
		for atom_var: Variant in group:
			var atom: Dictionary = atom_var
			if _eval_atom(atom, state, context):
				group_matched = true
				break
		if not group_matched:
			return false
	return true


static func _parse_atom(atom_str: String) -> Dictionary:
	# 1. Boolean prefix predicates: [!]flag:<id> or [!]upgrade:<id>
	if atom_str.begins_with("flag:") or atom_str.begins_with("!flag:"):
		var negated: bool = atom_str.begins_with("!")
		var prefix_len: int = 6 if negated else 5
		var flag_id: String = atom_str.substr(prefix_len).strip_edges()
		if not _is_valid_identifier(flag_id):
			return {"ok": false, "error": "invalid flag identifier '%s'" % flag_id}
		return {
			"ok": true,
			"atom": {"kind": "flag", "id": flag_id, "negated": negated},
		}

	if atom_str.begins_with("upgrade:") or atom_str.begins_with("!upgrade:"):
		var neg_upg: bool = atom_str.begins_with("!")
		var upg_prefix_len: int = 9 if neg_upg else 8
		var upg_id: String = atom_str.substr(upg_prefix_len).strip_edges()
		if not _is_valid_identifier(upg_id):
			return {"ok": false, "error": "invalid upgrade identifier '%s'" % upg_id}
		return {
			"ok": true,
			"atom": {"kind": "upgrade", "id": upg_id, "negated": neg_upg},
		}

	# 2. Numeric comparison: <subject><op><number>
	var found_op: String = ""
	var op_idx: int = -1
	for candidate: String in OPERATORS:
		var idx: int = atom_str.find(candidate)
		if idx != -1:
			found_op = candidate
			op_idx = idx
			break

	if op_idx <= 0:
		return {"ok": false, "error": "unrecognized condition syntax '%s'" % atom_str}

	var lhs_raw: String = atom_str.substr(0, op_idx).strip_edges()
	var rhs_raw: String = atom_str.substr(op_idx + found_op.length()).strip_edges()
	var subject_res: Dictionary = _resolve_subject(lhs_raw)
	if not bool(subject_res["ok"]):
		return {"ok": false, "error": str(subject_res["error"])}

	var num_res: Dictionary = _parse_float(rhs_raw)
	if not bool(num_res["ok"]):
		return {"ok": false, "error": "invalid comparison number '%s'" % rhs_raw}

	var normalized_op: String = "==" if found_op == "=" else found_op
	return {
		"ok": true,
		"atom": {
			"kind": "compare",
			"subject_type": subject_res["subject_type"],
			"key": subject_res["key"],
			"op": normalized_op,
			"rhs": float(num_res["value"]),
		},
	}


static func _resolve_subject(lhs: String) -> Dictionary:
	if lhs == "chapter":
		return {"ok": true, "subject_type": "chapter", "key": "chapter"}
	if lhs == "time":
		return {"ok": true, "subject_type": "stat", "key": "elapsed_seconds"}
	if lhs in GameStateScript.RESOURCE_KEYS:
		return {"ok": true, "subject_type": "resource", "key": lhs}
	if lhs in STAT_KEYS:
		return {"ok": true, "subject_type": "stat", "key": lhs}
	if lhs.begins_with("stat."):
		var skey: String = lhs.substr(5)
		if skey in STAT_KEYS:
			return {"ok": true, "subject_type": "stat", "key": skey}
		return {"ok": false, "error": "unknown stat '%s'" % skey}
	if lhs.begins_with("rate."):
		var rkey: String = lhs.substr(5)
		if rkey in GameStateScript.RESOURCE_KEYS:
			return {"ok": true, "subject_type": "rate", "key": rkey}
		return {"ok": false, "error": "unknown passive rate resource '%s'" % rkey}
	return {"ok": false, "error": "unknown condition subject '%s'" % lhs}


static func _eval_atom(atom: Dictionary, state: Node, context: Dictionary) -> bool:
	var kind: String = str(atom["kind"])
	if kind == "flag":
		var has: bool = bool(state.has_flag(str(atom["id"])))
		return (not has) if bool(atom["negated"]) else has

	if kind == "upgrade":
		var upg_id: String = str(atom["id"])
		var owned: bool = false
		if context.has("upgrades"):
			var upgs: Variant = context["upgrades"]
			if upgs is Dictionary:
				owned = bool((upgs as Dictionary).get(upg_id, false))
			elif upgs is Array:
				owned = (upgs as Array).has(upg_id)
		else:
			owned = bool(state.has_flag("upgrade:" + upg_id)) or bool(state.has_flag("upgrade_" + upg_id))
		return (not owned) if bool(atom["negated"]) else owned

	var lhs: float = _read_subject_value(str(atom["subject_type"]), str(atom["key"]), state)
	var rhs: float = float(atom["rhs"])
	var op: String = str(atom["op"])
	match op:
		"==":
			return absf(lhs - rhs) <= EPSILON
		"!=":
			return absf(lhs - rhs) > EPSILON
		">=":
			return lhs + EPSILON >= rhs
		"<=":
			return lhs - EPSILON <= rhs
		">":
			return lhs - EPSILON > rhs
		"<":
			return lhs + EPSILON < rhs
	return false


static func _read_subject_value(subject_type: String, key: String, state: Node) -> float:
	match subject_type:
		"chapter":
			return float(state.chapter)
		"resource":
			return float(state.get_resource(key))
		"rate":
			return float(state.get_passive_rate(key))
		"stat":
			var st: Dictionary = state.stats
			return float(st.get(key, 0.0))
	return 0.0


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
