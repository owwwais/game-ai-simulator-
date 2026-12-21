extends "res://tests/test_case.gd"
## T15 unit tests for Web export configuration, build script, and GitHub Actions CI workflow:
## guards against regressions in CSV packing (`include_filter`), single-threaded GL Compatibility
## for itch.io / GitHub Pages, `.gitignore` tracking of `export_presets.cfg`, and CI pipeline steps.


func test_web_export_preset_configuration_and_csv_filters() -> void:
	assert_true(FileAccess.file_exists("res://export_presets.cfg"), "missing export_presets.cfg")

	var cfg := ConfigFile.new()
	var err: Error = cfg.load("res://export_presets.cfg")
	assert_eq(int(err), int(OK), "failed to parse export_presets.cfg")

	var web_section := ""
	for section: String in cfg.get_sections():
		if section.ends_with(".options"):
			continue
		if str(cfg.get_value(section, "platform", "")) == "Web" and str(cfg.get_value(section, "name", "")) == "Web":
			web_section = section
			break

	assert_false(web_section.is_empty(), "Web preset missing in export_presets.cfg")
	assert_true(bool(cfg.get_value(web_section, "runnable", false)), "Web preset must be runnable")

	var include_filter: String = str(cfg.get_value(web_section, "include_filter", ""))
	assert_has(include_filter, "*.csv", "Web preset must include *.csv so ContentDB & Localization load in .pck")

	var exclude_filter: String = str(cfg.get_value(web_section, "exclude_filter", ""))
	assert_has(exclude_filter, "tests/*")
	assert_has(exclude_filter, "tools/*")

	var export_path: String = str(cfg.get_value(web_section, "export_path", ""))
	assert_has(export_path, "index.html")

	var options_section := "%s.options" % web_section
	assert_true(cfg.has_section(options_section), "missing Web preset options section")
	# Single-threaded export avoids SharedArrayBuffer COOP/COEP failures on itch.io & GitHub Pages
	assert_false(
		bool(cfg.get_value(options_section, "variant/thread_support", true)),
		"Web preset should disable variant/thread_support for universal browser compatibility"
	)

	# Renderer must be gl_compatibility for Godot 4 Web exports
	assert_eq(
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
		"gl_compatibility"
	)
	var main_scene_path: String = str(ProjectSettings.get_setting("application/run/main_scene"))
	assert_true(FileAccess.file_exists(main_scene_path), "run/main_scene does not exist: %s" % main_scene_path)


func test_gitignore_tracks_export_presets_and_ignores_credentials_and_builds() -> void:
	assert_true(FileAccess.file_exists("res://.gitignore"))
	var gitignore_text: String = FileAccess.get_file_as_string("res://.gitignore")
	var lines: PackedStringArray = gitignore_text.split("\n")

	var ignores_presets := false
	var ignores_credentials := false
	var ignores_builds := false

	for raw_line: String in lines:
		var line: String = raw_line.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line == "export_presets.cfg" or line == "/export_presets.cfg":
			ignores_presets = true
		if line == "export_credentials.cfg" or line == "/export_credentials.cfg":
			ignores_credentials = true
		if line == "builds/" or line == "/builds/":
			ignores_builds = true

	assert_false(ignores_presets, "export_presets.cfg must NOT be gitignored so CI can export Web builds")
	assert_true(ignores_credentials, "export_credentials.cfg must stay gitignored")
	assert_true(ignores_builds, "builds/ output directory must stay gitignored")


func test_build_web_script_and_github_actions_workflow_integrity() -> void:
	assert_true(FileAccess.file_exists("res://tools/build_web.sh"), "missing tools/build_web.sh")
	var build_script: String = FileAccess.get_file_as_string("res://tools/build_web.sh")
	assert_has(build_script, "--export-release")
	assert_has(build_script, "--export-pack")
	assert_has(build_script, "--pack-only")
	assert_has(build_script, "data/messages.csv")
	assert_has(build_script, "data/localization/strings.csv")
	assert_has(build_script, "happy-to-help-web.zip")

	assert_true(FileAccess.file_exists("res://.github/workflows/ci.yml"), "missing .github/workflows/ci.yml")
	var workflow_yaml: String = FileAccess.get_file_as_string("res://.github/workflows/ci.yml")
	assert_has(workflow_yaml, "push:")
	assert_has(workflow_yaml, "pull_request:")
	assert_has(workflow_yaml, "./tools/setup_godot.sh")
	assert_has(workflow_yaml, "./tools/run_tests.sh")
	assert_has(workflow_yaml, "./tools/build_web.sh")
	assert_has(workflow_yaml, "actions/upload-artifact@v4")
	assert_has(workflow_yaml, "happy-to-help-web")
