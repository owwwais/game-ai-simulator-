extends "res://tests/test_case.gd"
## T16 headless tests for per-chapter `Theme` resources (`theme_ch1.tres`..`theme_ch5.tres`),
## `ChapterThemes` palette contrast & clamping, `ChapterTransition` (`glitch -> card -> new UI`),
## and `MainController` theme switching across chapter advances, new runs, and save/load.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

const Chapter1ScreenScene := preload("res://scenes/chapter1_screen.tscn")
const UpgradePanelScene := preload("res://scenes/upgrade_panel.tscn")
const ChapterCardScene := preload("res://scenes/chapter_card.tscn")
const PauseMenuScene := preload("res://scenes/pause_menu.tscn")
const ChapterTransitionScene := preload("res://scenes/chapter_transition.tscn")
const MainScene := preload("res://scenes/main.tscn")

const TEST_SAVE_PATH := "user://test_t16_theme_save.json"

var gs: Node
var db: Node
var loc: Node


func before_each() -> void:
	_cleanup_test_save()
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	assert_true(bool(db.load_all("res://data")["ok"]))
	loc = LocalizationScript.new()
	assert_true(bool(loc.load_strings_file("res://data/localization/strings.csv")["ok"]))
	loc.set_locale("en")


func after_each() -> void:
	_cleanup_test_save()
	if loc != null:
		loc._unregister_translations()
		loc.free()
		loc = null
	if db != null:
		db.free()
		db = null
	if gs != null:
		gs.free()
		gs = null
	TranslationServer.set_locale("en")


func _cleanup_test_save() -> void:
	if FileAccess.file_exists(TEST_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_SAVE_PATH))


func test_five_chapter_theme_resources_exist_and_have_distinct_palettes() -> void:
	var seen_accents: Array[Color] = []

	for ch: int in range(1, 6):
		var path: String = ChapterThemesScript.get_theme_path(ch)
		assert_true(FileAccess.file_exists(path), "missing Theme resource on disk: %s" % path)

		var theme_res: Theme = ChapterThemesScript.load_chapter_theme(ch)
		assert_true(theme_res != null, "failed to load Theme for chapter %d" % ch)
		assert_true(theme_res.has_stylebox("normal", "Button"))
		assert_true(theme_res.has_stylebox("panel", "PanelContainer"))
		assert_true(theme_res.has_color("font_color", "Label"))

		var pal: Dictionary = ChapterThemesScript.get_palette(theme_res, ch)
		assert_eq(int(pal["chapter"]), ch)

		var bg: Color = pal["bg"]
		var txt: Color = pal["text_primary"]
		var accent: Color = pal["accent"]

		# Chapters 3 (Autonomous Agent) and 4 (War Room) are dark-mode themes; 1, 2, 5 are light
		if ch == 3 or ch == 4:
			assert_true(bool(pal["is_dark"]), "expected dark theme in chapter %d" % ch)
			assert_true(bg.get_luminance() < 0.15, "expected dark bg luminance in chapter %d" % ch)
			assert_true(txt.get_luminance() > 0.70, "expected bright text luminance in chapter %d" % ch)
		else:
			assert_false(bool(pal["is_dark"]), "expected light theme in chapter %d" % ch)
			assert_true(bg.get_luminance() > 0.80, "expected light bg luminance in chapter %d" % ch)
			assert_true(txt.get_luminance() < 0.25, "expected dark text luminance in chapter %d" % ch)

		for prev_acc: Color in seen_accents:
			assert_false(prev_acc.is_equal_approx(accent), "duplicate accent color in chapter %d" % ch)
		seen_accents.append(accent)

	# Out-of-bounds chapter indices clamp safely to 1..5
	assert_eq(int(ChapterThemesScript.get_palette(ChapterThemesScript.load_chapter_theme(0))["chapter"]), 1)
	assert_eq(int(ChapterThemesScript.get_palette(ChapterThemesScript.load_chapter_theme(99))["chapter"]), 5)


func test_transition_sequence_glitch_to_card_to_new_ui_and_edge_cases() -> void:
	var screen := Chapter1ScreenScene.instantiate() as Control
	var upg := UpgradePanelScene.instantiate() as Control
	var pause := PauseMenuScene.instantiate() as Control
	var card := ChapterCardScene.instantiate() as Control
	var trans := ChapterTransitionScene.instantiate() as Control

	card.call("bind_systems", db, loc)
	trans.call("bind_ui", loc, card, [screen, upg, card, pause])
	trans.call("apply_chapter_theme", 1)

	assert_eq(int(screen.call("get_applied_theme_chapter")), 1)
	assert_eq(int(upg.call("get_applied_theme_chapter")), 1)
	assert_eq(int(pause.call("get_applied_theme_chapter")), 1)
	var ch1_bg: Color = (screen.get_node("Background") as ColorRect).color

	var events: Array[String] = []
	trans.connect("transition_started", func(f: int, t: int) -> void: events.append("start:%d->%d" % [f, t]))
	trans.connect("glitch_started", func(f: int, t: int) -> void: events.append("glitch_on:%d->%d" % [f, t]))
	trans.connect("glitch_finished", func(f: int, t: int) -> void: events.append("glitch_off:%d->%d" % [f, t]))
	trans.connect("theme_switched", func(ch: int, _th: Theme) -> void: events.append("theme:%d" % ch))
	trans.connect("card_shown", func(ch: int, _d: Dictionary) -> void: events.append("card:%d" % ch))
	trans.connect("transition_completed", func(f: int, t: int) -> void: events.append("done:%d->%d" % [f, t]))

	# Start 1 -> 3 transition with 0.50s glitch duration
	trans.call("start_transition", 1, 3, db.get_chapter(3), 0.50)
	assert_eq(str(trans.call("get_phase")), "glitch")
	assert_true(trans.visible)
	assert_false(card.visible)
	# Outgoing UI keeps Chapter 1 theme while glitching
	assert_eq(int(screen.call("get_applied_theme_chapter")), 1)

	# Mid-glitch step scrambles visual scanline bars without opening card yet
	trans.call("step", 0.20)
	assert_eq(str(trans.call("get_phase")), "glitch")
	assert_true(int(trans.call("get_scramble_count")) >= 3)
	assert_false(card.visible)

	# Finish glitch -> hides glitch overlay, applies Chapter 3 dark theme, shows Chapter 3 card
	trans.call("step", 0.35)
	assert_eq(str(trans.call("get_phase")), "card")
	assert_false(trans.visible)
	assert_true(card.visible)
	assert_eq(int(card.call("get_displayed_chapter")), 3)
	assert_eq(int(screen.call("get_applied_theme_chapter")), 3)
	assert_eq(int(upg.call("get_applied_theme_chapter")), 3)
	assert_eq(int(card.call("get_applied_theme_chapter")), 3)
	assert_eq(int(pause.call("get_applied_theme_chapter")), 3)

	var ch3_bg: Color = (screen.get_node("Background") as ColorRect).color
	assert_false(ch1_bg.is_equal_approx(ch3_bg), "Chapter 3 background must differ from Chapter 1")
	assert_true(ch3_bg.get_luminance() < 0.15, "Chapter 3 screen background should be dark navy")

	# Pressing Initialize Interface on ChapterCard finishes transition into the newly themed UI
	(card.get_node("CenterBox/CardPanel/CardVBox/ContinueCenter/ContinueButton") as Button).pressed.emit()
	assert_eq(str(trans.call("get_phase")), "idle")
	assert_false(card.visible)
	assert_eq(events, [
		"start:1->3",
		"glitch_on:1->3",
		"glitch_off:1->3",
		"theme:3",
		"card:3",
		"done:1->3",
	])

	# Edge cases: zero-duration glitch jumps straight to card; cancel() aborts cleanly
	trans.call("start_transition", 3, 4, db.get_chapter(4), 0.0)
	assert_eq(str(trans.call("get_phase")), "card")
	assert_eq(int(screen.call("get_applied_theme_chapter")), 4)
	assert_true(card.visible)

	trans.call("start_transition", 4, 5, db.get_chapter(5), 1.0)
	assert_eq(str(trans.call("get_phase")), "glitch")
	trans.call("cancel")
	assert_eq(str(trans.call("get_phase")), "idle")
	assert_false(trans.visible)
	assert_false(card.visible)

	loc.set_locale("ar")
	assert_eq(trans.layout_direction, Control.LAYOUT_DIRECTION_RTL)

	trans.free()
	card.free()
	pause.free()
	upg.free()
	screen.free()


func test_main_controller_theme_switching_across_advance_new_run_and_save_load() -> void:
	var main_ctrl := MainScene.instantiate() as Control
	main_ctrl.call("setup_with_dependencies", gs, db, loc, TEST_SAVE_PATH, 88)

	var title := main_ctrl.get_node("TitleScreen") as Control
	var trans := main_ctrl.get_node("ChapterTransition") as Control
	var card := main_ctrl.get_node("ChapterCard") as Control
	var ch1 := main_ctrl.get_node("Chapter1Screen") as Control

	var new_btn := title.get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/NewGameButton") as Button
	var continue_btn := title.get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/ContinueButton") as Button
	var card_continue_btn := card.get_node("CenterBox/CardPanel/CardVBox/ContinueCenter/ContinueButton") as Button
	var adv_btn := ch1.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/AdvanceChapterButton") as Button

	# Start New Run -> Chapter 1 theme active
	new_btn.pressed.emit()
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 1)
	card_continue_btn.pressed.emit()

	# Advance 1 -> 2: simulation elapsed_seconds stays frozen during 0.55s glitch
	gs.set_resource("data", 150.0)
	gs.set_resource("permissions", 1.0)
	var elapsed_before: float = float(gs.stats["elapsed_seconds"])
	adv_btn.pressed.emit()
	assert_true(trans.visible)
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 1)

	main_ctrl.call("step_simulation", 0.25)
	assert_almost_eq(float(gs.stats["elapsed_seconds"]), elapsed_before, 0.001)
	assert_eq(str(main_ctrl.call("get_transition_phase")), "glitch")

	main_ctrl.call("step_simulation", 0.40)
	assert_false(trans.visible)
	assert_true(card.visible)
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 2)
	assert_eq(int(ch1.call("get_applied_theme_chapter")), 2)
	card_continue_btn.pressed.emit()

	# Advance 2 -> 3 (autosaves Chapter 3 checkpoint via SaveSystem)
	gs.set_resource("permissions", 2.0)
	adv_btn.pressed.emit()
	main_ctrl.call("step_simulation", 1.0)
	card_continue_btn.pressed.emit()
	assert_eq(gs.chapter, 3)
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 3)

	# Starting a fresh run resets UI back to Chapter 1 pastel theme, then loading Chapter 3 save restores Chapter 3 dark theme
	var ch3_save_json: String = FileAccess.get_file_as_string(TEST_SAVE_PATH)
	assert_false(ch3_save_json.is_empty())

	main_ctrl.call("start_fresh_session", false)
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 1)
	assert_eq(int(ch1.call("get_applied_theme_chapter")), 1)

	var wf := FileAccess.open(TEST_SAVE_PATH, FileAccess.WRITE)
	wf.store_string(ch3_save_json)
	wf.flush()
	wf = null

	main_ctrl.call("show_title_screen")
	assert_eq(continue_btn.text, "Continue (Chapter 3)")
	continue_btn.pressed.emit()
	assert_eq(gs.chapter, 3)
	assert_eq(int(main_ctrl.call("get_active_theme_chapter")), 3)
	assert_eq(int(ch1.call("get_applied_theme_chapter")), 3)

	main_ctrl.free()
