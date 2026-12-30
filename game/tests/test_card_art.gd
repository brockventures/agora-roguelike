extends RefCounted
## Unit tests for CardArt encounter deck card illustration integration (#73).

func test_missing_or_empty_id_returns_null() -> String:
	if CardArt.texture("") != null:
		return "empty card id should return null"
	if CardArt.texture("nonexistent_crisis_9999") != null:
		return "nonexistent card id should return null"
	return "ok"


static func _png_size(path: String) -> Vector2i:
	var buf: PackedByteArray = FileAccess.get_file_as_bytes(path)
	if buf.size() < 24:
		return Vector2i.ZERO
	var w: int = (buf[16] << 24) | (buf[17] << 16) | (buf[18] << 8) | buf[19]
	var h: int = (buf[20] << 24) | (buf[21] << 16) | (buf[22] << 8) | buf[23]
	return Vector2i(w, h)


func test_antitrust_audit_card_art_loads_and_has_4x3_aspect() -> String:
	var path: String = "res://assets/card_art/antitrust_audit.png"
	if not ResourceLoader.exists(path):
		return "antitrust_audit.png art asset must exist at %s" % path
	var src_sz: Vector2i = _png_size(path)
	if src_sz != Vector2i(1152, 864):
		return "antitrust_audit.png must be 1152x864 master (got %dx%d)" % [src_sz.x, src_sz.y]
	var tex: Texture2D = CardArt.texture("antitrust_audit")
	if tex == null:
		return "CardArt.texture('antitrust_audit') returned null"
	var w: float = float(tex.get_width())
	var h: float = float(tex.get_height())
	if h <= 0.0 or w <= 0.0:
		return "invalid texture dimensions: %s x %s" % [w, h]
	var aspect: float = w / h
	if absf(aspect - 4.0 / 3.0) > 0.02:
		return "card art aspect ratio must be 4:3 (got %f from %s x %s)" % [aspect, w, h]
	return "ok"


func test_cme_flare_card_art_loads_and_has_4x3_aspect() -> String:
	var path: String = "res://assets/card_art/cme_flare.png"
	if not ResourceLoader.exists(path):
		return "cme_flare.png art asset must exist at %s" % path
	var src_sz: Vector2i = _png_size(path)
	if src_sz != Vector2i(1152, 864):
		return "cme_flare.png must be 1152x864 master (got %dx%d)" % [src_sz.x, src_sz.y]
	var tex: Texture2D = CardArt.texture("cme_flare")
	if tex == null:
		return "CardArt.texture('cme_flare') returned null"
	var w: float = float(tex.get_width())
	var h: float = float(tex.get_height())
	var aspect: float = w / h
	if absf(aspect - 4.0 / 3.0) > 0.02:
		return "cme flare aspect ratio must be 4:3 (got %f from %s x %s)" % [aspect, w, h]
	return "ok"


func test_plate_texture_field_and_hatch_toggle() -> String:
	var plate := HudKit.Plate.new()
	var err: String = "ok"
	if plate.texture != null:
		err = "default plate texture should be null"
	else:
		var tex: Texture2D = CardArt.texture("antitrust_audit")
		plate.texture = tex
		if plate.texture != tex:
			err = "plate texture assignment failed"
		else:
			plate.hatch = (plate.texture == null)
			if plate.hatch:
				err = "plate hatch should be false when texture is assigned"
			else:
				plate.texture = null
				plate.hatch = (plate.texture == null)
				if not plate.hatch:
					err = "plate hatch should be true when texture is null"
	plate.free()
	return err


func test_texture_returns_cached_instance() -> String:
	var tex1: Texture2D = CardArt.texture("antitrust_audit")
	var tex2: Texture2D = CardArt.texture("antitrust_audit")
	if tex1 == null or tex1 != tex2:
		return "CardArt should return cached texture on repeated calls"
	return "ok"

func test_all_eleven_crisis_deck_cards_load_and_have_4x3_aspect() -> String:
	var crisis_ids: Array[String] = [
		"antitrust_audit",
		"emergency_antitrust_sweep",
		"localized_shortage",
		"supply_chain_shortage",
		"systemic_margin_collapse",
		"ares_retaliation",
		"titan_retaliation",
		"sol_retaliation",
		"ares_opportunistic_squeeze",
		"titan_opportunistic_hoard",
		"sol_opportunistic_levy",
	]
	for cid in crisis_ids:
		var tex: Texture2D = CardArt.texture(cid)
		if tex == null:
			return "CardArt.texture('%s') returned null" % cid
		var w: float = float(tex.get_width())
		var h: float = float(tex.get_height())
		if w <= 0.0 or h <= 0.0:
			return "invalid dimensions for '%s': %sx%s" % [cid, w, h]
		var aspect: float = w / h
		if absf(aspect - 4.0 / 3.0) > 0.02:
			return "'%s' aspect ratio must be 4:3 (got %f from %sx%s)" % [cid, aspect, w, h]
	return "ok"


func test_station_overview_cards_load_and_have_4x3_aspect() -> String:
	var stations: Array[String] = ["ceres", "earth", "luna", "mars"]
	for st in stations:
		var path: String = "res://assets/card_art/card_%s.png" % st
		if not ResourceLoader.exists(path):
			return "%s art asset must exist" % path
		var src_sz: Vector2i = _png_size(path)
		if src_sz != Vector2i(1152, 864):
			return "%s must be 1152x864 master (got %dx%d)" % [path, src_sz.x, src_sz.y]
		var buf: PackedByteArray = FileAccess.get_file_as_bytes(path)
		if buf.size() < 26 or buf[25] != 6:
			return "%s must be RGBA PNG (color type 6, got %d)" % [path, buf[25] if buf.size() >= 26 else -1]
		var img := Image.new()
		var err: Error = img.load_png_from_buffer(buf)
		if err != OK or img.is_empty():
			return "failed to load source image %s (err=%d)" % [path, err]
		if img.get_width() != 1152 or img.get_height() != 864:
			return "%s decoded dimensions must be 1152x864 (got %dx%d)" % [path, img.get_width(), img.get_height()]
		if img.get_format() != Image.FORMAT_RGBA8:
			return "%s decoded format must be FORMAT_RGBA8 (got %d)" % [path, img.get_format()]
		var corners: Array[Vector2i] = [
			Vector2i(0, 0),
			Vector2i(img.get_width() - 1, 0),
			Vector2i(0, img.get_height() - 1),
			Vector2i(img.get_width() - 1, img.get_height() - 1),
		]
		for pt in corners:
			var a: float = img.get_pixelv(pt).a
			if a > 0.05:
				return "%s corner (%d,%d) alpha must be <= 0.05 (got %.3f)" % [path, pt.x, pt.y, a]
		var card_key: String = "station_%s" % st
		var tex: Texture2D = CardArt.texture(card_key)
		if tex == null:
			return "CardArt.texture('%s') returned null" % card_key
		var w: float = float(tex.get_width())
		var h: float = float(tex.get_height())
		if w <= 0.0 or h <= 0.0:
			return "invalid dimensions for station card '%s': %sx%s" % [card_key, w, h]
		var aspect: float = w / h
		if absf(aspect - 4.0 / 3.0) > 0.02:
			return "'%s' aspect ratio must be 4:3 (got %f from %sx%s)" % [card_key, aspect, w, h]
	return "ok"


func test_salvage_and_hazard_encounter_aliases_load_4x3_art() -> String:
	var aliases: Array[String] = [
		"cme_relay_blackout",
		"solar_storm",
		"storm_delay",
		"hull_breach",
		"salvage_beacon",
		"salvage_beacons",
		"derelict_salvage",
		"salvage_recovered",
		"salvage_hazard",
		"pirate_raid",
		"dark_run",
		"shortage_dilemma",
	]
	for aid in aliases:
		var tex: Texture2D = CardArt.texture(aid)
		if tex == null:
			return "CardArt.texture('%s') returned null" % aid
		var aspect: float = float(tex.get_width()) / float(tex.get_height())
		if absf(aspect - 4.0 / 3.0) > 0.02:
			return "encounter alias '%s' must be 4:3 aspect (got %f)" % [aid, aspect]
	return "ok"


func test_alias_stem_cache_identity_and_clear_cache() -> String:
	CardArt.clear_cache()
	if not CardArt._cache.is_empty():
		return "CardArt.clear_cache() must empty _cache"
	var tex_cme: Texture2D = CardArt.texture("cme_flare")
	var tex_storm: Texture2D = CardArt.texture("solar_storm")
	var tex_breach: Texture2D = CardArt.texture("hull_breach")
	if tex_cme == null or tex_storm == null or tex_breach == null:
		return "cme_flare aliases returned null"
	if tex_cme != tex_storm or tex_cme != tex_breach:
		return "aliases cme_flare, solar_storm, and hull_breach must share one cached Texture2D"
	if CardArt._cache.size() != 1 or not CardArt._cache.has("cme_flare"):
		return "CardArt._cache must be keyed by resolved stem 'cme_flare', got keys %s" % str(CardArt._cache.keys())
	CardArt.clear_cache()
	if not CardArt._cache.is_empty():
		return "CardArt.clear_cache() must clear cached stems"
	var tex_reloaded: Texture2D = CardArt.texture("cme_flare")
	if tex_reloaded == null:
		return "CardArt.texture('cme_flare') must reload cleanly after clear_cache()"
	return "ok"


func test_fallback_load_png_caps_width_at_512_preserving_aspect() -> String:
	var tmp_dir: String = "user://test_tmp"
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var large_path: String = tmp_dir.path_join("card_art_large_%d.png" % Time.get_ticks_usec())
	var small_path: String = tmp_dir.path_join("card_art_small_%d.png" % Time.get_ticks_usec())
	var large_img := Image.create(1152, 864, false, Image.FORMAT_RGBA8)
	large_img.fill(Color(0.8, 0.4, 0.2, 1.0))
	var small_img := Image.create(320, 240, false, Image.FORMAT_RGBA8)
	small_img.fill(Color(0.2, 0.5, 0.7, 1.0))
	var err_l: int = large_img.save_png(ProjectSettings.globalize_path(large_path))
	var err_s: int = small_img.save_png(ProjectSettings.globalize_path(small_path))
	if err_l != OK or err_s != OK:
		return "could not write temp PNGs (large=%d small=%d)" % [err_l, err_s]
	var tex_large: Texture2D = CardArt._load_png(large_path)
	var tex_small: Texture2D = CardArt._load_png(small_path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(large_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(small_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_dir))
	if tex_large == null or tex_small == null:
		return "CardArt._load_png() returned null for temp fallback PNG"
	if tex_large.get_width() != 512 or tex_large.get_height() != 384:
		return "expected fallback resize 1152x864 -> 512x384, got %dx%d" % [tex_large.get_width(), tex_large.get_height()]
	var large_out_img: Image = tex_large.get_image()
	if large_out_img == null or not large_out_img.has_mipmaps():
		return "fallback ImageTexture must generate mipmaps after resize"
	if tex_small.get_width() != 320 or tex_small.get_height() != 240:
		return "small fallback image <= 512px must not be resized, got %dx%d" % [tex_small.get_width(), tex_small.get_height()]
	return "ok"


