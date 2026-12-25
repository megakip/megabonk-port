extends Node
## Prestatie-logboek: elke `interval` seconden een regel "[perf] ..." en een regel "[perf+] ..." op stdout (op de
## Switch in het logboek van de lader). Aan met `-- --perf-log [s]` of via Quality (scripts/core/quality.gd, regel
## "perf_log"). Kost weinig: per beeld en per tik een paar tellers en per tik twee lege merk-nodes (natik in delen), per
## nieuwe node in een stage een paar typetests, alleen bij de regel wat opzoekwerk. Nooit het woord ERROR in een regel:
## de lader schrijft zulke regels meteen naar de SD-kaart.
## [perf]
##   frame   ms per beeld (gemiddeld / slechtste), echte tijd tussen twee beelden
##   cpu/gpu ms die de RenderingServer meet voor de hoofdviewport (tekenen; 0 als het niet gemeten kan). Met een eigen
##           render-draad (thread_model 2, lader `render_thread 1`; R1, 25-10) gemiddeld over 1 op de RT_SAMPLE_EVERY (30) beelden:
##           elke vraag laat de hoofddraad op die draad wachten
##   enemy   vijanden levend, ms per vaste stap van EnemyManager (gemiddeld over de tikken van dit interval, sinds 19-10;
##           eerder een lopend gemiddelde) en ms voor zijn beeld (render-buffers); de delen tussen haakjes zijn het lopende
##           gemiddelde van EnemyManager (prof, factor 0,05) gemiddeld over de tikken. Stond het spel het hele interval op
##           pauze, dan staat er "PAUZE" en geen vijandcijfers (19-10: ~2 min "30 fps met 4 vijanden" was een pauze [M]);
##           bij een deel van het interval "pauze n %"
##   draws   tekenopdrachten, objecten en driehoeken in het laatste beeld (alle viewports samen, ook de minimap)
##   nodes   nodes in de boom (Performance)
##   speltijd MyTime.time (de klok in de HUD loopt alleen buiten de pauze; megakips "minuut 7" is speltijd, geen klokminuut:
##           Switch-test 4 run 8 duurde 24 min op de klok maar ~9,4 min speltijd [M]); vijanden min-max in het interval
##   draws hoofdbeeld (R1, 25-10) de tekenopdrachten van alleen de hoofdviewport, apart: 3d (zichtbare objecten), schaduw en 2d
##           (CanvasItems: HUD, teksten, menu's), uit VIEWPORT_RENDER_INFO_TYPE_*; ook van het laatste beeld, 1 keer per regel
## [perf+] ms per beeld (gemiddeld over het interval), tenzij er "/tik" staat
##   fase    phys = alle _physics_process (van de eerste tot de laatste node van een tik; ook per tik), natik = van het
##           einde van de scripts van een tik tot de volgende tik of _process (Jolt-stap, berichtenrij met call_deferred
##           en queue_free, vormvragen; per tik), proc = alle _process, draw = RenderingServer frame_pre_draw tot
##           frame_post_draw (tekenen op de hoofdthread, ook wachten op V-Sync en de GPU; headless 0), rest = wat over is
##           (tweens, invoer, klank, uitgestelde vrijgaven). Met een eigen render-draad (R1, 25-10; "rt 2" in staat) tekent die
##           draad, en komt frame_post_draw pas in het volgende beeld (call_deferred): dan is draw = van het einde van _process tot
##           frame_pre_draw, dus tweens en timers na _process plus het WACHTEN op de render-draad (RenderingServer.sync vlak
##           voor het tekenen). Het tekenen zelf staat dan in geen enkele fase; cpu/gpu blijven de render-tijden
##   natik/tik natik in delen (19-10; Switch-test 4: natik 5-10 ms per tik tegen 0,43 op de pc [M], wat erin zit is [O]):
##           mq = call_deferred-berichten uit de tik, staart = de rest van de berichtenrij, timers, tweens en
##           transform-meldingen, verwijderen = queue_free van wat in de tik vrijkwam, stap = navigatie, de Jolt-stap,
##           berichten na de stap en (bij een volgende tik in hetzelfde beeld) sync en vormvragen/Area-signalen. Gemeten
##           met een call_deferred en twee lege merk-nodes per tik die nooit in de boom komen (queue_free: de
##           verwijder-rij werkt in volgorde), zoals de proef van 19-10 (probe_run.gd). Op zwakke hardware (LOW_END) in
##           1 op de SPLIT_EVERY_LOW tikken, met een eigen toeval (geen vaste fase in het beeld), en per tik gemiddeld over
##           die tikken: PerfLog staat op de Switch standaard aan, de merk-nodes kosten ~2 µs per tik op de pc [M] [A]
##   hist    aantal beelden per bak: <17 / 17-25 / 25-34 / 34-50 / 50-100 / >100 ms
##   worst   het traagste beeld: #nummer (Engine.get_process_frames; de lader telt zijn beelden ongeveer gelijk), ms, de
##           fasen, het aantal tikken en de nieuwe GPU-pijplijnen in dat beeld
##   pipe    nieuwe GPU-pijplijnen in het interval (RENDERING_INFO_PIPELINE_COMPILATIONS_*): canvas/mesh/surface/draw/
##           specialization; haperingen zonder nieuwe bestanden zijn vaak pijplijnen
##   phys3d  actieve lichamen, botsingsparen en eilanden (Performance PHYSICS_3D_*; de Jolt-module vult ze niet, 0 is
##           dus niet "niets actief" [A]); godot = Godot's eigen maxima per seconde (TIME_PROCESS, TIME_PHYSICS_PROCESS)
##   sub     GPU-ms van de bekende SubViewports (minimap, grote kaart, kist, sterfscherm): de laatste meting, gemiddeld
##   tel     (alleen in een stage, vanaf Events.stage_started) projectielen levend, nodes erbij/weg per s, nieuwe
##           klank-nodes per s (prefab_audio; de 24 vaste SFX-stemmen tellen niet als start), spelende stemmen (beide),
##           trails (UnityTrail in beeld), effecten (UnityFx actief) en GPU-deeltjessystemen die uitzenden
##   staat   pauze (SceneTree/MyTime), Engine.max_fps, vsync-stand (DisplayServer.VSYNC_*); "rt 2 ..." = een eigen render-draad
## [perf sys] (24-10, Switch-test 5: phys 12-20 ms per tik in stage 3, laat 22-34; wat erin zat was [O]) tijd per
## systeem, de grootste eerst:
##   tik     ms per tik (gemiddeld over de tikken van het interval) van de meetpunten in de spelcode (zoek "[perf sys]"):
##           vijanden (EnemyManager-tik), wapens (wapens tikken en schoten maken), proj (projectielen bewegen en raken),
##           schade (Combat.deal: schade, dood, items op een treffer), xp (XP-bollen, goud, oppakken), speler, spelerschade
##           (take_damage, ook contactschade), items (items en passive), fx-start (UnityFx.spawn/attach), klank (losse
##           klanken starten), getallen (schadegetallen), klok (wie op Events.tick luistert: prestaties, statistiek);
##           overig = phys (alle _physics_process) min de meetpunten
##   beeld   ms per beeld van de meetpunten buiten de tik (_process, de Jolt-stap met zijn signalen): fx-stap (de keeper),
##           getallen, hud, xp, proj, vijanden (tekenbuffers), sporen, speler (renderer en camera), klank (lopende
##           klanken volgen), ...; overig(proc) = proc min de meetpunten (ook motor-werk zonder script: animaties,
##           deeltjes)
##   meet    meetpunten per tik en per beeld en wat ze kosten (geijkt bij de start: µs per paar sys_in/sys_out), lek =
##           een meetpunt dat niet gesloten werd (hoort 0 te zijn). Met een steekproef: per tik en beeld MET meetpunten
##   steekproef (R1, 25-10; T6 van plan30) alleen als sys_every > 1: "steekproef 1/4: a tikken, b beelden". De meetpunten
##           staan dan maar in 1 op de 4 tikken en 1 op de 4 beelden aan (eigen toeval, geen vaste fase), en alle ms per tik en
##           per beeld zijn gemiddelden over alleen die tikken en beelden (meer ruis, dezelfde verwachting). Op LOW_END (Quality
##           "perf_sample_every" 4; pc 1 = elke tik) of `-- --perf-sample-every N`. Scheelt op de Switch ~0,2-0,3 ms per beeld
##           ([M] 2,99 µs per paar, ~60 paren per tik en ~36 per beeld in test 6). De meetpunten zelf blijven (O-31). phys en
##           proc in [perf sys] (en dus overig) komen dan ook uit alleen die tikken en beelden; [perf+] blijft over alle
##   tel     (24-10, Switch-test 5, stap M0) tellers per speelseconde (= Engine.physics_ticks_per_second tikken: 50, of 30 in de
##           30 Hz-stand; gedeeld door de tikken van het interval, dus los van de spiraal), alleen int-tellers. De rijen uit de
##           meetpunten (schade, getallen, fx, spelerklap, proj-stappen) zijn met een steekproef teruggerekend naar alle tikken en
##           beelden (een schatting). schade = meetpunt-aanroepen van Combat.deal (+ 1 per tik waarin HitBatcher
##           draait: ~ treffers), getallen = DamageNumbers._on_popup (popups die nog aankomen), fx = UnityFx.spawn + attach
##           (pogingen, ook die null gaven), spelerklap = PlayerHealth.take_damage (contactklappen en andere schade, ook de
##           geweigerde), klap-ok = klappen die echt schade deden (Events.player_damaged), proj-stappen = ProjectileBase-tikken,
##           doden (EnemyManager.deaths), spawns (vijanden erbij = verschil in num_enemies + vrijgaven, per tik), golf = de grootste
##           spawn-golf in een tik (sinds de vorige regel). Tellers die de spelcode zelf zet (C_SWEEP, C_HIT_CALL, C_HIT_FX,
##           C_CONTACT: sweep, hit-aanr, hit-fx, contact-aanr) staan er alleen als er een meetpunt voor is (zie C_* hieronder).
##           Heeft EnemyManager de ints contact_loop_us en contact_solve_us (µs sinds de start, optioneel), dan staat er ook
##           " | vijanden contact: lus X, solve Y ms/tik": de post 'contact' van [perf] gesplitst in de schade-lus
##           (_rs_contact_player) en de solve (_rs_solve_contacts).
##   Exclusief: wat een genest meetpunt meet (een treffer in een projectiel, een klank in een effect) telt niet bij de
##   buitenste. Alleen als er een PerfLog draait (sys_on; op de Switch altijd).

const PRIO := 1000000               # de stempels: eerste en laatste node van elke tik en elk beeld
const BINS := [17.0, 25.0, 34.0, 50.0, 100.0]
const PIPES := [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
	RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
	RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]
const TRAIL_SCRIPT := "res://scripts/fx/unity_trail.gd"
const FX_SCRIPT := "res://scripts/fx/unity_fx.gd"
const SFX_SCRIPT := "res://scripts/audio/sfx.gd"
const PROJ_SCRIPT := "res://scripts/combat/projectiles/projectile_base.gd"   # np_parked_n (samenvoegen golf 3)
const SPLIT_EVERY_LOW := 4          # LOW_END: de natik-delen in 1 op de 4 tikken meten (pc: elke tik)
const RT_SAMPLE_EVERY := 30         # met een eigen render-draad: de render-tijden in 1 op de 30 beelden vragen (R1; elke vraag wacht)

static var active := false          # er draait een PerfLog: dan schrijven stage.gd en Data ook hun meetregels

# ---- tijd per systeem (24-10, [perf sys]; zie boven). Meetpunt in de spelcode, zo (altijd in paren, ook bij een return):
##   var pk := PERF_LOG.sys_in(PERF_LOG.S_PROJ) if PERF_LOG.sys_on else -9
##   ...
##   if pk != -9: PERF_LOG.sys_out(pk)
## sys_in geeft het systeem dat liep terug (-1 = geen); sys_out zet dat terug. De nummers hieronder niet herschikken
## (Bench-resultaten en analyse-scripts lezen de namen, niet de plek).
const SYS := ["vijanden", "wapens", "proj", "schade", "xp", "speler", "spelerschade", "items", "fx-start", "fx-stap", "klank",
	"getallen", "hud", "sporen", "klok"]
const S_EN := 0
const S_WAP := 1
const S_PROJ := 2
const S_DMG := 3
const S_XP := 4
const S_PL := 5
const S_PLDMG := 6
const S_ITEMS := 7
const S_FX := 8
const S_FXSTEP := 9
const S_KLANK := 10
const S_NUM := 11
const S_HUD := 12
const S_TRAIL := 13
const S_KLOK := 14
const SYS_N := 15
static var sys_on := false          # de meetpunten tellen nu (een PerfLog draait; met een steekproef alleen in de gekozen tikken en beelden)
static var sys_live := false        # er draait een PerfLog met meetpunten (sys_on kan dan per tik of beeld uit staan: de steekproef)
static var sys_every := 1           # steekproef (R1): de meetpunten in 1 op de zoveel tikken en beelden (1 = elk; zie "steekproef")
static var sys_ticks := 0           # tikken en beelden sinds de start (nooit terug op 0; voor de Bench)
static var sys_frames := 0
static var sys_ticks_s := 0         # daarvan de tikken en beelden met meetpunten (de deler van [perf sys]; nooit terug op 0)
static var sys_frames_s := 0
static var _sys_k := -1             # het systeem dat nu loopt (met _sys_off erbij), -1 = geen
static var _sys_t := 0              # sinds wanneer (µs)
static var _sys_off := SYS_N        # 0 = in de tik (tussen PerfLogEarly en PerfLog), SYS_N = de rest van het beeld
static var _sys_us: Array = []      # µs per systeem: [0, SYS_N) in de tik, [SYS_N, 2 SYS_N) daarbuiten; nooit terug op 0
## Aanroepen van sys_in per systeem, zelfde indexen als _sys_us: [0, SYS_N) in de tik, [SYS_N, 2 SYS_N) daarbuiten; nooit terug op 0.
## De paren in de tik en daarbuiten zijn de sommen van de twee helften (sys_totals). Eén PackedInt32Array-optelling per sys_in.
static var _sys_n := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
static var _sys_leaks := 0
static var sys_pair_us := 0.0       # wat een paar kost (geijkt in _ready)

# ---- tellers (24-10, Switch-test 5, stap M0). Alleen int-tellers, nooit tekst per treffer. Twee soorten:
##   - door PerfLog zelf geteld, zonder meetpunt in de spelcode: aanroepen per systeem (_sys_n, in sys_in), doden en spawns (per tik
##     uit EnemyManager.deaths / num_enemies / enemy_released), geaccepteerde klappen op de speler (Events.player_damaged);
##   - door de spelcode gezet, een regel die altijd goedkoop is (geen `if sys_on` nodig):
##       PERF_LOG.cnt[PERF_LOG.C_SWEEP] += n          # n kandidaten die ProjectileBase.sweep_enemy bekeek
##     C_HIT_CALL = WeaponAttack.spawn_hit aanroepen, C_HIT_FX = daarvan een UnityFx-effect echt gestart (spawn gaf geen null),
##     C_CONTACT = contactklappen die de vijanden-tik probeert (vóór het can_take_damage-filter van PlayerHealth).
##   Zo'n teller blijft 0 tot er een meetpunt voor is; dan staat hij niet in de regel. De nummers niet herschikken.
const C_SWEEP := 0
const C_HIT_CALL := 1
const C_HIT_FX := 2
const C_CONTACT := 3
const C_PL_OK := 4                  # door PerfLog: klappen die de speler echt raakten (Events.player_damaged)
const C_DEATH := 5                  # door PerfLog: EnemyManager.deaths
const C_SPAWN := 6                  # door PerfLog: vijanden erbij
## Switch-test 8 (25-10, Q1/Q2): C_CRIT_FX = crit-effecten gestart (enemy_damage_fx.gd), C_CRIT_OVER = daarvan boven het LOW_END-plafond
## crit_fx_per_tick (alleen klank), C_BOLT = bliksems van CombatFx.lightning (Electric Plug, Cactus, Zap, wapens).
const C_CRIT_FX := 7
const C_CRIT_OVER := 8
const C_BOLT := 9
const C_N := 10
const C_NAMES := ["sweep", "hit-aanr", "hit-fx", "contact-aanr", "klap-ok", "doden", "spawns", "crit-fx", "crit-over", "bliksem"]
## Welke meetpunt-aanroepen in de regel komen: [naam, systeem, ook buiten de tik meetellen]
const TEL_ROWS := [["schade", S_DMG, false], ["getallen", S_NUM, false], ["fx", S_FX, true], ["spelerklap", S_PLDMG, false],
	["proj-stappen", S_PROJ, false]]
const TEL_ORDER := ["schade", "getallen", "fx", "spelerklap", "klap-ok", "proj-stappen", "doden", "spawns", "sweep", "hit-aanr",
	"hit-fx", "contact-aanr", "crit-fx", "crit-over", "bliksem"]
static var cnt := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])      # sommen sinds de start, nooit terug op 0 (C_N lang)
## Grootste spawn-golf in een tik: [0] voor de regel [perf sys] (leeg na elke regel), [1] voor de Bench (leeg bij wave_peak_take(1))
static var wave_peak := PackedInt32Array([0, 0])


## Een systeem begint (meetpunt). Geeft het systeem dat liep terug: geef dat aan sys_out.
static func sys_in(k: int) -> int:
	var t := Time.get_ticks_usec()
	var p := _sys_k
	if p >= 0:
		_sys_us[p] += t - _sys_t
	k += _sys_off
	_sys_k = k
	_sys_t = t
	_sys_n[k] += 1
	return p


## Het systeem van sys_in is klaar: zijn tijd optellen en het vorige (p) loopt weer.
static func sys_out(p: int) -> void:
	var t := Time.get_ticks_usec()
	if _sys_k >= 0:
		_sys_us[_sys_k] += t - _sys_t
	_sys_k = p
	_sys_t = t


## Grens tussen de tik en de rest van het beeld: een meetpunt dat nog open is, is een fout in de meetcode (lek).
static func _sys_section(off: int) -> void:
	if _sys_k >= 0:
		_sys_leaks += 1
		_sys_k = -1
	_sys_off = off


## De sommen sinds de start (een kopie): [µs per systeem (2 x SYS_N), paren tik, paren rest, tikken, beelden, tikken met
## meetpunten, beelden met meetpunten] (zonder steekproef zijn de laatste twee gelijk aan de twee ervoor).
static func sys_totals() -> Array:
	var out: Array = _sys_us.duplicate()
	var pt := 0
	var pf := 0
	for k in SYS_N:
		pt += _sys_n[k]
		pf += _sys_n[SYS_N + k]
	out.append_array([pt, pf, sys_ticks, sys_frames, sys_ticks_s, sys_frames_s])
	return out


## De tellers sinds de start (een kopie): [aanroepen per meetpunt (2 x SYS_N: tik, dan beeld), cnt (C_N), tikken, tijd in µs,
## tikken met meetpunten, beelden, beelden met meetpunten].
static func cnt_totals() -> PackedInt64Array:
	var n := 2 * SYS_N
	var out := PackedInt64Array()
	out.resize(n + C_N + 5)
	for i in n:
		out[i] = _sys_n[i]
	for i in C_N:
		out[n + i] = cnt[i]
	out[n + C_N] = sys_ticks
	out[n + C_N + 1] = Time.get_ticks_usec()
	out[n + C_N + 2] = sys_ticks_s
	out[n + C_N + 3] = sys_frames
	out[n + C_N + 4] = sys_frames_s
	return out


## Het verschil van twee cnt_totals() als {"per_s": {naam: per speelseconde}, "ticks", "speel_s", "wall_s"}. Een speelseconde is
## Engine.physics_ticks_per_second tikken (50), dus los van de spiraal; een gepauzeerde tik telt mee als tijd.
static func cnt_report(a: PackedInt64Array, b: PackedInt64Array) -> Dictionary:
	var n := 2 * SYS_N + C_N
	if a.size() != n + 5 or b.size() != n + 5:
		return {}
	var ticks := maxi(int(b[n]) - int(a[n]), 1)
	var gs := float(ticks) / float(maxi(Engine.physics_ticks_per_second, 1))
	# steekproef (R1): de meetpunt-aanroepen tellen alleen in de tikken en beelden met meetpunten; terugrekenen naar alle (zonder
	# steekproef zijn beide factoren precies 1,0)
	var st := float(ticks) / float(maxi(int(b[n + 2]) - int(a[n + 2]), 1))
	var sf := float(maxi(int(b[n + 3]) - int(a[n + 3]), 1)) / float(maxi(int(b[n + 4]) - int(a[n + 4]), 1))
	var per := {}
	for row in TEL_ROWS:
		var k: int = row[1]
		var v := float(int(b[k]) - int(a[k])) * st
		if bool(row[2]):
			v += float(int(b[SYS_N + k]) - int(a[SYS_N + k])) * sf
		per[row[0]] = v / gs
	for c in C_N:
		per[C_NAMES[c]] = float(int(b[2 * SYS_N + c]) - int(a[2 * SYS_N + c])) / gs
	return {"per_s": per, "ticks": ticks, "speel_s": gs, "wall_s": float(int(b[n + 1]) - int(a[n + 1])) / 1e6}


## "naam 123, naam 45, ..." (alleen vanaf 0,5 per speelseconde), met "golf N/tik" als wave > 0.
static func cnt_text(r: Dictionary, wave := -1) -> String:
	var per: Dictionary = r.get("per_s", {})
	var parts := PackedStringArray()
	for key in TEL_ORDER:
		var v := float(per.get(key, 0.0))
		if v >= 0.5:
			parts.append("%s %d" % [key, roundi(v)])
	if wave > 0:
		parts.append("golf %d/tik" % wave)
	return ", ".join(parts)


## De grootste spawn-golf in een tik sinds de vorige keer (i = 0: de regel [perf sys]; 1: de Bench); zet hem weer op 0.
static func wave_peak_take(i: int) -> int:
	var v := wave_peak[i]
	wave_peak[i] = 0
	return v


## Het verschil van twee sys_totals() als {"tik": {naam: ms per tik}, "beeld": {naam: ms per beeld}, "paren_tik",
## "paren_beeld", "kosten_tik_ms", "kosten_beeld_ms", "ticks", "frames", "ticks_meet", "frames_meet"}; alleen namen met tijd, de
## grootste eerst. Met een steekproef (R1) gelden ms, paren en kosten per tik en per beeld MET meetpunten (ticks_meet, frames_meet).
static func sys_report(a: Array, b: Array) -> Dictionary:
	var n := SYS_N
	if a.size() != 2 * n + 6 or b.size() != 2 * n + 6:
		return {}
	var ticks_all := maxi(int(b[2 * n + 2]) - int(a[2 * n + 2]), 1)
	var frames_all := maxi(int(b[2 * n + 3]) - int(a[2 * n + 3]), 1)
	var ticks := maxi(int(b[2 * n + 4]) - int(a[2 * n + 4]), 1)
	var frames := maxi(int(b[2 * n + 5]) - int(a[2 * n + 5]), 1)
	var tik := {}
	var beeld := {}
	for k in n:
		var dt := float(int(b[k]) - int(a[k])) / 1000.0 / ticks
		var df := float(int(b[n + k]) - int(a[n + k])) / 1000.0 / frames
		if dt > 0.0:
			tik[SYS[k]] = dt
		if df > 0.0:
			beeld[SYS[k]] = df
	var pt := float(int(b[2 * n]) - int(a[2 * n])) / ticks
	var pf := float(int(b[2 * n + 1]) - int(a[2 * n + 1])) / frames
	return {"tik": _sorted(tik), "beeld": _sorted(beeld), "paren_tik": pt, "paren_beeld": pf,
		"kosten_tik_ms": pt * sys_pair_us / 1000.0, "kosten_beeld_ms": pf * sys_pair_us / 1000.0,
		"ticks": ticks_all, "frames": frames_all, "ticks_meet": ticks, "frames_meet": frames}


static func _sorted(d: Dictionary) -> Dictionary:
	var keys := d.keys()
	keys.sort_custom(func(x, y): return float(d[x]) > float(d[y]))
	var out := {}
	for k in keys:
		out[k] = d[k]
	return out


## "naam 1.234, naam 0.567, ..." (alleen vanaf 0,0005 ms).
static func sys_text(d: Dictionary) -> String:
	var parts := PackedStringArray()
	for k in d:
		if float(d[k]) >= 0.0005:
			parts.append("%s %.3f" % [k, float(d[k])])
	return ", ".join(parts)

var interval := 5.0
var _t := 0.0
var _n := 0
var _sum_us := 0
var _max_us := 0
var _last_us := 0
var _cpu := 0.0
var _gpu := 0.0
var _phys_ticks := 0
var _measuring := false
var _paused_n := 0                  # beelden in pauze (MyTime.paused of SceneTree.paused)
# fasen: µs in het lopende beeld (_f) en opgeteld over het interval (_sum): phys, natik, proc, draw
var _early: _Early = null
var _t_tick := 0
var _t_tick_end := 0
var _t_proc := 0
var _t_pre := 0
var _f := PackedInt64Array([0, 0, 0, 0])
var _f_ticks := 0
var _sum := PackedInt64Array([0, 0, 0, 0])
var _hist := PackedInt32Array([0, 0, 0, 0, 0, 0])
var _worst := ""
var _pipe_frame := 0                # som van de pijplijn-tellers bij het vorige beeld
var _pipe_line := PackedInt64Array([0, 0, 0, 0, 0])    # de tellers bij de vorige regel
var _subs := {}                     # naam -> SubViewport (gemeten)
var _sub_gpu := {}                  # naam -> ms opgeteld
# natik in delen (µs over het interval): mq, staart, verwijderen, stap; _mark_k = het deel dat nu loopt (-1 = geen)
var _nt := PackedInt64Array([0, 0, 0, 0])
var _mark_t := 0
var _mark_k := -1
var _split_every := 1               # 1 = elke tik; LOW_END SPLIT_EVERY_LOW
var _split_now := false             # deze tik wordt opgesplitst
var _split_ticks := 0               # opgesplitste tikken in het interval (de deler van natik/tik)
var _split_rng := RandomNumberGenerator.new()   # eigen toeval: het spel-toeval (randf) blijft onaangeroerd
# steekproef van de meetpunten (R1): meet deze tik / dit beeld (buiten de tikken)? Eigen toeval, net als _split_rng
var _sample_rng := RandomNumberGenerator.new()
var _tick_on := true
var _frame_on := true
var _quality: Script = null         # quality.gd (pas in _ready geladen: quality.gd laadt dit script mee)
# eigen render-draad (R1): render-tijden als steekproef, 'draw' = van het einde van _process tot frame_pre_draw
var _rt_sep := false
var _rt_n := 0                      # beelden met _measuring (voor de 1 op RT_SAMPLE_EVERY)
var _rt_cnt := 0                    # beelden in het interval waarin de render-tijden gevraagd zijn (de deler van cpu/gpu/sub)
var _t_proc_end := 0                # einde van _process (alleen met een render-draad)
var _ph_s := 0                      # µs phys in de tikken met meetpunten (interval; steekproef, voor 'overig' in [perf sys])
var _pr_s := 0                      # µs proc in de beelden met meetpunten (interval)
# vijanden per tik (intervalgemiddelde) en per beeld (min/max)
var _em: Node = null
var _em_id := 0
var _em_ticks := 0                  # tikken waarin EnemyManager echt rekende (zijn _prof_ticks liep op)
var _em_usec := 0                   # som van last_tick_usec over die tikken
var _em_prof_ticks := -1            # _prof_ticks van EnemyManager bij de vorige tik
var _em_prof := PackedFloat64Array()   # som van zijn _prof (lopende gemiddelden) over die tikken
var _en_min := -1
var _en_max := -1
# tellingen in een stage (node_added/node_removed, alleen verbonden zolang een stage speelt)
var _track := false
var _added := 0
var _removed := 0
var _voice_starts := 0
var _proj := {}                     # instance-id -> node (projectielen: projectile_done)
var _voices := {}                   # klank-nodes van prefab_audio (AudioStreamPlayer/3D)
var _trails := {}                   # UnityTrail
var _parts := {}                    # GPUParticles3D
var _any := {}                      # instance-id van alles in de vier lijsten hierboven: één opzoeking bij het weggaan
var _kinds := {}                    # Script -> 0 niets, 1 UnityTrail, 2 projectiel (has_method één keer per script)
var _trail_script: Script = null
var _sys_line0: Array = []          # sys_totals() bij de vorige regel ([perf sys])
var _cnt_line0 := PackedInt64Array()   # cnt_totals() bij de vorige regel ([perf sys], tel)
# doden en spawns per tik (uit EnemyManager): de vorige waarden, en de vrijgaven (enemy_released) sinds de vorige tik
const F_DEATHS := &"deaths"
const F_NUM := &"num_enemies"
const F_CLOOP := &"contact_loop_us"    # optioneel (EnemyManager): µs sinds de start in _rs_contact_player / _contact_player
const F_CSOLVE := &"contact_solve_us"  # optioneel (EnemyManager): µs sinds de start in _rs_solve_contacts / _solve_contacts
var _cl_prev := 0
var _cs_prev := 0
var _ne_prev := -1                  # num_enemies bij de vorige tik (-1 = nog niet bekend, of een nieuwe stage)
var _deaths_prev := 0
var _rel_tick := 0


## Draait als eerste in elke tik en elk beeld (laagste prioriteit) en geeft de tijd door aan PerfLog.
class _Early extends Node:
	var on_tick: Callable
	var on_proc: Callable

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = -PRIO
		process_physics_priority = -PRIO

	func _physics_process(_d: float) -> void:
		on_tick.call()

	func _process(_d: float) -> void:
		on_proc.call()


## Lege merk-node voor de natik-delen: nooit in de boom, alleen queue_free; bij het echte verwijderen meldt hij zich.
class _Mark extends Node:
	var pl: Object
	var k := 0

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and is_instance_valid(pl):
			pl.call("_mark_deleted", k)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = PRIO              # na de rest: de tijd tussen twee keer hier = een heel beeld
	process_physics_priority = PRIO      # na alle andere _physics_process van een tik
	_last_us = Time.get_ticks_usec()
	active = true
	_early = _Early.new()
	_early.name = "PerfLogEarly"
	_early.on_tick = _tick_begin
	_early.on_proc = _proc_begin
	add_child(_early)
	RenderingServer.frame_pre_draw.connect(_pre_draw)
	RenderingServer.frame_post_draw.connect(_post_draw)
	_pipe_frame = _pipe_sum(pipe_counts())
	_pipe_line = pipe_counts()
	Events.stage_started.connect(_on_stage_started)
	Events.player_damaged.connect(_on_player_damaged)     # tel: klap-ok (zeldzaam: een of twee per seconde)
	# hier pas (niet bij het compileren): quality.gd laadt dit script mee
	var q: Script = load("res://scripts/core/quality.gd")
	_quality = q
	_split_every = SPLIT_EVERY_LOW if q != null and bool(q.call("low_end")) else 1
	_split_rng.seed = 0x5e17
	_sample_rng.seed = 0x5a3e
	_rt_sep = render_thread_separate()
	_sys_start()


func _exit_tree() -> void:
	active = false
	sys_on = false
	sys_live = false
	if Events.player_damaged.is_connected(_on_player_damaged):
		Events.player_damaged.disconnect(_on_player_damaged)
	if _em != null and is_instance_valid(_em) and _em.has_signal("enemy_released") \
			and _em.is_connected("enemy_released", _on_released):
		_em.disconnect("enemy_released", _on_released)
	stage_leaving()


## [perf sys]: de sommen klaarzetten, een paar meetpunten ijken (zelfde vorm als in de spelcode) en de meetpunten aan.
func _sys_start() -> void:
	_sys_us.resize(2 * SYS_N)
	_sys_us.fill(0)
	_sys_n.resize(2 * SYS_N)
	_sys_n.fill(0)
	var me: Script = get_script()
	sys_on = true
	_sys_off = SYS_N
	var t0 := Time.get_ticks_usec()
	for i in 1000:
		var pk: int = me.sys_in(S_EN) if me.get("sys_on") else -9
		if pk != -9: me.sys_out(pk)
	sys_pair_us = (Time.get_ticks_usec() - t0) / 1000.0
	_sys_us.fill(0)
	_sys_n.fill(0)
	cnt.fill(0)
	wave_peak.fill(0)
	_sys_k = -1
	sys_live = true
	_set_sample_every(_read_sample_every())
	_sys_line0 = sys_totals()
	_cnt_line0 = cnt_totals()


## Steekproef van de meetpunten (R1): `-- --perf-sample-every N`, anders Quality "perf_sample_every" (LOW_END 4, pc 1 = elke tik).
## Bij elke regel opnieuw gelezen: een stand uit het debug-menu geldt vanaf de volgende regel.
func _read_sample_every() -> int:
	var a := OS.get_cmdline_user_args()
	var i := a.find("--perf-sample-every")
	if i >= 0 and i + 1 < a.size() and a[i + 1].is_valid_int():
		return maxi(int(a[i + 1]), 1)
	if _quality == null:
		return 1
	var v: Variant = _quality.call("value", "perf_sample_every", 1)
	return maxi(int(v), 1) if v is int or v is float else 1


func _set_sample_every(n: int) -> void:
	sys_every = maxi(n, 1)
	if sys_every == 1:                       # elke tik en elk beeld (de pc): de meetpunten blijven aan
		_tick_on = true
		_frame_on = true
		sys_on = true


## Tekent Godot op een eigen render-draad (rendering/driver/threads/thread_model 2: de lader zet dat met `render_thread 1` in
## zijn override.cfg; op de pc `--render-thread separate`)? Dan laat elke vraag naar de render-tijden de hoofddraad wachten.
## Vanaf de hoofddraad: is_on_render_thread() is daar alleen waar zonder eigen render-draad [M, 4.7.2 headless safe/separate].
static func render_thread_separate() -> bool:
	return not RenderingServer.is_on_render_thread()


## Mogen meetregels in het logboek (Switch, of een PerfLog draait)? Voor stage.gd en de laadregels.
static func log_on() -> bool:
	return active or OS.has_feature("switch_nx")


## De pijplijn-tellers van de RenderingServer (canvas, mesh, surface, draw, specialization), opgeteld sinds de start.
static func pipe_counts() -> PackedInt64Array:
	var out := PackedInt64Array()
	for k in PIPES:
		out.append(RenderingServer.get_rendering_info(k))
	return out


## Verschil van twee pipe_counts() als tekst "+canvas/mesh/surface/draw/spec" (bv. "+0/3/0/1/0").
static func pipe_text(before: PackedInt64Array, after: PackedInt64Array) -> String:
	var parts := PackedStringArray()
	for i in mini(before.size(), after.size()):
		parts.append(str(after[i] - before[i]))
	return "+" + "/".join(parts)


static func _pipe_sum(c: PackedInt64Array) -> int:
	var s := 0
	for v in c:
		s += v
	return s


func _measure() -> void:
	if _measuring or DisplayServer.get_name() == "headless":
		return
	var vp := get_viewport()
	if vp:
		RenderingServer.viewport_set_measure_render_time(vp.get_viewport_rid(), true)
		_measuring = true


func _tick_begin() -> void:
	_sys_section(0)
	if sys_every > 1:                        # steekproef: meet deze tik?
		_tick_on = _sample_rng.randi() % sys_every == 0
		sys_on = _tick_on
	var t := Time.get_ticks_usec()
	if _t_tick_end > 0:
		_f[1] += t - _t_tick_end
		_t_tick_end = 0
	_close_mark(t)
	_t_tick = t
	_split_now = _split_every <= 1 or _split_rng.randi() % _split_every == 0
	if not _split_now:
		return
	var m := _Mark.new()                 # "e": weg aan het begin van de verwijder-rij van deze tik
	m.pl = self
	m.k = 1
	m.queue_free()


func _proc_begin() -> void:
	_sys_section(SYS_N)
	var t := Time.get_ticks_usec()
	if _t_tick_end > 0:
		_f[1] += t - _t_tick_end         # de Jolt-stap van de laatste tik valt vóór _process
		_t_tick_end = 0
	_close_mark(t)
	_t_proc = t


## De natik-keten: het deel dat loopt krijgt de tijd tot nu, daarna loopt deel `k` (of geen, -1).
func _close_mark(t: int, k := -1) -> void:
	if _mark_k >= 0:
		_nt[_mark_k] += t - _mark_t
	_mark_k = k
	_mark_t = t


## call_deferred uit het einde van de scripts: de berichten uit de tik zijn verwerkt (mq), nu loopt de staart.
func _mq_mark() -> void:
	if _mark_k != 0:
		return
	_close_mark(Time.get_ticks_usec(), 1)
	var m := _Mark.new()                 # "d": na alles wat in de tik vrijkwam
	m.pl = self
	m.k = 2
	m.queue_free()


func _mark_deleted(k: int) -> void:
	if k == 1 and _mark_k == 1:
		_close_mark(Time.get_ticks_usec(), 2)          # staart klaar, nu het verwijderen
	elif k == 2 and (_mark_k == 2 or _mark_k == 1):
		_close_mark(Time.get_ticks_usec(), 3)          # verwijderen klaar, nu de stap


func _pre_draw() -> void:
	var t := Time.get_ticks_usec()
	if _rt_sep:
		# eigen render-draad (R1): 'draw' = van het einde van _process tot hier: tweens en timers na _process en het wachten op
		# de render-draad (RenderingServer.sync vlak voor het tekenen). frame_post_draw komt pas in het volgende beeld.
		if _t_proc_end > 0:
			_f[3] += t - _t_proc_end
			_t_proc_end = 0
		return
	_t_pre = t


func _post_draw() -> void:
	if _rt_sep:
		return
	if _t_pre > 0:
		_f[3] += Time.get_ticks_usec() - _t_pre
		_t_pre = 0


func _physics_process(_d: float) -> void:
	_sys_section(SYS_N)
	sys_ticks += 1
	if _tick_on:
		sys_ticks_s += 1
	if sys_every > 1:                        # de rest van het beeld volgt de keuze van het beeld
		sys_on = _frame_on
	_phys_ticks += 1
	var t := Time.get_ticks_usec()
	if _t_tick > 0:
		_f[0] += t - _t_tick
		if _tick_on:
			_ph_s += t - _t_tick
		_t_tick = 0
	_t_tick_end = t
	_f_ticks += 1
	if _split_now:
		_split_ticks += 1
		_close_mark(t, 0)
		_mq_mark.call_deferred()
	_enemy_tick()


## Vijanden per tik: rekende EnemyManager deze tik (zijn _prof_ticks liep op), dan zijn tijd en delen optellen.
func _enemy_tick() -> void:
	var em := _enemies()
	if em == null:
		return
	_count_tick(em)
	var pt: Variant = em.get("_prof_ticks")
	if not (pt is int):
		return
	if _em_prof_ticks >= 0 and int(pt) != _em_prof_ticks:
		_em_ticks += 1
		_em_usec += int(em.get("last_tick_usec"))
		var pr: Variant = em.get("_prof")
		if pr is PackedFloat64Array:
			var a := pr as PackedFloat64Array
			if _em_prof.size() != a.size():
				_em_prof.resize(a.size())
				_em_prof.fill(0.0)
			for i in a.size():
				_em_prof[i] += a[i]
	_em_prof_ticks = int(pt)


## De EnemyManager van de huidige stage (onthouden per stage).
func _enemies() -> Node:
	var st: Node = Run.stage
	if st == null or not is_instance_valid(st):
		_em = null
		_em_id = 0
		return null
	if _em_id != st.get_instance_id() or (_em != null and not is_instance_valid(_em)):
		_em_id = st.get_instance_id()
		var e: Variant = st.get("enemies")
		_em = e if e is Node and is_instance_valid(e) and (e as Node).has_method("alive_count") else null
		_em_prof_ticks = -1
		_ne_prev = -1
		_rel_tick = 0
		if _em != null and _em.has_signal("enemy_released") and not _em.is_connected("enemy_released", _on_released):
			_em.connect("enemy_released", _on_released)      # vrijgaven per tik: spawns = verschil in num_enemies + vrijgaven
	return _em


## Doden en spawns van deze tik (tellers voor [perf sys]). EnemyManager telt deaths (monotoon) en num_enemies (+1 bij een spawn,
## -1 bij een vrijgave); de vrijgaven telt _on_released. Twee Object.get per tik.
func _count_tick(em: Node) -> void:
	var d: Variant = em.get(F_DEATHS)
	var ne: Variant = em.get(F_NUM)
	if not (d is int) or not (ne is int):
		return
	var di: int = d
	var ni: int = ne
	if _ne_prev >= 0:
		cnt[C_DEATH] += di - _deaths_prev
		var sp := ni - _ne_prev + _rel_tick
		if sp > 0:
			cnt[C_SPAWN] += sp
			if sp > wave_peak[0]:
				wave_peak[0] = sp
			if sp > wave_peak[1]:
				wave_peak[1] = sp
	_deaths_prev = di
	_ne_prev = ni
	_rel_tick = 0


## " | vijanden contact: lus X, solve Y ms/tik" als EnemyManager de twee velden F_CLOOP en F_CSOLVE heeft (de post 'contact' van [perf]
## gesplitst: de schade-lus en de Rust-solve); zonder die velden niets. De sommen lopen nooit terug, dus het verschil per regel.
func _contact_text() -> String:
	var em := _em
	if em == null or not is_instance_valid(em):
		return ""
	var a: Variant = em.get(F_CLOOP)
	var b: Variant = em.get(F_CSOLVE)
	if not (a is int) or not (b is int):
		return ""
	var ai: int = a
	var bi: int = b
	var s := ""
	if _em_ticks > 0 and ai >= _cl_prev and bi >= _cs_prev:
		s = " | vijanden contact: lus %.3f, solve %.3f ms/tik" % [float(ai - _cl_prev) / 1000.0 / _em_ticks,
			float(bi - _cs_prev) / 1000.0 / _em_ticks]
	_cl_prev = ai
	_cs_prev = bi
	return s


func _on_released(_id: int, _pos: Vector3) -> void:
	_rel_tick += 1


func _on_player_damaged(_amount: float, _source: String) -> void:
	cnt[C_PL_OK] += 1


func _process(delta: float) -> void:
	_frame_step(delta)
	if _rt_sep:
		_t_proc_end = Time.get_ticks_usec()  # vanaf hier tot frame_pre_draw is 'draw' (zie _pre_draw)


func _frame_step(delta: float) -> void:
	_measure()
	var now := Time.get_ticks_usec()
	if _t_proc > 0:
		_f[2] += now - _t_proc
		if _frame_on:
			_pr_s += now - _t_proc
		_t_proc = 0
	var d := now - _last_us
	_last_us = now
	_sum_us += d
	_n += 1
	sys_frames += 1
	if _frame_on:
		sys_frames_s += 1
	if sys_every > 1:                        # steekproef: meet het volgende beeld (buiten de tikken)?
		_frame_on = _sample_rng.randi() % sys_every == 0
		sys_on = _frame_on
	if MyTime.paused or get_tree().paused:
		_paused_n += 1
	var em := _enemies()
	if em != null:
		var a := int(em.alive_count())
		_en_min = a if _en_min < 0 else mini(_en_min, a)
		_en_max = maxi(_en_max, a)
	var ms := d / 1000.0
	var b := 0
	while b < BINS.size() and ms >= float(BINS[b]):
		b += 1
	_hist[b] += 1
	var pipe := _pipe_sum(pipe_counts())
	if d > _max_us:
		_max_us = d
		_worst = "#%d %.0f ms (phys %.1f natik %.1f proc %.1f draw %.1f, %d tik, pipe +%d)" % [
			Engine.get_process_frames(), ms, _f[0] / 1000.0, _f[1] / 1000.0, _f[2] / 1000.0, _f[3] / 1000.0,
			_f_ticks, pipe - _pipe_frame]
	_pipe_frame = pipe
	for i in 4:
		_sum[i] += _f[i]
		_f[i] = 0
	_f_ticks = 0
	if _measuring:
		_rt_n += 1
	# met een eigen render-draad (R1) maar 1 op de RT_SAMPLE_EVERY beelden: elke vraag (FUNC1RC) wacht op die draad
	if _measuring and (not _rt_sep or _rt_n % RT_SAMPLE_EVERY == 0):
		_rt_cnt += 1
		var rid := get_viewport().get_viewport_rid()
		_cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu()
		_gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		for k in _subs:
			var sv: Variant = _subs[k]
			if is_instance_valid(sv):
				_sub_gpu[k] = float(_sub_gpu.get(k, 0.0)) + \
						RenderingServer.viewport_get_measured_render_time_gpu((sv as Viewport).get_viewport_rid())
	_t += delta
	if _t < interval or _n == 0:
		return
	var rd := _rt_div()
	var line := "[perf] frame %.2f/%.1f ms (%d fps) ticks/beeld %.2f | cpu %.2f gpu %.2f ms" % [
		_sum_us / 1000.0 / _n, _max_us / 1000.0, roundi(_n / maxf(_sum_us / 1e6, 1e-6)),
		float(_phys_ticks) / _n, _cpu / rd, _gpu / rd]
	if _paused_n >= _n:
		line += " | PAUZE"
	elif em != null:
		var tick_ms := float(_em_usec) / 1000.0 / maxf(_em_ticks, 1) if _em_ticks > 0 else float(em.get("tick_usec_avg")) / 1000.0
		line += " | enemy %d tick %.2f render %.2f ms" % [em.alive_count(), tick_ms, float(em.get("last_render_usec")) / 1000.0]
		# delen van de vaste stap (EnemyManager._prof: lopende gemiddelden in µs, hier gemiddeld over de tikken; pairs =
		# paren in contact); zonder tikken (pauze) zijn lopende gemiddelde
		var keys: Variant = em.get("_PROF_KEYS")
		if _em_ticks > 0 and keys is Array and (keys as Array).size() == _em_prof.size():
			var parts := PackedStringArray()
			for k in _em_prof.size():
				parts.append("%s %d" % [(keys as Array)[k], roundi(_em_prof[k] / _em_ticks)])
			line += " (" + ", ".join(parts) + ")"
		else:
			var pr: Variant = em.get("prof")
			if pr is Dictionary and not (pr as Dictionary).is_empty():
				var parts2 := PackedStringArray()
				for k in pr:
					parts2.append("%s %d" % [k, roundi(float(pr[k]))])
				line += " (" + ", ".join(parts2) + ")"
	if _paused_n > 0 and _paused_n < _n:
		line += " | pauze %d %%" % roundi(100.0 * _paused_n / _n)
	line += " | draws %d obj %d tri %dk | nodes %d" % [
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000,
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))]
	line += " | speltijd %.1f s" % MyTime.time
	if _en_max >= 0:
		line += " | vijanden %d-%d" % [_en_min, _en_max]
	line += _draws_text()
	print(line)
	print(_extra_line())
	print(_sys_line())
	_set_sample_every(_read_sample_every())
	_find_subs()
	if _track and (Run.stage == null or not is_instance_valid(Run.stage)):
		stage_leaving()                  # vangnet: de stage ging weg zonder run.gd (testscènes)
	_t = 0.0
	_n = 0
	_sum_us = 0
	_max_us = 0
	_cpu = 0.0
	_gpu = 0.0
	_rt_cnt = 0
	_ph_s = 0
	_pr_s = 0
	_phys_ticks = 0
	_split_ticks = 0
	_paused_n = 0
	for i in 4:
		_sum[i] = 0
		_nt[i] = 0
	_hist = PackedInt32Array([0, 0, 0, 0, 0, 0])
	_worst = ""
	_sub_gpu.clear()
	_em_ticks = 0
	_em_usec = 0
	_em_prof.fill(0.0)
	_en_min = -1
	_en_max = -1
	_added = 0
	_removed = 0
	_voice_starts = 0


## Deler van cpu, gpu en sub: zonder render-draad alle beelden van het interval (zoals altijd), met de beelden met een meting.
func _rt_div() -> int:
	return maxi(_rt_cnt, 1) if _rt_sep else maxi(_n, 1)


## " | draws hoofdbeeld: 3d A, schaduw B, 2d C" (R1, 25-10; T6 van de lens tekenen): de tekenopdrachten van alleen de hoofdviewport
## in het laatste beeld, apart. Eén keer per regel: met een render-draad wacht elke vraag op die draad.
func _draws_text() -> String:
	var vp := get_viewport()
	if vp == null:
		return ""
	var rid := vp.get_viewport_rid()
	var dc := RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME
	return " | draws hoofdbeeld: 3d %d, schaduw %d, 2d %d" % [
		RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, dc),
		RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, dc),
		RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_CANVAS, dc)]


## De regel "[perf+]" (zie boven).
func _extra_line() -> String:
	var n := maxi(_n, 1)
	var tk := maxi(_phys_ticks, 1)
	var sk := maxi(_split_ticks, 1)
	var fr := _sum_us / 1000.0 / n
	var ph := _sum[0] / 1000.0
	var nt := _sum[1] / 1000.0
	var pr := _sum[2] / 1000.0 / n
	var dr := _sum[3] / 1000.0 / n
	var s := "[perf+] fase phys %.2f (%.2f/tik) natik %.2f (%.2f/tik) proc %.2f draw %.2f rest %.2f ms" % [ph / n, ph / tk,
		nt / n, nt / tk, pr, dr, fr - ph / n - nt / n - pr - dr]
	s += " | natik/tik mq %.3f staart %.3f verwijderen %.3f stap %.3f" % [_nt[0] / 1000.0 / sk, _nt[1] / 1000.0 / sk,
		_nt[2] / 1000.0 / sk, _nt[3] / 1000.0 / sk]
	if _split_every > 1:
		s += " (%d tikken)" % _split_ticks
	s += " | hist %d/%d/%d/%d/%d/%d" % [_hist[0], _hist[1], _hist[2], _hist[3], _hist[4], _hist[5]]
	s += " | worst " + _worst
	var pc := pipe_counts()
	s += " | pipe " + pipe_text(_pipe_line, pc)
	_pipe_line = pc
	s += " | phys3d act %d paren %d eil %d | godot proc %.1f phys %.1f ms" % [
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)),
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0]
	if not _sub_gpu.is_empty():
		var subs := PackedStringArray()
		var rd := _rt_div()
		for k in _sub_gpu:
			subs.append("%s %.2f" % [k, float(_sub_gpu[k]) / rd])
		s += " | sub " + ", ".join(subs)
	if _track:
		s += " | " + _count_text(maxf(_sum_us / 1e6, 0.001))
	s += " | staat pauze %d/%d max_fps %d vsync %d" % [int(get_tree().paused), int(MyTime.paused), Engine.max_fps,
		DisplayServer.window_get_vsync_mode()]
	if _rt_sep:
		s += " rt 2 (render-tijden in %d van de beelden 1 op %d, draw = wachten op de render-draad)" % [_rt_cnt, RT_SAMPLE_EVERY]
	return s


## De regel "[perf sys]" (zie boven): systemen in ms per tik en per beeld over dit interval, met overig en de meetkosten.
func _sys_line() -> String:
	var now := sys_totals()
	var r := sys_report(_sys_line0, now)
	_sys_line0 = now
	if r.is_empty():
		return "[perf sys] -"
	var tik: Dictionary = r.tik
	var beeld: Dictionary = r.beeld
	var st := 0.0
	for k in tik:
		st += float(tik[k])
	var sf := 0.0
	for k in beeld:
		sf += float(beeld[k])
	var n := maxi(_n, 1)
	var ph_t := _sum[0] / 1000.0 / maxi(_phys_ticks, 1)
	var pr := _sum[2] / 1000.0 / n
	if sys_every > 1:                        # steekproef: phys en proc van dezelfde tikken en beelden als de meetpunten
		ph_t = _ph_s / 1000.0 / maxi(int(r.ticks_meet), 1)
		pr = _pr_s / 1000.0 / maxi(int(r.frames_meet), 1)
	var s := "[perf sys] tik ms/tik: %s, overig %.3f (phys %.3f) | beeld ms/beeld: %s, overig(proc) %.3f (proc %.3f) | meet %.1f paren/tik ~%.3f ms, %.1f/beeld ~%.3f ms (%.2f us per paar), lek %d" % [
		sys_text(tik), ph_t - st, ph_t, sys_text(beeld), pr - sf, pr, float(r.paren_tik), float(r.kosten_tik_ms),
		float(r.paren_beeld), float(r.kosten_beeld_ms), sys_pair_us, _sys_leaks]
	s += _contact_text()
	var cn := cnt_totals()
	var rc := cnt_report(_cnt_line0, cn)
	_cnt_line0 = cn
	if not rc.is_empty():
		s += " | tel/speel-s: " + cnt_text(rc, wave_peak_take(0))
	if sys_every > 1:
		s += " | steekproef 1/%d: %d tikken, %d beelden (ook phys en proc hier)" % [sys_every, int(r.ticks_meet), int(r.frames_meet)]
	return s


# ------------------------------------------------------------------------------------------------ tellingen
## Een stage speelt: vanaf nu nieuwe en verdwenen nodes volgen (de bouw zelf telt niet mee: die duizenden aanroepen
## zouden het bouwen op de Switch trager maken).
func _on_stage_started(_i: int) -> void:
	if _track:
		return
	_track = true
	get_tree().node_added.connect(_on_added)
	get_tree().node_removed.connect(_on_removed)


## De stage gaat weg (run.gd bij het opruimen, of het einde van PerfLog): niet meer tellen. Anders kost het afbreken van
## 8-11k nodes op de Switch nog eens een aanroep per node.
func stage_leaving() -> void:
	if not _track:
		return
	_track = false
	var tree := get_tree()
	if tree and tree.node_added.is_connected(_on_added):
		tree.node_added.disconnect(_on_added)
	if tree and tree.node_removed.is_connected(_on_removed):
		tree.node_removed.disconnect(_on_removed)
	_proj.clear()
	_voices.clear()
	_trails.clear()
	_parts.clear()
	_any.clear()
	_kinds.clear()


func _on_added(n: Node) -> void:
	_added += 1
	if n is GPUParticles3D:
		_parts[n.get_instance_id()] = n
	elif n is AudioStreamPlayer or n is AudioStreamPlayer3D:
		_voice_starts += 1
		_voices[n.get_instance_id()] = n
	else:
		var sc: Script = n.get_script()
		if sc == null:
			return
		var kind: int = _kinds.get(sc, -1)
		if kind < 0:
			if _trail_script == null and ResourceLoader.has_cached(TRAIL_SCRIPT):
				_trail_script = load(TRAIL_SCRIPT)
			kind = 1 if _trail_script != null and sc == _trail_script else (2 if n.has_method("projectile_done") else 0)
			_kinds[sc] = kind
		if kind == 1:
			_trails[n.get_instance_id()] = n
		elif kind == 2:
			_proj[n.get_instance_id()] = n
		else:
			return
	_any[n.get_instance_id()] = true


## In bonebanaan ~700 keer per seconde ([perf+] tel, pc [M]): meestal een node die in geen lijst staat, dan één opzoeking.
func _on_removed(n: Node) -> void:
	_removed += 1
	var id := n.get_instance_id()
	if not _any.erase(id):
		return
	_proj.erase(id)
	_voices.erase(id)
	_trails.erase(id)
	_parts.erase(id)


## "tel ..." voor de regel [perf+] (zie boven); secs = de lengte van het interval.
func _count_text(secs: float) -> String:
	var voices := 0
	for k in _voices:
		var v: Variant = _voices[k]
		if is_instance_valid(v) and bool((v as Node).get("playing")):
			voices += 1
	if ResourceLoader.has_cached(SFX_SCRIPT):
		var inst: Variant = (load(SFX_SCRIPT) as Script).get("_inst")
		if inst is Node and is_instance_valid(inst):
			var pl: Variant = (inst as Node).get("_players")
			if pl is Array:
				for p in pl:
					if is_instance_valid(p) and (p as AudioStreamPlayer).playing:
						voices += 1
	var trails := 0
	for k in _trails:
		var t: Variant = _trails[k]
		if is_instance_valid(t) and (t as Node3D).is_visible_in_tree():
			trails += 1
	var parts := 0
	for k in _parts:
		var p: Variant = _parts[k]
		if is_instance_valid(p) and (p as GPUParticles3D).emitting:
			parts += 1
	var fx := -1
	if ResourceLoader.has_cached(FX_SCRIPT):
		var fxs := load(FX_SCRIPT) as Script
		if fxs.has_method("live_count"):        # afspraak met FX (golf 3, C-fx): alle effecten in gebruik, ook de geparkeerde
			fx = int(fxs.call("live_count"))    # (vergelijkbaar met _live.size() van test 6); live_count(false) = alleen die in de lus
		else:
			var live: Variant = fxs.get("_live")
			if live is Array:
				fx = (live as Array).size()
	# samenvoegen golf 3 (PE1 <-> R): geparkeerde projectielen (de pool, LOW_END) staan nog in de boom, maar vliegen niet: 'proj'
	# telt alleen de vliegende, 'geparkeerd' erachter (ProjectileBase.np_parked_n; zonder pool 0)
	var parked := 0
	if ResourceLoader.has_cached(PROJ_SCRIPT):
		parked = int((load(PROJ_SCRIPT) as Script).get("np_parked_n"))
	return "tel proj %d (geparkeerd %d) nodes +%.0f/-%.0f per s klank %.1f/s stemmen %d trails %d fx %d deeltjes %d" % [
		maxi(_proj.size() - parked, 0), parked, _added / secs, _removed / secs, _voice_starts / secs, voices, trails, fx, parts]


## De bekende SubViewports van de stage (één keer per regel opzoeken, geen node_added): ze meten vanaf nu hun GPU-tijd.
## Alleen vensters die al gebouwd zijn (ui._wins): de getters chest/full_map/death van ui_root bouwen een laat venster
## meteen (_win -> _make_late), en dan bouwde de eerste regel na de stage-bouw er drie in het zwart [B].
func _find_subs() -> void:
	for k in _subs.keys():
		if not is_instance_valid(_subs[k]):
			_subs.erase(k)
	if not _measuring or Run.stage == null or not is_instance_valid(Run.stage):
		return
	var ui: Variant = Run.stage.get("ui")
	if not (ui is Node) or not is_instance_valid(ui):
		return
	var hud: Variant = (ui as Node).get("hud")
	var wins: Variant = (ui as Node).get("_wins")
	var w: Dictionary = wins if wins is Dictionary else {}
	var found := {
		"minimap": _sub_of((hud as Node).get("_minimap") if hud is Node and is_instance_valid(hud) else null, "_vp"),
		"kaart": _sub_of(w.get("full_map"), "_vp"),
		"kist": _sub_of(w.get("chest"), "_opening"),
		"sterf": _sub_of(w.get("death"), "_vp"),
	}
	for k in found:
		var sv: Variant = found[k]
		if sv is SubViewport and _subs.get(k) != sv:
			_subs[k] = sv
			RenderingServer.viewport_set_measure_render_time((sv as SubViewport).get_viewport_rid(), true)


static func _sub_of(owner: Variant, field: String) -> Variant:
	if not (owner is Object) or not is_instance_valid(owner):
		return null
	var v: Variant = (owner as Object).get(field)
	return v if v is SubViewport and is_instance_valid(v) else null
