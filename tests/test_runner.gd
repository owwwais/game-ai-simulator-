extends SceneTree
## Headless test runner.
## Usage: godot --headless --script res://tests/test_runner.gd
## Optional filter: godot --headless --script res://tests/test_runner.gd -- test_game_state
## Exit code: 0 if all tests pass, otherwise 1.

const TEST_DIR := "res://tests"

var _finished := false


func _initialize() -> void:
	var filter := ""
	var user_args := OS.get_cmdline_user_args()
	if user_args.size() > 0:
		filter = user_args[0]

	var files := Array(DirAccess.get_files_at(TEST_DIR))
	files = files.filter(func(f: String) -> bool:
		return f.begins_with("test_") and f.ends_with(".gd") and f != "test_runner.gd" and f != "test_case.gd")
	files.sort()

	var total := 0
	var all_failures: Array[String] = []

	for file: String in files:
		if filter != "" and not file.contains(filter):
			continue
		var script: GDScript = load("%s/%s" % [TEST_DIR, file])
		if script == null or not script.can_instantiate():
			all_failures.append("%s: failed to load or compile script" % file)
			print("FAIL %s" % file)
			continue
		var suite: Object = script.new()
		var file_failures_before := all_failures.size()
		for method in script.get_script_method_list():
			var method_name: String = method["name"]
			if not method_name.begins_with("test_"):
				continue
			total += 1
			suite.current_test = "%s::%s" % [file, method_name]
			suite.failures.clear()
			suite.assertions = 0
			suite.before_each()
			suite.call(method_name)
			suite.after_each()
			if suite.assertions == 0:
				suite.failures.append("%s: no assertions ran (did the test crash?)" % suite.current_test)
			all_failures.append_array(suite.failures)
		var ok := all_failures.size() == file_failures_before
		print("%s %s" % ["PASS" if ok else "FAIL", file])

	print("")
	for f in all_failures:
		printerr("  ✗ " + f)
	print("Tests run: %d, failures: %d" % [total, all_failures.size()])
	_finished = true
	quit(0 if all_failures.is_empty() else 1)


func _process(_delta: float) -> bool:
	if not _finished:
		printerr("  ✗ test_runner aborted before quit() in _initialize()")
		quit(1)
	return true
