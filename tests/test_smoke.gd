extends "res://tests/test_case.gd"
## T01 smoke test: the project config and core scripts are wired correctly.


func test_autoloads_are_registered() -> void:
	assert_eq(ProjectSettings.get_setting("autoload/GameState"), "*res://scripts/core/game_state.gd")
	assert_eq(ProjectSettings.get_setting("autoload/ContentDB"), "*res://scripts/core/content_db.gd")


func test_core_scripts_instantiate() -> void:
	for path in ["res://scripts/core/game_state.gd", "res://scripts/core/content_db.gd"]:
		var script: GDScript = load(path)
		assert_true(script != null, "could not load %s" % path)
		var node: Node = script.new()
		assert_true(node is Node, "%s should extend Node" % path)
		node.free()


func test_main_scene_loads() -> void:
	var main_path: String = ProjectSettings.get_setting("application/run/main_scene")
	var packed: PackedScene = load(main_path)
	assert_true(packed != null, "main scene missing: %s" % main_path)
	var root := packed.instantiate()
	assert_true(root is Control)
	root.free()
