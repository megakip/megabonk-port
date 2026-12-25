extends Node3D
## PlayerEffects.OnFlexReady / OnMirrorReady (C/_global/PlayerEffects.c) [B]: flexFx / mirrorFx (Player/Orientation/Flex
## en Orientation/Mirror) SetActive(isReady). PassiveAbilityFlex.Tick zet A_FlexReady(true) zodra flexReadyAtTime voorbij
## is, UseFlex A_FlexReady(false); ItemMirror.Tick A_MirrorReady(true) na de wachttijd, ReflectDamage (false) [B].
## Het GameObject heeft een AudioSource met playOnAwake (MirrorRecharge 0,18, toonhoogte 0,8, 2D): bij elke keer aan klinkt
## die [B] data/prefab_audio.json; gemeten Megachad: MirrorRecharge 0,18 / 0,8 op stagetijd 0,02 [M] geluid_wapen.
## Orientation draait met de kijkrichting; Flex staat op (0,975; 0,213; 0), Mirror op (0,975; -0,168; 0) [B]
## data/_hierarchy/level2/Player (Unity-x gespiegeld naar Godot).

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const QUALITY := preload("res://scripts/core/quality.gd")
const PREFAB := "GameObject:Player@level2#3543"
const FX := "res://assets/mb/fx/level2/Player.json|"          # UnityFx zoekt op naam: Orientation/Flex komt voor PlayerSfxs/Flex
const OFFSET := {"Flex": Vector3(-0.975, 0.213001, 0.0), "Mirror": Vector3(-0.975, -0.167999, 0.0)}

var _on := {"Flex": false, "Mirror": false}
var _fx := {}
var _idle_n := 0


func _process(d: float) -> void:
	# LOW_END (U-beeld 24-10) [A]: zolang geen van beide effecten aan staat en een beeld lang duurt (>= 30 ms) alleen om het 3e
	# beeld kijken of Flex of Mirror klaar is (het effect begint hooguit 2 beelden later). Pc en korte beelden: elk beeld.
	if d > 0.03 and QUALITY.low_end() and not _on["Flex"] and not _on["Mirror"]:
		_idle_n += 1
		if _idle_n % 3 != 0:
			return
	var p := get_parent() as Node3D
	# PlayerInventory.PhysicsTick (Tick van passive en items) loopt pas als de speler speelt [B]; in de namaak kan de
	# passive al tikken voor de speler er is (Run.stage.player nog leeg): zonder dit klonk MirrorRecharge tijdens het laden
	var playing := p != null and bool(p.get("playing"))
	var flex := playing and _flex_ready()
	var mirror := playing and _mirror_ready()
	# meedraaien alleen als een effect aan staat of nu aan- of uitgaat: zonder effect hangt hier niets zichtbaars aan
	# (de klank is 2D), dus zelfde beeld zonder elk beeld een Basis te zetten
	if (flex or mirror or _on["Flex"] or _on["Mirror"]) and p and p.has_method("get_look_direction"):
		var f: Vector3 = p.get_look_direction()
		f.y = 0.0
		if f.length_squared() > 1e-6:
			f = f.normalized()
			global_basis = Basis(Vector3.UP.cross(f), Vector3.UP, f)
	_toggle("Flex", flex)
	_toggle("Mirror", mirror)


func _flex_ready() -> bool:
	var inv: Variant = Run.inventory if Run else null
	var pa: Variant = inv.passive if inv else null
	return pa != null and pa.has_method("can_flex") and bool(pa.can_flex())


func _mirror_ready() -> bool:
	var inv: Variant = Run.inventory if Run else null
	if inv == null or inv.item_inventory == null:
		return false
	var it: Variant = inv.item_inventory.items.get("Mirror")
	return it != null and it.has_method("is_ready") and bool(it.is_ready())


func _toggle(nm: String, on: bool) -> void:
	if on == _on[nm]:
		return
	_on[nm] = on
	var old: Variant = _fx.get(nm)
	if old is Node and is_instance_valid(old) and old.has_method("release"):
		old.release()
	_fx.erase(nm)
	if not on:
		return
	if UnityFx.has_fx(FX + nm):
		var inst := UnityFx.attach(FX + nm, self, {"force_play": true})
		if inst:
			inst.position = OFFSET[nm]
			_fx[nm] = inst
	PREFAB_AUDIO.play_source(PREFAB, self, "Orientation/" + nm, true)
