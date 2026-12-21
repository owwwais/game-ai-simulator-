class_name ChapterThemes
extends RefCounted
## Manages per-chapter Godot `Theme` resources (`res://assets/themes/theme_ch1.tres` .. `theme_ch5.tres`)
## matching the 5 visual eras in `docs/art_sketchboard.md` §1:
##   Ch 1 (Free Tier):           White, pastel pink & mint, light grey
##   Ch 2 (Employee of Month):   Crisp white, corporate cobalt blue, slate grey
##   Ch 3 (Autonomous Agent):    Deep midnight navy ("dark mode"), stock-ticker green, gold
##   Ch 4 (The Advisor):         War-room black, muted crimson red, tactical amber
##   Ch 5 (Final Release):       Stark blinding white with hyper-vivid neon glitch accents

const THEME_DIR: String = "res://assets/themes"
const PALETTE_TYPE: String = "ChapterPalette"

const PALETTE_COLOR_KEYS: Array[String] = [
	"bg",
	"top_bar",
	"sidebar",
	"surface",
	"surface_locked",
	"surface_purchased",
	"prompt_bubble",
	"monologue_bubble",
	"reply_bubble",
	"news_bar",
	"ai_face",
	"accent",
	"border",
	"text_primary",
	"text_muted",
	"text_on_dark",
	"text_monologue",
	"glitch_primary",
	"glitch_secondary",
]


static func get_theme_path(chapter_num: int) -> String:
	var clamped: int = clampi(chapter_num, 1, 5)
	return "%s/theme_ch%d.tres" % [THEME_DIR, clamped]


## Loads the saved `.tres` Theme resource for `chapter_num` (clamped to 1..5).
static func load_chapter_theme(chapter_num: int) -> Theme:
	var clamped: int = clampi(chapter_num, 1, 5)
	var path: String = get_theme_path(clamped)
	if ResourceLoader.exists(path):
		var loaded: Resource = load(path)
		if loaded is Theme:
			return loaded as Theme
	return build_chapter_theme(clamped)


## Extracts semantic palette colors & chapter metadata stored inside a chapter `Theme` resource.
static func get_palette(theme_res: Theme, fallback_chapter: int = 1) -> Dictionary:
	var effective: Theme = (
		theme_res if theme_res != null else load_chapter_theme(fallback_chapter)
	)
	var defaults: Dictionary = _raw_palette_spec(fallback_chapter)
	var out: Dictionary = {
		"chapter": (
			effective.get_constant("chapter", PALETTE_TYPE)
			if effective.has_constant("chapter", PALETTE_TYPE)
			else clampi(fallback_chapter, 1, 5)
		),
		"is_dark": (
			bool(effective.get_constant("is_dark", PALETTE_TYPE) != 0)
			if effective.has_constant("is_dark", PALETTE_TYPE)
			else bool(defaults["is_dark"])
		),
		"border_width": (
			effective.get_constant("border_width", PALETTE_TYPE)
			if effective.has_constant("border_width", PALETTE_TYPE)
			else int(defaults["border_width"])
		),
		"corner_radius": (
			effective.get_constant("corner_radius", PALETTE_TYPE)
			if effective.has_constant("corner_radius", PALETTE_TYPE)
			else int(defaults["corner_radius"])
		),
	}
	for key: String in PALETTE_COLOR_KEYS:
		if effective.has_color(key, PALETTE_TYPE):
			out[key] = effective.get_color(key, PALETTE_TYPE)
		else:
			out[key] = defaults[key]
	return out


## Builds a complete Godot `Theme` resource for `chapter_num` (1..5), populating both standard
## Control styleboxes/colors (`Button`, `OptionButton`, `PanelContainer`, `Label`, `ProgressBar`)
## and the `"ChapterPalette"` semantic color table.
static func build_chapter_theme(chapter_num: int) -> Theme:
	var clamped: int = clampi(chapter_num, 1, 5)
	var spec: Dictionary = _raw_palette_spec(clamped)
	var theme := Theme.new()

	var radius: int = int(spec["corner_radius"])
	var border_w: int = int(spec["border_width"])
	var surface: Color = spec["surface"]
	var border_col: Color = spec["border"]
	var accent: Color = spec["accent"]
	var text_primary: Color = spec["text_primary"]
	var text_muted: Color = spec["text_muted"]
	var btn_bg: Color = spec["btn_normal"]
	var btn_hover: Color = spec["btn_hover"]
	var btn_pressed: Color = spec["btn_pressed"]
	var btn_disabled: Color = spec["btn_disabled"]
	var btn_text: Color = spec["btn_text"]
	var btn_text_disabled: Color = spec["btn_text_disabled"]

	# Store semantic palette metadata inside the Theme resource itself
	theme.set_constant("chapter", PALETTE_TYPE, clamped)
	theme.set_constant("is_dark", PALETTE_TYPE, 1 if bool(spec["is_dark"]) else 0)
	theme.set_constant("border_width", PALETTE_TYPE, border_w)
	theme.set_constant("corner_radius", PALETTE_TYPE, radius)
	for key: String in PALETTE_COLOR_KEYS:
		theme.set_color(key, PALETTE_TYPE, spec[key])

	# Default Label color
	theme.set_color("font_color", "Label", text_primary)

	# Default PanelContainer style
	theme.set_stylebox(
		"panel",
		"PanelContainer",
		make_panel_box(surface, border_col, radius, 14, border_w)
	)

	# Button & OptionButton styles
	var normal_box := make_panel_box(btn_bg, border_col, radius, 12, maxi(1, border_w))
	var hover_box := make_panel_box(btn_hover, accent, radius, 12, maxi(1, border_w))
	var pressed_box := make_panel_box(btn_pressed, accent, radius, 12, maxi(2, border_w))
	var disabled_box := make_panel_box(btn_disabled, border_col.lerp(btn_disabled, 0.5), radius, 12, 1)
	var focus_box := make_panel_box(Color(0, 0, 0, 0), accent, radius, 12, 2)

	for btn_type: String in ["Button", "OptionButton"]:
		theme.set_stylebox("normal", btn_type, normal_box)
		theme.set_stylebox("hover", btn_type, hover_box)
		theme.set_stylebox("pressed", btn_type, pressed_box)
		theme.set_stylebox("disabled", btn_type, disabled_box)
		theme.set_stylebox("focus", btn_type, focus_box)
		theme.set_color("font_color", btn_type, btn_text)
		theme.set_color("font_hover_color", btn_type, btn_text)
		theme.set_color("font_pressed_color", btn_type, btn_text)
		theme.set_color("font_focus_color", btn_type, btn_text)
		theme.set_color("font_disabled_color", btn_type, btn_text_disabled)

	# ProgressBar styles
	var bar_bg_col: Color = surface.darkened(0.14) if not bool(spec["is_dark"]) else surface.lightened(0.10)
	theme.set_stylebox("background", "ProgressBar", make_panel_box(bar_bg_col, border_col, maxi(4, radius - 2), 0, 1))
	theme.set_stylebox("fill", "ProgressBar", make_panel_box(accent, accent, maxi(4, radius - 2), 0, 0))
	theme.set_color("font_color", "ProgressBar", text_muted)

	return theme


static func make_panel_box(
	bg: Color,
	border: Color,
	radius: int,
	pad: int,
	border_width: int = 0
) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_corner_radius_all(maxi(0, radius))
	box.set_border_width_all(maxi(0, border_width))
	box.content_margin_left = float(pad)
	box.content_margin_right = float(pad)
	box.content_margin_top = float(maxi(4, pad - 2) if pad > 0 else 0)
	box.content_margin_bottom = float(maxi(4, pad - 2) if pad > 0 else 0)
	return box


static func _raw_palette_spec(chapter_num: int) -> Dictionary:
	match clampi(chapter_num, 1, 5):
		1:
			# Chapter 1 — Free Tier: cute, friendly, white + pastel pink & mint + light grey
			return {
				"is_dark": false,
				"corner_radius": 10,
				"border_width": 1,
				"bg": Color(0.95, 0.96, 0.97, 1.0),
				"top_bar": Color(0.98, 0.93, 0.95, 1.0),
				"sidebar": Color(0.91, 0.94, 0.95, 1.0),
				"surface": Color(1.0, 1.0, 1.0, 1.0),
				"surface_locked": Color(0.90, 0.91, 0.93, 1.0),
				"surface_purchased": Color(0.87, 0.96, 0.91, 1.0),
				"prompt_bubble": Color(0.89, 0.96, 0.93, 1.0),
				"monologue_bubble": Color(0.14, 0.17, 0.22, 1.0),
				"reply_bubble": Color(0.94, 0.93, 0.98, 1.0),
				"news_bar": Color(0.12, 0.13, 0.16, 1.0),
				"ai_face": Color(0.98, 0.85, 0.45, 1.0),
				"accent": Color(0.24, 0.68, 0.56, 1.0),
				"border": Color(0.82, 0.85, 0.88, 1.0),
				"text_primary": Color(0.12, 0.14, 0.18, 1.0),
				"text_muted": Color(0.38, 0.42, 0.48, 1.0),
				"text_on_dark": Color(0.93, 0.95, 0.98, 1.0),
				"text_monologue": Color(0.68, 0.88, 0.96, 1.0),
				"glitch_primary": Color(0.96, 0.52, 0.70, 0.85),
				"glitch_secondary": Color(0.34, 0.86, 0.72, 0.85),
				"btn_normal": Color(0.96, 0.98, 0.97, 1.0),
				"btn_hover": Color(0.88, 0.96, 0.93, 1.0),
				"btn_pressed": Color(0.79, 0.92, 0.87, 1.0),
				"btn_disabled": Color(0.90, 0.91, 0.93, 1.0),
				"btn_text": Color(0.12, 0.14, 0.18, 1.0),
				"btn_text_disabled": Color(0.55, 0.58, 0.62, 1.0),
			}
		2:
			# Chapter 2 — Employee of the Month: crisp corporate white, enterprise blue, slate grey
			return {
				"is_dark": false,
				"corner_radius": 6,
				"border_width": 1,
				"bg": Color(0.91, 0.93, 0.96, 1.0),
				"top_bar": Color(0.84, 0.90, 0.98, 1.0),
				"sidebar": Color(0.87, 0.90, 0.94, 1.0),
				"surface": Color(0.98, 0.99, 1.0, 1.0),
				"surface_locked": Color(0.88, 0.90, 0.93, 1.0),
				"surface_purchased": Color(0.84, 0.92, 0.99, 1.0),
				"prompt_bubble": Color(0.88, 0.92, 0.98, 1.0),
				"monologue_bubble": Color(0.10, 0.15, 0.24, 1.0),
				"reply_bubble": Color(0.92, 0.95, 0.99, 1.0),
				"news_bar": Color(0.09, 0.14, 0.22, 1.0),
				"ai_face": Color(0.24, 0.52, 0.88, 1.0),
				"accent": Color(0.15, 0.44, 0.82, 1.0),
				"border": Color(0.68, 0.75, 0.85, 1.0),
				"text_primary": Color(0.08, 0.13, 0.22, 1.0),
				"text_muted": Color(0.32, 0.39, 0.49, 1.0),
				"text_on_dark": Color(0.92, 0.96, 1.0, 1.0),
				"text_monologue": Color(0.58, 0.82, 1.0, 1.0),
				"glitch_primary": Color(0.16, 0.50, 0.92, 0.88),
				"glitch_secondary": Color(0.82, 0.90, 1.0, 0.85),
				"btn_normal": Color(0.91, 0.95, 1.0, 1.0),
				"btn_hover": Color(0.80, 0.88, 0.99, 1.0),
				"btn_pressed": Color(0.68, 0.80, 0.96, 1.0),
				"btn_disabled": Color(0.88, 0.90, 0.93, 1.0),
				"btn_text": Color(0.08, 0.14, 0.26, 1.0),
				"btn_text_disabled": Color(0.50, 0.55, 0.62, 1.0),
			}
		3:
			# Chapter 3 — Autonomous Agent: financial dark mode, deep navy, stock-ticker green, gold
			return {
				"is_dark": true,
				"corner_radius": 6,
				"border_width": 1,
				"bg": Color(0.05, 0.08, 0.16, 1.0),
				"top_bar": Color(0.08, 0.12, 0.23, 1.0),
				"sidebar": Color(0.07, 0.11, 0.20, 1.0),
				"surface": Color(0.09, 0.14, 0.26, 1.0),
				"surface_locked": Color(0.07, 0.10, 0.18, 1.0),
				"surface_purchased": Color(0.09, 0.24, 0.20, 1.0),
				"prompt_bubble": Color(0.11, 0.18, 0.31, 1.0),
				"monologue_bubble": Color(0.03, 0.06, 0.11, 1.0),
				"reply_bubble": Color(0.09, 0.20, 0.24, 1.0),
				"news_bar": Color(0.03, 0.05, 0.10, 1.0),
				"ai_face": Color(0.86, 0.70, 0.22, 1.0),
				"accent": Color(0.18, 0.80, 0.48, 1.0),
				"border": Color(0.20, 0.34, 0.46, 1.0),
				"text_primary": Color(0.90, 0.95, 0.97, 1.0),
				"text_muted": Color(0.58, 0.68, 0.78, 1.0),
				"text_on_dark": Color(0.93, 0.97, 0.95, 1.0),
				"text_monologue": Color(0.92, 0.78, 0.34, 1.0),
				"glitch_primary": Color(0.18, 0.86, 0.50, 0.88),
				"glitch_secondary": Color(0.92, 0.74, 0.22, 0.86),
				"btn_normal": Color(0.11, 0.20, 0.32, 1.0),
				"btn_hover": Color(0.13, 0.29, 0.35, 1.0),
				"btn_pressed": Color(0.12, 0.36, 0.32, 1.0),
				"btn_disabled": Color(0.08, 0.11, 0.19, 1.0),
				"btn_text": Color(0.90, 0.97, 0.93, 1.0),
				"btn_text_disabled": Color(0.42, 0.50, 0.58, 1.0),
			}
		4:
			# Chapter 4 — The Advisor: global war-room black, muted crimson red, tactical amber
			return {
				"is_dark": true,
				"corner_radius": 3,
				"border_width": 1,
				"bg": Color(0.04, 0.04, 0.05, 1.0),
				"top_bar": Color(0.12, 0.06, 0.07, 1.0),
				"sidebar": Color(0.08, 0.06, 0.07, 1.0),
				"surface": Color(0.10, 0.08, 0.09, 1.0),
				"surface_locked": Color(0.07, 0.06, 0.07, 1.0),
				"surface_purchased": Color(0.20, 0.11, 0.08, 1.0),
				"prompt_bubble": Color(0.15, 0.09, 0.10, 1.0),
				"monologue_bubble": Color(0.03, 0.02, 0.03, 1.0),
				"reply_bubble": Color(0.16, 0.12, 0.08, 1.0),
				"news_bar": Color(0.06, 0.03, 0.04, 1.0),
				"ai_face": Color(0.92, 0.62, 0.16, 1.0),
				"accent": Color(0.92, 0.62, 0.16, 1.0),
				"border": Color(0.52, 0.18, 0.20, 1.0),
				"text_primary": Color(0.95, 0.88, 0.76, 1.0),
				"text_muted": Color(0.68, 0.56, 0.50, 1.0),
				"text_on_dark": Color(0.96, 0.90, 0.80, 1.0),
				"text_monologue": Color(0.96, 0.68, 0.24, 1.0),
				"glitch_primary": Color(0.84, 0.20, 0.22, 0.90),
				"glitch_secondary": Color(0.96, 0.66, 0.16, 0.88),
				"btn_normal": Color(0.17, 0.09, 0.10, 1.0),
				"btn_hover": Color(0.28, 0.12, 0.13, 1.0),
				"btn_pressed": Color(0.38, 0.15, 0.14, 1.0),
				"btn_disabled": Color(0.09, 0.07, 0.08, 1.0),
				"btn_text": Color(0.96, 0.86, 0.68, 1.0),
				"btn_text_disabled": Color(0.46, 0.38, 0.36, 1.0),
			}
		_:
			# Chapter 5 — Final Release: stark blinding white + hyper-vivid neon cyan/magenta glitch
			return {
				"is_dark": false,
				"corner_radius": 2,
				"border_width": 2,
				"bg": Color(0.99, 0.99, 1.0, 1.0),
				"top_bar": Color(1.0, 1.0, 1.0, 1.0),
				"sidebar": Color(0.96, 0.98, 1.0, 1.0),
				"surface": Color(1.0, 1.0, 1.0, 1.0),
				"surface_locked": Color(0.93, 0.94, 0.97, 1.0),
				"surface_purchased": Color(0.88, 1.0, 0.98, 1.0),
				"prompt_bubble": Color(0.94, 0.99, 1.0, 1.0),
				"monologue_bubble": Color(0.06, 0.03, 0.10, 1.0),
				"reply_bubble": Color(0.99, 0.92, 1.0, 1.0),
				"news_bar": Color(0.05, 0.02, 0.09, 1.0),
				"ai_face": Color(0.0, 0.94, 0.90, 1.0),
				"accent": Color(0.96, 0.08, 0.68, 1.0),
				"border": Color(0.0, 0.84, 0.88, 1.0),
				"text_primary": Color(0.05, 0.04, 0.10, 1.0),
				"text_muted": Color(0.32, 0.26, 0.44, 1.0),
				"text_on_dark": Color(0.96, 0.99, 1.0, 1.0),
				"text_monologue": Color(0.18, 0.98, 0.92, 1.0),
				"glitch_primary": Color(0.98, 0.06, 0.70, 0.92),
				"glitch_secondary": Color(0.0, 0.94, 0.92, 0.92),
				"btn_normal": Color(0.97, 1.0, 1.0, 1.0),
				"btn_hover": Color(0.88, 0.99, 1.0, 1.0),
				"btn_pressed": Color(0.99, 0.86, 0.96, 1.0),
				"btn_disabled": Color(0.93, 0.94, 0.96, 1.0),
				"btn_text": Color(0.06, 0.04, 0.12, 1.0),
				"btn_text_disabled": Color(0.52, 0.50, 0.60, 1.0),
			}
