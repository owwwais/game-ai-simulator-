extends SceneTree
## Generates `res://assets/themes/theme_ch1.tres` .. `theme_ch5.tres` from `ChapterThemes`.
## Usage: godot --headless --script res://tools/generate_themes.gd

const ChapterThemesScript := preload("res://scripts/ui/chapter_themes.gd")

var _finished: bool = false


func _initialize() -> void:
	var abs_dir: String = ProjectSettings.globalize_path(ChapterThemesScript.THEME_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)

	for ch: int in range(1, 6):
		var theme_res: Theme = ChapterThemesScript.build_chapter_theme(ch)
		var path: String = ChapterThemesScript.get_theme_path(ch)
		var err: Error = ResourceSaver.save(theme_res, path)
		if err != OK:
			printerr("Failed to save %s (error %d)" % [path, int(err)])
			_finished = true
			quit(1)
			return
		print("Saved %s" % path)

	_finished = true
	quit(0)


func _process(_delta: float) -> bool:
	if not _finished:
		quit(1)
	return true
