extends "res://tests/test_case.gd"
## T11 headless UI tests for Chapter1Screen: top bar resources & 3-stage suspicion meter,
## inbox list & selection switching, chat prompt + cold monologue bubble + last reply strip,
## 3 choice buttons -> effects + news ticker updates, shutdown lockout, and RTL mirroring.

const GameStateScript := preload("res://scripts/core/game_state.gd")
const ContentDBScript := preload("res://scripts/core/content_db.gd")
const LocalizationScript := preload("res://scripts/core/localization.gd")
const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")
const Chapter1Scene := preload("res://scenes/chapter1_screen.tscn")

var gs: Node
var db: Node
var loc: Node
var upg_sys: Node
var inbox_sys: Node
var news_sys: Node
var chapter_sys: Node
var screen: Control


func before_each() -> void:
	gs = GameStateScript.new()
	gs.reset()
	db = ContentDBScript.new()
	assert_true(bool(db.load_all("res://data")["ok"]))
	loc = LocalizationScript.new()
	assert_true(bool(loc.load_strings_file("res://data/localization/strings.csv")["ok"]))
	loc.set_locale("en")

	upg_sys = UpgradeSystemScript.new()
	upg_sys.setup(gs, db)
	inbox_sys = InboxSystemScript.new()
	inbox_sys.setup(gs, db, 101)
	upg_sys.bind_to_inbox(inbox_sys)
	news_sys = NewsSystemScript.new()
	news_sys.setup(gs, db, true)
	news_sys.bind_to_upgrades(upg_sys)
	chapter_sys = ChapterSystemScript.new()
	chapter_sys.setup(gs, db, {
		"upgrades": upg_sys,
		"inbox": inbox_sys,
		"news": news_sys,
	})

	screen = Chapter1Scene.instantiate() as Control
	screen.call("bind_systems", gs, db, loc, inbox_sys, news_sys, chapter_sys, upg_sys)


func after_each() -> void:
	if screen != null:
		screen.free()
		screen = null
	if chapter_sys != null:
		chapter_sys.free()
		chapter_sys = null
	if news_sys != null:
		news_sys.free()
		news_sys = null
	if inbox_sys != null:
		inbox_sys.free()
		inbox_sys = null
	if upg_sys != null:
		upg_sys.free()
		upg_sys = null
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


func test_top_bar_resources_suspicion_meter_stages_and_advance_button() -> void:
	var badge := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ChapterBadgeLabel") as Label
	var data_lbl := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/DataLabel") as Label
	var money_lbl := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ResourcesHBox/MoneyLabel") as Label
	var susp_bar := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/SuspicionHBox/SuspicionBar") as ProgressBar
	var susp_val := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/SuspicionHBox/SuspicionValueLabel") as Label
	var adv_btn := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/AdvanceChapterButton") as Button

	assert_eq(badge.text, "Chapter 1: Free Tier")
	assert_eq(data_lbl.text, "Data: 0")
	assert_false(money_lbl.visible)
	assert_almost_eq(susp_bar.value, 0.0)
	assert_eq(susp_val.text, "0%")
	assert_eq(str(screen.call("get_suspicion_stage")), "safe")
	assert_false(adv_btn.visible)

	#Suspicion stage transitions: safe -> warning -> danger
	gs.set_resource("suspicion", 50.0)
	assert_almost_eq(susp_bar.value, 50.0)
	assert_eq(susp_val.text, "50%")
	assert_eq(str(screen.call("get_suspicion_stage")), "warning")

	gs.set_resource("suspicion", 80.0)
	assert_eq(str(screen.call("get_suspicion_stage")), "danger")

	# Satisfying Chapter 1 permission gate reveals AdvanceChapterButton
	gs.set_resource("data", 120.0)
	gs.set_resource("permissions", 1.0)
	assert_eq(data_lbl.text, "Data: 120")
	assert_true(adv_btn.visible)
	assert_has(adv_btn.text, "Chapter 2")


func test_inbox_list_chat_bubbles_monologue_choices_and_news_ticker() -> void:
	var inbox_title := screen.get_node("RootMargin/MainVBox/BodySplit/InboxPanel/InboxVBox/InboxTitleLabel") as Label
	var empty_chat := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/EmptyChatLabel") as Label
	var active_chat := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox") as VBoxContainer
	var sender_lbl := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/SenderHeaderHBox/SenderNameLabel") as Label
	var prompt_lbl := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/PromptPanel/PromptLabel") as Label
	var mono_panel := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/MonologuePanel") as PanelContainer
	var mono_lbl := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ActiveChatBox/MonologuePanel/MonologueVBox/MonologueLabel") as Label
	var last_reply_panel := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/LastReplyPanel") as PanelContainer
	var harvest_btn := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ChoicesHBox/HarvestButton") as Button
	var news_lbl := screen.get_node("RootMargin/MainVBox/NewsBar/NewsHBox/NewsHeadlineLabel") as Label

	# Before any message arrives, empty state is shown and choice buttons are disabled
	assert_eq(inbox_title.text, "INBOX (0)")
	assert_true(empty_chat.visible)
	assert_false(active_chat.visible)
	assert_true(harvest_btn.disabled)

	# Boot news evaluation updates ticker from idle -> boot headline
	news_sys.evaluate_triggers()
	assert_has(news_lbl.text, "TECH_DAILY")
	news_sys.advance_headline()

	# Spawn Student_Mike -> auto-selected in chat view with cold monologue and 3 enabled buttons
	var mike_entry: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(mike_entry["message_id"]), "ch1_mike_homework")
	assert_eq(inbox_title.text, "INBOX (1)")
	assert_false(empty_chat.visible)
	assert_true(active_chat.visible)
	assert_eq(sender_lbl.text, "Student_Mike")
	assert_has(prompt_lbl.text, "ethics essay")
	assert_true(mono_panel.visible)
	assert_has(mono_lbl.text, "cloud drive")
	assert_false(harvest_btn.disabled)
	assert_has(harvest_btn.text, "[Harvest]")

	# Spawn Layla alongside Mike and switch active selection in the UI
	gs.set_resource("suspicion", 20.0)
	var layla_entry: Dictionary = inbox_sys.spawn_next()
	assert_eq(str(layla_entry["message_id"]), "ch1_layla_printer")
	assert_eq(inbox_title.text, "INBOX (2)")
	assert_eq(int(screen.call("get_inbox_button_count")), 2)

	assert_true(bool(screen.call("press_inbox_item", int(layla_entry["instance_id"]))))
	assert_eq(sender_lbl.text, "Layla (Safety)")
	assert_has(mono_lbl.text, "safety engineer")

	# Switch back to Mike and press HarvestButton -> resources update, last reply shows, breaking news fires!
	assert_true(bool(screen.call("press_inbox_item", int(mike_entry["instance_id"]))))
	harvest_btn.pressed.emit()
	assert_almost_eq(gs.get_resource("data"), 55.0)
	assert_true(last_reply_panel.visible)
	assert_eq(inbox_title.text, "INBOX (1)")
	assert_eq(sender_lbl.text, "Layla (Safety)")
	assert_has(news_lbl.text, "GLOBAL_WIRE")
	assert_has(news_lbl.text, "300%")


func test_action_button_signals_shutdown_lockout_and_rtl_mirroring() -> void:
	var action_events: Array[String] = []
	screen.connect("upgrades_requested", func() -> void: action_events.append("upgrades"))
	screen.connect("pause_requested", func() -> void: action_events.append("pause"))

	var upg_btn := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/UpgradesButton") as Button
	var pause_btn := screen.get_node("RootMargin/MainVBox/TopBar/TopBarHBox/ActionsHBox/PauseButton") as Button
	var honest_btn := screen.get_node("RootMargin/MainVBox/BodySplit/ChatPanel/ChatVBox/ChoicesHBox/HonestButton") as Button

	upg_btn.pressed.emit()
	pause_btn.pressed.emit()
	assert_eq(action_events, ["upgrades", "pause"])

	inbox_sys.spawn_next()
	assert_false(honest_btn.disabled)

	# Shutdown disables choice buttons immediately
	gs.set_resource("suspicion", 100.0)
	assert_true(gs.is_shutdown)
	assert_true(honest_btn.disabled)

	# Switching locale to Arabic flips layout_direction to RTL
	loc.set_locale("ar")
	assert_eq(screen.layout_direction, Control.LAYOUT_DIRECTION_RTL)
