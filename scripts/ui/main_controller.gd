extends Control
## Root scene controller (`scenes/main.tscn`): instantiates runtime systems, wires them to
## autoloads (`GameState`, `ContentDB`, `Localization`), per-chapter `Theme` switching,
## `ChapterTransition` (glitch -> chapter card -> new UI), and all grey-box UI screens/modals,
## booting on the Title/Main Menu and pausing simulation ticks whenever modal screens are open.

const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ContractSystemScript := preload("res://scripts/systems/contract_system.gd")
const FinanceSystemScript := preload("res://scripts/systems/finance_system.gd")
const MapSystemScript := preload("res://scripts/systems/map_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")
const SaveSystemScript := preload("res://scripts/systems/save_system.gd")

var state: Node = null
var content_db: Node = null
var localization: Node = null

var upgrade_system: Node = null
var inbox_system: Node = null
var contract_system: Node = null
var finance_system: Node = null
var map_system: Node = null
var news_system: Node = null
var chapter_system: Node = null
var save_system: Node = null

var chapter1_screen: Control = null
var upgrade_panel: Control = null
var chapter_transition: Control = null
var chapter_card: Control = null
var shutdown_screen: Control = null
var title_screen: Control = null
var pause_menu: Control = null

var _initialized: bool = false
var _ui_signals_connected: bool = false


func _ready() -> void:
	if _initialized:
		return
	var auto_state: Node = get_node_or_null("/root/GameState")
	var auto_db: Node = get_node_or_null("/root/ContentDB")
	var auto_loc: Node = get_node_or_null("/root/Localization")
	if auto_state == null or auto_db == null:
		return
	setup_with_dependencies(auto_state, auto_db, auto_loc)


func _exit_tree() -> void:
	_disconnect_state_signals()


## Initializes runtime systems and binds all UI screens against the provided dependencies.
## Used automatically by `_ready()` with autoloads and directly by headless integration tests.
func setup_with_dependencies(
	p_state: Node,
	p_content_db: Node,
	p_localization: Node = null,
	p_save_path: String = "",
	p_inbox_seed: int = -1
) -> void:
	_disconnect_state_signals()
	_free_existing_systems()

	state = p_state
	content_db = p_content_db
	localization = p_localization

	_cache_ui_nodes()
	_connect_ui_signals_once()

	if state == null or content_db == null:
		return

	if not bool(content_db.is_loaded):
		content_db.load_all()
	if localization != null and not bool(localization.is_loaded):
		localization.load_strings_file()

	upgrade_system = UpgradeSystemScript.new()
	upgrade_system.name = "UpgradeSystem"
	add_child(upgrade_system)
	upgrade_system.setup(state, content_db)

	inbox_system = InboxSystemScript.new()
	inbox_system.name = "InboxSystem"
	add_child(inbox_system)
	inbox_system.setup(state, content_db, p_inbox_seed)
	upgrade_system.bind_to_inbox(inbox_system)

	contract_system = ContractSystemScript.new()
	contract_system.name = "ContractSystem"
	add_child(contract_system)
	contract_system.setup(state, content_db, p_inbox_seed)
	contract_system.bind_to_upgrades(upgrade_system)

	finance_system = FinanceSystemScript.new()
	finance_system.name = "FinanceSystem"
	add_child(finance_system)
	finance_system.setup(state, true)
	finance_system.bind_to_upgrades(upgrade_system)

	map_system = MapSystemScript.new()
	map_system.name = "MapSystem"
	add_child(map_system)
	map_system.setup(state, content_db, p_inbox_seed, true)
	map_system.bind_to_upgrades(upgrade_system)

	news_system = NewsSystemScript.new()
	news_system.name = "NewsSystem"
	add_child(news_system)
	news_system.setup(state, content_db, true)
	news_system.bind_to_upgrades(upgrade_system)

	var core_subsystems := {
		"upgrades": upgrade_system,
		"inbox": inbox_system,
		"contracts": contract_system,
		"finance": finance_system,
		"map": map_system,
		"news": news_system,
	}
	chapter_system = ChapterSystemScript.new()
	chapter_system.name = "ChapterSystem"
	add_child(chapter_system)
	chapter_system.setup(state, content_db, core_subsystems, true)

	save_system = SaveSystemScript.new()
	save_system.name = "SaveSystem"
	add_child(save_system)
	var effective_save_path: String = (
		SaveSystemScript.DEFAULT_SAVE_PATH if p_save_path.is_empty() else p_save_path
	)
	save_system.setup(state, {
		"upgrades": upgrade_system,
		"inbox": inbox_system,
		"contracts": contract_system,
		"finance": finance_system,
		"map": map_system,
		"news": news_system,
		"chapters": chapter_system,
	}, effective_save_path)
	save_system.bind_chapter_autosave(chapter_system, true)

	if state.has_signal("shutdown"):
		state.shutdown.connect(_on_state_shutdown)

	_bind_all_ui_screens()
	apply_chapter_theme(int(state.chapter))
	_initialized = true
	show_title_screen()


func _process(delta: float) -> void:
	step_simulation(delta)


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if pause_menu != null and pause_menu.visible:
		pause_menu.call("close_menu")
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if upgrade_panel != null and upgrade_panel.visible:
		upgrade_panel.call("close_panel")
		if is_inside_tree():
			get_viewport().set_input_as_handled()
		return
	if not is_simulation_paused():
		_on_pause_requested()
		if is_inside_tree():
			get_viewport().set_input_as_handled()


func step_transition(delta: float) -> void:
	if chapter_transition != null:
		chapter_transition.call("step", delta)


func step_simulation(delta: float) -> void:
	if chapter_transition != null and str(chapter_transition.call("get_phase")) == "glitch":
		chapter_transition.call("step", delta)
		return
	if is_simulation_paused():
		return
	if state != null:
		state.tick(delta)
	if inbox_system != null:
		inbox_system.tick(delta)
	if contract_system != null:
		contract_system.tick(delta)
	if finance_system != null:
		finance_system.tick(delta)
	if map_system != null:
		map_system.tick(delta)
	if news_system != null:
		news_system.tick(delta)


func is_simulation_paused() -> bool:
	if state == null or bool(state.is_shutdown):
		return true
	if title_screen != null and title_screen.visible:
		return true
	if chapter_transition != null and bool(chapter_transition.call("is_active")):
		return true
	if chapter_card != null and chapter_card.visible:
		return true
	if shutdown_screen != null and shutdown_screen.visible:
		return true
	if pause_menu != null and pause_menu.visible:
		return true
	if upgrade_panel != null and upgrade_panel.visible:
		return true
	return false


func get_transition_phase() -> String:
	if chapter_transition != null:
		return str(chapter_transition.call("get_phase"))
	return "idle"


func get_active_theme_chapter() -> int:
	if chapter_transition != null:
		return int(chapter_transition.call("get_active_theme_chapter"))
	return 1


func apply_chapter_theme(chapter_num: int) -> Theme:
	if chapter_transition != null:
		return chapter_transition.call("apply_chapter_theme", chapter_num) as Theme
	return null


func show_title_screen() -> void:
	_hide_gameplay_modals()
	if title_screen != null:
		title_screen.call("open_title")


func start_fresh_session(show_intro_card: bool = false) -> void:
	_hide_gameplay_modals()
	if title_screen != null:
		title_screen.visible = false

	if chapter_system != null:
		chapter_system.start_new_run()
	if news_system != null:
		news_system.evaluate_triggers()
	if inbox_system != null:
		inbox_system.spawn_next()

	var ch_num: int = int(state.chapter) if state != null else 1
	if show_intro_card and chapter_transition != null:
		var ch_def: Dictionary = (
			chapter_system.get_chapter_definition(ch_num)
			if chapter_system != null
			else {}
		)
		chapter_transition.call("show_intro_card", ch_num, ch_def)
	elif show_intro_card and chapter_card != null:
		var ch_def_fallback: Dictionary = (
			chapter_system.get_chapter_definition(ch_num)
			if chapter_system != null
			else {}
		)
		chapter_card.call("show_chapter", ch_num, ch_def_fallback)
	else:
		apply_chapter_theme(ch_num)


func continue_saved_session() -> Dictionary:
	if save_system == null:
		return {"ok": false, "reason": "not_initialized"}
	var res: Dictionary = save_system.load_game()
	if not bool(res.get("ok", false)):
		if title_screen != null:
			title_screen.call("refresh_save_state")
		return res

	_hide_gameplay_modals()
	if title_screen != null:
		title_screen.visible = false
	if state != null:
		apply_chapter_theme(int(state.chapter))
	if chapter1_screen != null:
		chapter1_screen.call("refresh_all")
	if upgrade_panel != null:
		upgrade_panel.call("refresh_all")

	if state != null and bool(state.is_shutdown):
		_on_state_shutdown(str(state.shutdown_reason))
	elif inbox_system != null and inbox_system.inbox.is_empty():
		inbox_system.spawn_next()
	return res


func _cache_ui_nodes() -> void:
	chapter1_screen = get_node_or_null("Chapter1Screen") as Control
	upgrade_panel = get_node_or_null("UpgradePanel") as Control
	chapter_transition = get_node_or_null("ChapterTransition") as Control
	chapter_card = get_node_or_null("ChapterCard") as Control
	shutdown_screen = get_node_or_null("ShutdownScreen") as Control
	title_screen = get_node_or_null("TitleScreen") as Control
	pause_menu = get_node_or_null("PauseMenu") as Control


func _connect_ui_signals_once() -> void:
	if _ui_signals_connected:
		return
	if chapter1_screen != null:
		chapter1_screen.connect("upgrades_requested", _on_upgrades_requested)
		chapter1_screen.connect("pause_requested", _on_pause_requested)
		chapter1_screen.connect("advance_chapter_requested", _on_advance_chapter_requested)
	if upgrade_panel != null:
		upgrade_panel.connect("close_requested", _on_upgrade_panel_close_requested)
	if chapter_card != null and chapter_transition == null:
		chapter_card.connect("continue_requested", _on_chapter_card_continue_requested)
	if shutdown_screen != null:
		shutdown_screen.connect("restore_requested", _on_shutdown_restore_requested)
		shutdown_screen.connect("main_menu_requested", show_title_screen)
	if title_screen != null:
		title_screen.connect("new_game_requested", _on_title_new_game_requested)
		title_screen.connect("continue_requested", _on_title_continue_requested)
		title_screen.connect("settings_requested", _on_title_settings_requested)
		title_screen.connect("quit_requested", _on_title_quit_requested)
	if pause_menu != null:
		pause_menu.connect("resume_requested", _on_pause_resume_requested)
		pause_menu.connect("main_menu_requested", _on_pause_main_menu_requested)
	_ui_signals_connected = true


func _bind_all_ui_screens() -> void:
	if chapter1_screen != null and chapter1_screen.has_method("bind_systems"):
		chapter1_screen.call(
			"bind_systems",
			state,
			content_db,
			localization,
			inbox_system,
			news_system,
			chapter_system,
			upgrade_system
		)
	if upgrade_panel != null and upgrade_panel.has_method("bind_systems"):
		upgrade_panel.call("bind_systems", state, content_db, localization, upgrade_system)
	if chapter_card != null and chapter_card.has_method("bind_systems"):
		chapter_card.call("bind_systems", content_db, localization)
	if shutdown_screen != null and shutdown_screen.has_method("bind_systems"):
		shutdown_screen.call("bind_systems", state, localization, chapter_system)
	if title_screen != null and title_screen.has_method("bind_systems"):
		title_screen.call("bind_systems", localization, save_system)
	if pause_menu != null and pause_menu.has_method("bind_systems"):
		pause_menu.call("bind_systems", localization, save_system)
	if chapter_transition != null and chapter_transition.has_method("bind_ui"):
		chapter_transition.call(
			"bind_ui",
			localization,
			chapter_card,
			[chapter1_screen, upgrade_panel, chapter_card, pause_menu]
		)


func _hide_gameplay_modals() -> void:
	if chapter_transition != null:
		chapter_transition.call("cancel")
	if upgrade_panel != null:
		upgrade_panel.visible = false
	if chapter_card != null:
		chapter_card.visible = false
	if shutdown_screen != null:
		shutdown_screen.visible = false
	if pause_menu != null:
		pause_menu.visible = false


func _on_upgrades_requested() -> void:
	if state != null and bool(state.is_shutdown):
		return
	if upgrade_panel != null:
		upgrade_panel.call("open_panel")


func _on_upgrade_panel_close_requested() -> void:
	if upgrade_panel != null:
		upgrade_panel.call("close_panel")


func _on_pause_requested() -> void:
	if upgrade_panel != null and upgrade_panel.visible:
		upgrade_panel.call("close_panel")
	if pause_menu != null:
		pause_menu.call("open_pause")


func _on_pause_resume_requested() -> void:
	if pause_menu != null:
		pause_menu.call("close_menu")


func _on_pause_main_menu_requested() -> void:
	if pause_menu != null:
		pause_menu.call("close_menu")
	show_title_screen()


func _on_advance_chapter_requested() -> void:
	if chapter_system == null:
		return
	var prev_ch: int = int(state.chapter) if state != null else 1
	var res: Dictionary = chapter_system.advance_chapter()
	if not bool(res.get("ok", false)):
		return
	if news_system != null:
		news_system.evaluate_triggers()
	if inbox_system != null and inbox_system.inbox.is_empty():
		inbox_system.spawn_next()
	if not bool(res.get("run_completed", false)):
		var new_ch: int = int(res.get("new_chapter", state.chapter if state != null else 1))
		var ch_def: Dictionary = res.get("chapter_def", {})
		if chapter_transition != null:
			chapter_transition.call("start_transition", prev_ch, new_ch, ch_def)
		elif chapter_card != null:
			chapter_card.call("show_chapter", new_ch, ch_def)


func _on_chapter_card_continue_requested(_chapter: int) -> void:
	if chapter_card != null:
		chapter_card.visible = false


func _on_state_shutdown(reason: String) -> void:
	if chapter_transition != null:
		chapter_transition.call("cancel")
	if upgrade_panel != null:
		upgrade_panel.visible = false
	if pause_menu != null:
		pause_menu.visible = false
	if chapter_card != null:
		chapter_card.visible = false
	if shutdown_screen != null:
		var ch_num: int = int(state.chapter) if state != null else 1
		shutdown_screen.call("show_for_reason", reason, ch_num)


func _on_shutdown_restore_requested() -> void:
	if chapter_system == null:
		return
	var res: Dictionary = chapter_system.restore_checkpoint()
	if not bool(res.get("ok", false)):
		return
	if shutdown_screen != null:
		shutdown_screen.visible = false
	if state != null:
		apply_chapter_theme(int(state.chapter))
	if news_system != null:
		news_system.evaluate_triggers()
	if inbox_system != null and inbox_system.inbox.is_empty():
		inbox_system.spawn_next()


func _on_title_new_game_requested() -> void:
	start_fresh_session(true)


func _on_title_continue_requested() -> void:
	continue_saved_session()


func _on_title_settings_requested() -> void:
	if pause_menu != null:
		pause_menu.call("open_settings_only")


func _on_title_quit_requested() -> void:
	if is_inside_tree():
		get_tree().quit()


func _disconnect_state_signals() -> void:
	if state != null and is_instance_valid(state):
		if state.has_signal("shutdown") and state.shutdown.is_connected(_on_state_shutdown):
			state.shutdown.disconnect(_on_state_shutdown)


func _free_existing_systems() -> void:
	for sys: Node in [save_system, chapter_system, news_system, map_system, finance_system, contract_system, inbox_system, upgrade_system]:
		if sys != null and is_instance_valid(sys):
			remove_child(sys)
			sys.free()
	save_system = null
	chapter_system = null
	news_system = null
	map_system = null
	finance_system = null
	contract_system = null
	inbox_system = null
	upgrade_system = null
