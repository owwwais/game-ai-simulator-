extends Control
## Root scene controller (`scenes/main.tscn`): instantiates runtime systems, wires them to
## autoloads (`GameState`, `ContentDB`, `Localization`) and `Chapter1Screen`, boots a live run,
## and drives simulation ticks in `_process(delta)`. Modal panels/menus attach here in T12.

const InboxSystemScript := preload("res://scripts/systems/inbox_system.gd")
const UpgradeSystemScript := preload("res://scripts/systems/upgrade_system.gd")
const NewsSystemScript := preload("res://scripts/systems/news_system.gd")
const ChapterSystemScript := preload("res://scripts/systems/chapter_system.gd")
const SaveSystemScript := preload("res://scripts/systems/save_system.gd")

var upgrade_system: Node = null
var inbox_system: Node = null
var news_system: Node = null
var chapter_system: Node = null
var save_system: Node = null
var chapter1_screen: Control = null


func _ready() -> void:
	var state: Node = get_node_or_null("/root/GameState")
	var content_db: Node = get_node_or_null("/root/ContentDB")
	var localization: Node = get_node_or_null("/root/Localization")
	chapter1_screen = get_node_or_null("Chapter1Screen") as Control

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
	inbox_system.setup(state, content_db)
	upgrade_system.bind_to_inbox(inbox_system)

	news_system = NewsSystemScript.new()
	news_system.name = "NewsSystem"
	add_child(news_system)
	news_system.setup(state, content_db, true)
	news_system.bind_to_upgrades(upgrade_system)

	var core_subsystems := {
		"upgrades": upgrade_system,
		"inbox": inbox_system,
		"news": news_system,
	}
	chapter_system = ChapterSystemScript.new()
	chapter_system.name = "ChapterSystem"
	add_child(chapter_system)
	chapter_system.setup(state, content_db, core_subsystems, true)

	save_system = SaveSystemScript.new()
	save_system.name = "SaveSystem"
	add_child(save_system)
	save_system.setup(state, {
		"upgrades": upgrade_system,
		"inbox": inbox_system,
		"news": news_system,
		"chapters": chapter_system,
	})
	save_system.bind_chapter_autosave(chapter_system, true)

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
		chapter1_screen.connect("advance_chapter_requested", _on_advance_chapter_requested)

	start_fresh_session()


func _process(delta: float) -> void:
	var state: Node = get_node_or_null("/root/GameState")
	if state != null:
		state.tick(delta)
	if inbox_system != null:
		inbox_system.tick(delta)
	if news_system != null:
		news_system.tick(delta)


func start_fresh_session() -> void:
	if chapter_system != null:
		chapter_system.start_new_run()
	if news_system != null:
		news_system.evaluate_triggers()
	if inbox_system != null:
		inbox_system.spawn_next()


func _on_advance_chapter_requested() -> void:
	if chapter_system != null:
		chapter_system.advance_chapter()
		if inbox_system != null and inbox_system.inbox.is_empty():
			inbox_system.spawn_next()
