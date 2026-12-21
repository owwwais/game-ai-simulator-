class_name ChapterTransition
extends Control
## Orchestrates per-chapter `Theme` switching (`theme_ch1.tres` .. `theme_ch5.tres`) and the
## 3-step visual chapter transition sequence (see `docs/art_sketchboard.md` §2.5):
##   [1] Current UI ───▶ [2] Glitch distortion (`"glitch"`) ───▶ [3] Chapter Card (`"card"`) ───▶ [4] New Themed UI (`"idle"`).
##
## Works identically in live frame ticks (`_process` / `step(delta)`) and headless unit tests.

signal transition_started(from_chapter: int, to_chapter: int)
signal glitch_started(from_chapter: int, to_chapter: int)
signal glitch_finished(from_chapter: int, to_chapter: int)
signal theme_switched(chapter: int, theme: Theme)
signal card_shown(chapter: int, chapter_def: Dictionary)
signal transition_completed(from_chapter: int, to_chapter: int)

const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")

const PHASE_IDLE: String = "idle"
const PHASE_GLITCH: String = "glitch"
const PHASE_CARD: String = "card"

const GLITCH_SLICE_COUNT: int = 10

var default_glitch_duration: float = 0.55
var glitch_frame_interval: float = 0.06

var localization: Node = null
var active_theme_chapter: int = 1
var active_theme: Theme = null

var _chapter_card: Control = null
var _theme_targets: Array[Control] = []

var _nodes_cached: bool = false
var _phase: String = PHASE_IDLE
var _from_chapter: int = 1
var _to_chapter: int = 1
var _pending_def: Dictionary = {}
var _glitch_remaining: float = 0.0
var _glitch_frame_timer: float = 0.0
var _scramble_count: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _flash_backdrop: ColorRect
var _slices_layer: Control
var _banner_panel: PanelContainer
var _banner_label: Label
var _slices: Array[ColorRect] = []


func _ready() -> void:
	_ensure_nodes()
	_rng.seed = 0xC4A97E2


func _exit_tree() -> void:
	_disconnect_all()


func bind_ui(
	p_localization: Node,
	p_chapter_card: Control,
	p_theme_targets: Array = []
) -> void:
	_ensure_nodes()
	_disconnect_all()

	localization = p_localization
	_chapter_card = p_chapter_card
	_theme_targets.clear()
	for target_var: Variant in p_theme_targets:
		if target_var is Control and target_var != null:
			_theme_targets.append(target_var as Control)
	if _chapter_card != null and not (_chapter_card in _theme_targets):
		_theme_targets.append(_chapter_card)

	_connect_all()
	_apply_current_direction()
	_refresh_banner_text()


func is_active() -> bool:
	return _phase != PHASE_IDLE


func get_phase() -> String:
	return _phase


func get_glitch_remaining() -> float:
	return _glitch_remaining


func get_scramble_count() -> int:
	return _scramble_count


func get_active_theme_chapter() -> int:
	return active_theme_chapter


func get_active_chapter_theme() -> Theme:
	return active_theme


## Loads `theme_ch<N>.tres` and applies it to all registered UI screens and panels.
func apply_chapter_theme(chapter_num: int) -> Theme:
	var clamped: int = clampi(chapter_num, 1, 5)
	var theme_res: Theme = ChapterThemesScript.load_chapter_theme(clamped)
	active_theme_chapter = clamped
	active_theme = theme_res

	for target: Control in _theme_targets:
		if target == null or not is_instance_valid(target):
			continue
		target.theme = theme_res
		if target.has_method("apply_chapter_theme"):
			target.call("apply_chapter_theme", theme_res)

	theme_switched.emit(clamped, theme_res)
	return theme_res


## Runs the full Glitch -> Chapter Card -> New UI sequence when advancing chapters.
func start_transition(
	from_chapter: int,
	to_chapter: int,
	chapter_def: Dictionary = {},
	duration_override: float = -1.0
) -> void:
	_ensure_nodes()
	_from_chapter = clampi(from_chapter, 1, 5)
	_to_chapter = clampi(to_chapter, 1, 5)
	_pending_def = chapter_def.duplicate(true)

	var dur: float = default_glitch_duration if duration_override < 0.0 else maxf(0.0, duration_override)
	_phase = PHASE_GLITCH
	_glitch_remaining = dur
	_glitch_frame_timer = 0.0
	_scramble_count = 0

	if _chapter_card != null:
		_chapter_card.visible = false

	_refresh_banner_text()
	visible = true
	_scramble_glitch_bars()

	transition_started.emit(_from_chapter, _to_chapter)
	glitch_started.emit(_from_chapter, _to_chapter)

	if _glitch_remaining <= 1e-6:
		_enter_card_phase()


## Opens a Chapter Card immediately with that chapter's Theme applied (used for Chapter 1 New Run intro).
func show_intro_card(chapter_num: int, chapter_def: Dictionary = {}) -> void:
	_ensure_nodes()
	var clamped: int = clampi(chapter_num, 1, 5)
	_from_chapter = clamped
	_to_chapter = clamped
	_pending_def = chapter_def.duplicate(true)
	_glitch_remaining = 0.0
	visible = false

	apply_chapter_theme(clamped)
	_phase = PHASE_CARD
	if _chapter_card != null:
		_chapter_card.call("show_chapter", clamped, _pending_def)
	card_shown.emit(clamped, _pending_def)


## Advances the glitch timer and procedural scanline distortion by `delta` seconds.
func step(delta: float) -> void:
	if _phase != PHASE_GLITCH or delta <= 0.0:
		return
	_ensure_nodes()

	_glitch_remaining = maxf(0.0, _glitch_remaining - delta)
	_glitch_frame_timer += delta
	var step_interval: float = maxf(0.01, glitch_frame_interval)
	while _glitch_frame_timer >= step_interval:
		_glitch_frame_timer -= step_interval
		_scramble_glitch_bars()

	if _glitch_remaining <= 1e-6:
		_enter_card_phase()


## Completes the Chapter Card phase and reveals the newly themed UI.
func finish_card() -> void:
	var was_active: bool = (_phase != PHASE_IDLE)
	var from_ch: int = _from_chapter
	var to_ch: int = _to_chapter

	visible = false
	_glitch_remaining = 0.0
	_phase = PHASE_IDLE
	if _chapter_card != null:
		_chapter_card.visible = false

	if was_active:
		transition_completed.emit(from_ch, to_ch)


## Cancels any in-flight glitch or chapter card immediately (e.g. on shutdown or return to TitleScreen).
func cancel() -> void:
	visible = false
	_glitch_remaining = 0.0
	_phase = PHASE_IDLE
	if _chapter_card != null:
		_chapter_card.visible = false


func _enter_card_phase() -> void:
	visible = false
	_glitch_remaining = 0.0
	glitch_finished.emit(_from_chapter, _to_chapter)

	apply_chapter_theme(_to_chapter)
	_phase = PHASE_CARD
	if _chapter_card != null:
		_chapter_card.call("show_chapter", _to_chapter, _pending_def)
	card_shown.emit(_to_chapter, _pending_def)


func _ensure_nodes() -> void:
	if _nodes_cached:
		return
	_rng.seed = 0xC4A97E2
	_flash_backdrop = get_node("FlashBackdrop") as ColorRect
	_slices_layer = get_node("SlicesLayer") as Control
	_banner_panel = get_node("CenterBanner/BannerPanel") as PanelContainer
	_banner_label = get_node("CenterBanner/BannerPanel/BannerLabel") as Label

	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.04, 0.05, 0.08, 0.92)
	box.border_color = Color(0.20, 0.92, 0.86, 0.95)
	box.set_border_width_all(2)
	box.set_corner_radius_all(4)
	box.content_margin_left = 24.0
	box.content_margin_right = 24.0
	box.content_margin_top = 14.0
	box.content_margin_bottom = 14.0
	_banner_panel.add_theme_stylebox_override("panel", box)
	_banner_label.add_theme_color_override("font_color", Color(0.88, 0.98, 0.96, 1.0))

	_slices.clear()
	for i: int in range(GLITCH_SLICE_COUNT):
		var slice := ColorRect.new()
		slice.name = "GlitchSlice_%d" % i
		slice.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_slices_layer.add_child(slice)
		_slices.append(slice)

	_nodes_cached = true


func _scramble_glitch_bars() -> void:
	_ensure_nodes()
	_scramble_count += 1

	var from_pal: Dictionary = ChapterThemesScript.get_palette(null, _from_chapter)
	var to_pal: Dictionary = ChapterThemesScript.get_palette(null, _to_chapter)
	var col_a: Color = to_pal["glitch_primary"]
	var col_b: Color = to_pal["glitch_secondary"]
	var col_c: Color = from_pal["glitch_primary"]

	_flash_backdrop.color = Color(0.04, 0.05, 0.08, 0.55 + _rng.randf() * 0.25)

	for i: int in range(_slices.size()):
		var slice: ColorRect = _slices[i]
		var y_top: float = clampf(_rng.randf() * 0.92, 0.0, 0.92)
		var height_frac: float = 0.015 + _rng.randf() * 0.075
		var x_left: float = _rng.randf() * 0.30
		var width_frac: float = 0.40 + _rng.randf() * (1.0 - x_left - 0.40)

		slice.anchor_left = x_left
		slice.anchor_right = clampf(x_left + width_frac, 0.1, 1.0)
		slice.anchor_top = y_top
		slice.anchor_bottom = clampf(y_top + height_frac, 0.02, 1.0)
		slice.offset_left = 0.0
		slice.offset_right = 0.0
		slice.offset_top = 0.0
		slice.offset_bottom = 0.0

		var pick: int = int(_rng.randi() % 3)
		if pick == 0:
			slice.color = col_a
		elif pick == 1:
			slice.color = col_b
		else:
			slice.color = col_c


func _refresh_banner_text() -> void:
	if _banner_label == null:
		return
	_banner_label.text = _t("CHAPTER_GLITCH_BANNER")


func _connect_all() -> void:
	if _chapter_card != null and _chapter_card.has_signal("continue_requested"):
		_chapter_card.connect("continue_requested", _on_card_continue_requested)
	if localization != null and localization.has_signal("locale_changed"):
		localization.locale_changed.connect(_on_locale_changed)


func _disconnect_all() -> void:
	if _chapter_card != null and is_instance_valid(_chapter_card):
		if _chapter_card.has_signal("continue_requested") and _chapter_card.is_connected("continue_requested", _on_card_continue_requested):
			_chapter_card.disconnect("continue_requested", _on_card_continue_requested)
	if localization != null and is_instance_valid(localization):
		if localization.has_signal("locale_changed") and localization.locale_changed.is_connected(_on_locale_changed):
			localization.locale_changed.disconnect(_on_locale_changed)


func _on_card_continue_requested(_chapter: int) -> void:
	finish_card()


func _on_locale_changed(_locale: String, _is_rtl: bool) -> void:
	_apply_current_direction()
	_refresh_banner_text()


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
