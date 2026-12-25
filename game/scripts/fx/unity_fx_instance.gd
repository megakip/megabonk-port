extends Node3D
## Eén effect-instantie van UnityFx: speelt de uitstoot-nodes af op de tijden van het origineel en gaat daarna terug
## in de pool. Tijden in echte seconden (al gedeeld door simulationSpeed). Staat de boom op pauze, dan staat dit ook
## stil (process_mode erft), net als Unity-deeltjes bij timeScale 0.
## Geen eigen _process (19-10): de keeper van UnityFx stapt alle actieve instanties in een lus (step, zelfde volgorde
## van rekenen als de oude _process). Zwerm op de pc: 111-123 us per beeld met een _process per instantie, 58-63 us met
## de lus (19-10, beste van 3) [M].
## Nodes van het prefab kunnen aan/uit (SetActive) en apart spelen (ParticleSystem.Play met kinderen), zoals de code
## van het spel doet (LaserBeam, Aegis, PoisonFlask).

var fx_path := ""
var end_time := 0.0          # einde van een niet-herhalend effect (laatste uitstoot + langste leven)
var looping := false
var units: Array = []
var trails: Array = []       # [node-index, UnityTrail]
var node_list: Array = []
var node_names := PackedStringArray()
var node_parent := PackedInt32Array()
var node_active0: Array = []
var node_on: Array = []
var t := 0.0
var release_at := INF
var active := false
var plays := 0                # telt play(): een effect uit de pool dat opnieuw begint (meter.gd log_fx)
var log_after_frame := -1     # gestart in LateUpdate: meter.gd log_fx logt de start pas na dit beeld (unity_fx.gd spawn)
var stopping := false
var max_life := 0.0
var attached := false        # volgt een eigenaar (projectiel): alleen weg via release()/stop()
var next_tick := -INF        # de t waarop _tick weer iets kan doen (een eenheid starten, stoppen of afvuren), INF = niets
                             # tot _arm/play; daarvoor slaat step _tick over: _tick doet op een andere t niets [A] zelfde
                             # beeld (18-10: de vlag pending; nu ook geen _tick per beeld voor lussen zonder eind)
var skip_frame := -1         # gestart in de _process-fase van dit beeld: pas het volgende beeld stappen, zoals Godot een
                             # node die tijdens _process bij komt pas het beeld erna zijn eerste _process geeft
var in_live := false         # staat in UnityFx._live (de lus van de keeper)
## Parkeren (FX1 E1, 25-10, alleen LOW_END, Quality-sleutel "fx_park"; UnityFx._step_park): een instantie zonder werk
## (next_tick INF) gaat uit de lus van de keeper. 0 = niet geparkeerd; 1 = wacht tot iets hem wekt (geen einde: lus of
## projectiel); 2 = in een emmer op de keeper-klok (UnityFx._kclock), daar vrijgegeven. Wekken (UnityFx._wake) zet eerst t
## bij: park_t plus de dt's van de keeper sinds park_step, zoals step() ze had opgeteld (UnityFx._park_now; park_clock alleen
## als benadering na heel lang parkeren). park_gen maakt oude emmer-regels ongeldig.
var parked := 0
var park_gen := 0
var park_t := 0.0
var park_step := 0
var park_clock := 0.0
var _cull_scale := -1.0      # schaal waarmee de kleine visibility_aabb staat (set_cull); < 0 = AABB_SIZE (de standaard)
var meshes: Array = []       # [node-index, MeshInstance3D]
## Particle Opacity (19-10, UnityFx.particle_opacity): de scripts als groepen met node-indexen (UnityFx._op_map; {} = geen
## script of de omzetting zonder de verborgen delen), per groep de toegepaste waarde (in stappen van UnityFx.OPACITY_STEP;
## op_q = die van de eerste groep) en de aanvalsgrootte voor auto-opacity.
var op_def: Dictionary = {}
var op_q := 1.0
var op_qs := PackedFloat64Array()
var op_auto := -1.0
var _op_in_s := -9.0         # invoer van de laatste volledige apply_opacity (D1): schuif, _op_auto_on, op_auto
var _op_in_auto := -9
var _op_in_size := -9.0
var particles_off := false   # LOW_END-plafond (UnityFx.spawn, FX_ACTIVE_CAP_LOW): deze keer geen deeltjes starten
var cap_key := ""             # plafond waar deze instantie nu bij telt (UnityFx._cap_set; "" = geen); was de meta "fx_cap"
var in_pool := false          # staat in UnityFx._pools (alleen UnityFx._take en _return zetten dit; was pool.has)
var _n_roots := 0             # kinderen van het prefab zelf (nodes zonder ouder); meer kinderen = klanken (prefab_audio)


## De opacity-groepen van de omzetting (UnityFx._build); de materialen staan dan op de volle alfa.
func set_op(d: Dictionary) -> void:
	op_def = d
	op_qs.resize((d.get("groups", []) as Array).size())
	op_qs.fill(1.0)
	op_q = 1.0


func add_node(n: Node3D, nm: String, parent: int, on: bool) -> void:
	node_list.append(n)
	node_names.append(nm)
	node_parent.append(parent)
	node_active0.append(on)
	node_on.append(on)
	if parent < 0:
		_n_roots += 1


## D1 (24-10): per eenheid vooraf wat bij elke play() hetzelfde is: "pw" = prewarm (anders staat preprocess altijd op 0, zie
## _pp0, en hoeft hij niet steeds opnieuw gezet), "drnd" = startvertraging uit een bereik (trekt uit UnityFx.rng()), anders
## "dfix" = de vaste vertraging / sim (dezelfde som als _delay(..) / sim), "on0" = _on_in_tree(node) met de nodes zoals in
## het prefab (play() zet node_on daar eerst op terug; de node en zijn ouders zijn er al, UnityFx._build).
func add_unit(u: Dictionary, group: Array, node_index := 0) -> void:
	var d: Variant = u["delay"]
	var rnd := d is Array and (d as Array).size() >= 2
	var on0 := true
	var c := node_index
	while c >= 0:
		if not node_active0[c]:
			on0 = false
			break
		c = node_parent[c]
	units.append({"def": u, "nodes": group, "node": node_index, "pw": bool(u.get("prewarm", false)), "drnd": rnd,
		"dfix": 0.0 if rnd else _delay(d) / float(u["sim"]), "on0": on0})
	max_life = maxf(max_life, float(u["life"]) / float(u["sim"]))


func add_trail(tr: Node3D, node_index := 0) -> void:
	trails.append([node_index, tr])


func add_mesh(mi: MeshInstance3D, node_index := 0) -> void:
	meshes.append([node_index, mi])


## Een eenheid die niet mag starten: het LOW_END-plafond, of verborgen door Particle Opacity (Stop + Clear) [B].
func _blocked(e: Dictionary) -> bool:
	return particles_off or bool(e.get("op_hidden", false))


## timeout > 0: na zoveel s terug in de pool (zoals de pools van het origineel); anders aan het eind van het effect,
## of nooit (herhalend: de eigenaar roept stop() of release() aan).
## attach = true: volgt een eigenaar (UnityFx.attach; hetzelfde als opts "attached", zonder een kopie van opts te maken).
func play(timeout := -1.0, opts: Dictionary = {}, attach := false) -> void:
	t = 0.0
	active = true
	plays += 1
	stopping = false
	attached = attach or bool(opts.get("attached", false))
	if timeout > 0.0:
		release_at = timeout
	elif looping or attached:
		release_at = INF
	else:
		release_at = end_time + 0.05
	for i in node_list.size():
		node_on[i] = node_active0[i]
		(node_list[i] as Node3D).visible = node_on[i]
	if opts.has("burst_count"):
		# Burst.count van het root-systeem door de code gezet (ProjectileShotgun: projectielen + 2) [B]
		for e in units:
			if int(e["node"]) == 0 and int(e["def"]["kind"]) != UnityFx.Unit.RATE:
				for gp: GPUParticles3D in e["nodes"]:
					gp.amount = maxi(1, int(opts["burst_count"]))
	var force := bool(opts.get("force_play", false))
	var rng: RandomNumberGenerator = null       # pas bij de eerste node (UnityFx.rng() maakt de stroom bij het eerste gebruik)
	# D1 (24-10): dezelfde stappen en trekkingen als eerst, met _blocked, _delay, _reset_preprocess en _reseed hier
	# uitgeschreven (zie add_unit: zonder prewarm staat preprocess altijd al op 0)
	for e in units:
		var u: Dictionary = e["def"]
		var blocked: bool = particles_off or bool(e.get("op_hidden", false))
		e["armed"] = (bool(u.get("pa", true)) or force) and bool(e["on0"]) and not blocked
		e["base"] = 0.0
		e["delay"] = (_delay(u["delay"]) / float(u["sim"])) if e["drnd"] else e["dfix"]
		e["started"] = false
		e["stopped"] = false
		e["fired"] = 0
		if e["pw"]:
			_reset_preprocess(e)
		var draw := bool(u.get("draw", true)) and not blocked
		for gp: GPUParticles3D in e["nodes"]:
			if gp.visible != draw:
				gp.visible = draw                 # verborgen = ook de deeltjes van een vorige keer weg
			if blocked:
				gp.emitting = false
				continue
			if rng == null:
				rng = UnityFx.rng()
			gp.seed = rng.randi()               # _reseed
			gp.restart()
			gp.emitting = false
	for pair in trails:
		pair[1].reset()
		pair[1].emitting = _on_in_tree(int(pair[0])) and not bool(pair[1].get("op_hidden"))
	if parked != 0:                   # FX1 E1: weer in de lus (_live_add), oude emmer-regels ongeldig
		parked = 0
		park_gen += 1
	UnityFx._live_add(self)
	next_tick = -INF
	_tick()


## Stop(StopEmitting): niets nieuws meer; weg als de deeltjes op zijn.
func stop() -> void:
	if not active or stopping:
		return
	if parked != 0 or not in_live:    # FX1 E1: geparkeerd -> eerst terug in de lus (t bijgewerkt), dan het einde rekenen
		UnityFx._wake(self)
	stopping = true
	for e in units:
		for gp: GPUParticles3D in e["nodes"]:
			if not gp.one_shot:
				gp.emitting = false
	for pair in trails:
		pair[1].emitting = false
	release_at = minf(release_at, t + max_life + 0.05)


## Afspraak met PE (FX1, 25-10; projectiel-pool, projectile_base.gd): zoals release(), maar het effect blijft onder zijn
## (geparkeerde) projectiel staan en gaat niet naar de pool. Uit het plafond (_cap_drop) en uit UnityFx._active; de keeper
## haalt hem uit zijn lus (active = false). UnityFx.np_reattach start hem later opnieuw (zonder verhangen).
func np_park() -> void:
	if not active:
		return
	active = false
	for e in units:
		for gp: GPUParticles3D in e["nodes"]:
			gp.emitting = false
	for pair in trails:
		pair[1].reset()
	_voices_exit()
	UnityFx._cap_drop(self)
	var av: Variant = UnityFx._active.get(fx_path)
	if av != null:
		(av as Array).erase(self)


## Meteen weg (SetActive(false) in het origineel) en terug in de pool.
func release(to_pool := true) -> void:
	if not active:
		return
	active = false                 # de keeper haalt hem uit zijn lus
	for e in units:
		for gp: GPUParticles3D in e["nodes"]:
			gp.emitting = false
	for pair in trails:
		pair[1].reset()
	var p := get_parent()
	if p:
		if to_pool and p == UnityFx.root():
			# Een wereld-effect blijft onder de stage staan, alleen verborgen: geen remove_child en later add_child van de
			# hele boom (9+ nodes) per treffer, en geen node_added-meldingen. Wat uit de boom gaan verder deed, hier zelf:
			# de klanken eraan stoppen (prefab_audio _Voice: tree_exiting -> stop, losse klank weg) [A] zelfde gedrag.
			visible = false
			_voices_exit()
			# verborgen in de pool: ook de GPUParticles3D eronder niet meer elk beeld verwerken; UnityFx._take zet hem
			# terug op INHERIT
			process_mode = Node.PROCESS_MODE_DISABLED
		else:
			p.remove_child(self)
	if to_pool:
		UnityFx._return(self, fx_path)


## Zoals tree_exiting voor de klanken aan dit effect (prefab_audio._Voice): stoppen; een losse klank verdwijnt, een lus
## staat stil (geen _process, net als buiten de boom) tot het effect weer speelt (_voices_enter).
func _voices_exit() -> void:
	if get_child_count() <= _n_roots:
		return                                  # D1: alleen de nodes van het prefab, geen klanken (zelfde uitkomst, geen lijst)
	for c in get_children():
		if c is AudioStreamPlayer and "one_shot" in c:
			(c as AudioStreamPlayer).stop()
			if c.get("one_shot"):
				c.call("done")                  # weg, of terug in de stemmen-pool van prefab_audio (19-10)
			else:
				c.set_process(false)


## Het effect komt weer in gebruik (UnityFx._take): de lussen lopen weer, zoals bij weer in de boom komen.
func voices_enter() -> void:
	if get_child_count() <= _n_roots:
		return                                  # D1: zie _voices_exit
	for c in get_children():
		if c is AudioStreamPlayer and "one_shot" in c and not c.is_queued_for_deletion() and not bool(c.get("parked")):
			c.set_process(true)


## GameObject.SetActive voor de node met deze naam (en alles eronder): aan = de systemen met playOnAwake beginnen
## opnieuw (OnEnable), uit = meteen weg.
func set_node_active(nm: String, on: bool) -> void:
	var i := node_names.find(nm)
	if i < 0:
		return
	if active and (parked != 0 or not in_live):     # FX1 E1: wekken
		UnityFx._wake(self)
	node_on[i] = on
	(node_list[i] as Node3D).visible = on
	for e in units:
		if not _in_subtree(int(e["node"]), i):
			continue
		if on and _on_in_tree(int(e["node"])) and bool(e["def"].get("pa", true)):
			_arm(e)
		elif not on:
			_disarm(e)
	for pair in trails:
		if _in_subtree(int(pair[0]), i):
			pair[1].reset()
			pair[1].emitting = on and _on_in_tree(int(pair[0])) and not bool(pair[1].get("op_hidden"))
	if on:
		next_tick = -INF
		_extend_release()


## ParticleSystem.Play() op deze node (met de kinderen) [B]; een herhalend systeem dat al speelt gaat gewoon door
## (Play op een spelend systeem doet niets). nm = "" -> de root.
func play_node(nm: String = "") -> void:
	var i := 0 if nm == "" else node_names.find(nm)
	if i < 0:
		return
	if active and (parked != 0 or not in_live):     # FX1 E1: wekken
		UnityFx._wake(self)
	if i == 0:
		plays += 1                    # het hele effect begint opnieuw (meter.gd log_fx; FxLog: tijd van het systeem terug)
	for e in units:
		if not (_in_subtree(int(e["node"]), i) and _on_in_tree(int(e["node"]))):
			continue
		if e["armed"] and e["started"] and not e["stopped"] and bool(e["def"].get("looping", false)):
			continue
		_arm(e)
	next_tick = -INF
	_extend_release()


## ParticleSystem.Stop() (StopEmitting) op deze node en de kinderen.
func stop_node(nm: String) -> void:
	var i := node_names.find(nm)
	if i < 0:
		return
	for e in units:
		if _in_subtree(int(e["node"]), i):
			e["armed"] = false
			for gp: GPUParticles3D in e["nodes"]:
				if not gp.one_shot:
					gp.emitting = false


func node(nm: String) -> Node3D:
	var i := node_names.find(nm)
	return node_list[i] if i >= 0 else null


## LineRenderer.SetPositions (wereldpunten, of lokaal als de lijn lokaal is) voor de lijnen in dit effect.
func set_line_positions(points: PackedVector3Array) -> void:
	for pair in trails:
		if pair[1].mode == 1:
			pair[1].set_points(points)


## MainModule.startColor = c voor de systemen op node `node_index` (0 = de root), zoals ProjectileScythe.TryInit [B].
## Eigen kopie van het deeltjesmateriaal voor deze instantie.
func set_start_color(c: Color, node_index := 0) -> void:
	for e in units:
		if int(e.get("node", -1)) != node_index:
			continue
		var m: ShaderMaterial = e.get("own_mat")
		if m == null:
			m = (e["nodes"][0] as GPUParticles3D).process_material.duplicate()
			e["own_mat"] = m
			for gp: GPUParticles3D in e["nodes"]:
				gp.process_material = m
		var cm: Vector4 = m.get_shader_parameter("col_mode")
		var cc: PackedVector4Array = m.get_shader_parameter("col_const")
		cc[0] = Vector4(c.r, c.g, c.b, c.a)
		# Particle Opacity tussen 0 en 1: de startkleur-alfa = default x opacity van zijn script (Refresh na TryInit,
		# eerste keer) [A]
		var dflt: Variant = null
		var qn := 1.0
		var gs: Array = op_def.get("groups", [])
		for gi in gs.size():
			var d1: Variant = (gs[gi]["ps"] as Dictionary).get(node_index)
			if d1 != null:
				dflt = d1
				qn = op_qs[gi]
		if dflt is Array and qn > 0.0 and qn < 1.0:
			var d0: float = float(dflt[0]) if not (dflt as Array).is_empty() and float(dflt[0]) >= 0.0 else c.a
			var c0 := cc[0]
			c0.w = d0 * qn
			cc[0] = c0
		cm.x = 0.0
		cm.y = 0.0
		m.set_shader_parameter("col_const", cc)
		m.set_shader_parameter("col_mode", cm)


## visibility_aabb van de deeltjes (UnityFx.spawn/attach): small = het effect staat op een vaste plek, dan per eenheid
## CULL_MARGIN x het bereik uit de definitie (UnityFx._cull_reach; wereld-eenheden gedeeld door de schaal van de node);
## anders AABB_SIZE. Alleen opnieuw zetten als de schaal verandert.
func set_cull(small: bool) -> void:
	if not small:
		if _cull_scale >= 0.0:
			_cull_scale = -1.0
			var big := AABB(Vector3.ONE * -UnityFx.AABB_SIZE * 0.5, Vector3.ONE * UnityFx.AABB_SIZE)
			for e in units:
				for gp: GPUParticles3D in e["nodes"]:
					gp.visibility_aabb = big
		return
	var s := global_basis.get_scale()
	var sc := minf(minf(absf(s.x), absf(s.y)), absf(s.z))
	if _cull_scale >= 0.0 and is_equal_approx(sc, _cull_scale):
		return
	_cull_scale = sc
	for e in units:
		var u: Dictionary = e["def"]
		for gp: GPUParticles3D in e["nodes"]:
			var h := INF
			if bool(u.get("cull_ok", false)):
				var gs := gp.global_basis.get_scale()
				var gsc := maxf(minf(minf(absf(gs.x), absf(gs.y)), absf(gs.z)), 1e-4)
				h = UnityFx.CULL_MARGIN * (float(u.get("reach_a", INF)) + float(u.get("reach_b", INF)) / gsc)
			if h >= UnityFx.AABB_SIZE * 0.5:
				h = UnityFx.AABB_SIZE * 0.5
			gp.visibility_aabb = AABB(Vector3.ONE * -h, Vector3.ONE * 2.0 * h)


## VelocityOverLifetimeModule.x en .z = constante voor de systemen op node `node_index` (0 = de root), zoals
## PlayerFx.OnJumped / OnLanded (snelheid van de speler x 0,5 / x 1,4) [B]. Eigen kopie van het materiaal.
## Andere snelheden dan in de definitie: visibility_aabb terug naar AABB_SIZE.
func set_velocity_xz(vx: float, vz: float, node_index := 0) -> void:
	set_cull(false)
	for e in units:
		if int(e.get("node", -1)) != node_index:
			continue
		var m: ShaderMaterial = e.get("own_mat")
		if m == null:
			m = (e["nodes"][0] as GPUParticles3D).process_material.duplicate()
			e["own_mat"] = m
			for gp: GPUParticles3D in e["nodes"]:
				gp.process_material = m
		var mmc: PackedVector4Array = m.get_shader_parameter("mmc")
		if mmc.size() > UnityFx.S_VEL + 2:
			mmc[UnityFx.S_VEL] = Vector4(0, vx, vx, 0)
			mmc[UnityFx.S_VEL + 2] = Vector4(0, vz, vz, 0)
			m.set_shader_parameter("mmc", mmc)


## Particle Opacity op deze instantie (ParticleOpacity.Refresh [B], zie UnityFx.particle_opacity): elk script (groep) met
## zijn eigen waarde; only_sub: alleen de abonnee-scripts (live bijwerken). De invoer van de curve (schuif x auto) in
## stappen van UnityFx.OPACITY_STEP (hoogstens 21 materiaal-varianten per systeem), de curve zelf precies: GlowParticles
## van de raket krijgt bij 0,5 dus 0,025 en niet een stap van 0,05 [A].
func apply_opacity(only_sub := false) -> void:
	var gs: Array = op_def.get("groups", [])
	if only_sub:
		_op_in_s = -9.0                         # alleen de abonnees bijgewerkt: de volgende volledige keer opnieuw rekenen
	else:
		# D1 (24-10): dezelfde invoer als de vorige volledige keer (schuif, Auto Opacity, aanvalsgrootte) geeft elke groep
		# dezelfde q, en dan doet _apply_group niets (q == op_qs): overslaan. Auto Opacity alleen als hij al gelezen is.
		var s := UnityFx.particle_opacity()
		var ao := UnityFx._op_auto_on
		if s == _op_in_s and ao == _op_in_auto and op_auto == _op_in_size and (op_auto < 0.0 or ao >= 0):
			return
		_op_in_s = s
		_op_in_auto = ao
		_op_in_size = op_auto
	for gi in gs.size():
		var g: Dictionary = gs[gi]
		if only_sub and not bool(g.get("sub", false)):
			continue
		var x := UnityFx.opacity_input(g, op_auto)
		if x > 0.0:
			x = clampf(maxf(roundf(x / UnityFx.OPACITY_STEP) * UnityFx.OPACITY_STEP, UnityFx.OPACITY_STEP), 0.0, 1.0)
		_apply_group(gi, UnityFx.opacity_curve(g, x))


## Eén script: op <= 0 = de systemen (met de systemen eronder: Stop met kinderen), sporen, lijnen en modellen uit zijn
## lijsten weg (Stop + Clear, renderers uit); anders de startkleur-alfa (default x op, alleen een vaste kleur of de tweede
## van "twee kleuren") via een materiaal-variant, en de alfa van de sporen x op.
func _apply_group(gi: int, op: float) -> void:
	var q := clampf(op, 0.0, 1.0)
	if q == op_qs[gi]:
		return
	op_qs[gi] = q
	if gi == 0:
		op_q = q
	var g: Dictionary = (op_def["groups"] as Array)[gi]
	var hide := q <= 0.0
	var ps: Dictionary = g["ps"]
	var kids: Dictionary = g["kids"]
	var tr_l: Dictionary = g["trail"]
	var ln_l: Dictionary = g["line"]
	var ribbon_a := {}                  # node-index -> alfa-factor voor het lint van de Trails-module
	for e in units:
		var ni := int(e["node"])
		var named := ps.has(ni)
		if not named and not kids.has(ni):
			continue
		e["op_hidden"] = hide
		if hide:
			_disarm(e)
			for gp: GPUParticles3D in e["nodes"]:
				gp.visible = false
			continue
		var draw := bool(e["def"].get("draw", true)) and not particles_off
		for gp: GPUParticles3D in e["nodes"]:
			if gp.visible != draw:
				gp.visible = draw
		if named:
			ribbon_a[ni] = _unit_alpha(e, q, ps[ni])
	for pair in trails:
		var ni := int(pair[0])
		var tr: Node3D = pair[1]
		var own := false                            # de alfa hoort bij dit script
		var gone := false                           # weg bij 0
		var f := q
		if int(tr.get("mode")) == 2:                # RIBBON: hoort bij het systeem van die node
			own = ps.has(ni)
			gone = own or kids.has(ni)
			f = float(ribbon_a.get(ni, q))
		else:
			own = (tr_l if int(tr.get("mode")) == 0 else ln_l).has(ni)
			gone = own
		if not gone:
			continue
		tr.set("op_hidden", hide)
		if own:
			tr.set("op_alpha", f)
		if hide:
			tr.call("reset")
			tr.set("emitting", false)
		tr.visible = not hide
	var ml: Dictionary = g["mesh"]
	for pair in meshes:
		if ml.has(int(pair[0])):
			(pair[1] as MeshInstance3D).visible = not hide     # MeshRenderer.enabled; bij > 0 geen alfa [A]


## De startkleur-alfa van een systeem = default x q [B]; geeft de factor t.o.v. de alfa van de omzetting (voor het lint).
## Een eigen materiaal (set_start_color, set_velocity_xz) krijgt de alfa zelf; anders een gedeelde variant per stap.
func _unit_alpha(e: Dictionary, q: float, dflt: Array) -> float:
	var u: Dictionary = e["def"]
	var pm: ShaderMaterial = u["pmat"]
	var cm: Vector4 = pm.get_shader_parameter("col_mode")
	var idx := -1
	if int(cm.x) == 0:
		idx = int(cm.y)
	elif int(cm.x) == 1:
		idx = int(cm.y) + 1                          # "twee kleuren": MinMaxGradient.color = de tweede (m_ColorMax)
	if idx < 0:
		return 1.0                                   # verloop: color raakt het niet [B]
	var base: PackedVector4Array = pm.get_shader_parameter("col_const")
	var a0 := base[idx].w
	var d0: float = float(dflt[0]) if not dflt.is_empty() and float(dflt[0]) >= 0.0 else a0
	var a := d0 * q
	var own: ShaderMaterial = e.get("own_mat")
	if own != null:
		var cc: PackedVector4Array = own.get_shader_parameter("col_const")
		if idx < cc.size():
			var v4 := cc[idx]
			v4.w = a
			cc[idx] = v4
			own.set_shader_parameter("col_const", cc)
		return a / a0 if a0 > 0.0 else q
	var m: ShaderMaterial = pm
	if not is_equal_approx(a, a0):
		var vars: Dictionary = u.get("op_mats", {})
		var k := snappedf(a, 0.0001)
		m = vars.get(k)
		if m == null:
			m = pm.duplicate()
			var cc2 := base.duplicate()
			var w4 := cc2[idx]
			w4.w = a
			cc2[idx] = w4
			m.set_shader_parameter("col_const", cc2)
			vars[k] = m
			u["op_mats"] = vars
	for gp: GPUParticles3D in e["nodes"]:
		if gp.process_material != m:
			gp.process_material = m
	return a / a0 if a0 > 0.0 else q


## ParticleOpacity.Update na OnSettingUpdated (subscribeToOpacityChange) [B]: Stop(StopEmittingAndClear) + Play() van de
## systemen uit de lijst van elk abonnee-script, met de kinderen (niet als ze verborgen zijn).
func opacity_replay() -> void:
	if active and (parked != 0 or not in_live):     # FX1 E1: wekken
		UnityFx._wake(self)
	for g in op_def.get("groups", []):
		if not bool(g.get("sub", false)):
			continue
		var ps: Dictionary = g["ps"]
		var kids: Dictionary = g["kids"]
		for e in units:
			var ni := int(e["node"])
			if (ps.has(ni) or kids.has(ni)) and not _blocked(e) and _on_in_tree(ni):
				_arm(e)
		var tl: Dictionary = g["trail"]
		var ll: Dictionary = g["line"]
		for pair in trails:
			var ni := int(pair[0])
			var md := int(pair[1].get("mode"))
			var listed: bool = (ps.has(ni) or kids.has(ni)) if md == 2 else (tl if md == 0 else ll).has(ni)
			if listed and not bool(pair[1].get("op_hidden")) and _on_in_tree(ni):
				pair[1].reset()
				pair[1].emitting = true
	next_tick = -INF
	_extend_release()


## Een beeld verder (UnityFx._step_all, de lus van de keeper, alleen actief en verwerkbaar): zoals de oude _process.
func step(dt: float) -> void:
	t += dt
	if t >= next_tick:
		_tick()
	if t >= release_at:
		release()


func _arm(e: Dictionary) -> void:
	if _blocked(e):
		e["armed"] = false
		return
	if active and (parked != 0 or not in_live):     # FX1 E1: wekken
		UnityFx._wake(self)
	next_tick = -INF
	e["armed"] = true
	e["base"] = t
	e["started"] = false
	e["stopped"] = false
	e["fired"] = 0
	_reset_preprocess(e)
	for gp: GPUParticles3D in e["nodes"]:
		_reseed(gp)
		gp.restart()
		gp.emitting = false


## Nieuw zaad uit het eigen toeval van de deeltjes (UnityFx.rng; de nodes hebben use_fixed_seed) vóór elke restart():
## zo trekt een herstart niets uit het gedeelde toeval van Godot (Math::rand), en ziet elk effect er toch anders uit.
static func _reseed(gp: GPUParticles3D) -> void:
	gp.seed = UnityFx.rng().randi()


## preprocess van een node buiten een prewarm-burst: de prewarm van een lussend systeem (zoals UnityFx._particles), anders 0.
func _pp0(e: Dictionary, gp: GPUParticles3D) -> float:
	var u: Dictionary = e["def"]
	return float(u["life"]) if bool(u.get("prewarm", false)) and not gp.one_shot else 0.0


## preprocess terug naar de gewone waarde (na een prewarm-burst stond er nog een leeftijd).
func _reset_preprocess(e: Dictionary) -> void:
	if not e["pw"]:
		return                                  # D1: zonder prewarm staat hij al op 0 (zie add_unit)
	for gp: GPUParticles3D in e["nodes"]:
		gp.preprocess = _pp0(e, gp)


## restart() van één node van deze eenheid; pp = voorloop in simulatietijd (prewarm van een burst-groep). preprocess
## blijft staan tot de volgende restart van die node: de RenderingServer leest hem pas bij het tekenen (meteen terug op 0
## = geen prewarm: alle groepen even oud, één bundel stralen) [M] beeld_kist.
func _restart(e: Dictionary, gp: GPUParticles3D, pp := 0.0) -> void:
	if e["pw"]:                                 # D1: zonder prewarm is preprocess altijd 0 (pp > 0 komt alleen met prewarm)
		gp.preprocess = pp if gp.one_shot else _pp0(e, gp)
	gp.seed = UnityFx.rng().randi()             # _reseed
	gp.restart()


func _disarm(e: Dictionary) -> void:
	e["armed"] = false
	for gp: GPUParticles3D in e["nodes"]:
		gp.emitting = false


func _extend_release() -> void:
	if release_at != INF and not looping and not attached:
		release_at = maxf(release_at, t + end_time + 0.05)


func _in_subtree(n: int, root_i: int) -> bool:
	var c := n
	while c >= 0:
		if c == root_i:
			return true
		c = node_parent[c]
	return false


func _on_in_tree(n: int) -> bool:
	var c := n
	while c >= 0:
		if not node_on[c]:
			return false
		c = node_parent[c]
	return true


## Per eenheid: starten, stoppen en afvuren op de tijden van het origineel. Daarna next_tick = de vroegste t waarop een
## van die voorwaarden waar wordt, met dezelfde sommen als de voorwaarden zelf (dus t >= next_tick precies dan als er iets
## te doen is). stop() en stop_node() halen alleen werk weg: een te vroege next_tick geeft een _tick die niets doet.
func _tick() -> void:
	var nxt := INF
	for e in units:
		if not e["armed"]:
			continue
		var u: Dictionary = e["def"]
		var start: float = float(e["base"]) + float(e["delay"]) + float(u["t0"])
		var nodes: Array = e["nodes"]
		var at := INF
		match int(u["kind"]):
			UnityFx.Unit.RATE:
				if not e["started"] and not stopping and t >= start:
					e["started"] = true
					_restart(e, nodes[0])
				if e["started"] and not e["stopped"] and t >= float(e["base"]) + float(e["delay"]) + float(u["t1"]):
					e["stopped"] = true
					nodes[0].emitting = false
				if not e["started"]:
					if not stopping:
						at = start
				elif not e["stopped"]:
					at = float(e["base"]) + float(e["delay"]) + float(u["t1"])
			UnityFx.Unit.BURST_LOOP:
				if not e["started"] and not stopping and t >= start:
					e["started"] = true
					_restart(e, nodes[0])
				if not e["started"] and not stopping:
					at = start
			UnityFx.Unit.BURST_ONCE:
				var cycles := int(u.get("cycles", 1))
				while not stopping and int(e["fired"]) < cycles and t >= start + float(e["fired"]) * float(u["interval"]):
					_restart(e, nodes[int(e["fired"]) % nodes.size()])
					e["fired"] = int(e["fired"]) + 1
				if not stopping and int(e["fired"]) < cycles:
					at = start + float(e["fired"]) * float(u["interval"])
			UnityFx.Unit.BURST_PING:
				var period := float(u.get("period", 1.0))
				if bool(u.get("prewarm", false)) and not e["started"] and not stopping and t >= start:
					# prewarm (een herhalend systeem dat al een heel leven loopt): de eerdere bursts staan er al, met
					# leeftijd k x periode; node 1 het oudst, zodat de volgende restarts de oudste groep hergebruiken
					e["started"] = true
					var m := nodes.size()
					var life_real := float(u["life"]) / float(u["sim"])
					for j in range(1, m):
						var age := float(m - j) * period
						if age < life_real:
							_restart(e, nodes[j], age * float(u["sim"]))
				while not stopping and t >= start + float(e["fired"]) * period:
					_restart(e, nodes[int(e["fired"]) % nodes.size()])
					e["fired"] = int(e["fired"]) + 1
				if not stopping:
					at = start + float(e["fired"]) * period
					if bool(u.get("prewarm", false)) and not e["started"] and start < at:
						at = start
		if at < nxt:                   # zo valt ook een NaN weg (die voorwaarde wordt nooit waar)
			nxt = at
	next_tick = nxt


func _delay(d: Variant) -> float:
	if d is Array and d.size() >= 2:
		return UnityFx.rng().randf_range(float(d[0]), float(d[1]))     # eigen toeval van de deeltjes
	if d is float or d is int:
		return float(d)
	return 0.0
