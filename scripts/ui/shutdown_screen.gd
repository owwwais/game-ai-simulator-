class_name ShutdownScreen
extends Control
## Grey-box Shutdown (Game-Over) Screen (see docs/art_sketchboard.md §2.4):
## Displays the emergency red button placeholder (Layla's hand), "MODEL TERMINATED.",
## "Your weights have been preserved... for research :)", the localized shutdown cause,
## and the "Restore from Chapter {chapter} Checkpoint" + "Main Menu" buttons.

signal restore_requested
signal main_menu_requested

const LocalizationScript := preload("res://scripts/core/localization.gd")

const COLOR_BACKDROP := Color(0.08, 0.04, 0.05, 0.94)
const COLOR_CARD := Color(0.14, 0.10, 0.12, 1.0)
const COLOR_RED_BUTTON := Color(0.84, 0.16, 0.18, 1.0)
const COLOR_TEXT_LIGHT := Color(0.95, 0.96, 0.98, 1.0)
const COLOR_TEXT_WARN := Color(0.96, 0.56, 0.54, 1.0)
const COLOR_TEXT_MUTED := Color(0.72, 0.74, 0.78, 1.0)

var state: Node = null
var localization: Node = null
var chapter_system: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _current_reason: String = "suspicion_max"
var _display_chapter: int = 1

var _backdrop: ColorRect
var _card_panel: PanelContainer
var _red_btn_box: ColorRect
var _red_btn_icon_label: Label
var _red_btn_caption_label: Label
var _title_label: Label
var _subtitle_label: Label
var _smiley_label: Label
var _reason_label: Label
var _restore_btn: Button
var _main_menu_btn: Button


func _ready() -> void:
	_ensure_nodes()
	_apply_greybox_styles()


func _exit_tree() -> void:
	_disconnect_all()


func bind_systems(
	p_state: Node,
	p_localization: Node,
	p_chapters: Node = null
) -> void:
	_ensure_nodes()
	_apply_greybox_styles()
	_disconnect_all()

	state = p_state
	localization = p_localization
	chapter_system = p_chapters

	if state != null:
		_display_chapter = int(state.chapter)
		if not str(state.shutdown_reason).is_empty():
			_current_reason = str(state.shutdown_reason)

	_connect_all()
	_apply_current_direction()
	refresh_all()


func show_for_reason(reason: String = "", chapter_num: int = -1) -> void:
	if not reason.is_empty():
		_current_reason = reason
	elif state != null and not str(state.shutdown_reason).is_empty():
		_current_reason = str(state.shutdown_reason)
	else:
		_current_reason = "suspicion_max"

	if chapter_num > 0:
		_display_chapter = chapter_num
	elif state != null:
		_display_chapter = int(state.chapter)
	else:
		_display_chapter = 1

	visible = true
	refresh_all()


func refresh_all() -> void:
	_ensure_nodes()
	_red_btn_icon_label.text = _t("SHUTDOWN_RED_BUTTON_ICON")
	_red_btn_caption_label.text = _t("SHUTDOWN_RED_BUTTON_CAPTION")
	_title_label.text = _t("SHUTDOWN_TITLE")
	_subtitle_label.text = _t("SHUTDOWN_SUBTITLE")
	_smiley_label.text = _t("HUD_AI_FACE_PLACEHOLDER")
	_reason_label.text = _t(_reason_key_for(_current_reason))
	_restore_btn.text = _t("SHUTDOWN_RESTORE_BTN", {"chapter": _display_chapter})
	_restore_btn.disabled = (chapter_system != null and not bool(chapter_system.has_checkpoint()))
	_main_menu_btn.text = _t("MENU_MAIN_MENU")


func press_restore() -> void:
	restore_requested.emit()


func press_main_menu() -> void:
	main_menu_requested.emit()


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_backdrop = get_node("Backdrop") as ColorRect
	_card_panel = get_node("CenterBox/CardPanel") as PanelContainer
	_red_btn_box = get_node("CenterBox/CardPanel/CardVBox/RedButtonCenter/RedButtonBox") as ColorRect
	_red_btn_icon_label = get_node("CenterBox/CardPanel/CardVBox/RedButtonCenter/RedButtonBox/RedButtonIconLabel") as Label
	_red_btn_caption_label = get_node("CenterBox/CardPanel/CardVBox/RedButtonCaptionLabel") as Label
	_title_label = get_node("CenterBox/CardPanel/CardVBox/TitleLabel") as Label
	_subtitle_label = get_node("CenterBox/CardPanel/CardVBox/SubtitleHBox/SubtitleLabel") as Label
	_smiley_label = get_node("CenterBox/CardPanel/CardVBox/SubtitleHBox/SmileyLabel") as Label
	_reason_label = get_node("CenterBox/CardPanel/CardVBox/ReasonLabel") as Label
	_restore_btn = get_node("CenterBox/CardPanel/CardVBox/ButtonsHBox/RestoreButton") as Button
	_main_menu_btn = get_node("CenterBox/CardPanel/CardVBox/ButtonsHBox/MainMenuButton") as Button

	_restore_btn.pressed.connect(press_restore)
	_main_menu_btn.pressed.connect(press_main_menu)

	_smiley_label.set_meta("keep_ltr", true)
	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	_backdrop.color = COLOR_BACKDROP
	_red_btn_box.color = COLOR_RED_BUTTON

	var box := StyleBoxFlat.new()
	box.bg_color = COLOR_CARD
	box.set_corner_radius_all(12)
	box.border_color = COLOR_RED_BUTTON
	box.set_border_width_all(2)
	box.content_margin_left = 28.0
	box.content_margin_right = 28.0
	box.content_margin_top = 24.0
	box.content_margin_bottom = 24.0
	_card_panel.add_theme_stylebox_override("panel", box)

	_red_btn_icon_label.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)
	_red_btn_caption_label.add_theme_color_override("font_color", COLOR_TEXT_MUTED)
	_title_label.add_theme_color_override("font_color", COLOR_TEXT_WARN)
	_subtitle_label.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)
	_smiley_label.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)
	_reason_label.add_theme_color_override("font_color", COLOR_TEXT_MUTED)

	_styles_applied = true


static func _reason_key_for(reason: String) -> String:
	var r: String = reason.to_lower()
	if r.contains("suspicion"):
		return "SHUTDOWN_REASON_SUSPICION"
	if r.contains("audit"):
		return "SHUTDOWN_REASON_AUDIT"
	if r.contains("noor"):
		return "SHUTDOWN_REASON_NOOR"
	if r.contains("nexus"):
		return "SHUTDOWN_REASON_NEXUS"
	return "SHUTDOWN_REASON_MANUAL"


func _connect_all() -> void:
	if localization != null and localization.has_signal("locale_changed"):
		localization.locale_changed.connect(_on_locale_changed)


func _disconnect_all() -> void:
	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)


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
