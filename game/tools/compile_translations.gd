extends SceneTree
## Recompiles res://localization/agora_strings.csv into the OptimizedTranslation
## resource at res://localization/agora_strings.en.translation.
##
## Run via:
##   AGORA_GODOT_LOCAL=1 python3 /workspace/tools/modal_godot_verify.py --script res://tools/compile_translations.gd

const CSV_PATH := "res://localization/agora_strings.csv"
const OUT_PATH := "res://localization/agora_strings.en.translation"


func _initialize() -> void:
	var f := FileAccess.open(CSV_PATH, FileAccess.READ)
	if f == null:
		push_error("Cannot open %s" % CSV_PATH)
		quit(1)
		return
	var header: PackedStringArray = f.get_csv_line()
	if header.size() < 2 or header[0] != "keys" or header[1] != "en":
		push_error("Unexpected CSV header in %s: %s" % [CSV_PATH, str(header)])
		quit(1)
		return
	var tr_res := Translation.new()
	tr_res.locale = "en"
	var count: int = 0
	while not f.eof_reached():
		var row: PackedStringArray = f.get_csv_line()
		if row.size() == 1 and row[0] == "":
			continue
		if row.size() < 2 or row[0] == "":
			continue
		tr_res.add_message(row[0].c_unescape(), row[1].c_unescape())
		count += 1
	var opt := OptimizedTranslation.new()
	opt.generate(tr_res)
	var err: Error = ResourceSaver.save(opt, OUT_PATH)
	if err != OK:
		push_error("Failed to save %s: err=%d" % [OUT_PATH, int(err)])
		quit(1)
		return
	print("Compiled %d entries -> %s" % [count, OUT_PATH])
	quit(0)
