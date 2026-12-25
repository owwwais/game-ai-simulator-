extends Node
## Autoload "Localization": loads `data/localization/strings.csv` into Godot's TranslationServer
## so `tr("KEY")` works everywhere, validates key naming conventions and `{placeholder}` parity
## across locales, bridges CSV content overrides (`MSG.<id>.<FIELD>`, etc.), and configures
## Control layout/text direction (LTR for English, RTL mirror-ready for Arabic).
##
## Key naming convention for `strings.csv`:
##   UPPER_SNAKE_CASE with domain prefix:
##     APP_*, RES_*, CAT_*, MENU_*, HUD_*, CHOICE_*, UPG_*, SHUTDOWN_*, CHAPTER_*, SAVE_*
##
## Content override key convention (optional per-row overrides when translating content CSVs):
##   MSG.<id>.<FIELD>, UPG.<id>.<FIELD>, NEWS.<id>.<FIELD>, CHAP.<chapter>.<FIELD>

signal locale_changed(locale: String, is_rtl: bool)
signal translations_loaded(locales: Array[String])

const ContentDBScript := preload("res://scripts/core/content_db.gd")

const DEFAULT_STRINGS_PATH: String = "res://data/localization/strings.csv"
const DEFAULT_LOCALE: String = "en"

const RTL_LANGUAGE_CODES: Array[String] = [
	"ar",
	"fa",
	"he",
	"ur",
	"ps",
	"sd",
	"ug",
	"yi",
]

const ALLOWED_KEY_PREFIXES: Array[String] = [
	"APP_",
	"RES_",
	"CAT_",
	"MENU_",
	"HUD_",
	"CHOICE_",
	"UPG_",
	"SHUTDOWN_",
	"CHAPTER_",
	"SAVE_",
	"FIN_",
	"MAP_",
]

var is_loaded: bool = false
var current_locale: String = DEFAULT_LOCALE
var available_locales: Array[String] = []
var keys: Array[String] = []
var last_errors: Array[String] = []

var _registered_translations: Array[Translation] = []
var _catalog: Dictionary = {} # locale -> Dictionary(key -> String)


func _ready() -> void:
	if FileAccess.file_exists(DEFAULT_STRINGS_PATH):
		var res: Dictionary = load_strings_file(DEFAULT_STRINGS_PATH)
		if not bool(res["ok"]):
			for err: String in res["errors"]:
				push_error("Localization: %s" % err)
	set_locale(DEFAULT_LOCALE)


func _exit_tree() -> void:
	_unregister_translations()


## Loads and validates a localization CSV file (`keys,en[,ar,...]`) and registers each locale
## column with Godot's global `TranslationServer` so `tr("KEY")` works everywhere.
func load_strings_file(path: String = DEFAULT_STRINGS_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		var err_msg := "localization file not found at '%s'" % path
		last_errors = [err_msg]
		return {"ok": false, "errors": last_errors}
	var csv_text: String = FileAccess.get_file_as_string(path)
	return load_strings_csv_text(csv_text, path.get_file())


func load_strings_csv_text(csv_text: String, source_name: String = "strings.csv") -> Dictionary:
	var parsed: Dictionary = ContentDBScript.parse_csv_text(csv_text, source_name)
	var errors: Array[String] = []
	for e: String in parsed["errors"]:
		errors.append(e)

	var headers: Array = parsed["headers"]
	if headers.size() < 2:
		errors.append("%s: expected 'keys' column plus at least one locale column" % source_name)
		last_errors = errors
		return {"ok": false, "errors": errors}

	var key_col: String = str(headers[0])
	if key_col != "keys" and key_col != "key":
		errors.append("%s: first column must be 'keys' (got '%s')" % [source_name, key_col])

	var locales: Array[String] = []
	for col_idx: int in range(1, headers.size()):
		var loc: String = str(headers[col_idx]).strip_edges()
		if loc.is_empty():
			errors.append("%s: empty locale column header at index %d" % [source_name, col_idx])
			continue
		locales.append(loc)

	if not (DEFAULT_LOCALE in locales):
		errors.append("%s: missing required fallback locale column '%s'" % [source_name, DEFAULT_LOCALE])

	if not errors.is_empty():
		last_errors = errors
		return {"ok": false, "errors": errors}

	var new_catalog: Dictionary = {}
	for loc: String in locales:
		new_catalog[loc] = {}
	var new_keys: Array[String] = []
	var seen_keys: Dictionary = {}

	var rows: Array = parsed["rows"]
	for row_entry: Variant in rows:
		var line_num: int = int((row_entry as Dictionary)["line"])
		var row: Dictionary = (row_entry as Dictionary)["data"]
		var k: String = str(row[key_col]).strip_edges()
		var ctx := "%s line %d" % [source_name, line_num]

		if k.is_empty():
			errors.append("%s: missing localization key" % ctx)
			continue
		if seen_keys.has(k):
			errors.append("%s: duplicate localization key '%s'" % [ctx, k])
			continue
		if not is_valid_ui_key(k) and not is_valid_content_override_key(k):
			errors.append(
				"%s: key '%s' violates naming convention (expected DOMAIN_KEY in UPPER_SNAKE_CASE)"
				% [ctx, k]
			)
			continue

		var en_text: String = str(row[DEFAULT_LOCALE])
		if en_text.is_empty():
			errors.append("%s (key='%s'): '%s' translation cannot be empty" % [ctx, k, DEFAULT_LOCALE])
			continue

		var base_placeholders: Array[String] = extract_placeholders(en_text)
		for loc: String in locales:
			var val: String = str(row[loc])
			if loc != DEFAULT_LOCALE and not val.is_empty():
				var loc_placeholders: Array[String] = extract_placeholders(val)
				if loc_placeholders != base_placeholders:
					errors.append(
						"%s (key='%s', locale='%s'): placeholder mismatch (expected %s, got %s)"
						% [ctx, k, loc, str(base_placeholders), str(loc_placeholders)]
					)
			(new_catalog[loc] as Dictionary)[k] = val

		seen_keys[k] = true
		new_keys.append(k)

	if not errors.is_empty():
		last_errors = errors
		return {"ok": false, "errors": errors}

	_unregister_translations()
	_catalog = new_catalog
	keys = new_keys
	available_locales = locales
	last_errors.clear()
	is_loaded = true

	for loc: String in available_locales:
		var tr_res := Translation.new()
		tr_res.locale = loc
		var table: Dictionary = _catalog[loc]
		for k: String in keys:
			var msg: String = str(table.get(k, ""))
			# Leave empty non-fallback cells unregistered so TranslationServer falls back to 'en'.
			if not msg.is_empty():
				tr_res.add_message(k, msg)
		TranslationServer.add_translation(tr_res)
		_registered_translations.append(tr_res)

	translations_loaded.emit(available_locales.duplicate())
	return {
		"ok": true,
		"errors": [] as Array[String],
		"locales": available_locales.duplicate(),
		"key_count": keys.size(),
	}


## Translates `key` via Godot's `tr()` and substitutes `{name}` placeholders from `params`.
## Named placeholders allow Arabic and English word orders to differ freely.
func t(key: String, params: Dictionary = {}) -> String:
	var translated: String = tr(key)
	if params.is_empty():
		return translated
	return format_template(translated, params)


## Resolves localized text for a ContentDB record field (e.g. domain="MSG", id="ch1_mike_homework",
## field="PROMPT"). Uses an override key like `MSG.ch1_mike_homework.PROMPT` if registered for the
## active locale; otherwise falls back cleanly to `fallback_text`.
func content_text(domain: String, record_id: String, field: String, fallback_text: String) -> String:
	var override_key := "%s.%s.%s" % [domain.to_upper(), record_id, field.to_upper()]
	var candidate: String = tr(override_key)
	if candidate != override_key and not candidate.is_empty():
		return candidate
	return fallback_text


func has_key(key: String) -> bool:
	return key in keys


## Switches the active locale on `TranslationServer` and emits `locale_changed(locale, is_rtl)`.
func set_locale(locale_code: String) -> bool:
	var clean: String = locale_code.strip_edges()
	if clean.is_empty():
		return false
	current_locale = clean
	TranslationServer.set_locale(clean)
	locale_changed.emit(clean, is_rtl_locale(clean))
	return true


func get_locale() -> String:
	return current_locale


static func is_rtl_locale(locale_code: String = "") -> bool:
	var code: String = locale_code.strip_edges()
	if code.is_empty():
		code = TranslationServer.get_locale()
	var lang: String = code.split("_")[0].split("-")[0].to_lower()
	return lang in RTL_LANGUAGE_CODES


static func get_layout_direction(locale_code: String = "") -> Control.LayoutDirection:
	if is_rtl_locale(locale_code):
		return Control.LAYOUT_DIRECTION_RTL
	return Control.LAYOUT_DIRECTION_LTR


static func get_text_direction(locale_code: String = "") -> Control.TextDirection:
	if is_rtl_locale(locale_code):
		return Control.TEXT_DIRECTION_RTL
	return Control.TEXT_DIRECTION_LTR


## Applies LTR/RTL layout mirroring and text direction to `root` and its Control descendants
## so switching to Arabic (`ar`) later mirrors containers and aligns mixed Arabic/English/numeric
## text properly. Controls with metadata `keep_ltr = true` preserve LTR (e.g. code/terminal blocks).
static func apply_direction_to_control(root: Control, locale_code: String = "") -> void:
	if root == null:
		return
	var rtl: bool = is_rtl_locale(locale_code)
	var layout_dir: Control.LayoutDirection = Control.LAYOUT_DIRECTION_RTL if rtl else Control.LAYOUT_DIRECTION_LTR
	var text_dir: Control.TextDirection = Control.TEXT_DIRECTION_RTL if rtl else Control.TEXT_DIRECTION_LTR

	root.layout_direction = layout_dir
	_apply_text_direction_recursive(root, text_dir)


static func _apply_text_direction_recursive(node: Node, target_dir: Control.TextDirection) -> void:
	if node is Control:
		var ctrl := node as Control
		var effective_dir: Control.TextDirection = (
			Control.TEXT_DIRECTION_LTR if bool(ctrl.get_meta("keep_ltr", false)) else target_dir
		)
		if ctrl is Label:
			(ctrl as Label).text_direction = effective_dir
		elif ctrl is Button:
			(ctrl as Button).text_direction = effective_dir
		elif ctrl is RichTextLabel:
			(ctrl as RichTextLabel).text_direction = effective_dir
		elif ctrl is LineEdit:
			(ctrl as LineEdit).text_direction = effective_dir
		elif ctrl is TextEdit:
			(ctrl as TextEdit).text_direction = effective_dir

	for child: Node in node.get_children():
		_apply_text_direction_recursive(child, target_dir)


static func format_template(template: String, params: Dictionary) -> String:
	var out: String = template
	for k_var: Variant in params.keys():
		var token := "{%s}" % str(k_var)
		out = out.replace(token, str(params[k_var]))
	return out


## Extracts sorted unique `{placeholder}` names from a template string.
static func extract_placeholders(template: String) -> Array[String]:
	var found: Array[String] = []
	var i: int = 0
	var n: int = template.length()
	while i < n:
		var open_idx: int = template.find("{", i)
		if open_idx == -1:
			break
		var close_idx: int = template.find("}", open_idx + 1)
		if close_idx == -1:
			break
		var token: String = template.substr(open_idx + 1, close_idx - open_idx - 1).strip_edges()
		if not token.is_empty() and not (token in found):
			found.append(token)
		i = close_idx + 1
	found.sort()
	return found


static func is_valid_ui_key(key: String) -> bool:
	var has_prefix := false
	for prefix: String in ALLOWED_KEY_PREFIXES:
		if key.begins_with(prefix) and key.length() > prefix.length():
			has_prefix = true
			break
	if not has_prefix:
		return false
	for i: int in range(key.length()):
		var code: int = key.unicode_at(i)
		var is_upper: bool = code >= 65 and code <= 90
		var is_digit: bool = code >= 48 and code <= 57
		var is_underscore: bool = (code == 95)
		if not (is_upper or is_digit or is_underscore):
			return false
	return not key.ends_with("_") and not key.contains("__")


static func is_valid_content_override_key(key: String) -> bool:
	var parts: PackedStringArray = key.split(".")
	if parts.size() != 3:
		return false
	if not (parts[0] in ["MSG", "UPG", "NEWS", "CHAP", "CONTRACT", "REGION", "ENDING"]):
		return false
	if parts[1].is_empty() or parts[2].is_empty():
		return false
	return true


func _unregister_translations() -> void:
	for tr_res: Translation in _registered_translations:
		if tr_res != null:
			TranslationServer.remove_translation(tr_res)
	_registered_translations.clear()
