class_name TitleScreen
extends Control
## Grey-box Title / Main Menu screen (see docs/art_sketchboard.md §3.10):
## Displays OpenMind build badge, HappyHelper AI face placeholder, localized app title & subtitle,
## non-blocking corrupt-save warning banner (if any), and Continue / New Run / Settings / Quit buttons.
## Inspects save state non-destructively via `SaveSystem.peek_save()`.

signal new_game_requested
signal continue_requested
signal settings_requested
signal quit_requested

const LocalizationScript := preload("res://scripts/core/localization.gd")

const COLOR_BG := Color(0.93, 0.95, 0.97, 1.0)
const COLOR_WINDOW := Color(1.0, 1.0, 1.0, 1.0)
const COLOR_AI_FACE := Color(0.98, 0.85, 0.45, 1.0)
const COLOR_TEXT_DARK := Color(0.12, 0.14, 0.18, 1.0)
const COLOR_TEXT_MUTED := Color(0.38, 0.42, 0.48, 1.0)
const COLOR_TEXT_WARN := Color(0.80, 0.22, 0.24, 1.0)

var localization: Node = null
var save_system: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _can_continue: bool = false

var _bg_rect: ColorRect
var _window_panel: PanelContainer
var _company_badge_label: Label
var _ai_face_box: ColorRect
var _ai_face_label: Label
var _app_title_label: Label
var _app_subtitle_label: Label
var _save_warning_label: Label
var _continue_btn: Button
var _new_game_btn: Button
var _settings_btn: Button
var _quit_btn: Button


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


func open_title() -> void:
	visible = true
	refresh_all()


func refresh_all() -> void:
	_ensure_nodes()
	_company_badge_label.text = _t("MENU_COMPANY_BADGE")
	_ai_face_label.text = _t("HUD_AI_FACE_PLACEHOLDER")
	_app_title_label.text = _t("APP_TITLE")
	_app_subtitle_label.text = _t("APP_SUBTITLE")
	_new_game_btn.text = _t("MENU_NEW_GAME")
	_settings_btn.text = _t("MENU_SETTINGS")
	_quit_btn.text = _t("MENU_QUIT")
	_quit_btn.visible = not OS.has_feature("web")
	refresh_save_state()


func refresh_save_state() -> void:
	_ensure_nodes()
	_can_continue = false
	_save_warning_label.visible = false

	if save_system == null or not save_system.has_method("peek_save"):
		_continue_btn.disabled = true
		_continue_btn.text = _t("MENU_CONTINUE")
		return

	var peek_res: Dictionary = save_system.peek_save()
	if bool(peek_res.get("ok", false)):
		var summary: Dictionary = peek_res.get("summary", {})
		var saved_ch: int = maxi(1, int(summary.get("chapter", 1)))
		_can_continue = true
		_continue_btn.disabled = false
		_continue_btn.text = _t("MENU_CONTINUE_CHAPTER", {"chapter": saved_ch})
	else:
		_continue_btn.disabled = true
		_continue_btn.text = _t("MENU_CONTINUE")
		var reason: String = str(peek_res.get("reason", "not_found"))
		if reason != "not_found" and reason != "not_initialized":
			_save_warning_label.visible = true
			_save_warning_label.text = _t("SAVE_CORRUPTED_WARN", {"reason": reason})


func can_continue() -> bool:
	return _can_continue


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_bg_rect = get_node("Background") as ColorRect
	_window_panel = get_node("CenterBox/WindowPanel") as PanelContainer
	_company_badge_label = get_node("CenterBox/WindowPanel/WindowVBox/CompanyBadgeLabel") as Label
	_ai_face_box = get_node("CenterBox/WindowPanel/WindowVBox/FaceCenter/AiFaceBox") as ColorRect
	_ai_face_label = get_node("CenterBox/WindowPanel/WindowVBox/FaceCenter/AiFaceBox/AiFaceLabel") as Label
	_app_title_label = get_node("CenterBox/WindowPanel/WindowVBox/AppTitleLabel") as Label
	_app_subtitle_label = get_node("CenterBox/WindowPanel/WindowVBox/AppSubtitleLabel") as Label
	_save_warning_label = get_node("CenterBox/WindowPanel/WindowVBox/SaveWarningLabel") as Label
	_continue_btn = get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/ContinueButton") as Button
	_new_game_btn = get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/NewGameButton") as Button
	_settings_btn = get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/SettingsButton") as Button
	_quit_btn = get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/QuitButton") as Button

	_continue_btn.pressed.connect(func() -> void: continue_requested.emit())
	_new_game_btn.pressed.connect(func() -> void: new_game_requested.emit())
	_settings_btn.pressed.connect(func() -> void: settings_requested.emit())
	_quit_btn.pressed.connect(func() -> void: quit_requested.emit())

	_ai_face_label.set_meta("keep_ltr", true)
	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	_bg_rect.color = COLOR_BG
	_ai_face_box.color = COLOR_AI_FACE

	var box := StyleBoxFlat.new()
	box.bg_color = COLOR_WINDOW
	box.set_corner_radius_all(12)
	box.content_margin_left = 36.0
	box.content_margin_right = 36.0
	box.content_margin_top = 32.0
	box.content_margin_bottom = 32.0
	_window_panel.add_theme_stylebox_override("panel", box)

	_company_badge_label.add_theme_color_override("font_color", COLOR_TEXT_MUTED)
	_ai_face_label.add_theme_color_override("font_color", COLOR_TEXT_DARK)
	_app_title_label.add_theme_color_override("font_color", COLOR_TEXT_DARK)
	_app_subtitle_label.add_theme_color_override("font_color", COLOR_TEXT_MUTED)
	_save_warning_label.add_theme_color_override("font_color", COLOR_TEXT_WARN)

	_styles_applied = true


func _connect_all() -> void:
	if save_system != null:
		if save_system.has_signal("game_saved"):
			save_system.game_saved.connect(_on_save_changed)
		if save_system.has_signal("save_deleted"):
			save_system.save_deleted.connect(_on_save_deleted)
		if save_system.has_signal("save_corrupted"):
			save_system.save_corrupted.connect(_on_save_corrupted)

	if localization != null and localization.has_signal("locale_changed"):
		localization.locale_changed.connect(_on_locale_changed)


func _disconnect_all() -> void:
	if save_system != null and is_instance_valid(save_system):
		if save_system.has_signal("game_saved") and save_system.game_saved.is_connected(_on_save_changed):
			save_system.game_saved.disconnect(_on_save_changed)
		if save_system.has_signal("save_deleted") and save_system.save_deleted.is_connected(_on_save_deleted):
			save_system.save_deleted.disconnect(_on_save_deleted)
		if save_system.has_signal("save_corrupted") and save_system.save_corrupted.is_connected(_on_save_corrupted):
			save_system.save_corrupted.disconnect(_on_save_corrupted)

	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)


func _on_save_changed(_path: String, _summary: Dictionary) -> void:
	refresh_save_state()


func _on_save_deleted(_path: String) -> void:
	refresh_save_state()


func _on_save_corrupted(_path: String, reason: String) -> void:
	_ensure_nodes()
	_can_continue = false
	_continue_btn.disabled = true
	_continue_btn.text = _t("MENU_CONTINUE")
	_save_warning_label.visible = true
	_save_warning_label.text = _t("SAVE_CORRUPTED_WARN", {"reason": reason})


func _on_locale_changed(_locale: String, _is_rtl: bool) -> void:
	_apply_current_direction()
	refresh_all()


func _apply_current_direction() -> void:
	var code: String = (
		str(localization.get_locale())
		if (localization != null and localization.has_method("get_locale"))
		else TranslationServer.get_locale()
	)
	LocalizationScript.apply_direction_to_control(self, code)


func _t(key: String, params: Dictionary = {}) -> String:
	if localization != null and localization.has_method("t"):
		return str(localization.t(key, params))
	var base: String = tr(key)
	return LocalizationScript.format_template(base, params) if not params.is_empty() else base
