class_name PauseMenu
extends Control
## Grey-box Pause & Settings stub modal:
## Supports both in-game Pause mode (Resume, Save Progress, Main Menu + Settings controls)
## and Title-screen Settings-only mode (Settings controls + Close).
## Settings stub controls (Language, Master Volume, Text Speed) emit `settings_changed`
## and will connect to persistent meta-progression in T22.

signal resume_requested
signal save_requested
signal main_menu_requested
signal settings_changed(settings: Dictionary)

const LocalizationScript := preload("res://scripts/core/localization.gd")
const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

const TEXT_SPEED_IDS: Array[String] = ["normal", "fast", "instant"]
const TEXT_SPEED_KEY_MAP: Dictionary = {
	"normal": "MENU_SPEED_NORMAL",
	"fast": "MENU_SPEED_FAST",
	"instant": "MENU_SPEED_INSTANT",
}

const LOCALE_NAME_KEY_MAP: Dictionary = {
	"en": "MENU_LANG_EN",
	"ar": "MENU_LANG_AR",
}

const COLOR_BACKDROP := Color(0.06, 0.08, 0.12, 0.72)
const COLOR_MODAL_BG := Color(0.96, 0.97, 0.98, 1.0)
const COLOR_SETTINGS_BG := Color(0.91, 0.93, 0.95, 1.0)
const COLOR_TEXT_DARK := Color(0.12, 0.14, 0.18, 1.0)
const COLOR_TEXT_MUTED := Color(0.36, 0.40, 0.46, 1.0)
const COLOR_TEXT_OK := Color(0.14, 0.54, 0.34, 1.0)
const COLOR_TEXT_WARN := Color(0.80, 0.22, 0.24, 1.0)

var localization: Node = null
var save_system: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _applied_theme_chapter: int = 1
var _settings_only: bool = false
var _updating_controls: bool = false

var _master_volume: float = 80.0
var _text_speed: String = "normal"

var _backdrop: ColorRect
var _modal_panel: PanelContainer
var _title_label: Label
var _settings_panel: PanelContainer
var _settings_header_label: Label
var _language_label: Label
var _language_option: OptionButton
var _volume_label: Label
var _volume_slider: HSlider
var _volume_value_label: Label
var _text_speed_label: Label
var _text_speed_option: OptionButton
var _save_status_label: Label
var _resume_btn: Button
var _save_btn: Button
var _main_menu_btn: Button


func _ready() -> void:
	_ensure_nodes()
	_apply_greybox_styles()


func _exit_tree() -> void:
	_disconnect_all()


func bind_systems(p_localization: Node, p_save_system: Node = null) -> void:
	_ensure_nodes()
	_apply_greybox_styles()
	_disconnect_all()

	localization = p_localization
	save_system = p_save_system

	_connect_all()
	_apply_current_direction()
	refresh_all()


func get_applied_theme_chapter() -> int:
	return _applied_theme_chapter


func apply_chapter_theme(theme_res: Theme) -> void:
	_ensure_nodes()
	theme = theme_res
	var pal: Dictionary = ChapterThemesScript.get_palette(theme_res, 1)
	_applied_theme_chapter = int(pal["chapter"])
	var radius: int = int(pal["corner_radius"])
	var bw: int = maxi(1, int(pal["border_width"]))

	_backdrop.color = COLOR_BACKDROP
	_modal_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["surface"], pal["border"], radius + 2, 24, bw)
	)
	_settings_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["sidebar"], pal["border"], radius, 16, bw)
	)

	for lbl: Label in [
		_title_label,
		_language_label,
		_volume_label,
		_volume_value_label,
		_text_speed_label,
	]:
		lbl.add_theme_color_override("font_color", pal["text_primary"])
	_settings_header_label.add_theme_color_override("font_color", pal["text_muted"])
	_styles_applied = true


func open_pause() -> void:
	_settings_only = false
	_ensure_nodes()
	_save_status_label.visible = false
	visible = true
	refresh_all()


func open_settings_only() -> void:
	_settings_only = true
	_ensure_nodes()
	_save_status_label.visible = false
	visible = true
	refresh_all()


func close_menu() -> void:
	visible = false
	if _save_status_label != null:
		_save_status_label.visible = false


func is_settings_only_mode() -> bool:
	return _settings_only


func get_settings() -> Dictionary:
	return {
		"locale": _current_locale_code(),
		"master_volume": _master_volume,
		"text_speed": _text_speed,
	}


func select_language(locale_code: String) -> bool:
	_ensure_nodes()
	for idx: int in range(_language_option.item_count):
		if str(_language_option.get_item_metadata(idx)) == locale_code:
			_language_option.select(idx)
			_on_language_selected(idx)
			return true
	return false


func set_master_volume(percent: float) -> void:
	_ensure_nodes()
	var clamped: float = clampf(percent, 0.0, 100.0)
	var prev_updating: bool = _updating_controls
	_updating_controls = true
	_volume_slider.value = clamped
	_updating_controls = prev_updating
	_apply_volume_value(clamped, not _updating_controls)


func select_text_speed(speed_id: String) -> bool:
	_ensure_nodes()
	for idx: int in range(_text_speed_option.item_count):
		if str(_text_speed_option.get_item_metadata(idx)) == speed_id:
			_text_speed_option.select(idx)
			_on_text_speed_selected(idx)
			return true
	return false


func press_save() -> Dictionary:
	_ensure_nodes()
	if save_system == null or not save_system.has_method("save_game"):
		_save_status_label.visible = true
		_save_status_label.add_theme_color_override("font_color", COLOR_TEXT_WARN)
		_save_status_label.text = _t("SAVE_FAILED_WARN", {"reason": "not_initialized"})
		return {"ok": false, "reason": "not_initialized"}

	var res: Dictionary = save_system.save_game()
	_save_status_label.visible = true
	if bool(res.get("ok", false)):
		_save_status_label.add_theme_color_override("font_color", COLOR_TEXT_OK)
		_save_status_label.text = _t("SAVE_SAVED_OK")
		save_requested.emit()
	else:
		_save_status_label.add_theme_color_override("font_color", COLOR_TEXT_WARN)
		_save_status_label.text = _t("SAVE_FAILED_WARN", {
			"reason": str(res.get("reason", "io_error")),
		})
	return res


func refresh_all() -> void:
	_ensure_nodes()
	_updating_controls = true

	_title_label.text = _t("MENU_SETTINGS" if _settings_only else "MENU_PAUSE_TITLE")
	_settings_header_label.text = _t("MENU_SETTINGS")
	_language_label.text = _t("MENU_LANGUAGE")
	_volume_label.text = _t("MENU_VOLUME")
	_text_speed_label.text = _t("MENU_TEXT_SPEED")

	_populate_language_options()
	_populate_text_speed_options()

	_volume_slider.value = _master_volume
	_volume_value_label.text = _t("MENU_PERCENT_VALUE", {"percent": int(round(_master_volume))})

	_resume_btn.text = _t("UPG_CLOSE_BTN" if _settings_only else "MENU_RESUME")
	_save_btn.text = _t("MENU_SAVE")
	_save_btn.visible = not _settings_only
	_save_btn.disabled = (save_system == null)
	_main_menu_btn.text = _t("MENU_MAIN_MENU")
	_main_menu_btn.visible = not _settings_only

	_updating_controls = false


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_backdrop = get_node("Backdrop") as ColorRect
	_modal_panel = get_node("CenterBox/ModalPanel") as PanelContainer
	_title_label = get_node("CenterBox/ModalPanel/ModalVBox/TitleLabel") as Label
	_settings_panel = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel") as PanelContainer
	_settings_header_label = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/SettingsHeaderLabel") as Label
	_language_label = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/LanguageRow/LanguageLabel") as Label
	_language_option = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/LanguageRow/LanguageOption") as OptionButton
	_volume_label = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/VolumeRow/VolumeLabel") as Label
	_volume_slider = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/VolumeRow/VolumeSlider") as HSlider
	_volume_value_label = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/VolumeRow/VolumeValueLabel") as Label
	_text_speed_label = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/TextSpeedRow/TextSpeedLabel") as Label
	_text_speed_option = get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/TextSpeedRow/TextSpeedOption") as OptionButton
	_save_status_label = get_node("CenterBox/ModalPanel/ModalVBox/SaveStatusLabel") as Label
	_resume_btn = get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/ResumeButton") as Button
	_save_btn = get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/SaveButton") as Button
	_main_menu_btn = get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/MainMenuButton") as Button

	_language_option.item_selected.connect(_on_language_selected)
	_volume_slider.value_changed.connect(_on_volume_changed)
	_text_speed_option.item_selected.connect(_on_text_speed_selected)
	_resume_btn.pressed.connect(func() -> void: resume_requested.emit())
	_save_btn.pressed.connect(func() -> void: press_save())
	_main_menu_btn.pressed.connect(func() -> void: main_menu_requested.emit())

	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	apply_chapter_theme(ChapterThemesScript.load_chapter_theme(1))


func _populate_language_options() -> void:
	_language_option.clear()
	var locales: Array = ["en"]
	if localization != null and not (localization.available_locales as Array).is_empty():
		locales = localization.available_locales
	var active_code: String = _current_locale_code()
	var selected_idx: int = 0

	for i: int in range(locales.size()):
		var code: String = str(locales[i])
		var lang_base: String = code.split("_")[0].split("-")[0].to_lower()
		var name_key: String = str(LOCALE_NAME_KEY_MAP.get(lang_base, "MENU_LANG_EN"))
		_language_option.add_item(_t(name_key), i)
		_language_option.set_item_metadata(i, code)
		if code == active_code or lang_base == active_code.split("_")[0].to_lower():
			selected_idx = i

	if _language_option.item_count > 0:
		_language_option.select(selected_idx)


func _populate_text_speed_options() -> void:
	_text_speed_option.clear()
	var selected_idx: int = 0
	for i: int in range(TEXT_SPEED_IDS.size()):
		var speed_id: String = TEXT_SPEED_IDS[i]
		var key: String = str(TEXT_SPEED_KEY_MAP[speed_id])
		_text_speed_option.add_item(_t(key), i)
		_text_speed_option.set_item_metadata(i, speed_id)
		if speed_id == _text_speed:
			selected_idx = i
	_text_speed_option.select(selected_idx)


func _on_language_selected(index: int) -> void:
	if _updating_controls or index < 0 or index >= _language_option.item_count:
		return
	var code: String = str(_language_option.get_item_metadata(index))
	if localization != null and localization.has_method("set_locale"):
		localization.set_locale(code)
	settings_changed.emit(get_settings())


func _on_volume_changed(new_val: float) -> void:
	if _updating_controls:
		return
	_apply_volume_value(new_val, true)


func _apply_volume_value(new_val: float, emit_change: bool) -> void:
	_master_volume = clampf(new_val, 0.0, 100.0)
	_volume_value_label.text = _t("MENU_PERCENT_VALUE", {"percent": int(round(_master_volume))})
	if AudioServer.bus_count > 0:
		var muted: bool = _master_volume <= 0.01
		AudioServer.set_bus_mute(0, muted)
		if not muted:
			AudioServer.set_bus_volume_db(0, linear_to_db(_master_volume / 100.0))
	if emit_change:
		settings_changed.emit(get_settings())


func _on_text_speed_selected(index: int) -> void:
	if _updating_controls or index < 0 or index >= _text_speed_option.item_count:
		return
	_text_speed = str(_text_speed_option.get_item_metadata(index))
	settings_changed.emit(get_settings())


func _connect_all() -> void:
	if localization != null:
		if localization.has_signal("locale_changed"):
			localization.locale_changed.connect(_on_locale_changed)
		if localization.has_signal("translations_loaded"):
			localization.translations_loaded.connect(_on_translations_loaded)


func _disconnect_all() -> void:
	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)
		if localization.has_signal("translations_loaded") and localization.translations_loaded.is_connected(_on_translations_loaded):
			localization.translations_loaded.disconnect(_on_translations_loaded)


func _on_locale_changed(_locale: String, _is_rtl: bool) -> void:
	_apply_current_direction()
	refresh_all()


func _on_translations_loaded(_locales: Array) -> void:
	refresh_all()


func _apply_current_direction() -> void:
	LocalizationScript.apply_direction_to_control(self, _current_locale_code())


func _current_locale_code() -> String:
	if localization != null and localization.has_method("get_locale"):
		return str(localization.get_locale())
	return TranslationServer.get_locale()


func _t(key: String, params: Dictionary = {}) -> String:
	if localization != null and localization.has_method("t"):
		return str(localization.t(key, params))
	var base: String = tr(key)
	return LocalizationScript.format_template(base, params) if not params.is_empty() else base


static func _make_box(bg: Color, radius: int, pad: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.content_margin_left = float(pad)
	box.content_margin_right = float(pad)
	box.content_margin_top = float(maxi(8, pad - 4))
	box.content_margin_bottom = float(maxi(8, pad - 4))
	return box
