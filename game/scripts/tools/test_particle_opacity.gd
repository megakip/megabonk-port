extends SceneTree
## Effects > Particle Opacity zoals het origineel (ParticleOpacity.Refresh), 19-10-2026 (Switch-test 4, punt q).
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_particle_opacity.gd -- --no-save
## Regels [B] ParticleOpacity.c / data/_components/ParticleOpacity (lijsten als node-ids: assets/mb/fx/_opacity.json,
## scripts/mb_fx_export.py --opacity):
##  - elk script van een prefab telt, met zijn eigen lijsten en curve (Rocket/Rocket2: drie, PoisonGlovesFx: twee,
##    Player.json: HolyBookFx en PoisonFx);
##  - opacity <= 0: de systemen, sporen, lijnen en MeshRenderers uit de lijsten weg, en de systemen onder een genoemd
##    systeem (Stop met kinderen: BlackHole/SparkTrail, HomingOrb/OrbFireSfx); wat verder niet in een lijst staat blijft
##    (PoisonFlask: de fles); spawn() geeft een (lege) instantie, geen null; de klank blijft;
##  - 0 < opacity < 1: dezelfde omzetting en pool als 1,0 (geen eigen sleutel per waarde), alfa per instantie en per script
##    (invoer van de curve in stappen van 0,05); curves Linear, OutCubic ("OutCirc"), Custom; auto-opacity; live
##    bijwerken bij de 5 abonnee-prefabs;
##  - warm() en _take gebruiken dezelfde sleutel; Dice en Mines (prefab_visual) verbergen hun model bij 0;
##  - LOW_END-plafond (UnityFx.FX_ACTIVE_CAP_LOW): alleen niet-herhalende effecten, alleen instanties met deeltjes tellen;
##    Quality.overrides (debug-menu) wordt gevolgd; de schuif wordt pas onthouden als de keeper luistert.
## Exit code 0 = alles PASS.

var passed := 0
var failed := 0
var U: Script = null
var holder: Node3D = null
var settings: Node = null
var sounds := 0


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


func _set_op(v: float) -> void:
	settings.call("set_value", "particle_opacity", v)


## Aantal GPUParticles3D, sporen en meshes direct onder node-index ni van een instantie.
func _parts(inst: Node3D, ni: int) -> Dictionary:
	var out := {"ps": 0, "trail": 0, "mesh": 0}
	var nl: Array = inst.get("node_list")
	if ni >= nl.size():
		return out
	for c in (nl[ni] as Node).get_children():
		if c is GPUParticles3D:
			out["ps"] += 1
		elif c is MeshInstance3D:
			out["mesh"] += 1
		elif c.get_script() == load("res://scripts/fx/unity_trail.gd"):
			out["trail"] += 1
	return out


func _count(n: Dictionary, acc: Array) -> void:
	if n.has("ps"):
		acc[0] += 1
	if n.get("mesh") != null and n.has("mesh_renderer"):
		acc[1] += 1
	for c in n.get("children", []):
		_count(c, acc)


## De startkleur-alfa van de systemen van groep gi (een script) = default x de waarde van die groep (vaste kleur).
func _alpha_ok(inst: Node3D, gi: int) -> bool:
	var g: Dictionary = ((inst.get("op_def") as Dictionary)["groups"] as Array)[gi]
	var q: float = (inst.get("op_qs") as PackedFloat64Array)[gi]
	var n := 0
	for e in inst.get("units"):
		if not (g["ps"] as Dictionary).has(int(e["node"])):
			continue
		var base: ShaderMaterial = e["def"]["pmat"]
		var cm: Vector4 = base.get_shader_parameter("col_mode")
		if int(cm.x) > 1:
			continue
		var ix := int(cm.y) + (1 if int(cm.x) == 1 else 0)
		var dflt: Array = g["ps"][int(e["node"])]
		var d0: float = float(dflt[0]) if not dflt.is_empty() and float(dflt[0]) >= 0.0 else (base.get_shader_parameter("col_const") as PackedVector4Array)[ix].w
		var pm: ShaderMaterial = (e["nodes"][0] as GPUParticles3D).process_material
		if not is_equal_approx((pm.get_shader_parameter("col_const") as PackedVector4Array)[ix].w, d0 * q):
			return false
		n += 1
	return n > 0


func _visible_parts(inst: Node3D) -> int:
	var n := 0
	for e in inst.get("units"):
		for gp: GPUParticles3D in e["nodes"]:
			if gp.visible and gp.is_visible_in_tree():
				n += 1
	for pair in inst.get("trails"):
		if (pair[1] as Node3D).is_visible_in_tree():
			n += 1
	for pair in inst.get("meshes"):
		if (pair[1] as Node3D).is_visible_in_tree():
			n += 1
	return n


func _go() -> void:
	await process_frame
	U = load("res://scripts/fx/unity_fx.gd")
	settings = root.get_node("/root/Settings")
	var data: Node = root.get_node("/root/Data")
	holder = Node3D.new()
	holder.name = "OpacityTest"
	root.add_child(holder)
	current_scene = holder
	var sfx: Script = load("res://scripts/audio/sfx.gd")
	sfx.set("log_cb", func(_p: String, _v: float, _pi: float) -> void: sounds += 1)
	await process_frame
	var opd: Variant = data.call("json_copy", "res://assets/mb/fx/_opacity.json")
	check("_opacity.json: 72 scripts", opd is Dictionary and (opd as Dictionary).size() == 72,
		"(%d)" % ((opd as Dictionary).size() if opd is Dictionary else -1))

	# 1. de lijsten tegen het prefab: 5 verschillen [B] (tegencheck beeld-animatie, probleem 3)
	_set_op(1.0)
	var idx: Dictionary = data.call("json_copy", "res://assets/mb/fx/_index.json")
	var names: Array = []
	for f in data.call("list_dir", "res://data/_components/ParticleOpacity"):
		var nm := str(f).get_basename().get_slice(" @", 0)
		if idx.has(nm) and not names.has(nm):
			names.append(nm)
	check("prefabs met script in de effect-export", names.size() >= 55, "(%d)" % names.size())
	var diffs := {}
	for nm in names:
		var p: String = U.path_of(nm)
		var def: Dictionary = U.call("_def", p)
		var op: Dictionary = def.get("op", {})
		# systemen en meshes in het prefab (de JSON van de effect-export), tegen de lijst van het script
		var counts := [0, 0]
		_count(data.call("json_copy", p.get_slice("|", 0))["root"], counts)
		var n_ps: int = counts[0]
		var n_mesh: int = counts[1]
		var l_ps := (op.get("ps", {}) as Dictionary).size()
		var l_mesh := (op.get("mesh", {}) as Dictionary).size()
		if n_ps != l_ps or n_mesh != l_mesh:
			diffs[nm] = [n_ps, l_ps, n_mesh, l_mesh]
	print("TEST verschillen prefab/lijsten (ps, lijsten, mesh, lijsten): ", diffs)
	# Rocket en Rocket2 hebben drie scripts (wortel: het model; GlowParticles en SmokeParticles: hun eigen systeem, Custom)
	var rk_def: Dictionary = U.call("_def", U.path_of("RocketProjectile"))
	var rk2_def: Dictionary = U.call("_def", U.path_of("Rocket2"))
	var rk_groups: Array = (rk_def.get("op", {}) as Dictionary).get("groups", [])
	var rk_curves: Array = []
	for g in rk_groups:
		rk_curves.append(int(g["curve"]))
	check("Rocket en Rocket2: drie scripts, samen het model en de uitlaat", not diffs.has("RocketProjectile") and not diffs.has("Rocket2")
		and rk_groups.size() == 3 and ((rk2_def.get("op", {}) as Dictionary).get("groups", []) as Array).size() == 3
		and rk_curves == [1, 2, 2], "(curves %s)" % str(rk_curves))
	var pg_def: Dictionary = U.call("_def", U.path_of("PoisonGlovesFx"))
	check("PoisonGlovesFx: twee scripts (ook LightningGloveFx (1))", ((pg_def.get("op", {}) as Dictionary).get("groups", []) as Array).size() == 2)
	check("PoisonFlask: fles niet in de lijst", diffs.has("PoisonFlaskProjectile") and int(diffs["PoisonFlaskProjectile"][3]) == 0
		and int(diffs["PoisonFlaskProjectile"][2]) >= 1)
	check("BlackHole: een systeem minder in de lijst", diffs.has("BlackHoleProjectile")
		and int(diffs["BlackHoleProjectile"][0]) - int(diffs["BlackHoleProjectile"][1]) == 1)
	check("HomingOrb: een systeem minder in de lijst", diffs.has("HomingOrb") and int(diffs["HomingOrb"][0]) - int(diffs["HomingOrb"][1]) == 1)
	check("verder geen verschillen", diffs.size() <= 3, str(diffs.keys()))
	# Player.json: HolyBookFx en PoisonFx hebben elk een script; een deelboom zonder script krijgt geen "^0"
	var pl := "res://assets/mb/fx/level2/Player.json"
	var poison_def: Dictionary = U.call("_def", pl + "|PoisonFx")
	var poison_src: Array = []
	for info in U.call("_op_rel_of", pl + "|PoisonFx"):
		poison_src.append(str(info["src"]))
	check("Player.json|PoisonFx: zijn eigen script (niet dat van HolyBookFx)", poison_src == ["level2#15454"]
		and not ((poison_def.get("op", {}) as Dictionary).get("ps", {}) as Dictionary).is_empty(), str(poison_src))
	check("Player.json|LevelupEffect: geen script in die deelboom", (U.call("_op_rel_of", pl + "|LevelupEffect") as Array).is_empty())

	# 2. opacity 0: lijst-delen weg, de rest blijft, instantie bestaat, klank blijft
	var sounds_on := {}
	var pa: Script = load("res://scripts/audio/prefab_audio.gd")
	for nm in ["BananaProjectile", "AxeProjectile", "BowProjectile", "FireballExplosion"]:
		sounds = 0
		pa.set("_spam", {})                   # AudioSpamFilter: MyTime staat stil in deze test
		var i1: Node3D = U.spawn(U.path_of(nm), Transform3D(Basis(), Vector3(0, -50, 0)))
		await process_frame
		await process_frame
		sounds_on[nm] = sounds
		if i1:
			i1.call("release")
	_set_op(0.0)
	var bad_hidden: Array = []
	var bad_kept: Array = []
	var nulls := 0
	var e5a: Array = []                       # FX1 E5a (alleen LOW_END, fx_skip_empty): lege omzetting met plafond -> null + teken
	var e5a_bad: Array = []
	for nm in names:
		var p: String = U.path_of(nm)
		var def1: Dictionary = U.call("_def", p)
		var op1: Dictionary = def1.get("op", {})
		var ck1: String = U.call("_cap_key", p, {})
		var inst: Node3D = U.spawn(p, Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
		var empty1 := ck1 != "" and bool(U.call("_fx1", 4)) and bool(U.call("_def_empty", U.call("_op_key_m", p)))
		if empty1:
			if inst != null or int(U.call("_tok_count", ck1)) < 1:
				e5a_bad.append(nm)
			e5a.append(nm)
			if inst:
				inst.call("release")
			continue
		if inst == null:
			nulls += 1
			continue
		var subscribed := bool(op1.get("sub", false))
		# systemen onder een genoemd systeem (Stop met kinderen [B]) gaan ook weg
		var kids1 := {}
		for g in op1.get("groups", []):
			if not bool(g["sub"]):
				kids1.merge(g["kids"])
		for ni in def1["nodes"].size():
			var pr := _parts(inst, ni)
			var listed: bool = (op1.get("ps", {}) as Dictionary).has(ni) or (op1.get("trail", {}) as Dictionary).has(ni) \
				or (op1.get("line", {}) as Dictionary).has(ni) or (op1.get("mesh", {}) as Dictionary).has(ni)
			var nd: Dictionary = def1["nodes"][ni]
			var want := int(not (nd["units"] as Array).is_empty()) + int(nd.get("mesh") != null)
			if not subscribed and pr["ps"] > 0 and ((op1.get("ps", {}) as Dictionary).has(ni) or kids1.has(ni)):
				bad_hidden.append("%s/%s" % [nm, nd["name"]])
			if (op1.get("mesh", {}) as Dictionary).has(ni) and not subscribed and pr["mesh"] > 0:
				bad_hidden.append("%s/%s (model)" % [nm, nd["name"]])
			if not listed and not kids1.has(ni) and want > 0 and pr["ps"] + pr["mesh"] == 0:
				bad_kept.append("%s/%s" % [nm, nd["name"]])
		if subscribed:
			# abonnee-prefab: zelfde omzetting, de delen uit de lijst onzichtbaar en niet gewapend
			var vis := 0
			for e in inst.get("units"):
				if (op1.get("ps", {}) as Dictionary).has(int(e["node"])):
					for gp: GPUParticles3D in e["nodes"]:
						if gp.visible or bool(e["armed"]):
							vis += 1
			if vis > 0:
				bad_hidden.append(nm + " (abonnee)")
		inst.call("release")
	check("opacity 0: geen enkele instantie null", nulls == 0, "(%d)" % nulls)
	var low: bool = (load("res://scripts/core/quality.gd") as Script).call("low_end")
	check("FX1 E5a: een lege omzetting met plafond geeft null en een teken (alleen LOW_END)", e5a_bad.is_empty()
		and (e5a.size() > 0) == low, "(%d: %s)" % [e5a.size(), str(e5a)])
	check("opacity 0: systemen uit de lijst weg", bad_hidden.is_empty(), str(bad_hidden))
	check("opacity 0: delen buiten de lijsten blijven (fles PoisonFlask, ...)", bad_kept.is_empty(), str(bad_kept))
	# Rocket/Rocket2 (drie scripts), BlackHole (SparkTrail onder het genoemde systeem), HomingOrb (OrbFireSfx): alles weg;
	# PoisonFlask: de fles blijft (staat in geen lijst)
	for want in [["RocketProjectile", false], ["Rocket2", false], ["BlackHoleProjectile", false], ["HomingOrb", false],
			["PoisonFlaskProjectile", true]]:
		var rk: Node3D = U.attach(U.path_of(want[0]), holder, {"silent": true})
		await process_frame
		var shown := _visible_parts(rk) if rk else -1
		check("%s bij 0: %s" % [want[0], "fles blijft" if want[1] else "niets zichtbaar"], rk != null and (shown > 0) == bool(want[1]),
			"(%d zichtbaar, %s)" % [shown, str(rk.get("fx_path")) if rk else ""])
		if rk:
			rk.call("release")
	var pz: Node3D = U.attach("res://assets/mb/fx/level2/Player.json|PoisonFx", holder, {"silent": true})
	await process_frame
	check("Player.json|PoisonFx bij 0: niets zichtbaar", pz != null and _visible_parts(pz) == 0, "(%d)" % (_visible_parts(pz) if pz else -1))
	if pz:
		pz.call("release")
	var ban: Node3D = U.spawn(U.path_of("BananaProjectile"), Transform3D(Basis(), Vector3(0, -50, 0)))
	check("Banaan bij 0: geen model, geen spoor (lege instantie)", ban != null and _visible_parts(ban) == 0,
		"(%d zichtbaar)" % (_visible_parts(ban) if ban else -1))
	if ban:
		ban.call("release")
	for nm in ["BananaProjectile", "AxeProjectile", "BowProjectile", "FireballExplosion"]:
		sounds = 0
		pa.set("_spam", {})
		var i0: Node3D = U.spawn(U.path_of(nm), Transform3D(Basis(), Vector3(0, -50, 0)))
		await process_frame
		await process_frame
		check("klank blijft bij 0: " + nm, sounds == int(sounds_on[nm]), "(%d tegen %d)" % [sounds, int(sounds_on[nm])])
		if i0:
			i0.call("release")

	# 3. warm() en _take: dezelfde sleutel (geen nieuwe omzetting bij de eerste spawn na warm)
	var key_w: String = U.path_of("FireballProjectile")
	U.call("warm", [key_w])
	var defs: Dictionary = U.get("_defs")
	var n0 := defs.size()
	var iw: Node3D = U.spawn(key_w, Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
	check("warm en _take: zelfde sleutel bij 0", defs.size() == n0 and defs.has(key_w + "^0"), "(%d -> %d)" % [n0, defs.size()])
	if iw:
		iw.call("release")
	# geen eigen omzetting voor een prefab zonder script (eerst '^0.00' bij alle 91 effecten: stage-2-warmup 1 s)
	var plain: String = U.path_of("EnemySpawnFx")
	var ip: Node3D = U.spawn(plain, Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
	check("prefab zonder script: gewone sleutel bij 0", ip != null and str(ip.get("fx_path")) == plain, str(ip.get("fx_path") if ip else ""))
	if ip:
		ip.call("release")

	# 4. tussen 0 en 1: zelfde omzetting en pool als 1,0, alfa per instantie
	_set_op(0.5)
	var b5: Node3D = U.spawn(U.path_of("BananaProjectile"), Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
	check("0,5: zelfde sleutel als 1,0", b5 != null and str(b5.get("fx_path")) == U.path_of("BananaProjectile"))
	var tr_a := -1.0
	for pair in b5.get("trails"):
		tr_a = float(pair[1].get("op_alpha"))
	check("0,5: spoor van de banaan alfa x 0,5, model zichtbaar", is_equal_approx(tr_a, 0.5) and _visible_parts(b5) >= 2, "(%.3f)" % tr_a)
	b5.call("release")
	var fb: Node3D = U.spawn(U.path_of("FireballExplosion"), Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
	var op_fb: Dictionary = fb.get("op_def")
	var a_ok := 0
	var a_all := 0
	for e in fb.get("units"):
		if not (op_fb.get("ps", {}) as Dictionary).has(int(e["node"])):
			continue
		var pm: ShaderMaterial = (e["nodes"][0] as GPUParticles3D).process_material
		var base: ShaderMaterial = e["def"]["pmat"]
		var cm: Vector4 = base.get_shader_parameter("col_mode")
		if int(cm.x) > 1:
			continue
		a_all += 1
		var ix := int(cm.y) + (1 if int(cm.x) == 1 else 0)
		var dflt: Array = op_fb["ps"][int(e["node"])]
		var d0: float = float(dflt[0]) if not dflt.is_empty() and float(dflt[0]) >= 0.0 else (base.get_shader_parameter("col_const") as PackedVector4Array)[ix].w
		if is_equal_approx((pm.get_shader_parameter("col_const") as PackedVector4Array)[ix].w, d0 * 0.5):
			a_ok += 1
	check("0,5: startkleur-alfa = default x 0,5 (vaste kleur)", a_all > 0 and a_ok == a_all, "(%d van %d)" % [a_ok, a_all])
	fb.call("release")
	# curves
	var sc_info: Dictionary = (U.call("_op_scripts", U.path_of("ScytheAttackProjectile").get_slice("|", 0)) as Array)[0]
	var sc_v: float = U.opacity_value(sc_info)
	check("Custom-curve (zeis) bij 0,5 = 0,129", absf(sc_v - 0.1287) < 0.003, "(%.4f)" % sc_v)
	var rk_scripts: Array = U.call("_op_scripts", U.path_of("RocketProjectile"))
	var rk_v: float = U.opacity_value(rk_scripts[0])
	check("OutCubic (raket, wortel) bij 0,5 = 0,875", absf(rk_v - 0.875) < 0.001, "(%.4f)" % rk_v)
	# de uitlaat van de raket bij 0,5: elk systeem zijn eigen Custom-curve (GlowParticles ~0,03, SmokeParticles ~0,11) [B]
	var r5: Node3D = U.attach(U.path_of("RocketProjectile"), holder, {"silent": true})
	var r5_qs: PackedFloat64Array = r5.get("op_qs")
	var glow_v: float = U.opacity_value(rk_scripts[1])
	var smoke_v: float = U.opacity_value(rk_scripts[2])
	check("raket bij 0,5: GlowParticles en SmokeParticles met hun eigen curve", r5_qs.size() == 3 and is_equal_approx(r5_qs[1], glow_v)
		and is_equal_approx(r5_qs[2], smoke_v) and glow_v < 0.05 and smoke_v > glow_v and _alpha_ok(r5, 1),
		"(%s; glow %.4f, smoke %.4f)" % [str(r5_qs), glow_v, smoke_v])
	r5.call("release")
	_set_op(1.0)
	var ban_info: Dictionary = (U.call("_op_scripts", U.path_of("BananaProjectile")) as Array)[0]
	var au_v: float = U.opacity_value(ban_info, 8.0)
	check("auto-opacity banaan bij grootte 8 = 0,268", absf(au_v - 0.268) < 0.001, "(%.4f)" % au_v)
	check("auto-opacity onder autoMinSize = 1", is_equal_approx(U.opacity_value(ban_info, 5.0), 1.0))
	settings.call("set_value", "particle_auto_opacity", 0)
	check("Particles Auto Opacity uit: 1", is_equal_approx(U.opacity_value(ban_info, 8.0), 1.0))
	settings.call("set_value", "particle_auto_opacity", 1)

	# 5. live bijwerken: AuraAttack (subscribeToOpacityChange) gaat uit en weer aan
	var host := Node3D.new()
	holder.add_child(host)
	host.global_position = Vector3(0, -50, 0)
	var aura: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	var aura_parked := int(aura.get("parked"))      # FX1 E1 (LOW_END): een lus zonder werk staat geparkeerd (1)
	var on_before := _visible_parts(aura)
	_set_op(0.0)
	await process_frame
	var on_hidden := _visible_parts(aura)
	_set_op(1.0)
	await process_frame
	var armed := 0
	for e in aura.get("units"):
		if bool(e["armed"]):
			armed += 1
	check("aura live: uit bij 0 en weer aan bij 1", on_before > 0 and on_hidden < on_before and _visible_parts(aura) == on_before and armed > 0,
		"(%d -> %d -> %d, gewapend %d, geparkeerd %d)" % [on_before, on_hidden, _visible_parts(aura), armed, aura_parked])
	var low5: bool = (load("res://scripts/core/quality.gd") as Script).call("low_end")
	check("FX1 E1: de aura (lus zonder werk) is op LOW_END geparkeerd, op de pc niet", (aura_parked == 1) == low5, "(%d)" % aura_parked)
	aura.call("release")

	# 6. Dice/Mines: prefab_visual verbergt het model bij 0
	_set_op(0.0)
	# het prefab zoals Behaviours.instance het maakt (DiceProjectile.tscn, metadata mb met ParticleOpacity); buiten de boom
	var ps: PackedScene = load("res://assets/mb/prefabs/sharedassets1.assets/DiceProjectile.tscn")
	var dice: Node3D = ps.instantiate()
	var dice_hidden := int(U.hide_opacity_meshes(dice, dice.find_children("*", "MeshInstance3D", true, false)))
	dice.free()
	check("Dice bij 0: model verborgen", dice_hidden == 1, "(%d)" % dice_hidden)
	_set_op(1.0)

	# 8. LOW_END-plafond (FX_ACTIVE_CAP_LOW, hier met de hand op 8): alleen niet-herhalende effecten, en alleen de
	# instanties met deeltjes tellen mee
	U.set("_fx_cap", 8)
	var ex: String = U.path_of("FireballExplosion")
	var many: Array = []
	var on1 := 0
	for i in 12:
		var ie: Node3D = U.spawn(ex, Transform3D(Basis(), Vector3(i * 5.0, -50, 0)), null, {"silent": true, "timeout": 5.0})
		many.append(ie)
		if ie and not bool(ie.get("particles_off")):
			on1 += 1
	check("plafond 8: 8 van 12 ontploffingen met deeltjes", on1 == 8, "(%d)" % on1)
	var freed := 0
	for ie in many:
		if freed < 3 and ie and not bool(ie.get("particles_off")):
			ie.call("release")
			freed += 1
	var on2 := 0
	for i in 4:
		var ie2: Node3D = U.spawn(ex, Transform3D(Basis(), Vector3(i * 5.0, -50, 9)), null, {"silent": true, "timeout": 5.0})
		many.append(ie2)
		if ie2 and not bool(ie2.get("particles_off")):
			on2 += 1
	check("plafond: 3 met deeltjes weg -> 3 van 4 nieuwe weer met deeltjes (de lege tellen niet)", on2 == 3, "(%d)" % on2)
	var heal: String = (load("res://scripts/progression/interactables/charge_shrine.gd") as Script).get_script_constant_map().get("HEAL_FX", "")
	var hz_off := 0
	var hz_n := 0
	for i in 10:
		var hz: Node3D = U.spawn(heal, Transform3D(Basis(), Vector3(i * 30.0, -50, 0)), null, {"silent": true})
		if hz == null:
			continue
		hz_n += 1
		many.append(hz)
		if bool(hz.get("particles_off")) or not bool(hz.get("looping")):
			hz_off += 1
	check("plafond: een lus (HealZone van de Beacon-shrine) altijd met deeltjes", hz_n == 10 and hz_off == 0, "(%d van %d zonder)" % [hz_off, hz_n])
	for ie in many:
		if ie and is_instance_valid(ie) and bool(ie.get("active")):
			ie.call("release")
	U.set("_fx_cap", -2)
	# een stand uit het debug-menu (Quality.overrides, eigen toevoeging) wordt meteen gevolgd, zonder: de vaste waarde
	var Q: Script = load("res://scripts/core/quality.gd")
	var ov0: Dictionary = Q.get("overrides")
	var cap_plain: int = U.call("_fx_active_cap")
	Q.set("overrides", {"fx_active_cap": 3})
	var cap_ov: int = U.call("_fx_active_cap")
	Q.set("overrides", {})
	var cap_back: int = U.call("_fx_active_cap")
	Q.set("overrides", ov0)
	check("plafond volgt Quality.overrides (debug-menu) en daarna weer de vaste waarde", cap_ov == 3 and cap_back == cap_plain,
		"(%d, %d, %d)" % [cap_plain, cap_ov, cap_back])

	# 9. de schuif wordt alleen onthouden als de keeper luistert (warm() in het menu, vóór de eerste spawn: niet onthouden,
	# anders bouwt de warmup na een andere stand in het hoofdmenu de verkeerde omzetting)
	var kp: Variant = U.get("_keeper")
	U.set("_keeper", null)
	U.set("_op_slider", -1.0)
	U.set("_op_auto_on", -1)
	var v_free: float = U.particle_opacity()
	U.opacity_value((U.call("_op_scripts", U.path_of("BananaProjectile").get_slice("|", 0)) as Array)[0], 8.0)
	var not_kept: bool = float(U.get("_op_slider")) < 0.0 and int(U.get("_op_auto_on")) < 0
	U.set("_keeper", kp)
	var v_kept: float = U.particle_opacity()
	check("schuif zonder keeper niet onthouden, met keeper wel", not_kept and is_equal_approx(v_free, 1.0)
		and is_equal_approx(float(U.get("_op_slider")), v_kept), "(%s, %.2f)" % [not_kept, float(U.get("_op_slider"))])

	# 7. UnityTrail (19-10): de vaste buffer heeft dezelfde bytes als add_surface_from_arrays met de oude arrays
	var cam := Camera3D.new()
	holder.add_child(cam)
	cam.global_position = Vector3(0, 10, 10)
	cam.current = true
	var mover := Node3D.new()
	holder.add_child(mover)
	var tr: Node3D = load("res://scripts/fx/unity_trail.gd").new()
	var bj: Dictionary = data.call("json_copy", U.path_of("BananaProjectile"))
	var tparams: Dictionary = {}
	for c in bj["root"]["children"]:
		for c2 in c.get("children", []):
			if c2.has("trail"):
				tparams = c2["trail"]
	tr.call("setup_trail", tparams, StandardMaterial3D.new())
	tr.set("debug_ref", true)
	mover.add_child(tr)
	var same_v := true
	var same_a := true
	var frames := 0
	var max_used := 0
	for f in 40:
		mover.global_position = Vector3(sin(f * 0.3) * 4.0, 1.0 + 0.05 * f, f * 0.4 - (12.0 if f > 25 else 0.0))
		await process_frame
		var verts: PackedVector3Array = tr.get("_verts")
		if verts.size() < 3:
			continue
		frames += 1
		max_used = maxi(max_used, verts.size())
		var am2 := ArrayMesh.new()
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_COLOR] = tr.get("dbg_cols")
		arr[Mesh.ARRAY_TEX_UV] = tr.get("dbg_uvs")
		am2.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLE_STRIP, arr)
		var sd: Dictionary = RenderingServer.mesh_get_surface(am2.get_rid(), 0)
		if sd.get("vertex_data") != verts.to_byte_array():
			same_v = false
		if sd.get("attribute_data") != tr.get("_ab"):
			same_a = false
	check("UnityTrail: vaste buffer, hoekpunten = add_surface_from_arrays", frames > 20 and same_v, "(%d beelden, tot %d hoekpunten)" % [frames, max_used])
	check("UnityTrail: kleur en UV = add_surface_from_arrays (RGBA8 + 2 floats)", frames > 20 and same_a)
	check("UnityTrail: één surface, niet elk beeld nieuw", (tr.get("am") as ArrayMesh).get_surface_count() == 1 and not bool(tr.get("_fallback")))
	mover.queue_free()
	cam.queue_free()

	print("TEST particle opacity: %d PASS, %d FAIL" % [passed, failed])
	# de lambda in de statische log_cb van sfx.gd los: anders roept het afsluiten een vrijgegeven test aan (segfault)
	(load("res://scripts/audio/sfx.gd") as Script).set("log_cb", Callable())
	quit(0 if failed == 0 else 1)
