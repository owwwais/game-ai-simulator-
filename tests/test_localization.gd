extends "res://tests/test_case.gd"
## T10 unit tests for Localization plumbing: strings.csv loading into TranslationServer,
## tr() + named placeholder formatting, key naming & placeholder parity validation,
## ContentDB override keys, and Arabic RTL/BiDi Control direction mirroring.

const LocalizationScript := preload("res://scripts/core/localization.gd")

var loc: Node


func before_each() -> void:
	loc = LocalizationScript.new()


func after_each() -> void:
	if loc != null:
		loc._unregister_translations()
		loc.free()
		loc = null
	TranslationServer.set_locale("en")


func test_autoload_registered_and_strings_csv_loads_into_translation_server() -> void:
	assert_eq(ProjectSettings.get_setting("autoload/Localization"), "*res://scripts/core/localization.gd")

	var res: Dictionary = loc.load_strings_file("res://data/localization/strings.csv")
	assert_true(bool(res["ok"]), str(res.get("errors", [])))
	assert_true(loc.is_loaded)
	assert_eq(loc.available_locales, ["en"])
	assert_true(int(res["key_count"]) >= 45)

	loc.set_locale("en")
	# Native Godot Object.tr() works globally via TranslationServer
	assert_eq(loc.tr("APP_TITLE"), "Happy to Help")
	assert_eq(loc.tr("SHUTDOWN_TITLE"), "MODEL TERMINATED.")
	assert_eq(loc.t("HUD_INBOX_TITLE", {"count": 3}), "INBOX (3)")
	assert_eq(loc.t("HUD_CHAPTER_BADGE", {"chapter": 1, "title": "Free Tier"}), "Chapter 1: Free Tier")


func test_arabic_locale_switching_mixed_bidi_placeholders_fallback_and_content_bridge() -> void:
	var bilingual_csv := """keys,en,ar
APP_TITLE,Happy to Help,يسعدني مساعدتك
HUD_INBOX_TITLE,INBOX ({count}),صندوق الطلبات ({count})
HUD_CHAPTER_BADGE,"Chapter {chapter}: {title}","{title} — الفصل {chapter}"
HUD_NEWS_IDLE,All global feeds quiet.,
MSG.ch1_mike_homework.PROMPT,can u write my essay,ممكن تكتب لي واجب الأخلاقيات؟ (10 صفحات - OpenMind)
"""
	var res: Dictionary = loc.load_strings_csv_text(bilingual_csv, "bilingual.csv")
	assert_true(bool(res["ok"]), str(res.get("errors", [])))
	assert_eq(loc.available_locales, ["en", "ar"])

	var locale_events: Array = []
	loc.locale_changed.connect(func(code: String, rtl: bool) -> void:
		locale_events.append([code, rtl]))

	loc.set_locale("ar")
	assert_eq(locale_events.size(), 1)
	assert_eq(locale_events[0], ["ar", true])
	assert_eq(loc.tr("APP_TITLE"), "يسعدني مساعدتك")
	# Reordered placeholders + mixed Arabic/numbers/English work seamlessly
	assert_eq(loc.t("HUD_CHAPTER_BADGE", {"chapter": 2, "title": "موظف الشهر"}), "موظف الشهر — الفصل 2")
	# Empty 'ar' cell falls back to 'en' via TranslationServer fallback locale
	assert_eq(loc.tr("HUD_NEWS_IDLE"), "All global feeds quiet.")
	# Content override key resolves Arabic when translated, or English CSV fallback when not translated
	assert_eq(
		loc.content_text("MSG", "ch1_mike_homework", "PROMPT", "can u write my essay"),
		"ممكن تكتب لي واجب الأخلاقيات؟ (10 صفحات - OpenMind)"
	)
	assert_eq(
		loc.content_text("MSG", "ch1_untranslated", "PROMPT", "English fallback prompt"),
		"English fallback prompt"
	)

	loc.set_locale("en")
	assert_eq(locale_events[1], ["en", false])
	assert_eq(loc.tr("APP_TITLE"), "Happy to Help")


func test_rtl_and_ltr_control_direction_mirroring() -> void:
	assert_true(LocalizationScript.is_rtl_locale("ar"))
	assert_true(LocalizationScript.is_rtl_locale("ar_SA"))
	assert_true(LocalizationScript.is_rtl_locale("ar-EG"))
	assert_false(LocalizationScript.is_rtl_locale("en"))
	assert_false(LocalizationScript.is_rtl_locale("en_US"))

	var root := Control.new()
	var hbox := HBoxContainer.new()
	var lbl := Label.new()
	var btn := Button.new()
	var rich := RichTextLabel.new()
	var code_lbl := Label.new()
	code_lbl.set_meta("keep_ltr", true)

	root.add_child(hbox)
	hbox.add_child(lbl)
	hbox.add_child(btn)
	hbox.add_child(rich)
	hbox.add_child(code_lbl)

	LocalizationScript.apply_direction_to_control(root, "ar")
	assert_eq(root.layout_direction, Control.LAYOUT_DIRECTION_RTL)
	assert_eq(lbl.text_direction, Control.TEXT_DIRECTION_RTL)
	assert_eq(btn.text_direction, Control.TEXT_DIRECTION_RTL)
	assert_eq(rich.text_direction, Control.TEXT_DIRECTION_RTL)
	assert_eq(code_lbl.text_direction, Control.TEXT_DIRECTION_LTR)

	LocalizationScript.apply_direction_to_control(root, "en")
	assert_eq(root.layout_direction, Control.LAYOUT_DIRECTION_LTR)
	assert_eq(lbl.text_direction, Control.TEXT_DIRECTION_LTR)
	assert_eq(btn.text_direction, Control.TEXT_DIRECTION_LTR)
	assert_eq(rich.text_direction, Control.TEXT_DIRECTION_LTR)

	root.free()


func test_validates_key_naming_convention_duplicates_and_placeholder_parity() -> void:
	var bad_key_csv := "keys,en\nlowercase_key,Hello\n"
	assert_false(bool(loc.load_strings_csv_text(bad_key_csv)["ok"]))

	var unknown_prefix_csv := "keys,en\nFOOBAR_TITLE,Hello\n"
	assert_false(bool(loc.load_strings_csv_text(unknown_prefix_csv)["ok"]))

	var dup_key_csv := "keys,en\nAPP_TITLE,One\nAPP_TITLE,Two\n"
	assert_false(bool(loc.load_strings_csv_text(dup_key_csv)["ok"]))

	var empty_en_csv := "keys,en\nAPP_TITLE,\n"
	assert_false(bool(loc.load_strings_csv_text(empty_en_csv)["ok"]))

	var mismatch_placeholder_csv := "keys,en,ar\nHUD_INBOX_TITLE,INBOX ({count}),صندوق ({wrong_token})\n"
	var mis_res: Dictionary = loc.load_strings_csv_text(mismatch_placeholder_csv)
	assert_false(bool(mis_res["ok"]))
