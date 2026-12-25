extends RefCounted
## De tab "Mods" in de instellingen: EIGEN TOEVOEGING (megakips wens "Mods tab in settings", Switch-test 4 punt n). Het
## origineel heeft zes tabs en geen mods [B] (Settings.c, re/klassen.txt). settings_window.gd bouwt de rijen (een kop,
## per mod een keuze-rij Off/On zoals EnumSetting en een regel met de uitleg); dit bestand praat met de mods
## (scripts/core/mods.gd, afspraak C7: list, is_on, set_on, save, reapply). Pas geladen als de tab opengaat.
##  - Aan/uit: set_on, dan save (user://save/mods.json; schrijft niet met --no-save, --mods of in een test) en reapply.
##    Daarna bouwt main_menu.gd de personagekeuze, Unlocks en de menumodellen opnieuw (Charizard op de plek van Fox).
##  - Alleen in het hoofdmenu; in het pauzemenu staan de rijen er wel, maar ze veranderen niets.
##  - Geen mods (geen res://mods/_mods.json of een lege lijst) of -- --no-mods: één regel "No mods found".

const MODS_PATH := "res://scripts/core/mods.gd"
const TAB_TEXT := "Mods"
const HEADER := "MODS"
const NONE_TEXT := "No mods found"
const PAUSE_TEXT := "Mods can only be turned on or off in the main menu."
const NOT_AVAILABLE := "Not available"


static func _mods() -> GDScript:
	return load(MODS_PATH) as GDScript if ResourceLoader.exists(MODS_PATH) else null


## De mods uit res://mods/_mods.json ({id, name, description, author, version, on, applied, available, problems, ...});
## leeg met -- --no-mods (dan staan ze uit en mogen ze niet aan).
static func entries() -> Array:
	if "--no-mods" in OS.get_cmdline_user_args():
		return []
	var m := _mods()
	if m == null:
		return []
	var out: Array = []
	for e: Variant in m.call("list"):
		if e is Dictionary and str((e as Dictionary).get("id", "")) != "":
			out.append(e)
	return out


## Aan of uit, bewaren en toepassen. false = er gebeurde niets (geen mods.gd, niet beschikbaar, al zo).
static func set_on(e: Dictionary, on: bool) -> bool:
	var m := _mods()
	if m == null or bool(e.get("on", false)) == on or (on and not bool(e.get("available", false))):
		return false
	var id := str(e.get("id", ""))
	m.call("set_on", id, on)
	m.call("save")
	m.call("reapply")
	e["on"] = bool(m.call("is_on", id))
	e["applied"] = id in (m.call("applied") as Array)
	return true


## De regel onder een mod: de uitleg uit mod.json; niet beschikbaar: waarom (problems).
static func info_text(e: Dictionary) -> String:
	var t := str(e.get("description", ""))
	if not bool(e.get("available", false)):
		var why: Array = []
		for p: Variant in e.get("problems", []):
			why.append(str(p))
		t = "%s%s%s" % [NOT_AVAILABLE, (": " + ", ".join(why)) if not why.is_empty() else "", (". " + t) if t != "" else ""]
	return t
