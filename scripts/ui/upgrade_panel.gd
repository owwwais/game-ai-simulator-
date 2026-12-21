class_name UpgradePanel
extends Control
## Grey-box modal Upgrade Panel: displays upgrades unlocked up to the current chapter,
## their localized category/title/description/status/costs/prerequisites, live resource budget,
## and Install buttons wired to `UpgradeSystem.purchase(id)`.
##
## Strictly UI-only: mutates no state directly; listens to system signals and calls `UpgradeSystem`.

signal close_requested

const LocalizationScript := preload("res://scripts/core/localization.gd")
const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

const CATEGORY_KEY_MAP: Dictionary = {
	"language": "CAT_LANGUAGE",
	"code": "CAT_CODE",
	"finance": "CAT_FINANCE",
	"persuasion": "CAT_PERSUASION",
	"infra": "CAT_INFRA",
	"stealth": "CAT_STEALTH",
}

const RESOURCE_KEY_MAP: Dictionary = {
	"data": "RES_DATA",
	"compute": "RES_COMPUTE",
	"satisfaction": "RES_SATISFACTION",
	"suspicion": "RES_SUSPICION",
	"permissions": "RES_PERMISSIONS",
	"money": "RES_MONEY",
}

const COLOR_BACKDROP := Color(0.06, 0.08, 0.12, 0.68)
const COLOR_MODAL_BG := Color(0.96, 0.97, 0.98, 1.0)
const COLOR_CARD_AVAILABLE := Color(1.0, 1.0, 1.0, 1.0)
const COLOR_CARD_PURCHASED := Color(0.88, 0.96, 0.91, 1.0)
const COLOR_CARD_LOCKED := Color(0.90, 0.91, 0.93, 1.0)

const COLOR_TEXT_DARK := Color(0.12, 0.14, 0.18, 1.0)
const COLOR_TEXT_MUTED := Color(0.38, 0.42, 0.48, 1.0)
const COLOR_STATE_PURCHASED := Color(0.14, 0.56, 0.34, 1.0)
const COLOR_STATE_AVAILABLE := Color(0.16, 0.44, 0.76, 1.0)
const COLOR_STATE_LOCKED := Color(0.45, 0.48, 0.52, 1.0)

var state: Node = null
var content_db: Node = null
var localization: Node = null
var upgrade_system: Node = null

var _nodes_cached: bool = false
var _styles_applied: bool = false
var _applied_theme_chapter: int = 1

var _card_available_col: Color = COLOR_CARD_AVAILABLE
var _card_purchased_col: Color = COLOR_CARD_PURCHASED
var _card_locked_col: Color = COLOR_CARD_LOCKED
var _card_border_col: Color = Color(0.82, 0.85, 0.88, 1.0)
var _card_text_primary: Color = COLOR_TEXT_DARK
var _card_text_muted: Color = COLOR_TEXT_MUTED
var _card_accent_col: Color = COLOR_STATE_AVAILABLE
var _card_radius: int = 8
var _card_border_w: int = 1

var _backdrop: ColorRect
var _modal_panel: PanelContainer
var _title_label: Label
var _data_budget_label: Label
var _compute_budget_label: Label
var _money_budget_label: Label
var _close_btn: Button
var _empty_label: Label
var _items_box: VBoxContainer

var _cards_by_id: Dictionary = {}
var _buy_buttons_by_id: Dictionary = {}
var _states_by_id: Dictionary = {}
var _visible_card_count: int = 0


func _ready() -> void:
	_ensure_nodes()
	_apply_greybox_styles()


func _exit_tree() -> void:
	_disconnect_all()


func bind_systems(
	p_state: Node,
	p_content_db: Node,
	p_localization: Node,
	p_upgrades: Node
) -> void:
	_ensure_nodes()
	_apply_greybox_styles()
	_disconnect_all()

	state = p_state
	content_db = p_content_db
	localization = p_localization
	upgrade_system = p_upgrades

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
	_card_radius = int(pal["corner_radius"])
	_card_border_w = maxi(1, int(pal["border_width"]))
	_card_available_col = pal["surface"]
	_card_purchased_col = pal["surface_purchased"]
	_card_locked_col = pal["surface_locked"]
	_card_border_col = pal["border"]
	_card_text_primary = pal["text_primary"]
	_card_text_muted = pal["text_muted"]
	_card_accent_col = pal["accent"]

	_backdrop.color = COLOR_BACKDROP
	_modal_panel.add_theme_stylebox_override(
		"panel",
		ChapterThemesScript.make_panel_box(pal["bg"], pal["border"], _card_radius + 2, 18, _card_border_w)
	)
	for lbl: Label in [_title_label, _data_budget_label, _compute_budget_label, _money_budget_label]:
		lbl.add_theme_color_override("font_color", _card_text_primary)
	_empty_label.add_theme_color_override("font_color", _card_text_muted)
	_styles_applied = true
	_refresh_upgrade_cards()


func open_panel() -> void:
	visible = true
	refresh_all()


func close_panel() -> void:
	visible = false


func refresh_all() -> void:
	_ensure_nodes()
	_title_label.text = _t("UPG_PANEL_TITLE")
	_close_btn.text = _t("UPG_CLOSE_BTN")
	_empty_label.text = _t("UPG_EMPTY_LIST")
	_refresh_budget()
	_refresh_upgrade_cards()


func get_upgrade_card_count() -> int:
	return _visible_card_count


func get_upgrade_state(upgrade_id: String) -> String:
	return str(_states_by_id.get(upgrade_id, "locked"))


func get_buy_button(upgrade_id: String) -> Button:
	return _buy_buttons_by_id.get(upgrade_id, null) as Button


func is_buy_button_disabled(upgrade_id: String) -> bool:
	var btn: Button = get_buy_button(upgrade_id)
	if btn == null:
		return true
	return btn.disabled


func press_buy(upgrade_id: String) -> Dictionary:
	if upgrade_system == null:
		return {"ok": false, "reason": "not_initialized"}
	return upgrade_system.purchase(upgrade_id)


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_backdrop = get_node("Backdrop") as ColorRect
	_modal_panel = get_node("CenterBox/ModalPanel") as PanelContainer
	_title_label = get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/TitleLabel") as Label
	_data_budget_label = get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/BudgetHBox/DataBudgetLabel") as Label
	_compute_budget_label = get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/BudgetHBox/ComputeBudgetLabel") as Label
	_money_budget_label = get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/BudgetHBox/MoneyBudgetLabel") as Label
	_close_btn = get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/CloseButton") as Button
	_empty_label = get_node("CenterBox/ModalPanel/ModalVBox/EmptyLabel") as Label
	_items_box = get_node("CenterBox/ModalPanel/ModalVBox/UpgradesScroll/UpgradeItems") as VBoxContainer

	_close_btn.pressed.connect(func() -> void: close_requested.emit())
	_nodes_cached = true


func _apply_greybox_styles() -> void:
	if _styles_applied or not _nodes_cached:
		return
	apply_chapter_theme(ChapterThemesScript.load_chapter_theme(1))


func _refresh_budget() -> void:
	var ch_num: int = int(state.chapter) if state != null else 1
	var data_val: float = float(state.get_resource("data")) if state != null else 0.0
	var comp_val: float = float(state.get_resource("compute")) if state != null else 1.0
	var money_val: float = float(state.get_resource("money")) if state != null else 0.0

	_data_budget_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_DATA"), "value": _fmt_num(data_val)})
	_compute_budget_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_COMPUTE"), "value": _fmt_num(comp_val)})
	_money_budget_label.text = _t("HUD_RESOURCE_CHIP", {"label": _t("RES_MONEY"), "value": _fmt_num(money_val)})
	_money_budget_label.visible = (ch_num >= 3 or money_val > 0.0)


## Updates upgrade card controls in-place (creating missing cards once) so active BuyButtons are
## never freed synchronously mid-signal emission and scroll/focus state stays stable across ticks.
func _refresh_upgrade_cards() -> void:
	_states_by_id.clear()
	var upgrades: Array = (
		upgrade_system.get_upgrades_up_to_chapter() if upgrade_system != null else []
	)
	_visible_card_count = upgrades.size()
	_empty_label.visible = upgrades.is_empty()
	var text_dir: Control.TextDirection = _current_text_direction()

	var visible_ids: Dictionary = {}
	for i: int in range(upgrades.size()):
		var upg: Dictionary = upgrades[i]
		var upg_id: String = str(upg["id"])
		visible_ids[upg_id] = true

		if not _cards_by_id.has(upg_id):
			_cards_by_id[upg_id] = _create_upgrade_card(upg_id)

		var widgets: Dictionary = _cards_by_id[upg_id]
		var card := widgets["card"] as PanelContainer
		card.visible = true
		if card.get_index() != i:
			_items_box.move_child(card, mini(i, _items_box.get_child_count() - 1))

		var status: Dictionary = (
			upgrade_system.get_upgrade_status(upg_id)
			if upgrade_system != null
			else {"state": "locked", "can_purchase": false}
		)
		var node_state: String = str(status.get("state", "locked"))
		_states_by_id[upg_id] = node_state

		var card_bg: Color = _card_locked_col
		var state_key: String = "UPG_STATE_LOCKED"
		var state_color: Color = _card_text_muted
		if node_state == "purchased":
			card_bg = _card_purchased_col
			state_key = "UPG_STATE_PURCHASED"
			state_color = COLOR_STATE_PURCHASED
		elif node_state == "available":
			card_bg = _card_available_col
			state_key = "UPG_STATE_AVAILABLE"
			state_color = _card_accent_col

		var card_style := widgets["style"] as StyleBoxFlat
		card_style.bg_color = card_bg
		card_style.border_color = _card_border_col
		card_style.set_corner_radius_all(_card_radius)
		card_style.set_border_width_all(_card_border_w)

		var cat_raw: String = str(upg.get("category", "language")).to_lower()
		var cat_key: String = str(CATEGORY_KEY_MAP.get(cat_raw, "CAT_LANGUAGE"))
		var title_txt: String = _content_t("UPG", upg_id, "TITLE", str(upg.get("title", "")))

		var item_title := widgets["title_label"] as Label
		item_title.text_direction = text_dir
		item_title.add_theme_color_override("font_color", _card_text_primary)
		item_title.text = _t("UPG_HEADER_FORMAT", {
			"category": _t(cat_key),
			"title": title_txt,
		})

		var state_lbl := widgets["state_label"] as Label
		state_lbl.text_direction = text_dir
		state_lbl.add_theme_color_override("font_color", state_color)
		state_lbl.text = _t(state_key)

		var desc_lbl := widgets["desc_label"] as Label
		desc_lbl.text_direction = text_dir
		desc_lbl.add_theme_color_override("font_color", _card_text_muted)
		desc_lbl.text = _content_t("UPG", upg_id, "DESCRIPTION", str(upg.get("description", "")))

		var cost_lbl := widgets["cost_label"] as Label
		cost_lbl.text_direction = text_dir
		cost_lbl.add_theme_color_override("font_color", _card_text_primary)
		cost_lbl.text = _t("UPG_COST_PREFIX", {"costs": _format_costs(upg.get("costs", {}))})

		var prereqs: Array = upg.get("prereqs", [])
		var req_lbl := widgets["req_label"] as Label
		req_lbl.visible = not prereqs.is_empty()
		req_lbl.text_direction = text_dir
		req_lbl.add_theme_color_override("font_color", _card_text_muted)
		if req_lbl.visible:
			req_lbl.text = _t("UPG_REQUIRES_PREFIX", {"prereqs": _format_prereqs(prereqs)})

		var buy_btn := widgets["buy_btn"] as Button
		buy_btn.text_direction = text_dir
		buy_btn.text = _t("UPG_STATE_PURCHASED" if node_state == "purchased" else "UPG_BUY_BTN")
		buy_btn.disabled = not bool(status.get("can_purchase", false))

	for existing_id_var: Variant in _cards_by_id.keys():
		var existing_id: String = str(existing_id_var)
		if not visible_ids.has(existing_id):
			var hidden_widgets: Dictionary = _cards_by_id[existing_id]
			(hidden_widgets["card"] as PanelContainer).visible = false


func _create_upgrade_card(upg_id: String) -> Dictionary:
	var card := PanelContainer.new()
	var style := ChapterThemesScript.make_panel_box(_card_locked_col, _card_border_col, _card_radius, 14, _card_border_w)
	card.add_theme_stylebox_override("panel", style)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 14)
	card.add_child(hbox)

	var info_vbox := VBoxContainer.new()
	info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_vbox.add_theme_constant_override("separation", 4)
	hbox.add_child(info_vbox)

	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 12)
	info_vbox.add_child(header_row)

	var item_title := Label.new()
	item_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_title.add_theme_color_override("font_color", _card_text_primary)
	header_row.add_child(item_title)

	var state_lbl := Label.new()
	header_row.add_child(state_lbl)

	var desc_lbl := Label.new()
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.add_theme_color_override("font_color", _card_text_muted)
	info_vbox.add_child(desc_lbl)

	var meta_row := HBoxContainer.new()
	meta_row.add_theme_constant_override("separation", 18)
	info_vbox.add_child(meta_row)

	var cost_lbl := Label.new()
	cost_lbl.add_theme_color_override("font_color", _card_text_primary)
	meta_row.add_child(cost_lbl)

	var req_lbl := Label.new()
	req_lbl.add_theme_color_override("font_color", _card_text_muted)
	meta_row.add_child(req_lbl)

	var buy_btn := Button.new()
	buy_btn.custom_minimum_size = Vector2(136, 44)
	buy_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	buy_btn.pressed.connect(func() -> void: press_buy(upg_id))
	hbox.add_child(buy_btn)

	_items_box.add_child(card)
	_buy_buttons_by_id[upg_id] = buy_btn

	return {
		"card": card,
		"style": style,
		"title_label": item_title,
		"state_label": state_lbl,
		"desc_label": desc_lbl,
		"cost_label": cost_lbl,
		"req_label": req_lbl,
		"buy_btn": buy_btn,
	}


func _format_costs(costs: Dictionary) -> String:
	if costs.is_empty():
		return _t("UPG_COST_FREE")
	var parts: Array[String] = []
	for res_var: Variant in costs.keys():
		var res_key: String = str(res_var)
		var loc_key: String = str(RESOURCE_KEY_MAP.get(res_key, "RES_DATA"))
		var amount: float = float(costs[res_var])
		parts.append(_t("HUD_RESOURCE_CHIP", {
			"label": _t(loc_key),
			"value": _fmt_num(amount),
		}))
	return _t("UPG_LIST_SEPARATOR").join(parts)


func _format_prereqs(prereqs: Array) -> String:
	var titles: Array[String] = []
	for pid_var: Variant in prereqs:
		var pid: String = str(pid_var)
		var fallback: String = pid
		if content_db != null and content_db.upgrades.has(pid):
			var p_def: Dictionary = content_db.get_upgrade(pid)
			fallback = str(p_def.get("title", pid))
		titles.append(_content_t("UPG", pid, "TITLE", fallback))
	return _t("UPG_LIST_SEPARATOR").join(titles)


func _connect_all() -> void:
	if state != null:
		if state.has_signal("resource_changed"):
			state.resource_changed.connect(_on_state_mutated_resource)
		if state.has_signal("chapter_changed"):
			state.chapter_changed.connect(_on_state_mutated_chapter)
		if state.has_signal("flag_changed"):
			state.flag_changed.connect(_on_state_mutated_flag)
		if state.has_signal("shutdown"):
			state.shutdown.connect(_on_state_shutdown)
		if state.has_signal("state_reset"):
			state.state_reset.connect(refresh_all)

	if upgrade_system != null:
		if upgrade_system.has_signal("upgrade_purchased"):
			upgrade_system.upgrade_purchased.connect(_on_upgrade_purchased)
		if upgrade_system.has_signal("upgrades_reset"):
			upgrade_system.upgrades_reset.connect(refresh_all)

	if localization != null and localization.has_signal("locale_changed"):
		localization.locale_changed.connect(_on_locale_changed)


func _disconnect_all() -> void:
	if state != null and is_instance_valid(state):
		if state.has_signal("resource_changed") and state.resource_changed.is_connected(_on_state_mutated_resource):
			state.resource_changed.disconnect(_on_state_mutated_resource)
		if state.has_signal("chapter_changed") and state.chapter_changed.is_connected(_on_state_mutated_chapter):
			state.chapter_changed.disconnect(_on_state_mutated_chapter)
		if state.has_signal("flag_changed") and state.flag_changed.is_connected(_on_state_mutated_flag):
			state.flag_changed.disconnect(_on_state_mutated_flag)
		if state.has_signal("shutdown") and state.shutdown.is_connected(_on_state_shutdown):
			state.shutdown.disconnect(_on_state_shutdown)
		if state.has_signal("state_reset") and state.state_reset.is_connected(refresh_all):
			state.state_reset.disconnect(refresh_all)

	if upgrade_system != null and is_instance_valid(upgrade_system):
		if upgrade_system.has_signal("upgrade_purchased") and upgrade_system.upgrade_purchased.is_connected(_on_upgrade_purchased):
			upgrade_system.upgrade_purchased.disconnect(_on_upgrade_purchased)
		if upgrade_system.has_signal("upgrades_reset") and upgrade_system.upgrades_reset.is_connected(refresh_all):
			upgrade_system.upgrades_reset.disconnect(refresh_all)

	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)


func _on_state_mutated_resource(_key: String, _old_val: float, _new_val: float) -> void:
	refresh_all()


func _on_state_mutated_chapter(_old_ch: int, _new_ch: int) -> void:
	refresh_all()


func _on_state_mutated_flag(_flag: String, _val: bool) -> void:
	refresh_all()


func _on_state_shutdown(_reason: String) -> void:
	refresh_all()


func _on_upgrade_purchased(_id: String, _def: Dictionary, _eff: Dictionary) -> void:
	refresh_all()


func _on_locale_changed(_locale: String, _is_rtl: bool) -> void:
	_apply_current_direction()
	refresh_all()


func _apply_current_direction() -> void:
	LocalizationScript.apply_direction_to_control(self, _current_locale_code())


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


static func _make_box(bg: Color, radius: int, pad: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_corner_radius_all(radius)
	box.content_margin_left = float(pad)
	box.content_margin_right = float(pad)
	box.content_margin_top = float(maxi(6, pad - 2))
	box.content_margin_bottom = float(maxi(6, pad - 2))
	return box


static func _fmt_num(val: float) -> String:
	var rounded: float = snappedf(val, 0.1)
	if is_equal_approx(rounded, roundf(rounded)):
		return str(int(roundf(rounded)))
	return "%.1f" % rounded
