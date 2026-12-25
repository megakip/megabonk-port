extends SceneTree
## Effect-pools met een plafond zoals PoolManager (UnityFx.POOL_MAX, HIT_POOL_MAX, DONE_POOL_MAX), 18-10-2026.
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://scripts/tools/test_fx_pools.gd -- --no-save
## Regels [B] PoolManager.c / EffectManager.c: hoogstens max tegelijk actief; is de pool vol, dan geeft spawn() null en
## speelt er niets (geen node, geen klank); niet de oudste overnemen; attach() heeft geen plafond. Een instantie telt maar
## bij één bron (hergebruikt uit de gedeelde pool van het prefab: eerst uit de lijst van de vorige bron).
## Exit code 0 = alles PASS. "--no-save": Progress/Settings schrijven niets.

const HIT := "GameObject:GeneralProjectileHit@sharedassets1.assets#3790"
const CRIT := "GameObject:CritEffect@sharedassets2.assets#557"
const SPAWN_FX := "GameObject:EnemySpawnFx@sharedassets2.assets#616"
const BLOODMARK := "GameObject:BloodmarkFx@sharedassets2.assets#734"
const PICKUP := "PickupEffect"
const CACTUS := "CactusProjectile"

var passed := 0
var failed := 0
var U: Script = null
var holder: Node3D = null


func check(name: String, ok: bool, info := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, info])
	if ok:
		passed += 1
	else:
		failed += 1


func _initialize() -> void:
	process_frame.connect(_go, CONNECT_ONE_SHOT)


## n keer spawn(); geeft [instanties, aantal null].
func _spawn_n(key: String, n: int, opts: Dictionary) -> Array:
	var got: Array = []
	var nulls := 0
	for i in n:
		var o := opts.duplicate()
		o["silent"] = true
		var inst: Node3D = U.spawn(key, Transform3D(Basis(), Vector3(float(i), -50.0, 0.0)), null, o)
		if inst == null:
			nulls += 1
		else:
			got.append(inst)
	return [got, nulls]


func _distinct(arr: Array) -> int:
	var d := {}
	for a in arr:
		d[a] = true
	return d.size()


func _live(ck: String) -> int:
	return ((U.get("_capped") as Dictionary).get(ck, []) as Array).size()


func _release_all(arr: Array) -> void:
	for a in arr:
		if is_instance_valid(a):
			a.release()


## Quality.overrides zetten en UnityFx de standen opnieuw laten lezen (FX1-vlaggen, tik-plafond, LOW_END-plafond).
func _ov(d: Dictionary) -> void:
	Q.set("overrides", d)
	U.set("_fx1_flags", -1)
	U.set("_hit_cap", -2)
	U.set("_fx_cap", -2)


var Q: Script = null


func _go() -> void:
	await process_frame
	U = load("res://scripts/fx/unity_fx.gd")
	Q = load("res://scripts/core/quality.gd")
	holder = Node3D.new()
	holder.name = "FxPoolTest"
	root.add_child(holder)
	current_scene = holder                 # UnityFx.root(): zonder stage de huidige scène (zoals in een run de stage)
	await process_frame
	check("effecten bestaan", U.has_fx(CRIT) and U.has_fx(HIT) and U.has_fx(SPAWN_FX) and U.has_fx(BLOODMARK))
	# 0. met --low-end: de plafonds van PoolManager hieronder zonder de LOW_END-keuzes die er een null bij geven (het tik-plafond
	#    hit_fx_per_tick en de tekens van FX1 E2/E5a); die toetst deel 9. Het parkeren (FX1 E1) blijft aan.
	if bool(Q.call("low_end")):
		_ov({"hit_fx_per_tick": 0, "fx_tokens": false, "fx_skip_empty": false})

	# 1. CritEffect: 25 keer -> 20 instanties, 5 keer null, en bij null geen nieuwe node
	var kids0 := holder.get_child_count()
	var r: Array = _spawn_n(CRIT, 25, {})
	var crit: Array = r[0]
	check("CritEffect 25x: 20 instanties", crit.size() == 20 and _distinct(crit) == 20, "(%d, verschillend %d)" % [crit.size(), _distinct(crit)])
	check("CritEffect 25x: 5x null", int(r[1]) == 5, "(%d)" % int(r[1]))
	check("CritEffect: bij null geen extra node", holder.get_child_count() - kids0 == 20, "(%d nieuw)" % (holder.get_child_count() - kids0))
	check("CritEffect: telling 20", _live("pool|CritEffect") == 20, "(%d)" % _live("pool|CritEffect"))
	check("pool_full(CritEffect) = waar", bool(U.pool_full(CRIT)))
	var mid: Node3D = crit[3]
	check("actief: process_mode INHERIT", mid.process_mode == Node.PROCESS_MODE_INHERIT)

	# 2. na vrijgeven weer ruimte (precies zoveel als vrijgegeven)
	for k in 5:
		crit[k].release()
	check("vrijgegeven in de pool: process_mode DISABLED", crit[0].process_mode == Node.PROCESS_MODE_DISABLED and not crit[0].visible)
	r = _spawn_n(CRIT, 6, {})
	check("na 5 vrijgeven: 5 erbij, 1x null", (r[0] as Array).size() == 5 and int(r[1]) == 1, "(%d, null %d)" % [(r[0] as Array).size(), int(r[1])])
	check("hergebruikt uit de pool: process_mode INHERIT", (r[0] as Array).size() > 0 and (r[0][0] as Node).process_mode == Node.PROCESS_MODE_INHERIT)
	crit = crit.slice(5) + r[0]
	_release_all(crit)
	check("CritEffect: alles vrij -> telling 0", _live("pool|CritEffect") == 0, "(%d)" % _live("pool|CritEffect"))

	# 3. treffers van twee bronnen: elk tot 20, los van elkaar; niet de oudste overnemen
	var ra: Array = _spawn_n(HIT, 25, {"hit_source": "Bow"})
	var rb: Array = _spawn_n(HIT, 25, {"hit_source": "FireStaff"})
	check("treffer bron Bow: 20 + 5x null", (ra[0] as Array).size() == 20 and int(ra[1]) == 5, "(%d, null %d)" % [(ra[0] as Array).size(), int(ra[1])])
	check("treffer bron FireStaff: 20 + 5x null", (rb[0] as Array).size() == 20 and int(rb[1]) == 5, "(%d, null %d)" % [(rb[0] as Array).size(), int(rb[1])])
	var all_hits: Array = (ra[0] as Array) + (rb[0] as Array)
	var still_active := 0
	for a in all_hits:
		if bool(a.get("active")):
			still_active += 1
	check("twee bronnen: 40 tegelijk actief (niets overgenomen)", _distinct(all_hits) == 40 and still_active == 40, "(%d, actief %d)" % [_distinct(all_hits), still_active])
	var rn: Array = _spawn_n(HIT, 3, {})
	check("treffer zonder bron: geen plafond", (rn[0] as Array).size() == 3)
	_release_all(rn[0])

	# 4. geen dubbele telling: Bow geeft alles terug (FireStaff blijft actief); een nieuwe bron pakt Bow's instanties uit
	#    de pool; daarna moet Bow weer 20 kunnen (de hergebruikte instanties tellen alleen bij de nieuwe bron)
	_release_all(ra[0])
	var rc: Array = _spawn_n(HIT, 20, {"hit_source": "Sword"})
	var reused := 0
	for a in rc[0]:
		if (ra[0] as Array).has(a):
			reused += 1
	check("nieuwe bron Sword: 20, Bow's instanties hergebruikt", (rc[0] as Array).size() == 20 and reused == 20, "(%d, hergebruikt %d)" % [(rc[0] as Array).size(), reused])
	var rd: Array = _spawn_n(HIT, 20, {"hit_source": "Bow"})
	check("Bow daarna weer 20 (geen dubbele telling)", (rd[0] as Array).size() == 20 and int(rd[1]) == 0, "(%d, null %d)" % [(rd[0] as Array).size(), int(rd[1])])
	_release_all(rb[0])
	check("telling Bow 20, Sword 20, FireStaff 0", _live("hit|Bow") == 20 and _live("hit|Sword") == 20 and _live("hit|FireStaff") == 0,
			"(%d, %d, %d)" % [_live("hit|Bow"), _live("hit|Sword"), _live("hit|FireStaff")])
	var both := 0
	var lb: Array = (U.get("_capped") as Dictionary).get("hit|Bow", [])
	for a in (U.get("_capped") as Dictionary).get("hit|Sword", []):
		if lb.has(a):
			both += 1
	check("geen instantie in twee lijsten", both == 0, "(%d)" % both)
	_release_all(rc[0])
	_release_all(rd[0])

	# 5. eind-effecten: 10 per wapen (gaat voor de pool van het prefab)
	var re: Array = _spawn_n(HIT, 12, {"done_source": "Bow", "timeout": 0.5})
	check("eind-effect per wapen: 10 + 2x null", (re[0] as Array).size() == 10 and int(re[1]) == 2, "(%d, null %d)" % [(re[0] as Array).size(), int(re[1])])
	_release_all(re[0])

	# 6. BloodmarkFx: 10 (maxBonkPrefabs, b__107_35)
	var rbm: Array = _spawn_n(BLOODMARK, 12, {})
	check("BloodmarkFx 12x: 10 + 2x null", (rbm[0] as Array).size() == 10 and int(rbm[1]) == 2, "(%d, null %d)" % [(rbm[0] as Array).size(), int(rbm[1])])
	_release_all(rbm[0])
	# 6a. CactusProjectile: 10 (cactusPool, maxBonkPrefabs 10; ItemCactus.c:554: null -> geen beeld). Het plafond telt per
	#     prefab, dus over alle burst-aantallen samen (ItemCactus geeft elke keer een ander aantal: clamp(n, 3, 40)).
	check("CactusProjectile bestaat", U.has_fx(CACTUS))
	var rcc: Array = _spawn_n(CACTUS, 12, {"burst": 5})
	check("CactusProjectile 12x: 10 + 2x null", (rcc[0] as Array).size() == 10 and _distinct(rcc[0]) == 10 and int(rcc[1]) == 2,
			"(%d, null %d)" % [(rcc[0] as Array).size(), int(rcc[1])])
	check("CactusProjectile: telling 10, pool_full = waar", _live("pool|CactusProjectile") == 10 and bool(U.pool_full(CACTUS, {"burst": 5})),
			"(%d)" % _live("pool|CactusProjectile"))
	var rcd: Array = _spawn_n(CACTUS, 1, {"burst": 9})
	check("CactusProjectile: een ander burst-aantal deelt het plafond (null)", (rcd[0] as Array).is_empty() and int(rcd[1]) == 1)
	_release_all(rcc[0])
	var rce: Array = _spawn_n(CACTUS, 10, {"burst": 9})
	check("CactusProjectile: alles vrij -> weer 10 (ander aantal)", (rce[0] as Array).size() == 10 and int(rce[1]) == 0,
			"(%d, null %d)" % [(rce[0] as Array).size(), int(rce[1])])
	_release_all(rce[0])
	# 6a2. EnemySpawnFx: 20 (enemySpawnFxPool, b__107_4: CountAll > 0x13 -> null; Enemy.c:862 en 1163: null -> niets, ook
	#      geen klank). Sinds 19-10: de vijanden hebben eigen toeval, dus het plafond verandert de vijanden niet meer.
	var rs: Array = _spawn_n(SPAWN_FX, 25, {"timeout": 2.0})
	check("EnemySpawnFx 25x: 20 + 5x null", (rs[0] as Array).size() == 20 and int(rs[1]) == 5, "(%d, null %d)" % [(rs[0] as Array).size(), int(rs[1])])
	check("pool_full(EnemySpawnFx) = waar", bool(U.pool_full(SPAWN_FX)))
	_release_all(rs[0])
	check("EnemySpawnFx: alles vrij -> pool_full onwaar", not bool(U.pool_full(SPAWN_FX)))

	# 6c. eigen toeval van de deeltjes (19-10, UnityFx.rng): een effect uit de pool spelen (restart van alle nodes, met
	#     startvertraging) trekt niets uit het gedeelde toeval van Godot. Alleen GPUParticles3D.new() trekt (constructor).
	var warm: Array = _spawn_n(CRIT, 3, {})
	_release_all(warm[0])                  # 3 vrij in de pool: de spawn hieronder maakt geen nieuwe node
	seed(4242)
	var ref := randi()
	seed(4242)
	var again: Array = _spawn_n(CRIT, 3, {})
	check("spawn uit de pool trekt niets uit het gedeelde toeval", randi() == ref)
	var nfix := 0
	var nall := 0
	var seeds := {}
	for a in again[0]:
		for gp in (a as Node).find_children("*", "GPUParticles3D", true, false):
			nall += 1
			if (gp as GPUParticles3D).use_fixed_seed:
				nfix += 1
			seeds[(gp as GPUParticles3D).seed] = true
	check("deeltjes van een effect: use_fixed_seed, elk een eigen zaad", nall > 0 and nfix == nall and seeds.size() == nall,
			"(%d van %d vast, %d zaden)" % [nfix, nall, seeds.size()])
	_release_all(again[0])

	# 6b. PickupEffect: 5 (pickupeffectPool maxSize 5, b__107_6: 4 < CountAll -> null; EffectManager.PickupEffect: null -> niets)
	check("PickupEffect bestaat", U.has_fx(PICKUP))
	var rpk: Array = _spawn_n(PICKUP, 8, {"timeout": 0.3})
	check("PickupEffect 8x: 5 + 3x null", (rpk[0] as Array).size() == 5 and int(rpk[1]) == 3, "(%d, null %d)" % [(rpk[0] as Array).size(), int(rpk[1])])
	check("pool_full(PickupEffect) = waar", bool(U.pool_full(PICKUP)))
	_release_all(rpk[0])
	var rpk2: Array = _spawn_n(PICKUP, 5, {"timeout": 0.3})
	check("PickupEffect: alles vrij -> weer 5", (rpk2[0] as Array).size() == 5)
	_release_all(rpk2[0])
	# de aanroeper (PFX.pickup_effect, ook zonder speler of met een volle pool) geeft niets terug en breekt niet
	var pl := Node3D.new()
	holder.add_child(pl)
	var pfx: Script = load("res://scripts/progression/powerup_fx.gd")      # pas hier laden: het gebruikt de autoloads
	for i in 8:
		pfx.call("pickup_effect", pl)          # geeft niets terug (void): een null van een volle pool wordt niet gebruikt
	pfx.call("pickup_effect", null)
	check("pickup_effect 8x: 5 actief, de rest niets (geen fout)", _live("pool|PickupEffect") == 5, "(%d)" % _live("pool|PickupEffect"))
	_release_all(U.get("_capped").get("pool|PickupEffect", []).duplicate())

	# 7. attach() heeft geen plafond
	var att: Array = []
	for i in 25:
		var n := Node3D.new()
		holder.add_child(n)
		var inst: Node3D = U.attach(CRIT, n, {"silent": true})
		if inst:
			att.append(inst)
	check("attach CritEffect 25x: 25 (geen plafond)", att.size() == 25, "(%d)" % att.size())
	check("attach telt niet mee", _live("pool|CritEffect") == 0, "(%d)" % _live("pool|CritEffect"))
	_release_all(att)

	# 8. time-out geeft de plek vrij (CritEffect 0,5 s, zoals critEffectPool)
	var rt: Array = _spawn_n(CRIT, 20, {})
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000:
		await process_frame
		var act := 0
		for a in rt[0]:
			if bool(a.get("active")):
				act += 1
		if act == 0:
			break
	var waited := (Time.get_ticks_msec() - t0) / 1000.0
	r = _spawn_n(CRIT, 20, {})
	check("na de time-out (%.2f s) weer 20 CritEffect" % waited, (r[0] as Array).size() == 20 and waited < 1.5, "(%d)" % (r[0] as Array).size())
	_release_all(r[0])

	await _fx1_part()
	Q.set("overrides", {})

	holder.queue_free()
	await process_frame
	print("FX POOL TEST: %d passed, %d failed" % [passed, failed])
	print("PASS" if failed == 0 else "FAIL")
	quit(1 if failed > 0 else 0)


## 9. FX1 (25-10, Switch-test 7): op LOW_END standaard aan; hier met Quality.overrides, dus ook op de pc getoetst.
func _wait_until(cond: Callable, secs: float) -> float:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0) and not bool(cond.call()):
		await process_frame
	return (Time.get_ticks_msec() - t0) / 1000.0


func _fx1_part() -> void:
	var all_on := {"fx_tokens": true, "fx_park": true, "fx_skip_empty": true, "fx_prewarm": true, "fx_active_cap": 8,
		"hit_fx_per_tick": 0}
	_ov(all_on)
	await process_frame
	# 9a. E2: boven het LOW_END-plafond (8 met deeltjes) geen instantie, wel een teken dat meetelt voor de 20 per bron
	var tk: Array = _spawn_n(HIT, 25, {"hit_source": "Bow", "timeout": 0.3})
	var ntk: int = U.call("_tok_count", "hit|Bow")
	check("FX1 E2: treffer 25x: 8 instanties, 12 tekens, 5x null", (tk[0] as Array).size() == 8 and int(tk[1]) == 17 and ntk == 12
		and _live("hit|Bow") == 8, "(%d, null %d, tekens %d)" % [(tk[0] as Array).size(), int(tk[1]), ntk])
	var on_all := true
	for a in tk[0]:
		if bool(a.get("particles_off")):
			on_all = false
	check("FX1 E2: de 8 instanties hebben deeltjes", on_all)
	check("FX1 E2: pool_full telt de tekens mee", bool(U.pool_full(HIT, {"hit_source": "Bow"})))
	# 9b. de tekens verlopen met de time-out (keeper-klok), zoals de instanties
	var waited: float = await _wait_until(func() -> bool: return int(U.call("_tok_count", "hit|Bow")) == 0 and _live("hit|Bow") == 0, 2.0)
	var tk2: Array = _spawn_n(HIT, 20, {"hit_source": "Bow", "timeout": 0.3})
	check("FX1 E2: na de time-out (%.2f s) weer 8 instanties en 12 tekens" % waited, waited < 1.0 and (tk2[0] as Array).size() == 8
		and int(tk2[1]) == 12 and int(U.call("_tok_count", "hit|Bow")) == 12, "(%d, null %d)" % [(tk2[0] as Array).size(), int(tk2[1])])
	_release_all(tk2[0])
	# 9c. E2: de klank van een teken speelt op de plek (CritEffect: RandomSfx met AudioSpamFilter)
	var sfx: Script = load("res://scripts/audio/sfx.gd")
	var pa: Script = load("res://scripts/audio/prefab_audio.gd")
	sfx.call("ensure", self)               # de klank-node (een run start hem; hier niet vanzelf)
	await process_frame
	await process_frame
	var snd := [0]
	sfx.set("log_cb", func(_p: String, _v: float, _pi: float) -> void: snd[0] += 1)
	pa.set("_spam", {})
	var c1: Node3D = U.spawn(CRIT, Transform3D(Basis(), Vector3(0, -50, 0)), null, {})
	await process_frame
	await process_frame
	var s_inst: int = snd[0]
	var cf: Array = _spawn_n(CRIT, 7, {})
	snd[0] = 0
	pa.set("_spam", {})
	var c9: Node3D = U.spawn(CRIT, Transform3D(Basis(), Vector3(9, -50, 0)), null, {})
	await process_frame
	await process_frame
	check("FX1 E2: CritEffect boven het plafond: een teken met dezelfde klank als een instantie", c1 != null and c9 == null
		and s_inst > 0 and snd[0] == s_inst and int(U.call("_tok_count", "pool|CritEffect")) == 1, "(klank %d tegen %d)" % [snd[0], s_inst])
	sfx.set("log_cb", Callable())
	if c1:
		c1.release()
	_release_all(cf[0])
	# 9d. E5a: bij Particle Opacity 0 een lege omzetting met plafond: geen instantie, wel een teken
	var st: Node = root.get_node_or_null("/root/Settings")
	var empty_key := ""
	for nm in U.get("POOL_MAX"):
		var p: String = U.path_of(nm)
		if p == "":
			continue
		if st:
			st.call("set_value", "particle_opacity", 0.0)
		var pk: String = U.call("_op_key_m", p)
		if pk != p and bool(U.call("_def_empty", pk)):
			empty_key = nm
			break
	if empty_key != "":
		var ie: Node3D = U.spawn(empty_key, Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
		check("FX1 E5a: lege omzetting bij 0 (%s): null en een teken" % empty_key, ie == null
			and int(U.call("_tok_count", "pool|" + empty_key)) == 1)
	else:
		check("FX1 E5a: een lege omzetting met plafond gevonden", false)
	if st:
		st.call("set_value", "particle_opacity", 1.0)
	# 9e. E1: een lus zonder werk (aura aan een node) gaat uit de lus van de keeper; stop() wekt hem, daarna gaat hij weg
	var host := Node3D.new()
	holder.add_child(host)
	var lp: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	check("FX1 E1: aura geparkeerd (uit de lus, actief)", lp != null and int(lp.get("parked")) == 1 and not bool(lp.get("in_live"))
		and bool(lp.get("active")), "(geparkeerd %d)" % (int(lp.get("parked")) if lp else -1))
	check("FX1 E1: live_count telt geparkeerde mee", int(U.live_count()) >= 1)
	lp.call("stop")
	check("FX1 E1: stop() wekt (terug in de lus)", int(lp.get("parked")) == 0 and bool(lp.get("in_live")))
	var ml: float = float(lp.get("max_life")) + 0.05
	var wl: float = await _wait_until(func() -> bool: return not bool(lp.get("active")), ml + 1.0)
	check("FX1 E1: na stop() weg na het langste leven (%.2f s, verwacht %.2f)" % [wl, ml], not bool(lp.get("active"))
		and absf(wl - ml) < 0.2)
	# onder een ouder met PROCESS_MODE_ALWAYS (kist-, level-up-venster): niet parkeren (die stapt ook in een pauze)
	var host_a := Node3D.new()
	host_a.process_mode = Node.PROCESS_MODE_ALWAYS
	holder.add_child(host_a)
	var la: Node3D = U.attach(U.path_of("AuraAttack"), host_a, {"silent": true})
	await process_frame
	await process_frame
	check("FX1 E1: onder PROCESS_MODE_ALWAYS niet geparkeerd", la != null and int(la.get("parked")) == 0 and bool(la.get("in_live")))
	la.release()
	# met een einde (CritEffect, time-out 0,5 s): in een emmer en daar vrijgegeven
	var ct: Node3D = U.spawn(CRIT, Transform3D(Basis(), Vector3(0, -50, 0)), null, {"silent": true})
	var wp: float = await _wait_until(func() -> bool: return int(ct.get("parked")) == 2 or not bool(ct.get("active")), 1.0)
	var was2 := int(ct.get("parked")) == 2
	var wr: float = await _wait_until(func() -> bool: return not bool(ct.get("active")), 2.0)
	check("FX1 E1: CritEffect in een emmer en na de time-out vrij (%.2f s)" % (wp + wr), was2 and not bool(ct.get("active"))
		and wp + wr < 0.9 and wp + wr > 0.4)
	# fx_park live uit (debug-menu): alles terug in de lus
	var lq: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	var q_parked := int(lq.get("parked"))
	var off := all_on.duplicate()
	off["fx_park"] = false
	_ov(off)
	await process_frame
	check("FX1 E1: fx_park uit -> geparkeerde terug in de lus", q_parked == 1 and int(lq.get("parked")) == 0 and bool(lq.get("in_live")))
	lq.release()
	_ov(all_on)
	# 9f. afspraak met PE: np_park laat het effect onder zijn projectiel (inactief, uit _active), np_reattach start het opnieuw
	var pj := Node3D.new()
	holder.add_child(pj)
	var fa: Node3D = U.attach(CRIT, pj, {"silent": true})
	var fp: String = fa.get("fx_path")
	fa.call("np_park")
	var in_act: bool = ((U.get("_active") as Dictionary).get(fp, []) as Array).has(fa)
	check("FX1 np_park: inactief, uit _active, onder het projectiel", not bool(fa.get("active")) and not in_act and fa.get_parent() == pj)
	U.np_reattach(CRIT, fa, {"silent": true})
	in_act = ((U.get("_active") as Dictionary).get(fp, []) as Array).has(fa)
	check("FX1 np_reattach: weer actief, in _active, zelfde ouder", bool(fa.get("active")) and in_act and fa.get_parent() == pj
		and bool(fa.get("in_live")))
	fa.release()
	# np_fits: na een andere Particle Opacity past een geparkeerd effect met een ParticleOpacity-script niet meer ("^0")
	var bow: String = U.path_of("BowProjectile")
	var fb: Node3D = U.attach(bow, pj, {"silent": true})
	var fits1: bool = U.np_fits(bow, fb)
	if st:
		st.call("set_value", "particle_opacity", 0.0)
	var fits0: bool = U.np_fits(bow, fb)
	if st:
		st.call("set_value", "particle_opacity", 1.0)
	check("FX1 np_fits: zelfde omzetting past, na Particle Opacity 0 niet meer", fits1 and not fits0 and bool(U.np_fits(CRIT, fa)))
	fb.release()
	# 9g. E7: de lijst van warmup.gd en MAX_POOL = MAX_ACTIVE; zonder de sleutel leeg en 48
	var pl: Array = U.prewarm_list()
	check("FX1 E7: prewarm_list (%d) en MAX_POOL %d" % [pl.size(), int(U.get("MAX_POOL"))], pl.size() >= 4 and int(U.get("MAX_POOL")) == 64)
	var nopre := all_on.duplicate()
	nopre["fx_prewarm"] = false
	_ov(nopre)
	check("FX1 E7 uit: lijst leeg en MAX_POOL 48", (U.prewarm_list() as Array).is_empty() and int(U.get("MAX_POOL")) == 48)
	_ov({})
	# 9h. debug-menu: een stand en dan 'Beeldstanden terugzetten' (Quality.clear_overrides), zonder _fx1_flags te wissen: de
	#     gewone stand moet terug, ook MAX_POOL (herstel 25-10: de laatst gelezen stand bleef hangen tot een herstart)
	var lo: bool = Q.call("low_end")
	var want := 1 if lo else 0
	var h0: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	var p0 := int(h0.get("parked"))
	Q.call("set_override", "fx_park", not lo, self)
	Q.call("set_override", "fx_prewarm", not lo, self)
	var h1: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	var p1 := int(h1.get("parked"))
	var mp1 := int(U.get("MAX_POOL"))
	Q.call("clear_overrides", self)
	await process_frame
	await process_frame
	var h2: Node3D = U.attach(U.path_of("AuraAttack"), host, {"silent": true})
	await process_frame
	await process_frame
	var p2 := int(h2.get("parked"))
	var mp2 := int(U.get("MAX_POOL"))
	check("FX1 debug-menu: na clear_overrides de gewone stand terug (geparkeerd %d/%d/%d, MAX_POOL %d -> %d)" % [p0, p1, p2,
		mp1, mp2], p0 == want and p1 == 1 - want and p2 == want and int(h0.get("parked")) == want
		and mp1 == (48 if lo else 64) and mp2 == (64 if lo else 48))
	_release_all([h0, h1, h2])
	_ov({})
