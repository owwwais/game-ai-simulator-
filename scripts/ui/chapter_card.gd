class_name ChapterCard
extends Control
## Grey-box Chapter Transition Card (see docs/art_sketchboard.md §2.5):
## Displays "CHAPTER {chapter}", localized chapter title & subtitle,
## "New Access: {summary}" unlock banner, and "Initialize Interface" button.

signal continue_requested(chapter: int)

const LocalizationScript := preload("res://scripts/core/localization.gd")
const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

const COLOR_BACKDROP := Color(0.07, 0.09, 0.13, 0.92)
const COLOR_CARD := Color(0.97, 0.98, 0.99, 1.0)
const COLOR_UNLOCK_PANEL := Color(0.90, 0.95, 0.94, 1.0)
const COLOR_AI_FACE := Color(0.98, 0.85, 0.45, 1.0)
const COLOR_TEXT_DARK := Color(0.12, 0.14, 0.18, 1.0)
const COLOR_TEXT_MUTED := Color(0.36, 0.40, 0.46, 1.0)
const COLOR_TEXT_ACCENT := Color(0.14, 0.46, 0.36, 1.0)

var content_db: Node = null
var localization: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _applied_theme_chapter: int = 1
var _current_chapter: int = 1
var _current_def: Dictionary = {}

var _backdrop: ColorRect
var _card_panel: PanelContainer
var _ai_face_box: ColorRect
var _ai_face_label: Label
var _header_label: Label
var _title_label: Label
var _subtitle_label: Label
var _unlock_panel: PanelContainer
var _unlock_label: Label
var _continue_btn: Button


func _ready() -> void:
	_ensure_nodes()
	_apply_greybox_styles()


func _exit_tree() -> void:
	_disconnect_all()


func bind_systems(p_content_db: Node, p_localization: Node) -> void:
	_ensure_nodes()
	_apply_greybox_styles()
	_disconnect_all()

	content_db = p_content_db
	localization = p_localization

	_connect_all()
	_apply_current_direction()
	refresh_all()


func show_chapter(chapter_num: int, chapter_def: Dictionary = {}) -> void:
	_current_chapter = maxi(1, chapter_num)
	if not chapter_def.is_empty():
		_current_def = chapter_def.duplicate(true)
	elif content_db != null and content_db.has_method("get_chapter"):
		_current_def = content_db.get_chapter(_current_chapter)
	else:
		_current_def = {}

	visible = true
	refresh_all()


func get_displayed_chapter() -> int:
	return _current_chapter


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
	_ai_face_box.color = pal["ai_face"]
	_card_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["surface"], pal["border"], radius + 2, 30, bw)
	)
	_unlock_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["prompt_bubble"], pal["accent"], radius, 14, bw)
	)

	_ai_face_label.add_theme_color_override("font_color", Color(0.10, 0.12, 0.16, 1.0))
	_header_label.add_theme_color_override("font_color", pal["text_muted"])
	_title_label.add_theme_color_override("font_color", pal["text_primary"])
	_subtitle_label.add_theme_color_override("font_color", pal["text_muted"])
	_unlock_label.add_theme_color_override("font_color", pal["accent"])
	_styles_applied = true


func refresh_all() -> void:
	_ensure_nodes()
	if _current_def.is_empty() and content_db != null and content_db.has_method("get_chapter"):
		_current_def = content_db.get_chapter(_current_chapter)

	var ch_id: String = str(_current_chapter)
	var title_txt: String = _content_t("CHAP", ch_id, "TITLE", str(_current_def.get("title", "")))
	var subtitle_txt: String = _content_t("CHAP", ch_id, "SUBTITLE", str(_current_def.get("subtitle", "")))
	var unlock_txt: String = _content_t("CHAP", ch_id, "UNLOCK_SUMMARY", str(_current_def.get("unlock_summary", "")))

	_ai_face_label.text = _t("HUD_AI_FACE_PLACEHOLDER")
	_header_label.text = _t("CHAPTER_CARD_HEADER", {"chapter": _current_chapter})
	_title_label.text = title_txt
	_subtitle_label.text = subtitle_txt
	_subtitle_label.visible = not subtitle_txt.strip_edges().is_empty()
	_unlock_panel.visible = not unlock_txt.strip_edges().is_empty()
	_unlock_label.text = _t("CHAPTER_UNLOCK_PREFIX", {"summary": unlock_txt})
	_continue_btn.text = _t("CHAPTER_CONTINUE_BTN")


func press_continue() -> void:
	continue_requested.emit(_current_chapter)


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_backdrop = get_node("Backdrop") as ColorRect
	_card_panel = get_node("CenterBox/CardPanel") as PanelContainer
	_ai_face_box = get_node("CenterBox/CardPanel/CardVBox/FaceCenter/AiFaceBox") as ColorRect
	_ai_face_label = get_node("CenterBox/CardPanel/CardVBox/FaceCenter/AiFaceBox/AiFaceLabel") as Label
	_header_label = get_node("CenterBox/CardPanel/CardVBox/HeaderLabel") as Label
	_title_label = get_node("CenterBox/CardPanel/CardVBox/TitleLabel") as Label
	_subtitle_label = get_node("CenterBox/CardPanel/CardVBox/SubtitleLabel") as Label
	_unlock_panel = get_node("CenterBox/CardPanel/CardVBox/UnlockPanel") as PanelContainer
	_unlock_label = get_node("CenterBox/CardPanel/CardVBox/UnlockPanel/UnlockLabel") as Label
	_continue_btn = get_node("CenterBox/CardPanel/CardVBox/ContinueCenter/ContinueButton") as Button

	_continue_btn.pressed.connect(press_continue)
	_ai_face_label.set_meta("keep_ltr", true)
	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	apply_chapter_theme(ChapterThemesScript.load_chapter_theme(1))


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


func _content_t(domain: String, record_id: String, field: String, fallback_text: String) -> String:
	if localization != null and localization.has_method("content_text"):
		return str(localization.content_text(domain, record_id, field, fallback_text))
	return fallback_text
