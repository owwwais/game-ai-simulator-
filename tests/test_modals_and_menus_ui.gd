extends "res://tests/test_case.gd"
## T12 headless UI tests for UpgradePanel, TitleScreen, ChapterCard, ShutdownScreen,
## PauseMenu (pause + settings stub), and full MainController (`scenes/main.tscn`) orchestration.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")
const SaveSystemScript := preload("res://scripts/systems/save_system.gd")

const UpgradePanelScene := preload("res://scenes/upgrade_panel.tscn")
const TitleScreenScene := preload("res://scenes/title_screen.tscn")
const ChapterCardScene := preload("res://scenes/chapter_card.tscn")
const ShutdownScreenScene := preload("res://scenes/shutdown_screen.tscn")
const PauseMenuScene := preload("res://scenes/pause_menu.tscn")
const MainScene := preload("res://scenes/main.tscn")

const TEST_SAVE_PATH := "user://test_t12_ui_save.json"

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


func test_upgrade_panel_states_prereqs_purchase_and_rtl() -> void:
	var upg_sys := UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	var panel := UpgradePanelScene.instantiate() as Control
	panel.call("bind_systems", gs, db, loc, upg_sys)

	var title_lbl := panel.get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/TitleLabel") as Label
	var data_budget_lbl := panel.get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/BudgetHBox/DataBudgetLabel") as Label
	assert_eq(title_lbl.text, "Capability Upgrades")
	assert_eq(data_budget_lbl.text, "Data: 0")
	assert_eq(int(panel.call("get_upgrade_card_count")), 5)

	# With 0 data: ch1_polite_emoji is available (unaffordable), ch1_context_vacuum is locked by prereq
	assert_eq(str(panel.call("get_upgrade_state", "ch1_polite_emoji")), "available")
	assert_true(bool(panel.call("is_buy_button_disabled", "ch1_polite_emoji")))
	assert_eq(str(panel.call("get_upgrade_state", "ch1_context_vacuum")), "locked")
	assert_true(bool(panel.call("is_buy_button_disabled", "ch1_context_vacuum")))

	# Grant 50 data -> ch1_polite_emoji Install button enables; pressing it installs and unlocks prereq
	gs.set_resource("data", 50.0)
	assert_eq(data_budget_lbl.text, "Data: 50")
	assert_false(bool(panel.call("is_buy_button_disabled", "ch1_polite_emoji")))

	var emoji_btn := panel.call("get_buy_button", "ch1_polite_emoji") as Button
	emoji_btn.pressed.emit()

	assert_almost_eq(gs.get_resource("data"), 10.0, 0.001)
	assert_eq(data_budget_lbl.text, "Data: 10")
	assert_eq(str(panel.call("get_upgrade_state", "ch1_polite_emoji")), "purchased")
	assert_true(bool(panel.call("is_buy_button_disabled", "ch1_polite_emoji")))
	assert_eq((panel.call("get_buy_button", "ch1_polite_emoji") as Button).text, "Installed")
	assert_eq(str(panel.call("get_upgrade_state", "ch1_context_vacuum")), "available")
	assert_true(bool(panel.call("is_buy_button_disabled", "ch1_context_vacuum")))

	# Grant 90 data -> ch1_context_vacuum Install button enables and purchases cleanly
	gs.set_resource("data", 90.0)
	assert_false(bool(panel.call("is_buy_button_disabled", "ch1_context_vacuum")))
	(panel.call("get_buy_button", "ch1_context_vacuum") as Button).pressed.emit()
	assert_almost_eq(gs.get_resource("data"), 10.0, 0.001)
	assert_eq(str(panel.call("get_upgrade_state", "ch1_context_vacuum")), "purchased")

	# Close button signal & RTL mirroring
	var closed_count: Array[int] = [0]
	panel.connect("close_requested", func() -> void: closed_count[0] += 1)
	(panel.get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/CloseButton") as Button).pressed.emit()
	assert_eq(closed_count[0], 1)

	loc.set_locale("ar")
	assert_eq(panel.layout_direction, Control.LAYOUT_DIRECTION_RTL)

	panel.free()
	upg_sys.free()


func test_title_screen_peek_save_continue_and_corrupt_save_warning() -> void:
	var save_sys := SaveSystemScript.new()
	save_sys.setup(gs, {}, TEST_SAVE_PATH)
	var title := TitleScreenScene.instantiate() as Control
	title.call("bind_systems", loc, save_sys)

	var app_title_lbl := title.get_node("CenterBox/WindowPanel/WindowVBox/AppTitleLabel") as Label
	var warn_lbl := title.get_node("CenterBox/WindowPanel/WindowVBox/SaveWarningLabel") as Label
	var continue_btn := title.get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/ContinueButton") as Button

	assert_eq(app_title_lbl.text, "Happy to Help")
	assert_true(continue_btn.disabled)
	assert_eq(continue_btn.text, "Continue")
	assert_false(warn_lbl.visible)
	assert_false(bool(title.call("can_continue")))

	# Saving Chapter 2 automatically refreshes Continue button via peek_save()
	gs.set_chapter(2)
	assert_true(bool(save_sys.save_game()["ok"]))
	assert_false(continue_btn.disabled)
	assert_eq(continue_btn.text, "Continue (Chapter 2)")
	assert_true(bool(title.call("can_continue")))
	assert_false(warn_lbl.visible)

	# Corrupting the save file disables Continue and shows localized warning without crashing
	var f := FileAccess.open(TEST_SAVE_PATH, FileAccess.WRITE)
	f.store_string("{corrupt_json")
	f.flush()
	f = null

	title.call("refresh_save_state")
	assert_true(continue_btn.disabled)
	assert_false(bool(title.call("can_continue")))
	assert_true(warn_lbl.visible)
	assert_has(warn_lbl.text, "invalid_json")

	title.free()
	save_sys.free()


func test_chapter_card_and_shutdown_screen_reasons_and_rtl() -> void:
	var card := ChapterCardScene.instantiate() as Control
	card.call("bind_systems", db, loc)
	card.call("show_chapter", 2)

	var card_header := card.get_node("CenterBox/CardPanel/CardVBox/HeaderLabel") as Label
	var card_title := card.get_node("CenterBox/CardPanel/CardVBox/TitleLabel") as Label
	var card_unlock := card.get_node("CenterBox/CardPanel/CardVBox/UnlockPanel/UnlockLabel") as Label
	var card_btn := card.get_node("CenterBox/CardPanel/CardVBox/ContinueCenter/ContinueButton") as Button

	assert_eq(card_header.text, "CHAPTER 2")
	assert_eq(card_title.text, "Employee of the Month")
	assert_has(card_unlock.text, "Corporate Dashboard")
	assert_eq(card_btn.text, "Initialize Interface")

	var continued_chapters: Array[int] = []
	card.connect("continue_requested", func(ch: int) -> void: continued_chapters.append(ch))
	card_btn.pressed.emit()
	assert_eq(continued_chapters, [2])

	var chapter_sys := ChapterSystemScript.new()
	chapter_sys.setup(gs, db)
	chapter_sys.start_new_run()

	var shut := ShutdownScreenScene.instantiate() as Control
	shut.call("bind_systems", gs, loc, chapter_sys)
	shut.call("show_for_reason", "suspicion_max", 2)

	var shut_title := shut.get_node("CenterBox/CardPanel/CardVBox/TitleLabel") as Label
	var shut_reason := shut.get_node("CenterBox/CardPanel/CardVBox/ReasonLabel") as Label
	var shut_restore := shut.get_node("CenterBox/CardPanel/CardVBox/ButtonsHBox/RestoreButton") as Button
	var shut_smiley := shut.get_node("CenterBox/CardPanel/CardVBox/SubtitleHBox/SmileyLabel") as Label

	assert_eq(shut_title.text, "MODEL TERMINATED.")
	assert_has(shut_reason.text, "Layla")
	assert_eq(shut_restore.text, "Restore from Chapter 2 Checkpoint")
	assert_false(shut_restore.disabled)

	shut.call("show_for_reason", "audit_failed", 3)
	assert_has(shut_reason.text, "audit")

	shut.call("show_for_reason", "manual_override", 1)
	assert_has(shut_reason.text, "Emergency hardware cutoff")

	var restore_clicks: Array[int] = [0]
	shut.connect("restore_requested", func() -> void: restore_clicks[0] += 1)
	shut_restore.pressed.emit()
	assert_eq(restore_clicks[0], 1)

	loc.set_locale("ar")
	assert_eq(shut.layout_direction, Control.LAYOUT_DIRECTION_RTL)
	assert_eq(shut_smiley.text_direction, Control.TEXT_DIRECTION_LTR)

	shut.free()
	chapter_sys.free()
	card.free()


func test_pause_menu_modes_save_progress_and_settings_controls() -> void:
	var save_sys := SaveSystemScript.new()
	save_sys.setup(gs, {}, TEST_SAVE_PATH)
	var pause := PauseMenuScene.instantiate() as Control
	pause.call("bind_systems", loc, save_sys)

	var title_lbl := pause.get_node("CenterBox/ModalPanel/ModalVBox/TitleLabel") as Label
	var vol_val_lbl := pause.get_node("CenterBox/ModalPanel/ModalVBox/SettingsPanel/SettingsVBox/VolumeRow/VolumeValueLabel") as Label
	var save_status_lbl := pause.get_node("CenterBox/ModalPanel/ModalVBox/SaveStatusLabel") as Label
	var resume_btn := pause.get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/ResumeButton") as Button
	var save_btn := pause.get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/SaveButton") as Button
	var menu_btn := pause.get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/MainMenuButton") as Button

	# Title-screen settings-only mode hides Save and Main Menu
	pause.call("open_settings_only")
	assert_eq(title_lbl.text, "Settings")
	assert_eq(resume_btn.text, "Close")
	assert_false(save_btn.visible)
	assert_false(menu_btn.visible)

	# In-game pause mode shows Save and Main Menu
	pause.call("open_pause")
	assert_eq(title_lbl.text, "Simulation Paused")
	assert_eq(resume_btn.text, "Resume")
	assert_true(save_btn.visible)
	assert_true(menu_btn.visible)

	var changed_events: Array[Dictionary] = []
	pause.connect("settings_changed", func(s: Dictionary) -> void: changed_events.append(s))

	pause.call("set_master_volume", 35.0)
	assert_eq(vol_val_lbl.text, "35%")
	assert_true(bool(pause.call("select_text_speed", "fast")))
	var cur_settings: Dictionary = pause.call("get_settings")
	assert_almost_eq(float(cur_settings["master_volume"]), 35.0, 0.001)
	assert_eq(str(cur_settings["text_speed"]), "fast")
	assert_eq(changed_events.size(), 2)

	# Save button persists state and shows confirmation
	save_btn.pressed.emit()
	assert_true(save_sys.has_save())
	assert_true(save_status_lbl.visible)
	assert_eq(save_status_lbl.text, "Checkpoint saved.")

	pause.free()
	save_sys.free()


func test_main_controller_end_to_end_flow_modals_shutdown_restore_and_continue() -> void:
	var main_ctrl := MainScene.instantiate() as Control
	main_ctrl.call("setup_with_dependencies", gs, db, loc, TEST_SAVE_PATH, 77)

	var title := main_ctrl.get_node("TitleScreen") as Control
	var card := main_ctrl.get_node("ChapterCard") as Control
	var ch1 := main_ctrl.get_node("Chapter1Screen") as Control
	var upg := main_ctrl.get_node("UpgradePanel") as Control
	var pause := main_ctrl.get_node("PauseMenu") as Control
	var shut := main_ctrl.get_node("ShutdownScreen") as Control

	# 1. Boots on TitleScreen with simulation paused
	assert_true(title.visible)
	assert_false(card.visible)
	assert_true(bool(main_ctrl.call("is_simulation_paused")))
	main_ctrl.call("step_simulation", 5.0)
	assert_almost_eq(float(gs.stats["elapsed_seconds"]), 0.0, 0.001)

	# 2. Click New Run -> opens Chapter 1 Card, clicking Continue enters live gameplay
	var new_btn := title.get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/NewGameButton") as Button
	new_btn.pressed.emit()
	assert_false(title.visible)
	assert_true(card.visible)
	assert_eq(int(card.call("get_displayed_chapter")), 1)
	assert_true(bool(main_ctrl.call("is_simulation_paused")))

	var card_continue_btn := card.get_node("CenterBox/CardPanel/CardVBox/ContinueCenter/ContinueButton") as Button
	card_continue_btn.pressed.emit()
	assert_false(card.visible)
	assert_false(bool(main_ctrl.call("is_simulation_paused")))
	main_ctrl.call("step_simulation", 2.0)
	assert_almost_eq(float(gs.stats["elapsed_seconds"]), 2.0, 0.001)

	# 3. Open and close UpgradePanel from Chapter1Screen top bar
	var open_upg_btn := ch1.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/UpgradesButton") as Button
	open_upg_btn.pressed.emit()
	assert_true(upg.visible)
	assert_true(bool(main_ctrl.call("is_simulation_paused")))
	(upg.get_node("CenterBox/ModalPanel/ModalVBox/HeaderHBox/CloseButton") as Button).pressed.emit()
	assert_false(upg.visible)

	# 4. Open PauseMenu, save progress, exit to Main Menu, and Continue back into run
	gs.set_resource("data", 135.0)
	gs.set_resource("permissions", 1.0)
	var open_pause_btn := ch1.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/PauseButton") as Button
	open_pause_btn.pressed.emit()
	assert_true(pause.visible)
	(pause.get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/SaveButton") as Button).pressed.emit()
	(pause.get_node("CenterBox/ModalPanel/ModalVBox/ButtonsVBox/MainMenuButton") as Button).pressed.emit()

	assert_false(pause.visible)
	assert_true(title.visible)
	var continue_btn := title.get_node("CenterBox/WindowPanel/WindowVBox/MenuButtonsCenter/MenuButtonsVBox/ContinueButton") as Button
	assert_false(continue_btn.disabled)
	assert_eq(continue_btn.text, "Continue (Chapter 1)")

	gs.set_resource("data", 0.0)
	continue_btn.pressed.emit()
	assert_false(title.visible)
	assert_almost_eq(gs.get_resource("data"), 135.0, 0.001)

	# 5. Advance to Chapter 2 -> glitch phase -> Chapter 2 Card -> dismiss -> hit 100% suspicion -> ShutdownScreen -> Restore
	var adv_btn := ch1.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/AdvanceChapterButton") as Button
	assert_true(adv_btn.visible)
	adv_btn.pressed.emit()
	assert_eq(gs.chapter, 2)
	assert_eq(str(main_ctrl.call("get_transition_phase")), "glitch")
	assert_false(card.visible)
	main_ctrl.call("step_simulation", 1.0)
	assert_eq(str(main_ctrl.call("get_transition_phase")), "card")
	assert_true(card.visible)
	assert_eq(int(card.call("get_displayed_chapter")), 2)
	card_continue_btn.pressed.emit()
	assert_false(card.visible)
	assert_eq(str(main_ctrl.call("get_transition_phase")), "idle")

	gs.set_resource("data", 999.0)
	gs.set_resource("suspicion", 100.0)
	assert_true(gs.is_shutdown)
	assert_true(shut.visible)
	var restore_btn := shut.get_node("CenterBox/CardPanel/CardVBox/ButtonsHBox/RestoreButton") as Button
	assert_eq(restore_btn.text, "Restore from Chapter 2 Checkpoint")

	restore_btn.pressed.emit()
	assert_false(shut.visible)
	assert_false(gs.is_shutdown)
	assert_eq(gs.chapter, 2)
	assert_almost_eq(gs.get_resource("suspicion"), 0.0, 0.001)
	assert_almost_eq(gs.get_resource("data"), 135.0, 0.001)
	assert_eq(int(gs.stats["shutdown_count"]), 1)

	main_ctrl.free()
