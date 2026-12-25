extends RefCounted
## Kleine hulpjes voor de meta-voortgang in de menu's (zilver rechtsboven); de gegevens komen uit de autoload Progress.
## Doorzichtige lagen hebben geen correctie nodig: het project mengt 2D lineair (rendering/viewport/hdr_2d), net als Unity.

const UNITY_UI := preload("res://scripts/ui/unity_ui.gd")


## Zilver rechtsboven ("Cash/Text (TMP)", in elk menuscherm): GoldCounter "<sprite name=silver> {0:N0}" [B],
## alagard 45,2 (dump) [M].
static func set_cash(cash: Control) -> void:
	var lab := UNITY_UI.label_in(cash)
	if lab:
		UNITY_UI.set_text(lab, "<sprite name=silver> " + n0(Progress.silver()), 0, 45.2)


## .NET "N0" (Engelse cultuur): duizendtallen met een komma, 1234 -> "1,234".
static func n0(v: int) -> String:
	var t := str(absi(v))
	var out := ""
	while t.length() > 3:
		out = "," + t.right(3) + out
		t = t.left(t.length() - 3)
	return ("-" if v < 0 else "") + t + out


## Snelste tijd zoals op het kaartscherm: "{0:D2}:{1:00}<size=75%>.{2}</size>" (minuten, seconden, tienden) [B]
## MapStatsInfoUi; bv. "01:08<size=75%>.3</size>".
static func time_text(t: float) -> String:
	var tenths := int(floorf(t * 10.0))
	return "%02d:%02d<size=75%%>.%d</size>" % [tenths / 600, (tenths / 10) % 60, tenths % 10]


## Tekst in een onderdeel van een sjabloon zetten, met TMP-autosize (enableAutoSizing: de grootste maat tussen min en
## max die in het vak past), zoals het origineel bij lange namen ("Tony McZoom") en beschrijvingen doet.
static func put_fit(made: Dictionary, tpl: Array, rel: String, txt: String) -> Control:
	var lab := UNITY_UI.label_in(made.get(rel))
	if lab == null:
		return null
	for n in tpl:
		if n.path == rel:
			var t: Dictionary = n.get("text", {})
			var size := float(t.get("size", 24))
			if bool(t.get("auto", false)):
				size = UNITY_UI.fit_size(t, txt, Vector2(float(n.w), float(n.h)))
				UNITY_UI.apply_text_style(lab, t, size)
			UNITY_UI.set_text(lab, txt, int(t.get("style", 0)), size)
			return lab
	return lab
