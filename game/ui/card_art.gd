class_name CardArt
extends RefCounted
## 4:3 Encounter Deck card illustrations for Agora Roguelike (#73).
##
## Looks up illustrated 4:3 card textures from `res://assets/card_art/`.
## Gracefully returns null if the texture is missing, allowing the HUD
## to fall back to the hatched paper plate so the game never depends
## on art assets being present on disk.

const DIR: String = "res://assets/card_art/"

## Canonical crisis ID to texture stem mapping.
## Covers all 11 crises in game/data/crises.json and spatial hazard outcomes.
const CARDS: Dictionary = {
	"antitrust_audit": "antitrust_audit",
	"emergency_antitrust_sweep": "emergency_antitrust_sweep",
	"localized_shortage": "localized_shortage",
	"supply_chain_shortage": "supply_chain_shortage",
	"systemic_margin_collapse": "systemic_margin_collapse",
	"ares_retaliation": "ares_retaliation",
	"titan_retaliation": "titan_retaliation",
	"sol_retaliation": "sol_retaliation",
	"ares_opportunistic_squeeze": "ares_opportunistic_squeeze",
	"titan_opportunistic_hoard": "titan_opportunistic_hoard",
	"sol_opportunistic_levy": "sol_opportunistic_levy",
	# Special / Hazard / Salvage encounter cards (#220)
	"cme_flare": "cme_flare",
	"cme_relay_blackout": "cme_flare",
	"solar_storm": "cme_flare",
	"storm_delay": "cme_flare",
	"hull_breach": "cme_flare",
	"salvage_beacon": "supply_chain_shortage",
	"salvage_beacons": "supply_chain_shortage",
	"derelict_salvage": "supply_chain_shortage",
	"salvage_recovered": "supply_chain_shortage",
	"salvage_hazard": "cme_flare",
	"pirate_raid": "ares_retaliation",
	"dark_run": "titan_opportunistic_hoard",
	"shortage_dilemma": "localized_shortage",
	# Station Overview Deck (Subtasks 6.3 / 6.6)
	"card_ceres": "card_ceres",
	"card_earth": "card_earth",
	"card_luna": "card_luna",
	"card_mars": "card_mars",
	"station_ceres": "card_ceres",
	"station_earth": "card_earth",
	"station_luna": "card_luna",
	"station_mars": "card_mars",
	"ceres": "card_ceres",
	"earth": "card_earth",
	"luna": "card_luna",
	"mars": "card_mars",
}

const FALLBACK_MAX_WIDTH: int = 512

static var _cache: Dictionary = {}


static func _load_png(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		var res := load(path) as Texture2D
		if res != null:
			return res
	var abs_path: String = ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_path):
		var img := Image.load_from_file(abs_path)
		if img != null and not img.is_empty():
			if img.get_width() > FALLBACK_MAX_WIDTH:
				var target_h: int = maxi(1, int(round(float(img.get_height()) * float(FALLBACK_MAX_WIDTH) / float(img.get_width()))))
				img.resize(FALLBACK_MAX_WIDTH, target_h, Image.INTERPOLATE_LANCZOS)
			img.generate_mipmaps()
			return ImageTexture.create_from_image(img)
	return null


## Returns the Texture2D for a crisis ID or card ID, or null if missing.
static func texture(card_id: String) -> Texture2D:
	if card_id.is_empty():
		return null
	var norm_id: String = card_id.strip_edges()
	if norm_id.is_empty():
		return null
	var lower_id: String = norm_id.to_lower().replace("-", "_")
	var stem: String = str(CARDS.get(norm_id, CARDS.get(lower_id, norm_id)))
	if _cache.has(stem):
		return _cache[stem]
	var path: String = "%s%s.png" % [DIR, stem]
	var tex: Texture2D = _load_png(path)
	_cache[stem] = tex
	return tex


## Clears the texture cache (useful for tests or hot-reloading).
static func clear_cache() -> void:
	_cache.clear()
