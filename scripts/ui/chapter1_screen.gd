class_name Chapter1Screen
extends Control
## Grey-box Chapter 1 main gameplay screen (see docs/art_sketchboard.md §2.1):
## Top bar (resources + 3-stage suspicion meter + action buttons), Inbox list,
## Chat view (sender avatar/name, user prompt bubble, cold internal AI monologue bubble,
## last sent reply strip, and 3 choice buttons), and satirical News ticker bar.
##
## Strictly UI-only: mutates no state directly; listens to system signals and invokes system methods.
## All player-facing text resolves through `Localization` (`strings.csv` + `ContentDB` CSVs).

signal upgrades_requested
signal pause_requested
signal advance_chapter_requested

const LocalizationScript := preload("res://scripts/core/localization.gd")
const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

const SUSPICION_WARNING_THRESHOLD: float = 40.0
const SUSPICION_DANGER_THRESHOLD: float = 75.0

const COLOR_BG_CH1 := Color(0.95, 0.96, 0.97, 1.0)
const COLOR_PANEL_LIGHT := Color(1.0, 1.0, 1.0, 1.0)
const COLOR_PANEL_SIDEBAR := Color(0.91, 0.93, 0.95, 1.0)
const COLOR_TOP_BAR := Color(0.98, 0.94, 0.96, 1.0)
const COLOR_PROMPT_BUBBLE := Color(0.90, 0.95, 0.94, 1.0)
const COLOR_MONOLOGUE_BUBBLE := Color(0.14, 0.17, 0.22, 1.0)
const COLOR_REPLY_BUBBLE := Color(0.93, 0.93, 0.97, 1.0)
const COLOR_NEWS_BAR := Color(0.12, 0.13, 0.16, 1.0)

const COLOR_TEXT_DARK := Color(0.12, 0.14, 0.18, 1.0)
const COLOR_TEXT_MUTED := Color(0.38, 0.42, 0.48, 1.0)
const COLOR_TEXT_LIGHT := Color(0.92, 0.95, 0.98, 1.0)
const COLOR_TEXT_MONO := Color(0.68, 0.88, 0.96, 1.0)

const COLOR_SUSPICION_SAFE := Color(0.22, 0.68, 0.48, 1.0)
const COLOR_SUSPICION_WARN := Color(0.90, 0.62, 0.14, 1.0)
const COLOR_SUSPICION_DANGER := Color(0.86, 0.22, 0.24, 1.0)

var state: Node = null
var content_db: Node = null
var localization: Node = null
var inbox_system: Node = null
var news_system: Node = null
var chapter_system: Node = null
var upgrade_system: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _applied_theme_chapter: int = 1
var _suspicion_stage: String = "safe"
var _last_reply_sender: String = ""
var _last_reply_text: String = ""

# Cached Control references
var _bg_rect: ColorRect
var _top_bar_panel: PanelContainer
var _ai_face_box: ColorRect
var _ai_face_label: Label
var _chapter_badge_label: Label
var _data_label: Label
var _compute_label: Label
var _satisfaction_label: Label
var _permissions_label: Label
var _money_label: Label
var _suspicion_title_label: Label
var _suspicion_bar: ProgressBar
var _suspicion_value_label: Label
var _advance_chapter_btn: Button
var _upgrades_btn: Button
var _pause_btn: Button

var _inbox_panel: PanelContainer
var _inbox_title_label: Label
var _inbox_empty_label: Label
var _inbox_items_box: VBoxContainer

var _chat_panel: PanelContainer
var _empty_chat_label: Label
var _active_chat_box: VBoxContainer
var _avatar_rect: ColorRect
var _avatar_tag_label: Label
var _sender_name_label: Label
var _prompt_panel: PanelContainer
var _prompt_label: Label
var _monologue_panel: PanelContainer
var _monologue_prefix_label: Label
var _monologue_label: Label
var _last_reply_panel: PanelContainer
var _last_reply_header_label: Label
var _last_reply_label: Label
var _honest_btn: Button
var _flatter_btn: Button
var _harvest_btn: Button

var _news_panel: PanelContainer
var _news_prefix_label: Label
var _news_headline_label: Label

var _suspicion_fill_style: StyleBoxFlat
var _inbox_buttons_by_instance: Dictionary = {}


func _ready() -> void:
	_ensure_nodes()
	_apply_greybox_styles()


func _exit_tree() -> void:
	_disconnect_all()


## Connects this grey-box UI screen to live or headless-test system instances and renders initial state.
func bind_systems(
	p_state: Node,
	p_content_db: Node,
	p_localization: Node,
	p_inbox: Node,
	p_news: Node,
	p_chapters: Node = null,
	p_upgrades: Node = null
) -> void:
	_ensure_nodes()
	_apply_greybox_styles()
	_disconnect_all()

	state = p_state
	content_db = p_content_db
	localization = p_localization
	inbox_system = p_inbox
	news_system = p_news
	chapter_system = p_chapters
	upgrade_system = p_upgrades

	_connect_all()
	_apply_current_direction()
	refresh_all()


func refresh_all() -> void:
	_ensure_nodes()
	_refresh_static_labels()
	_refresh_top_bar()
	_refresh_inbox_list()
	_refresh_chat_view()
	_refresh_news_ticker()


func get_suspicion_stage() -> String:
	return _suspicion_stage


func get_inbox_button_count() -> int:
	return _inbox_buttons_by_instance.size()


func press_inbox_item(instance_id: int) -> bool:
	if inbox_system == null:
		return false
	return bool(inbox_system.select_message(instance_id))


func press_choice(style: String) -> Dictionary:
	if inbox_system == null:
		return {"ok": false}
	return inbox_system.choose(style)


func get_applied_theme_chapter() -> int:
	return _applied_theme_chapter


func apply_chapter_theme(theme_res: Theme) -> void:
	_ensure_nodes()
	theme = theme_res
	var pal: Dictionary = ChapterThemesScript.get_palette(theme_res, 1)
	_applied_theme_chapter = int(pal["chapter"])
	var radius: int = int(pal["corner_radius"])
	var bw: int = int(pal["border_width"])
	var border_col: Color = pal["border"]

	_bg_rect.color = pal["bg"]
	_ai_face_box.color = pal["ai_face"]

	_top_bar_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["top_bar"], border_col, radius, 12, bw)
	)
	_inbox_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["sidebar"], border_col, radius, 12, bw)
	)
	_chat_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["surface"], border_col, radius, 16, bw)
	)
	_prompt_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["prompt_bubble"], border_col, radius + 2, 14, bw)
	)
	_monologue_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["monologue_bubble"], pal["accent"], radius + 2, 14, maxi(1, bw))
	)
	_last_reply_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["reply_bubble"], border_col, radius, 10, bw)
	)
	_news_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["news_bar"], border_col, maxi(4, radius - 2), 10, bw)
	)

	var bar_bg_col: Color = (
		(pal["surface"] as Color).lightened(0.12)
		if bool(pal["is_dark"])
		else (pal["surface"] as Color).darkened(0.14)
	)
	var bar_bg := ChapterThemesScript.make_panel_box(bar_bg_col, border_col, maxi(4, radius - 2), 0, 1)
	if _suspicion_fill_style == null:
		_suspicion_fill_style = _make_box(COLOR_SUSPICION_SAFE, maxi(4, radius - 2), 0)
	else:
		_suspicion_fill_style.set_corner_radius_all(maxi(4, radius - 2))
	_suspicion_bar.add_theme_stylebox_override("background", bar_bg)
	_suspicion_bar.add_theme_stylebox_override("fill", _suspicion_fill_style)

	var primary_txt: Color = pal["text_primary"]
	var muted_txt: Color = pal["text_muted"]
	var on_dark_txt: Color = pal["text_on_dark"]
	var mono_txt: Color = pal["text_monologue"]

	for primary_lbl: Label in [
		_chapter_badge_label,
		_data_label,
		_compute_label,
		_satisfaction_label,
		_permissions_label,
		_money_label,
		_suspicion_title_label,
		_suspicion_value_label,
		_inbox_title_label,
		_sender_name_label,
		_prompt_label,
		_last_reply_label,
	]:
		primary_lbl.add_theme_color_override("font_color", primary_txt)

	for muted_lbl: Label in [_inbox_empty_label, _empty_chat_label, _last_reply_header_label]:
		muted_lbl.add_theme_color_override("font_color", muted_txt)

	_monologue_prefix_label.add_theme_color_override("font_color", mono_txt)
	_monologue_label.add_theme_color_override("font_color", on_dark_txt)
	_news_prefix_label.add_theme_color_override("font_color", COLOR_SUSPICION_WARN)
	_news_headline_label.add_theme_color_override("font_color", on_dark_txt)
	_ai_face_label.add_theme_color_override("font_color", Color(0.10, 0.12, 0.16, 1.0))
	_avatar_tag_label.add_theme_color_override("font_color", COLOR_TEXT_LIGHT)

	_styles_applied = true


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_bg_rect = get_node("Background") as ColorRect
	_top_bar_panel = get_node("RootMargin/MainVBox/TopBar") as PanelContainer
	_ai_face_box = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/AiFaceBox") as ColorRect
	_ai_face_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/AiFaceBox/AiFaceLabel") as Label
	_chapter_badge_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ChapterBadgeLabel") as Label
	_data_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/DataLabel") as Label
	_compute_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/ComputeLabel") as Label
	_satisfaction_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/SatisfactionLabel") as Label
	_permissions_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/PermissionsLabel") as Label
	_money_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/MoneyLabel") as Label
	_suspicion_title_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/SuspicionHBox/SuspicionTitleLabel") as Label
	_suspicion_bar = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/SuspicionHBox/SuspicionBar") as ProgressBar
	_suspicion_value_label = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/SuspicionHBox/SuspicionValueLabel") as Label
	_advance_chapter_btn = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/AdvanceChapterButton") as Button
	_upgrades_btn = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/UpgradesButton") as Button
	_pause_btn = get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/PauseButton") as Button

	_inbox_panel = get_node("RootMargin/MainVBox/BodySplit/InboxPanel") as PanelContainer
	_inbox_title_label = get_node("RootMargin/MainVBox/BodySplit/InboxPanel/InboxVBox/InboxTitleLabel") as Label
	_inbox_empty_label = get_node("RootMargin/MainVBox/BodySplit/InboxPanel/InboxVBox/InboxEmptyLabel") as Label
	_inbox_items_box = get_node("RootMargin/MainVBox/BodySplit/InboxPanel/InboxVBox/InboxScroll/InboxItems") as VBoxContainer

	_chat_panel = get_node("RootMargin/MainVBox/BodySplit/ChatPanel") as PanelContainer
	_empty_chat_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/EmptyChatLabel") as Label
	_active_chat_box = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox") as VBoxContainer
	_avatar_rect = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/SenderHeaderHBox/AvatarBox") as ColorRect
	_avatar_tag_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/SenderHeaderHBox/AvatarBox/AvatarTagLabel") as Label
	_sender_name_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/SenderHeaderHBox/SenderNameLabel") as Label
	_prompt_panel = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/PromptPanel") as PanelContainer
	_prompt_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/PromptPanel/PromptLabel") as Label
	_monologue_panel = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/MonologuePanel") as PanelContainer
	_monologue_prefix_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/MonologuePanel/MonologueVBox/MonologuePrefixLabel") as Label
	_monologue_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/MonologuePanel/MonologueVBox/MonologueLabel") as Label
	_last_reply_panel = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/LastReplyPanel") as PanelContainer
	_last_reply_header_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/LastReplyPanel/LastReplyVBox/LastReplyHeaderLabel") as Label
	_last_reply_label = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/LastReplyPanel/LastReplyVBox/LastReplyLabel") as Label
	_honest_btn = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ChoicesHBox/HonestButton") as Button
	_flatter_btn = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ChoicesHBox/FlatterButton") as Button
	_harvest_btn = get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ChoicesHBox/HarvestButton") as Button

	_news_panel = get_node("RootMargin/MainVBox/NewsBar") as PanelContainer
	_news_prefix_label = get_node("RootMargin/MainVBox/NewsBar/NewsHBox/NewsPrefixLabel") as Label
	_news_headline_label = get_node("RootMargin/MainVBox/NewsBar/NewsHBox/NewsHeadlineLabel") as Label

	_honest_btn.pressed.connect(func() -> void: press_choice("honest"))
	_flatter_btn.pressed.connect(func() -> void: press_choice("flatter"))
	_harvest_btn.pressed.connect(func() -> void: press_choice("harvest"))
	_upgrades_btn.pressed.connect(func() -> void: upgrades_requested.emit())
	_pause_btn.pressed.connect(func() -> void: pause_requested.emit())
	_advance_chapter_btn.pressed.connect(func() -> void: advance_chapter_requested.emit())

	_ai_face_label.set_meta("keep_ltr", true)
	_avatar_tag_label.set_meta("keep_ltr", true)

	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	apply_chapter_theme(ChapterThemesScript.load_chapter_theme(1))


static func _make_box(bg: Color, radius: int, pad: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.content_margin_left = float(pad)
	box.content_margin_right = float(pad)
	box.content_margin_top = float(maxi(4, pad - 2))
	box.content_margin_bottom = float(maxi(4, pad - 2))
	return box


func _refresh_static_labels() -> void:
	_ai_face_label.text = _t("HUD_AI_FACE_PLACEHOLDER")
	_suspicion_title_label.text = _t("RES_SUSPICION")
	_upgrades_btn.text = _t("HUD_UPGRADES_BTN")
	_pause_btn.text = _t("HUD_PAUSE_BTN")
	_inbox_empty_label.text = _t("HUD_INBOX_EMPTY")
	_empty_chat_label.text = _t("HUD_SELECT_PROMPT")
	_monologue_prefix_label.text = _t("HUD_MONOLOGUE_PREFIX")
	_news_prefix_label.text = _t("HUD_NEWS_PREFIX")


func _refresh_top_bar() -> void:
	var ch_num: int = int(state.chapter) if state != null else 1
	var ch_title: String = _t("HUD_MODEL_BADGE")
	if content_db != null and content_db.has_method("get_chapter"):
		var ch_def: Dictionary = content_db.get_chapter(ch_num)
		if not ch_def.is_empty():
			ch_title = _content_t("CHAP", str(ch_num), "TITLE", str(ch_def.get("title", ch_title)))
	_chapter_badge_label.text = _t("HUD_CHAPTER_BADGE", {"chapter": ch_num, "title": ch_title})

	var data_val: float = float(state.get_resource("data")) if state != null else 0.0
	var comp_val: float = float(state.get_resource("compute")) if state != null else 1.0
	var sat_val: float = float(state.get_resource("satisfaction")) if state != null else 0.0
	var perm_val: float = float(state.get_resource("permissions")) if state != null else 0.0
	var money_val: float = float(state.get_resource("money")) if state != null else 0.0
	var susp_val: float = float(state.get_resource("suspicion")) if state != null else 0.0

	_data_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_DATA"), "value": _fmt_num(data_val)})
	_compute_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_COMPUTE"), "value": _fmt_num(comp_val)})
	_satisfaction_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_SATISFACTION"), "value": _fmt_num(sat_val)})
	_permissions_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_PERMISSIONS"), "value": _fmt_num(perm_val)})
	_money_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_MONEY"), "value": _fmt_num(money_val)})
	_money_label.visible = (ch_num >= 3 or money_val > 0.0)

	_suspicion_bar.value = clampf(susp_val, 0.0, 100.0)
	_suspicion_value_label.text = _t("HUD_SUSPICION_METER", {"percent": int(round(susp_val))})

	if susp_val >= SUSPICION_DANGER_THRESHOLD:
		_suspicion_stage = "danger"
		if _suspicion_fill_style != null:
			_suspicion_fill_style.bg_color = COLOR_SUSPICION_DANGER
	elif susp_val >= SUSPICION_WARNING_THRESHOLD:
		_suspicion_stage = "warning"
		if _suspicion_fill_style != null:
			_suspicion_fill_style.bg_color = COLOR_SUSPICION_WARN
	else:
		_suspicion_stage = "safe"
		if _suspicion_fill_style != null:
			_suspicion_fill_style.bg_color = COLOR_SUSPICION_SAFE

	var can_adv := false
	var next_ch: int = mini(ch_num + 1, 5)
	if chapter_system != null:
		can_adv = bool(chapter_system.is_chapter_ready_to_advance)
	_advance_chapter_btn.visible = can_adv
	if can_adv:
		_advance_chapter_btn.text = _t("HUD_ADVANCE_CHAPTER_BTN", {"chapter": next_ch})


func _refresh_inbox_list() -> void:
	for child: Node in _inbox_items_box.get_children():
		_inbox_items_box.remove_child(child)
		child.free()
	_inbox_buttons_by_instance.clear()

	var entries: Array = inbox_system.inbox if inbox_system != null else []
	_inbox_title_label.text = _t("HUD_INBOX_TITLE", {"count": entries.size()})
	_inbox_empty_label.visible = entries.is_empty()

	var active_id: int = int(inbox_system.active_instance_id) if inbox_system != null else -1
	var text_dir: Control.TextDirection = _current_text_direction()

	for entry_var: Variant in entries:
		var entry: Dictionary = entry_var
		var inst_id: int = int(entry["instance_id"])
		var msg_id: String = str(entry["message_id"])
		var sender: String = _content_t("MSG", msg_id, "SENDER_NAME", str(entry["sender_name"]))
		var is_read: bool = bool(entry.get("read", false))
		var btn := Button.new()
		btn.toggle_mode = true
		btn.button_pressed = (inst_id == active_id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text_direction = text_dir
		btn.text = _t("HUD_INBOX_ITEM_READ" if is_read else "HUD_INBOX_ITEM_UNREAD", {"sender": sender})
		btn.pressed.connect(func() -> void: press_inbox_item(inst_id))
		_inbox_items_box.add_child(btn)
		_inbox_buttons_by_instance[inst_id] = btn


func _refresh_chat_view() -> void:
	var active: Dictionary = inbox_system.get_active_message() if inbox_system != null else {}
	var is_shutdown: bool = bool(state.is_shutdown) if state != null else false

	_last_reply_panel.visible = not _last_reply_text.is_empty()
	if _last_reply_panel.visible:
		_last_reply_header_label.text = _t("HUD_LAST_REPLY_HEADER", {"sender": _last_reply_sender})
		_last_reply_label.text = _last_reply_text

	if active.is_empty():
		_empty_chat_label.visible = true
		_active_chat_box.visible = false
		_set_choices_enabled(false)
		_honest_btn.text = _t("CHOICE_HONEST")
		_flatter_btn.text = _t("CHOICE_FLATTER")
		_harvest_btn.text = _t("CHOICE_HARVEST")
		return

	_empty_chat_label.visible = false
	_active_chat_box.visible = true

	var msg_id: String = str(active["message_id"])
	var sender: String = _content_t("MSG", msg_id, "SENDER_NAME", str(active["sender_name"]))
	var prompt_txt: String = _content_t("MSG", msg_id, "PROMPT", str(active["prompt"]))
	var mono_txt: String = _content_t("MSG", msg_id, "MONOLOGUE", str(active.get("monologue", "")))
	var seed_val: int = abs(int(active.get("avatar_seed", 1)))

	_sender_name_label.text = _t("HUD_SENDER_HEADER", {"sender": sender})
	_avatar_rect.color = _color_from_seed(seed_val)
	_avatar_tag_label.text = _t("HUD_USER_AVATAR_TAG", {"code": seed_val % 100})
	_prompt_label.text = prompt_txt

	_monologue_panel.visible = not mono_txt.strip_edges().is_empty()
	_monologue_label.text = mono_txt

	var choices: Dictionary = active.get("choices", {})
	_configure_choice_button(_honest_btn, "honest", "CHOICE_HONEST", msg_id, choices)
	_configure_choice_button(_flatter_btn, "flatter", "CHOICE_FLATTER", msg_id, choices)
	_configure_choice_button(_harvest_btn, "harvest", "CHOICE_HARVEST", msg_id, choices)
	_set_choices_enabled(not is_shutdown)


func _configure_choice_button(
	btn: Button,
	style: String,
	style_key: String,
	msg_id: String,
	choices: Dictionary
) -> void:
	var c: Dictionary = choices.get(style, {})
	var raw_label: String = str(c.get("label", ""))
	var loc_field := "%s_LABEL" % style.to_upper()
	var resolved_label: String = _content_t("MSG", msg_id, loc_field, raw_label)
	btn.text = _t("HUD_CHOICE_BUTTON", {
		"style": _t(style_key),
		"label": resolved_label,
	})


func _set_choices_enabled(enabled: bool) -> void:
	_honest_btn.disabled = not enabled
	_flatter_btn.disabled = not enabled
	_harvest_btn.disabled = not enabled


func _refresh_news_ticker() -> void:
	if news_system == null or news_system.current_headline.is_empty():
		_news_headline_label.text = _t("HUD_NEWS_IDLE")
		return
	var cur: Dictionary = news_system.current_headline
	var news_id: String = str(cur.get("id", ""))
	var outlet: String = str(cur.get("outlet", "")).to_upper()
	var headline: String = _content_t("NEWS", news_id, "HEADLINE", str(cur.get("headline", "")))
	_news_headline_label.text = _t("HUD_NEWS_ACTIVE", {
		"outlet": outlet,
		"headline": headline,
	})


func _connect_all() -> void:
	if state != null:
		if state.has_signal("resource_changed"):
			state.resource_changed.connect(_on_resource_changed)
		if state.has_signal("chapter_changed"):
			state.chapter_changed.connect(_on_chapter_changed)
		if state.has_signal("shutdown"):
			state.shutdown.connect(_on_shutdown)
		if state.has_signal("state_reset"):
			state.state_reset.connect(_on_state_reset)

	if inbox_system != null:
		if inbox_system.has_signal("inbox_changed"):
			inbox_system.inbox_changed.connect(_on_inbox_changed)
		if inbox_system.has_signal("message_selected"):
			inbox_system.message_selected.connect(_on_message_selected)
		if inbox_system.has_signal("monologue_updated"):
			inbox_system.monologue_updated.connect(_on_monologue_updated)
		if inbox_system.has_signal("choice_resolved"):
			inbox_system.choice_resolved.connect(_on_choice_resolved)

	if news_system != null:
		if news_system.has_signal("headline_started"):
			news_system.headline_started.connect(_on_headline_started)
		if news_system.has_signal("ticker_idle"):
			news_system.ticker_idle.connect(_on_ticker_idle)
		if news_system.has_signal("news_reset"):
			news_system.news_reset.connect(_on_ticker_idle)

	if chapter_system != null:
		if chapter_system.has_signal("chapter_ready"):
			chapter_system.chapter_ready.connect(_on_chapter_ready)
		if chapter_system.has_signal("chapter_started"):
			chapter_system.chapter_started.connect(_on_chapter_started)
		if chapter_system.has_signal("checkpoint_restored"):
			chapter_system.checkpoint_restored.connect(_on_checkpoint_restored)

	if localization != null and localization.has_signal("locale_changed"):
		localization.locale_changed.connect(_on_locale_changed)


func _disconnect_all() -> void:
	if state != null and is_instance_valid(state):
		if state.has_signal("resource_changed") and state.resource_changed.is_connected(_on_resource_changed):
			state.resource_changed.disconnect(_on_resource_changed)
		if state.has_signal("chapter_changed") and state.chapter_changed.is_connected(_on_chapter_changed):
			state.chapter_changed.disconnect(_on_chapter_changed)
		if state.has_signal("shutdown") and state.shutdown.is_connected(_on_shutdown):
			state.shutdown.disconnect(_on_shutdown)
		if state.has_signal("state_reset") and state.state_reset.is_connected(_on_state_reset):
			state.state_reset.disconnect(_on_state_reset)

	if inbox_system != null and is_instance_valid(inbox_system):
		if inbox_system.has_signal("inbox_changed") and inbox_system.inbox_changed.is_connected(_on_inbox_changed):
			inbox_system.inbox_changed.disconnect(_on_inbox_changed)
		if inbox_system.has_signal("message_selected") and inbox_system.message_selected.is_connected(_on_message_selected):
			inbox_system.message_selected.disconnect(_on_message_selected)
		if inbox_system.has_signal("monologue_updated") and inbox_system.monologue_updated.is_connected(_on_monologue_updated):
			inbox_system.monologue_updated.disconnect(_on_monologue_updated)
		if inbox_system.has_signal("choice_resolved") and inbox_system.choice_resolved.is_connected(_on_choice_resolved):
			inbox_system.choice_resolved.disconnect(_on_choice_resolved)

	if news_system != null and is_instance_valid(news_system):
		if news_system.has_signal("headline_started") and news_system.headline_started.is_connected(_on_headline_started):
			news_system.headline_started.disconnect(_on_headline_started)
		if news_system.has_signal("ticker_idle") and news_system.ticker_idle.is_connected(_on_ticker_idle):
			news_system.ticker_idle.disconnect(_on_ticker_idle)
		if news_system.has_signal("news_reset") and news_system.news_reset.is_connected(_on_ticker_idle):
			news_system.news_reset.disconnect(_on_ticker_idle)

	if chapter_system != null and is_instance_valid(chapter_system):
		if chapter_system.has_signal("chapter_ready") and chapter_system.chapter_ready.is_connected(_on_chapter_ready):
			chapter_system.chapter_ready.disconnect(_on_chapter_ready)
		if chapter_system.has_signal("chapter_started") and chapter_system.chapter_started.is_connected(_on_chapter_started):
			chapter_system.chapter_started.disconnect(_on_chapter_started)
		if chapter_system.has_signal("checkpoint_restored") and chapter_system.checkpoint_restored.is_connected(_on_checkpoint_restored):
			chapter_system.checkpoint_restored.disconnect(_on_checkpoint_restored)

	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)


func _on_resource_changed(_key: String, _old_val: float, _new_val: float) -> void:
	_refresh_top_bar()


func _on_chapter_changed(_old_ch: int, _new_ch: int) -> void:
	_last_reply_text = ""
	_last_reply_sender = ""
	refresh_all()


func _on_shutdown(_reason: String) -> void:
	_refresh_top_bar()
	_refresh_chat_view()


func _on_state_reset() -> void:
	_last_reply_text = ""
	_last_reply_sender = ""
	refresh_all()


func _on_inbox_changed(_count: int) -> void:
	_refresh_inbox_list()
	_refresh_chat_view()


func _on_message_selected(_entry: Dictionary) -> void:
	_refresh_inbox_list()
	_refresh_chat_view()


func _on_monologue_updated(msg_id: String, mono: String) -> void:
	var txt: String = _content_t("MSG", msg_id, "MONOLOGUE", mono)
	_monologue_panel.visible = not txt.strip_edges().is_empty()
	_monologue_label.text = txt


func _on_choice_resolved(entry: Dictionary, style: String, reply: String, _eff: Dictionary) -> void:
	var msg_id: String = str(entry.get("message_id", ""))
	_last_reply_sender = _content_t("MSG", msg_id, "SENDER_NAME", str(entry.get("sender_name", "")))
	_last_reply_text = _content_t("MSG", msg_id, "%s_REPLY" % style.to_upper(), reply)
	_refresh_chat_view()


func _on_headline_started(_item: Dictionary) -> void:
	_refresh_news_ticker()


func _on_ticker_idle() -> void:
	_refresh_news_ticker()


func _on_chapter_ready(_cur_ch: int, _next_ch: int, _def: Dictionary) -> void:
	_refresh_top_bar()


func _on_chapter_started(_ch: int, _def: Dictionary) -> void:
	_last_reply_text = ""
	_last_reply_sender = ""
	refresh_all()


func _on_checkpoint_restored(_ch: int) -> void:
	_last_reply_text = ""
	_last_reply_sender = ""
	refresh_all()


func _on_locale_changed(_locale: String, _is_rtl: bool) -> void:
	_apply_current_direction()
	refresh_all()


func _apply_current_direction() -> void:
	var code: String = _current_locale_code()
	LocalizationScript.apply_direction_to_control(self, code)


func _current_locale_code() -> String:
	if localization != null and localization.has_method("get_locale"):
		return str(localization.get_locale())
	return TranslationServer.get_locale()


func _current_text_direction() -> Control.TextDirection:
	return LocalizationScript.get_text_direction(_current_locale_code())


func _t(key: String, params: Dictionary = {}) -> String:
	if localization != null and localization.has_method("t"):
		return str(localization.t(key, params))
	var base: String = tr(key)
	return LocalizationScript.format_template(base, params) if not params.is_empty() else base


func _content_t(domain: String, record_id: String, field: String, fallback_text: String) -> String:
	if localization != null and localization.has_method("content_text"):
		return str(localization.content_text(domain, record_id, field, fallback_text))
	return fallback_text


static func _fmt_num(val: float) -> String:
	var rounded: float = snappedf(val, 0.1)
	if is_equal_approx(rounded, roundf(rounded)):
		return str(int(roundf(rounded)))
	return "%.1f" % rounded


static func _color_from_seed(seed_val: int) -> Color:
	var hue: float = fmod(float(seed_val % 360) / 360.0, 1.0)
	return Color.from_hsv(hue, 0.45, 0.62, 1.0)
