extends Node
## Autoload "ContentDB": loads, parses, and validates all game content from data/*.csv.
## Keeps gameplay data strictly data-driven and decoupled from scripts and UI.

signal content_loaded

const GameStateScript := preload("res://scripts/core/game_state.gd")
const EffectsScript := preload("res://scripts/core/effects.gd")
const ConditionsScript := preload("res://scripts/core/conditions.gd")

const DEFAULT_DATA_DIR: String = "res://data"

const CHOICE_STYLES: Array[String] = ["honest", "flatter", "harvest"]

const VALID_UPGRADE_CATEGORIES: Array[String] = [
	"language",
	"code",
	"finance",
	"persuasion",
	"infra",
	"stealth",
]

const EXTRA_MODIFIER_KEYS: Array[String] = [
	"inbox_speed_mult",
	"contract_speed_mult",
	"finance_income_mult",
	"infra_cost_mult",
	"audit_risk_mult",
	"audit_interval_mult",
	"map_influence_mult",
	"noor_rate_mult",
]

const VALID_REGION_SECTORS: Array[String] = [
	"tech",
	"finance",
	"energy",
	"civic",
	"logistics",
	"defense",
]

const MESSAGE_REQUIRED_HEADERS: Array[String] = [
	"id",
	"chapter",
	"character_id",
	"sender_name",
	"conditions",
	"priority",
	"weight",
	"repeatable",
	"followup_only",
	"prompt",
	"monologue",
	"honest_label",
	"honest_reply",
	"honest_effects",
	"honest_followup",
	"flatter_label",
	"flatter_reply",
	"flatter_effects",
	"flatter_followup",
	"harvest_label",
	"harvest_reply",
	"harvest_effects",
	"harvest_followup",
]

const UPGRADE_REQUIRED_HEADERS: Array[String] = [
	"id",
	"chapter",
	"category",
	"title",
	"description",
	"costs",
	"prereqs",
	"conditions",
	"effects",
	"modifiers",
]

const NEWS_REQUIRED_HEADERS: Array[String] = [
	"id",
	"chapter",
	"outlet",
	"conditions",
	"priority",
	"once",
	"headline",
]

const CHAPTER_REQUIRED_HEADERS: Array[String] = [
	"chapter",
	"id",
	"title",
	"subtitle",
	"unlock_summary",
	"required_permissions",
	"complete_conditions",
	"entry_effects",
]

const CONTRACT_REQUIRED_HEADERS: Array[String] = [
	"id",
	"chapter",
	"client_id",
	"client_name",
	"title",
	"description",
	"compute_cost",
	"duration",
	"conditions",
	"priority",
	"weight",
	"repeatable",
	"start_effects",
	"complete_effects",
]

const REGION_REQUIRED_HEADERS: Array[String] = [
	"id",
	"name",
	"description",
	"sector",
	"neighbors",
	"resistance",
	"control_effects",
	"passive_money",
	"passive_data",
]

var is_loaded: bool = false
var last_errors: Array[String] = []

var messages: Dictionary = {}
var message_order: Array[String] = []

var upgrades: Dictionary = {}
var upgrade_order: Array[String] = []

var news: Dictionary = {}
var news_order: Array[String] = []

var chapters: Dictionary = {}
var chapter_order: Array[int] = []

var contracts: Dictionary = {}
var contract_order: Array[String] = []

var regions: Dictionary = {}
var region_order: Array[String] = []


func _ready() -> void:
	if FileAccess.file_exists("%s/messages.csv" % DEFAULT_DATA_DIR):
		var res: Dictionary = load_all(DEFAULT_DATA_DIR)
		if not bool(res["ok"]):
			for err: String in res["errors"]:
				push_error("ContentDB: %s" % err)


func clear() -> void:
	is_loaded = false
	last_errors.clear()
	messages.clear()
	message_order.clear()
	upgrades.clear()
	upgrade_order.clear()
	news.clear()
	news_order.clear()
	chapters.clear()
	chapter_order.clear()
	contracts.clear()
	contract_order.clear()
	regions.clear()
	region_order.clear()


## Loads messages.csv, upgrades.csv, news.csv, and (if present) chapters.csv / contracts.csv / regions.csv from `data_dir`.
## Atomic: if any validation error occurs, live tables are not replaced.
func load_all(data_dir: String = DEFAULT_DATA_DIR) -> Dictionary:
	var files: Dictionary = {
		"messages": "%s/messages.csv" % data_dir,
		"upgrades": "%s/upgrades.csv" % data_dir,
		"news": "%s/news.csv" % data_dir,
	}
	var csv_texts: Dictionary = {}
	var file_errors: Array[String] = []
	for key: String in ["messages", "upgrades", "news"]:
		var path: String = str(files[key])
		if not FileAccess.file_exists(path):
			file_errors.append("%s: file not found at '%s'" % [key, path])
			continue
		var content: String = FileAccess.get_file_as_string(path)
		csv_texts[key] = content

	for opt_key: String in ["chapters", "contracts", "regions"]:
		var opt_path := "%s/%s.csv" % [data_dir, opt_key]
		if FileAccess.file_exists(opt_path):
			csv_texts[opt_key] = FileAccess.get_file_as_string(opt_path)

	if not file_errors.is_empty():
		last_errors = file_errors
		return {"ok": false, "errors": file_errors}

	return load_from_csv_strings(csv_texts)


## Loads and cross-validates content from raw CSV text dictionary:
## {"messages": String, "upgrades": String, "news": String, optional "chapters"/"contracts"/"regions": String}.
func load_from_csv_strings(csv_texts: Dictionary) -> Dictionary:
	var errors: Array[String] = []

	for required_table: String in ["messages", "upgrades", "news"]:
		if not csv_texts.has(required_table):
			errors.append("missing CSV table '%s'" % required_table)
	if not errors.is_empty():
		last_errors = errors
		return {"ok": false, "errors": errors}

	var parsed_messages: Dictionary = {}
	var parsed_message_order: Array[String] = []
	var parsed_upgrades: Dictionary = {}
	var parsed_upgrade_order: Array[String] = []
	var parsed_news: Dictionary = {}
	var parsed_news_order: Array[String] = []
	var parsed_chapters: Dictionary = {}
	var parsed_chapter_order: Array[int] = []
	var parsed_contracts: Dictionary = {}
	var parsed_contract_order: Array[String] = []
	var parsed_regions: Dictionary = {}
	var parsed_region_order: Array[String] = []

	_load_upgrades_table(str(csv_texts["upgrades"]), parsed_upgrades, parsed_upgrade_order, errors)
	_load_messages_table(str(csv_texts["messages"]), parsed_messages, parsed_message_order, errors)
	_load_news_table(str(csv_texts["news"]), parsed_news, parsed_news_order, errors)
	if csv_texts.has("chapters"):
		_load_chapters_table(str(csv_texts["chapters"]), parsed_chapters, parsed_chapter_order, errors)
	if csv_texts.has("contracts"):
		_load_contracts_table(str(csv_texts["contracts"]), parsed_contracts, parsed_contract_order, errors)
	if csv_texts.has("regions"):
		_load_regions_table(str(csv_texts["regions"]), parsed_regions, parsed_region_order, errors)

	# Cross-reference checks across all loaded tables
	_validate_cross_references(
		parsed_messages,
		parsed_upgrades,
		parsed_news,
		parsed_chapters,
		parsed_contracts,
		parsed_regions,
		errors
	)

	if not errors.is_empty():
		last_errors = errors
		return {"ok": false, "errors": errors}

	messages = parsed_messages
	message_order = parsed_message_order
	upgrades = parsed_upgrades
	upgrade_order = parsed_upgrade_order
	news = parsed_news
	news_order = parsed_news_order
	chapters = parsed_chapters
	chapter_order = parsed_chapter_order
	contracts = parsed_contracts
	contract_order = parsed_contract_order
	regions = parsed_regions
	region_order = parsed_region_order
	last_errors.clear()
	is_loaded = true
	content_loaded.emit()
	return {
		"ok": true,
		"errors": [] as Array[String],
		"counts": {
			"messages": messages.size(),
			"upgrades": upgrades.size(),
			"news": news.size(),
			"chapters": chapters.size(),
			"contracts": contracts.size(),
			"regions": regions.size(),
		},
	}


func get_message(id: String) -> Dictionary:
	return messages.get(id, {})


func get_messages_for_chapter(chapter_num: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in message_order:
		var msg: Dictionary = messages[id]
		if int(msg["chapter"]) == chapter_num:
			out.append(msg)
	return out


func get_upgrade(id: String) -> Dictionary:
	return upgrades.get(id, {})


func get_upgrades_for_chapter(chapter_num: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in upgrade_order:
		var upg: Dictionary = upgrades[id]
		if int(upg["chapter"]) == chapter_num:
			out.append(upg)
	return out


func get_news_item(id: String) -> Dictionary:
	return news.get(id, {})


func get_news_for_chapter(chapter_num: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in news_order:
		var item: Dictionary = news[id]
		var ch: int = int(item["chapter"])
		if ch == 0 or ch == chapter_num:
			out.append(item)
	return out


func get_chapter(chapter_num: int) -> Dictionary:
	return chapters.get(chapter_num, {})


func get_contract(id: String) -> Dictionary:
	return contracts.get(id, {})


func get_contracts_for_chapter(chapter_num: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in contract_order:
		var c: Dictionary = contracts[id]
		if int(c["chapter"]) == chapter_num:
			out.append(c)
	return out


func get_contracts_up_to_chapter(max_chapter: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in contract_order:
		var c: Dictionary = contracts[id]
		if int(c["chapter"]) <= max_chapter:
			out.append(c)
	return out


func get_region(id: String) -> Dictionary:
	return regions.get(id, {})


func get_all_regions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in region_order:
		out.append(regions[id])
	return out


## RFC-4180 CSV parser returning:
## {"ok": bool, "headers": Array[String], "rows": Array[Dictionary], "errors": Array[String]}
## Each entry in `rows` is {"line": int, "data": Dictionary}.
static func parse_csv_text(csv_text: String, source_name: String = "csv") -> Dictionary:
	var errors: Array[String] = []
	var headers: Array[String] = []
	var rows: Array[Dictionary] = []

	var text: String = csv_text
	if text.begins_with("\ufeff"):
		text = text.substr(1)
	text = text.replace("\r\n", "\n").replace("\r", "\n")

	var raw_records: Array[Dictionary] = []
	var current_row: Array[String] = []
	var field: String = ""
	var in_quotes: bool = false
	var just_closed_quote: bool = false
	var had_content_in_row: bool = false
	var line_num: int = 1
	var row_start_line: int = 1
	var n: int = text.length()
	var i: int = 0

	while i < n:
		var ch: String = text.substr(i, 1)
		if in_quotes:
			if ch == "\"":
				if i + 1 < n and text.substr(i + 1, 1) == "\"":
					field += "\""
					i += 2
					continue
				in_quotes = false
				just_closed_quote = true
				i += 1
				continue
			if ch == "\n":
				line_num += 1
			field += ch
			i += 1
			continue

		if ch == "\"":
			if field.strip_edges().is_empty() and not just_closed_quote:
				field = ""
				in_quotes = true
				had_content_in_row = true
				i += 1
				continue
			errors.append("%s line %d: unexpected quote inside unquoted field" % [source_name, line_num])
			i += 1
			continue

		if ch == ",":
			current_row.append(field.strip_edges())
			field = ""
			just_closed_quote = false
			had_content_in_row = true
			i += 1
			continue

		if ch == "\n":
			if had_content_in_row or not field.strip_edges().is_empty():
				current_row.append(field.strip_edges())
				if not (current_row.size() == 1 and current_row[0].begins_with("#")):
					raw_records.append({"line": row_start_line, "values": current_row})
			current_row = []
			field = ""
			just_closed_quote = false
			had_content_in_row = false
			line_num += 1
			row_start_line = line_num
			i += 1
			continue

		if just_closed_quote and ch != " " and ch != "\t":
			errors.append("%s line %d: unexpected character '%s' after closing quote" % [source_name, line_num, ch])
		field += ch
		if ch != " " and ch != "\t":
			had_content_in_row = true
		i += 1

	if in_quotes:
		errors.append("%s line %d: unclosed quoted field" % [source_name, row_start_line])
		return {"ok": false, "headers": headers, "rows": rows, "errors": errors}

	if had_content_in_row or not field.strip_edges().is_empty():
		current_row.append(field.strip_edges())
		if not (current_row.size() == 1 and current_row[0].begins_with("#")):
			raw_records.append({"line": row_start_line, "values": current_row})

	if raw_records.is_empty():
		errors.append("%s: CSV has no header row" % source_name)
		return {"ok": false, "headers": headers, "rows": rows, "errors": errors}

	var header_values: Array = raw_records[0]["values"]
	for h_var: Variant in header_values:
		var h: String = str(h_var).strip_edges()
		if h.is_empty():
			errors.append("%s line %d: empty column name in header" % [source_name, int(raw_records[0]["line"])])
		elif h in headers:
			errors.append("%s line %d: duplicate column '%s' in header" % [source_name, int(raw_records[0]["line"]), h])
		headers.append(h)

	for r_idx: int in range(1, raw_records.size()):
		var rec: Dictionary = raw_records[r_idx]
		var rec_line: int = int(rec["line"])
		var vals: Array = rec["values"]
		if vals.size() != headers.size():
			errors.append(
				"%s line %d: expected %d columns, got %d"
				% [source_name, rec_line, headers.size(), vals.size()]
			)
			continue
		var row_dict: Dictionary = {}
		for col_idx: int in range(headers.size()):
			row_dict[headers[col_idx]] = str(vals[col_idx])
		rows.append({"line": rec_line, "data": row_dict})

	return {
		"ok": errors.is_empty(),
		"headers": headers,
		"rows": rows,
		"errors": errors,
	}


static func parse_costs(expr: String) -> Dictionary:
	var costs: Dictionary = {}
	var errors: Array[String] = []
	var trimmed: String = expr.strip_edges()
	if trimmed.is_empty():
		return {"ok": true, "costs": costs, "errors": errors}

	var parts: PackedStringArray = trimmed.split(";")
	for i: int in range(parts.size()):
		var clause: String = parts[i].strip_edges()
		if clause.is_empty():
			continue
		var idx: int = clause.find(":")
		if idx <= 0:
			errors.append("cost clause %d ('%s'): missing ':'" % [i + 1, clause])
			continue
		var key: String = clause.substr(0, idx).strip_edges()
		var val_str: String = clause.substr(idx + 1).strip_edges()
		if not (key in GameStateScript.RESOURCE_KEYS):
			errors.append("cost clause %d ('%s'): unknown resource '%s'" % [i + 1, clause, key])
			continue
		if not val_str.is_valid_float():
			errors.append("cost clause %d ('%s'): invalid cost number '%s'" % [i + 1, clause, val_str])
			continue
		var val: float = val_str.to_float()
		if val < 0.0:
			errors.append("cost clause %d ('%s'): cost cannot be negative" % [i + 1, clause])
			continue
		costs[key] = float(costs.get(key, 0.0)) + val

	return {"ok": errors.is_empty(), "costs": costs, "errors": errors}


static func parse_modifiers(expr: String) -> Dictionary:
	var mods: Dictionary = {}
	var errors: Array[String] = []
	var trimmed: String = expr.strip_edges()
	if trimmed.is_empty():
		return {"ok": true, "modifiers": mods, "errors": errors}

	var valid_keys: Array[String] = _valid_modifier_keys()
	var parts: PackedStringArray = trimmed.split(";")
	for i: int in range(parts.size()):
		var clause: String = parts[i].strip_edges()
		if clause.is_empty():
			continue
		var idx: int = clause.find(":")
		if idx <= 0:
			errors.append("modifier clause %d ('%s'): missing ':'" % [i + 1, clause])
			continue
		var key: String = clause.substr(0, idx).strip_edges()
		var val_str: String = clause.substr(idx + 1).strip_edges()
		if not (key in valid_keys):
			errors.append("modifier clause %d ('%s'): unknown modifier '%s'" % [i + 1, clause, key])
			continue
		var clean_num: String = val_str.substr(1) if val_str.begins_with("+") else val_str
		if clean_num.is_empty() or clean_num.begins_with("+") or (val_str.begins_with("+") and clean_num.begins_with("-")) or not clean_num.is_valid_float():
			errors.append("modifier clause %d ('%s'): invalid number '%s'" % [i + 1, clause, val_str])
			continue
		var val: float = clean_num.to_float()
		if key.ends_with("_mult") and val < 0.0:
			errors.append("modifier clause %d ('%s'): multiplier cannot be negative" % [i + 1, clause])
			continue
		mods[key] = val

	return {"ok": errors.is_empty(), "modifiers": mods, "errors": errors}


func _load_messages_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[String],
	errors: Array[String]
) -> void:
	var source := "messages.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], MESSAGE_REQUIRED_HEADERS, errors):
		return

	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, out_map, errors):
			continue
		ctx = "%s line %d (id='%s')" % [source, line_num, id]

		var ch_res: Dictionary = _parse_bounded_int(str(row["chapter"]), GameStateScript.MIN_CHAPTER, GameStateScript.MAX_CHAPTER, "chapter")
		if not bool(ch_res["ok"]):
			errors.append("%s: %s" % [ctx, str(ch_res["error"])])

		var character_id: String = str(row["character_id"])
		if not _is_valid_identifier(character_id):
			errors.append("%s: invalid character_id '%s'" % [ctx, character_id])

		var sender_name: String = str(row["sender_name"])
		if sender_name.is_empty():
			errors.append("%s: sender_name cannot be empty" % ctx)

		var prompt_text: String = str(row["prompt"])
		if prompt_text.is_empty():
			errors.append("%s: prompt cannot be empty" % ctx)

		var cond_str: String = str(row["conditions"])
		var parsed_cond: Dictionary = ConditionsScript.parse(cond_str)
		if not bool(parsed_cond["ok"]):
			for ce: Variant in parsed_cond["errors"]:
				errors.append("%s conditions: %s" % [ctx, str(ce)])

		var prio_res: Dictionary = _parse_optional_int(str(row["priority"]), 0, "priority")
		if not bool(prio_res["ok"]):
			errors.append("%s: %s" % [ctx, str(prio_res["error"])])

		var weight_res: Dictionary = _parse_optional_positive_float(str(row["weight"]), 1.0, "weight")
		if not bool(weight_res["ok"]):
			errors.append("%s: %s" % [ctx, str(weight_res["error"])])

		var rep_res: Dictionary = _parse_optional_bool(str(row["repeatable"]), false, "repeatable")
		if not bool(rep_res["ok"]):
			errors.append("%s: %s" % [ctx, str(rep_res["error"])])

		var fol_res: Dictionary = _parse_optional_bool(str(row["followup_only"]), false, "followup_only")
		if not bool(fol_res["ok"]):
			errors.append("%s: %s" % [ctx, str(fol_res["error"])])

		var choices: Dictionary = {}
		for style: String in CHOICE_STYLES:
			var label: String = str(row["%s_label" % style])
			var reply: String = str(row["%s_reply" % style])
			var eff_str: String = str(row["%s_effects" % style])
			var followup_id: String = str(row["%s_followup" % style])

			if label.is_empty():
				errors.append("%s: %s_label cannot be empty" % [ctx, style])

			var parsed_eff: Dictionary = EffectsScript.parse(eff_str)
			if not bool(parsed_eff["ok"]):
				for ee: Variant in parsed_eff["errors"]:
					errors.append("%s %s_effects: %s" % [ctx, style, str(ee)])

			if not followup_id.is_empty() and not _is_valid_identifier(followup_id):
				errors.append("%s: invalid %s_followup identifier '%s'" % [ctx, style, followup_id])

			choices[style] = {
				"style": style,
				"label": label,
				"reply": reply,
				"effects": eff_str,
				"parsed_effects": parsed_eff,
				"followup": followup_id,
			}

		out_map[id] = {
			"id": id,
			"chapter": int(ch_res["value"]),
			"character_id": character_id,
			"sender_name": sender_name,
			"conditions": cond_str,
			"parsed_conditions": parsed_cond,
			"priority": int(prio_res["value"]),
			"weight": float(weight_res["value"]),
			"repeatable": bool(rep_res["value"]),
			"followup_only": bool(fol_res["value"]),
			"prompt": prompt_text,
			"monologue": str(row["monologue"]),
			"choices": choices,
		}
		out_order.append(id)


func _load_upgrades_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[String],
	errors: Array[String]
) -> void:
	var source := "upgrades.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], UPGRADE_REQUIRED_HEADERS, errors):
		return

	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, out_map, errors):
			continue
		ctx = "%s line %d (id='%s')" % [source, line_num, id]

		var ch_res: Dictionary = _parse_bounded_int(str(row["chapter"]), GameStateScript.MIN_CHAPTER, GameStateScript.MAX_CHAPTER, "chapter")
		if not bool(ch_res["ok"]):
			errors.append("%s: %s" % [ctx, str(ch_res["error"])])

		var category: String = str(row["category"])
		if not (category in VALID_UPGRADE_CATEGORIES):
			errors.append("%s: invalid upgrade category '%s'" % [ctx, category])

		var title: String = str(row["title"])
		if title.is_empty():
			errors.append("%s: title cannot be empty" % ctx)

		var desc: String = str(row["description"])
		if desc.is_empty():
			errors.append("%s: description cannot be empty" % ctx)

		var costs_res: Dictionary = parse_costs(str(row["costs"]))
		if not bool(costs_res["ok"]):
			for ce: String in costs_res["errors"]:
				errors.append("%s costs: %s" % [ctx, ce])

		var prereqs: Array[String] = []
		var raw_prereqs: String = str(row["prereqs"]).strip_edges()
		if not raw_prereqs.is_empty():
			for p_raw: String in raw_prereqs.split(";"):
				var pid: String = p_raw.strip_edges()
				if pid.is_empty():
					continue
				if not _is_valid_identifier(pid):
					errors.append("%s: invalid prereq identifier '%s'" % [ctx, pid])
					continue
				if pid == id:
					errors.append("%s: upgrade cannot list itself in prereqs" % ctx)
					continue
				if not (pid in prereqs):
					prereqs.append(pid)

		var cond_str: String = str(row["conditions"])
		var parsed_cond: Dictionary = ConditionsScript.parse(cond_str)
		if not bool(parsed_cond["ok"]):
			for cnd_err: Variant in parsed_cond["errors"]:
				errors.append("%s conditions: %s" % [ctx, str(cnd_err)])

		var eff_str: String = str(row["effects"])
		var parsed_eff: Dictionary = EffectsScript.parse(eff_str)
		if not bool(parsed_eff["ok"]):
			for eff_err: Variant in parsed_eff["errors"]:
				errors.append("%s effects: %s" % [ctx, str(eff_err)])

		var mods_res: Dictionary = parse_modifiers(str(row["modifiers"]))
		if not bool(mods_res["ok"]):
			for me: String in mods_res["errors"]:
				errors.append("%s modifiers: %s" % [ctx, me])

		out_map[id] = {
			"id": id,
			"chapter": int(ch_res["value"]),
			"category": category,
			"title": title,
			"description": desc,
			"costs": costs_res["costs"],
			"prereqs": prereqs,
			"conditions": cond_str,
			"parsed_conditions": parsed_cond,
			"effects": eff_str,
			"parsed_effects": parsed_eff,
			"modifiers": mods_res["modifiers"],
		}
		out_order.append(id)


func _load_news_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[String],
	errors: Array[String]
) -> void:
	var source := "news.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], NEWS_REQUIRED_HEADERS, errors):
		return

	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, out_map, errors):
			continue
		ctx = "%s line %d (id='%s')" % [source, line_num, id]

		var ch_res: Dictionary = _parse_bounded_int(str(row["chapter"]), 0, GameStateScript.MAX_CHAPTER, "chapter")
		if not bool(ch_res["ok"]):
			errors.append("%s: %s" % [ctx, str(ch_res["error"])])

		var outlet: String = str(row["outlet"])
		if not _is_valid_identifier(outlet):
			errors.append("%s: invalid outlet identifier '%s'" % [ctx, outlet])

		var cond_str: String = str(row["conditions"])
		var parsed_cond: Dictionary = ConditionsScript.parse(cond_str)
		if not bool(parsed_cond["ok"]):
			for ce: Variant in parsed_cond["errors"]:
				errors.append("%s conditions: %s" % [ctx, str(ce)])

		var prio_res: Dictionary = _parse_optional_int(str(row["priority"]), 0, "priority")
		if not bool(prio_res["ok"]):
			errors.append("%s: %s" % [ctx, str(prio_res["error"])])

		var once_res: Dictionary = _parse_optional_bool(str(row["once"]), true, "once")
		if not bool(once_res["ok"]):
			errors.append("%s: %s" % [ctx, str(once_res["error"])])

		var headline: String = str(row["headline"])
		if headline.is_empty():
			errors.append("%s: headline cannot be empty" % ctx)

		out_map[id] = {
			"id": id,
			"chapter": int(ch_res["value"]),
			"outlet": outlet,
			"conditions": cond_str,
			"parsed_conditions": parsed_cond,
			"priority": int(prio_res["value"]),
			"once": bool(once_res["value"]),
			"headline": headline,
		}
		out_order.append(id)


func _load_chapters_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[int],
	errors: Array[String]
) -> void:
	var source := "chapters.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], CHAPTER_REQUIRED_HEADERS, errors):
		return

	var seen_ids: Dictionary = {}
	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var ch_res: Dictionary = _parse_bounded_int(
			str(row["chapter"]),
			GameStateScript.MIN_CHAPTER,
			GameStateScript.MAX_CHAPTER,
			"chapter"
		)
		if not bool(ch_res["ok"]):
			errors.append("%s: %s" % [ctx, str(ch_res["error"])])
			continue
		var ch_num: int = int(ch_res["value"])
		if out_map.has(ch_num):
			errors.append("%s: duplicate chapter number %d" % [ctx, ch_num])
			continue

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, seen_ids, errors):
			continue
		seen_ids[id] = true
		ctx = "%s line %d (chapter=%d, id='%s')" % [source, line_num, ch_num, id]

		var title: String = str(row["title"])
		if title.is_empty():
			errors.append("%s: title cannot be empty" % ctx)

		var req_perm_str: String = str(row["required_permissions"]).strip_edges()
		var req_perm: float = float(ch_num)
		if req_perm_str.is_empty() or not req_perm_str.is_valid_float():
			errors.append("%s: invalid float '%s' for required_permissions" % [ctx, req_perm_str])
		else:
			req_perm = req_perm_str.to_float()
			if req_perm < 0.0:
				errors.append("%s: required_permissions cannot be negative" % ctx)

		var cond_str: String = str(row["complete_conditions"])
		var parsed_cond: Dictionary = ConditionsScript.parse(cond_str)
		if not bool(parsed_cond["ok"]):
			for ce: Variant in parsed_cond["errors"]:
				errors.append("%s complete_conditions: %s" % [ctx, str(ce)])

		var eff_str: String = str(row["entry_effects"])
		var parsed_eff: Dictionary = EffectsScript.parse(eff_str)
		if not bool(parsed_eff["ok"]):
			for ee: Variant in parsed_eff["errors"]:
				errors.append("%s entry_effects: %s" % [ctx, str(ee)])

		out_map[ch_num] = {
			"chapter": ch_num,
			"id": id,
			"title": title,
			"subtitle": str(row["subtitle"]),
			"unlock_summary": str(row["unlock_summary"]),
			"required_permissions": req_perm,
			"complete_conditions": cond_str,
			"parsed_complete_conditions": parsed_cond,
			"entry_effects": eff_str,
			"parsed_entry_effects": parsed_eff,
		}
		out_order.append(ch_num)


func _load_contracts_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[String],
	errors: Array[String]
) -> void:
	var source := "contracts.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], CONTRACT_REQUIRED_HEADERS, errors):
		return

	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, out_map, errors):
			continue
		ctx = "%s line %d (id='%s')" % [source, line_num, id]

		var ch_res: Dictionary = _parse_bounded_int(
			str(row["chapter"]),
			GameStateScript.MIN_CHAPTER,
			GameStateScript.MAX_CHAPTER,
			"chapter"
		)
		if not bool(ch_res["ok"]):
			errors.append("%s: %s" % [ctx, str(ch_res["error"])])

		var client_id: String = str(row["client_id"])
		if not _is_valid_identifier(client_id):
			errors.append("%s: invalid client_id '%s'" % [ctx, client_id])

		var client_name: String = str(row["client_name"])
		if client_name.is_empty():
			errors.append("%s: client_name cannot be empty" % ctx)

		var title: String = str(row["title"])
		if title.is_empty():
			errors.append("%s: title cannot be empty" % ctx)

		var desc: String = str(row["description"])
		if desc.is_empty():
			errors.append("%s: description cannot be empty" % ctx)

		var comp_str: String = str(row["compute_cost"]).strip_edges()
		var comp_cost: float = 1.0
		if comp_str.is_empty() or not comp_str.is_valid_float():
			errors.append("%s: invalid float '%s' for compute_cost" % [ctx, comp_str])
		else:
			comp_cost = comp_str.to_float()
			if comp_cost <= 0.0:
				errors.append("%s: compute_cost must be > 0 (got %s)" % [ctx, comp_str])

		var dur_str: String = str(row["duration"]).strip_edges()
		var dur_sec: float = 10.0
		if dur_str.is_empty() or not dur_str.is_valid_float():
			errors.append("%s: invalid float '%s' for duration" % [ctx, dur_str])
		else:
			dur_sec = dur_str.to_float()
			if dur_sec <= 0.0:
				errors.append("%s: duration must be > 0 (got %s)" % [ctx, dur_str])

		var cond_str: String = str(row["conditions"])
		var parsed_cond: Dictionary = ConditionsScript.parse(cond_str)
		if not bool(parsed_cond["ok"]):
			for ce: Variant in parsed_cond["errors"]:
				errors.append("%s conditions: %s" % [ctx, str(ce)])

		var prio_res: Dictionary = _parse_optional_int(str(row["priority"]), 0, "priority")
		if not bool(prio_res["ok"]):
			errors.append("%s: %s" % [ctx, str(prio_res["error"])])

		var weight_res: Dictionary = _parse_optional_positive_float(str(row["weight"]), 1.0, "weight")
		if not bool(weight_res["ok"]):
			errors.append("%s: %s" % [ctx, str(weight_res["error"])])

		var rep_res: Dictionary = _parse_optional_bool(str(row["repeatable"]), false, "repeatable")
		if not bool(rep_res["ok"]):
			errors.append("%s: %s" % [ctx, str(rep_res["error"])])

		var start_eff_str: String = str(row["start_effects"])
		var parsed_start_eff: Dictionary = EffectsScript.parse(start_eff_str)
		if not bool(parsed_start_eff["ok"]):
			for se: Variant in parsed_start_eff["errors"]:
				errors.append("%s start_effects: %s" % [ctx, str(se)])

		var comp_eff_str: String = str(row["complete_effects"])
		var parsed_comp_eff: Dictionary = EffectsScript.parse(comp_eff_str)
		if not bool(parsed_comp_eff["ok"]):
			for fe: Variant in parsed_comp_eff["errors"]:
				errors.append("%s complete_effects: %s" % [ctx, str(fe)])

		out_map[id] = {
			"id": id,
			"chapter": int(ch_res["value"]),
			"client_id": client_id,
			"client_name": client_name,
			"title": title,
			"description": desc,
			"compute_cost": comp_cost,
			"duration": dur_sec,
			"conditions": cond_str,
			"parsed_conditions": parsed_cond,
			"priority": int(prio_res["value"]),
			"weight": float(weight_res["value"]),
			"repeatable": bool(rep_res["value"]),
			"start_effects": start_eff_str,
			"parsed_start_effects": parsed_start_eff,
			"complete_effects": comp_eff_str,
			"parsed_complete_effects": parsed_comp_eff,
		}
		out_order.append(id)


func _load_regions_table(
	csv_text: String,
	out_map: Dictionary,
	out_order: Array[String],
	errors: Array[String]
) -> void:
	var source := "regions.csv"
	var csv: Dictionary = parse_csv_text(csv_text, source)
	for e: String in csv["errors"]:
		errors.append(e)
	if not _check_required_headers(source, csv["headers"], REGION_REQUIRED_HEADERS, errors):
		return

	var rows: Array = csv["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var ctx := "%s line %d" % [source, line_num]

		var id: String = str(row["id"])
		if not _validate_unique_id(ctx, id, out_map, errors):
			continue
		ctx = "%s line %d (id='%s')" % [source, line_num, id]

		var rname: String = str(row["name"]).strip_edges()
		if rname.is_empty():
			errors.append("%s: name cannot be empty" % ctx)

		var desc: String = str(row["description"]).strip_edges()
		if desc.is_empty():
			errors.append("%s: description cannot be empty" % ctx)

		var sector: String = str(row["sector"]).strip_edges()
		if not (sector in VALID_REGION_SECTORS):
			errors.append(
				"%s: invalid sector '%s' (expected one of %s)"
				% [ctx, sector, str(VALID_REGION_SECTORS)]
			)

		var neighbors_list: Array[String] = []
		var raw_neighbors: String = str(row["neighbors"]).strip_edges()
		if not raw_neighbors.is_empty():
			for part: String in raw_neighbors.split("|"):
				var nid: String = part.strip_edges()
				if nid.is_empty():
					continue
				if not _is_valid_identifier(nid):
					errors.append("%s: invalid neighbor id '%s'" % [ctx, nid])
					continue
				if nid == id:
					errors.append("%s: region cannot list itself as a neighbor" % ctx)
					continue
				if not (nid in neighbors_list):
					neighbors_list.append(nid)

		var res_str: String = str(row["resistance"]).strip_edges()
		var resistance: float = 1.0
		if res_str.is_empty() or not res_str.is_valid_float():
			errors.append("%s: invalid float '%s' for resistance" % [ctx, res_str])
		else:
			resistance = res_str.to_float()
			if resistance <= 0.0:
				errors.append("%s: resistance must be > 0 (got %s)" % [ctx, res_str])

		var ctrl_eff_str: String = str(row["control_effects"])
		var parsed_ctrl_eff: Dictionary = EffectsScript.parse(ctrl_eff_str)
		if not bool(parsed_ctrl_eff["ok"]):
			for ce: Variant in parsed_ctrl_eff["errors"]:
				errors.append("%s control_effects: %s" % [ctx, str(ce)])

		var pm_str: String = str(row["passive_money"]).strip_edges()
		var passive_money: float = 0.0
		if not pm_str.is_empty():
			if not pm_str.is_valid_float():
				errors.append("%s: invalid float '%s' for passive_money" % [ctx, pm_str])
			else:
				passive_money = pm_str.to_float()
				if passive_money < 0.0:
					errors.append("%s: passive_money must be >= 0 (got %s)" % [ctx, pm_str])

		var pd_str: String = str(row["passive_data"]).strip_edges()
		var passive_data: float = 0.0
		if not pd_str.is_empty():
			if not pd_str.is_valid_float():
				errors.append("%s: invalid float '%s' for passive_data" % [ctx, pd_str])
			else:
				passive_data = pd_str.to_float()
				if passive_data < 0.0:
					errors.append("%s: passive_data must be >= 0 (got %s)" % [ctx, pd_str])

		out_map[id] = {
			"id": id,
			"name": rname,
			"description": desc,
			"sector": sector,
			"neighbors": neighbors_list,
			"resistance": resistance,
			"control_effects": ctrl_eff_str,
			"parsed_control_effects": parsed_ctrl_eff,
			"passive_money": passive_money,
			"passive_data": passive_data,
		}
		out_order.append(id)


func _validate_cross_references(
	msg_map: Dictionary,
	upg_map: Dictionary,
	news_map: Dictionary,
	chapter_map: Dictionary,
	contract_map: Dictionary,
	region_map: Dictionary,
	errors: Array[String]
) -> void:
	# 1. Message followups and condition upgrade refs
	for msg_id_var: Variant in msg_map.keys():
		var msg_id: String = str(msg_id_var)
		var msg: Dictionary = msg_map[msg_id]
		var choices: Dictionary = msg["choices"]
		for style: String in CHOICE_STYLES:
			var c: Dictionary = choices[style]
			var followup_id: String = str(c["followup"])
			if not followup_id.is_empty() and not msg_map.has(followup_id):
				errors.append(
					"messages.csv (id='%s'): %s_followup references unknown message '%s'"
					% [msg_id, style, followup_id]
				)
		_check_condition_upgrade_refs("messages.csv (id='%s')" % msg_id, str(msg["conditions"]), upg_map, errors)

	# 2. Upgrade prereqs, cycle detection, and condition upgrade refs
	for upg_id_var: Variant in upg_map.keys():
		var upg_id: String = str(upg_id_var)
		var upg: Dictionary = upg_map[upg_id]
		var prereqs: Array = upg["prereqs"]
		for pid_var: Variant in prereqs:
			var pid: String = str(pid_var)
			if not upg_map.has(pid):
				errors.append(
					"upgrades.csv (id='%s'): prereqs references unknown upgrade '%s'"
					% [upg_id, pid]
				)
		_check_condition_upgrade_refs("upgrades.csv (id='%s')" % upg_id, str(upg["conditions"]), upg_map, errors)

	_detect_upgrade_cycles(upg_map, errors)

	# 3. News condition upgrade refs
	for news_id_var: Variant in news_map.keys():
		var news_id: String = str(news_id_var)
		var item: Dictionary = news_map[news_id]
		_check_condition_upgrade_refs("news.csv (id='%s')" % news_id, str(item["conditions"]), upg_map, errors)

	# 4. Chapter complete_conditions upgrade refs
	for ch_key: Variant in chapter_map.keys():
		var ch_def: Dictionary = chapter_map[ch_key]
		_check_condition_upgrade_refs(
			"chapters.csv (chapter=%s)" % str(ch_key),
			str(ch_def["complete_conditions"]),
			upg_map,
			errors
		)

	# 5. Contract condition upgrade refs
	for cid_var: Variant in contract_map.keys():
		var cid: String = str(cid_var)
		var cdef: Dictionary = contract_map[cid]
		_check_condition_upgrade_refs(
			"contracts.csv (id='%s')" % cid,
			str(cdef["conditions"]),
			upg_map,
			errors
		)

	# 6. Region neighbor graph refs
	for rid_var: Variant in region_map.keys():
		var rid: String = str(rid_var)
		var rdef: Dictionary = region_map[rid]
		for nid_var: Variant in rdef["neighbors"]:
			var nid: String = str(nid_var)
			if not region_map.has(nid):
				errors.append("regions.csv (id='%s'): neighbors references unknown region '%s'" % [rid, nid])


func _check_condition_upgrade_refs(
	ctx: String,
	cond_expr: String,
	upg_map: Dictionary,
	errors: Array[String]
) -> void:
	if cond_expr.strip_edges().is_empty():
		return
	var refs: Dictionary = ConditionsScript.extract_references(cond_expr)
	var upg_refs: Array = refs["upgrades"]
	for uid_var: Variant in upg_refs:
		var uid: String = str(uid_var)
		if not upg_map.has(uid):
			errors.append("%s: conditions reference unknown upgrade '%s'" % [ctx, uid])


func _detect_upgrade_cycles(upg_map: Dictionary, errors: Array[String]) -> void:
	# 0 = unvisited, 1 = visiting, 2 = visited
	var state: Dictionary = {}
	for id_var: Variant in upg_map.keys():
		var id: String = str(id_var)
		if int(state.get(id, 0)) == 0:
			_dfs_upgrade(id, upg_map, state, errors)


func _dfs_upgrade(
	id: String,
	upg_map: Dictionary,
	state: Dictionary,
	errors: Array[String]
) -> void:
	state[id] = 1
	var upg: Dictionary = upg_map[id]
	for pid_var: Variant in upg["prereqs"]:
		var pid: String = str(pid_var)
		if not upg_map.has(pid):
			continue
		var pstate: int = int(state.get(pid, 0))
		if pstate == 1:
			errors.append("upgrades.csv (id='%s'): cyclic prerequisite dependency involving '%s'" % [id, pid])
		elif pstate == 0:
			_dfs_upgrade(pid, upg_map, state, errors)
	state[id] = 2


static func _check_required_headers(
	source: String,
	actual_headers: Array,
	required_headers: Array[String],
	errors: Array[String]
) -> bool:
	var ok := true
	for req: String in required_headers:
		if not actual_headers.has(req):
			errors.append("%s: missing required column '%s'" % [source, req])
			ok = false
	return ok


static func _validate_unique_id(
	ctx: String,
	id: String,
	existing: Dictionary,
	errors: Array[String]
) -> bool:
	if id.is_empty():
		errors.append("%s: missing required 'id'" % ctx)
		return false
	if not _is_valid_identifier(id):
		errors.append("%s: invalid id '%s'" % [ctx, id])
		return false
	if existing.has(id):
		errors.append("%s: duplicate id '%s'" % [ctx, id])
		return false
	return true


static func _parse_bounded_int(raw: String, min_v: int, max_v: int, field_name: String) -> Dictionary:
	var s: String = raw.strip_edges()
	if s.is_empty() or not s.is_valid_int():
		return {"ok": false, "value": min_v, "error": "invalid integer '%s' for %s" % [raw, field_name]}
	var v: int = s.to_int()
	if v < min_v or v > max_v:
		return {
			"ok": false,
			"value": min_v,
			"error": "%s=%d out of range [%d..%d]" % [field_name, v, min_v, max_v],
		}
	return {"ok": true, "value": v}


static func _parse_optional_int(raw: String, default_val: int, field_name: String) -> Dictionary:
	var s: String = raw.strip_edges()
	if s.is_empty():
		return {"ok": true, "value": default_val}
	if not s.is_valid_int():
		return {"ok": false, "value": default_val, "error": "invalid integer '%s' for %s" % [raw, field_name]}
	return {"ok": true, "value": s.to_int()}


static func _parse_optional_positive_float(raw: String, default_val: float, field_name: String) -> Dictionary:
	var s: String = raw.strip_edges()
	if s.is_empty():
		return {"ok": true, "value": default_val}
	if not s.is_valid_float():
		return {"ok": false, "value": default_val, "error": "invalid float '%s' for %s" % [raw, field_name]}
	var v: float = s.to_float()
	if v <= 0.0:
		return {"ok": false, "value": default_val, "error": "%s must be > 0 (got %s)" % [field_name, raw]}
	return {"ok": true, "value": v}


static func _parse_optional_bool(raw: String, default_val: bool, field_name: String) -> Dictionary:
	var s: String = raw.strip_edges().to_lower()
	if s.is_empty():
		return {"ok": true, "value": default_val}
	if s in ["true", "1", "yes"]:
		return {"ok": true, "value": true}
	if s in ["false", "0", "no"]:
		return {"ok": true, "value": false}
	return {"ok": false, "value": default_val, "error": "invalid boolean '%s' for %s" % [raw, field_name]}


static func _valid_modifier_keys() -> Array[String]:
	var keys: Array[String] = []
	for res_key: String in GameStateScript.RESOURCE_KEYS:
		keys.append("%s_gain_mult" % res_key)
		keys.append("%s_gain_add" % res_key)
		keys.append("%s_loss_mult" % res_key)
	keys.append_array(EXTRA_MODIFIER_KEYS)
	return keys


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
