# megabonk_nx

Megabonk (de Godot 4.7.2-namaak) als echte Switch-homebrew (`.nro`).

De `.nro` is een lader. Hij start de officiële **Android-versie van Godot 4.7.2**
(`libgodot_android.so`, ARM64) direct op de Switch. Er draait geen Windows en
niets wordt nagebootst: de Switch voert de Godot-code zelf uit. Tekenen gaat via
Vulkan (Mesa NVK) op de GPU van de Switch.

De game zelf is een gewone Godot-export van het pc-project (`game.pck`). Op de
pc zet `megabonk/switch/maak_switch_build.ps1` die om in één pakket
(`assets.nxpack` + `assets.nxidx`); dat leest de lader.

## Op de SD-kaart

```text
sdmc:/switch/megabonk_nx/
├── megabonk_nx.nro        <- zelf bouwen, zie "Bouwen"
├── libgodot_android.so    <- Godot 4.7.2 android_release.apk: lib/arm64-v8a/
├── libc++_shared.so       <- idem
├── assets.nxpack          <- alle bestanden van de export, achter elkaar
├── assets.nxidx           <- de inhoudsopgave daarvan
├── assets/project.binary  <- alleen voor de controle "pakket verouderd?"
├── libmb_core.android.arm64.so <- Rust-extensie van de namaak (game/bin/), als die er is
└── save/                  <- maakt de lader zelf (config.txt, logboek, saves)
```

`maak_switch_build.ps1 -SD` zet dit neer (en haalt een oude `game.pck` en oude
losse bestanden in `assets/` weg). Start: houd **R** ingedrukt en start een game
(volledig geheugen), kies dan Megabonk in het homebrew-menu. Niet starten vanuit
het Album.

## config.txt

`save/config.txt`: één sleutel per regel, `naam waarde`; een regel met `#` vooraan
telt niet. Ontbreekt een sleutel, dan geldt de standaard. De lader schrijft het
bestand alleen zelf als het er nog niet is; een bestaand `config.txt` krijgt de
nieuwe sleutels dus niet vanzelf: zet ze er zelf in.

| Sleutel | Standaard | Wat |
|---|---|---|
| `screen_width`, `screen_height` | 1280, 720 | resolutie |
| `enable_vulkan` | 1 | 0 = OpenGL ES (nvc0) in plaats van Vulkan |
| `home_suspend` | 0 | 1 = oud HOME-gedrag (het systeem bevriest het spel); standaard pauzeert de lader het spel zelf |
| `deadzone` | 18 | dode zone van de sticks, procent |
| `assetpack` | 1 | 0 = geen pakket, losse bestanden |
| `pack_shared_fd` | 1 | elke asset-handle leest via de ene open fd van het pakket, zonder eigen `open()`/`close()` op de SD per asset (ook Godot's "bestaat dit bestand?" kostte zo'n open). De reads gaan om de beurt; een groot blok (de map-bundel, 41 MB) leest hij per 1 MB, zodat andere draden ertussen kunnen. 0 = oude manier |
| `pack_cache_kb` | 24576 | RAM voor kleine bestanden uit het pakket (tot 64 KB per stuk: scripts, `.remap`, `.import`, kleine scènes): na de eerste keer lezen uit het geheugen. 0 = uit |
| `pack_miss_sd` | 2 | een bestand dat niet in het pakket zit: 0 = meteen "bestaat niet", 1 = ook nog op de SD in `assets/` zoeken (oud), 2 = 1 alleen als `assets/` meer bevat dan `project.binary` |
| `thread_cores` | 1 | waar de draden draaien (zie "Draden en kernen"). 1 = de eigen draden van de lader gaan van kern 0 af, behalve de spel-draad: de audio-feeder naar kern 2, `main()` en de pad-sampler naar kern 1; de draden van Godot en Mesa houden alle kernen. 2 = ook de draden van Godot en Mesa alleen op kern 1 en 2 (zoals `thread_cores 1` vóór 19-10 was). 0 = niets verplaatsen (oud gedrag) |
| `audio_core` | 0 | 1 of 2 = de audio-feeder (daar mixt Godot de klank) op die kern, wat `thread_cores` ook zegt. 0 = zoals `thread_cores`. `thread_cores 0` met `audio_core 2` verplaatst alleen de feeder |
| `main_core` | 0 | 1 of 2 = `main()` en de pad-sampler op die kern. 0 = zoals `thread_cores` |
| `cpu_clock` | 0 | CPU-klok tijdens het spelen in MHz, bv. `1785` (hoogstens 1785, de klok van FastLoad; standaard is 1020). Meer warmte en accu. Lager dan 1785 (bv. `1224`): de lader zet hem pas als de boost van het opstarten uit gaat, want het opstarten loopt op een boost (1785 MHz). 0 = uit |
| `load_boost` | 2 | hoe een laad-boost de CPU sneller maakt (zie "Laad-boost"). 2 = alleen de CPU naar 1785 MHz via de klokdienst (clkrst/pcv, net als `cpu_clock`); de GPU houdt zijn klok. Lukt dat niet, dan FastLoad. 1 = FastLoad: CPU 1785 MHz, maar de GPU op 76,8 MHz (oud gedrag). 0 = geen boost |
| `worker_threads` | 0 | Godot-instelling `threading/worker_pool/max_threads` (1..8). 0 = niet zetten, Godot kiest zelf |
| `render_thread` | -1 | Godot-instelling `rendering/driver/threads/thread_model`: 0 = 1 (Safe, tekenen op de spel-draad), 1 = 2 (eigen render-draad). -1 = niet zetten |
| `max_physics_steps` | 4 | Godot-instelling `physics/common/max_physics_steps_per_frame` (1..16; 0, negatief of geen getal = 4, boven 16 = 16) |
| `ui_mode`, `rendering_method` | desktop, mobile | UI-stand; renderer van Godot |

De drie Godot-instellingen schrijft de lader in zijn eigen `override.cfg`
(`save/_ovr/`). Met de standaarden is die precies zoals vóór deze sleutels.

**HOME met `render_thread 1`** (sinds 25-10): bij HOME wacht de lader eerst 80 ms
voordat hij de engine pauzeert. Godot's eigen render-draad kan dan nog het laatste
beeld tekenen, en het pauzeren (`onRendererPaused`) schrijft de pijplijn-cache van de
GPU op de spel-draad weg; dat mag niet tegelijk [A]. Er komt geen nieuw beeld meer
(de lus stapt niet), dus 80 ms (ruim 2 beelden) is genoeg. In het logboek:
`>> paused (out of focus) after N frames (render thread: 80 ms wait first)`.

## Testprofiel (`config_test.txt`)

Na `config.txt` leest de lader ook `save/config_test.txt`: dezelfde sleutels, één per
regel, en elke sleutel daarin wint van `config.txt`. De lader schrijft dit bestand nooit
en zet niets ervan in `config.txt`. Weghalen = terug naar alleen `config.txt`.

Zo kan megakip alle tests in één sessie doen, zonder de SD-kaart naar de pc te brengen:
het spel schrijft het bestand zelf vanuit het debugmenu (tab Beeld;
`BenchGate.write_loader_profile(naam)`, alleen op de Switch). Het profiel geldt vanaf de
volgende start van het spel.

| Profiel | `config_test.txt` |
|---|---|
| `gewoon` | geen bestand (alleen `config.txt`) |
| `render` | `render_thread 1` |
| `render+kernen` | `render_thread 1`, `thread_cores 2` |
| `render+30` | `render_thread 1`, `max_physics_steps 2` (VSync 'Half' zet het spel zelf) |

In het logboek staat bij elke start welke sleutels uit het profiel kwamen:
`[cfg] profiel: render_thread 1, thread_cores 2 (uit config_test.txt)`, of
`[cfg] profiel: geen (config_test.txt is er niet)`. Een fout getal krijgt dezelfde
standaard als in `config.txt` (bv. `thread_cores 9` wordt 0).

## Laad-boost

Tijdens het laden maakt de lader de CPU sneller (1785 MHz in plaats van 1020).
Hoe, zegt `load_boost`:

- **2 (standaard sinds 19-10): alleen de CPU.** De lader zet de CPU via de
  klokdienst (clkrst, op oude firmware pcv; dezelfde weg als `cpu_clock`) op
  1785 MHz. De GPU houdt zijn eigen klok. Na de eerste keer leest de lader de klok
  terug; staat hij niet op 1785, dan is elke volgende boost FastLoad (regel
  `[clock] load_boost 2: ...` in het logboek). Niet op de Switch getest [O].
  FastLoad zet ook het geheugen hoger (1600 MHz); deze boost niet.
- **1: FastLoad** (zoals vóór 19-10): CPU 1785 MHz, maar de GPU op 76,8 MHz.
  [M] Op 19-10 (test 4) duurden de menubeelden daardoor 135-166 ms zolang de
  boost aan stond: bij elke terugkeer naar het menu 10-16 beelden, en twee keer
  tijdens het achtergrond-laden in het menu.
- **0: geen boost**, ook niet bij het opstarten. De regels `[boost]` blijven.

Wanneer de boost aan gaat:

- **Het spel zegt het zelf.** Het spel print precies `[nx] boost 1` (aan) en
  `[nx] boost 0` (uit), alleen met `OS.has_feature("switch_nx")`. De lader
  herkent die regels in de log-haak (`__android_log_vprint`, ook als het logboek
  uit staat). Godot's `print()` komt daar binnen via `AndroidLogger::logv`
  (de enige aanroep in `libgodot_android.so`). Vangnet: na 60 s zonder
  `boost 0` gaat de boost vanzelf uit. De stap waarin het spel `boost 0` zegt,
  telt niet als een nieuwe laadbeurt (de regel hieronder): die stap was de
  aangekondigde laadbeurt zelf (op 19-10 de stage-bouw, 31,8 s en 2861 opens).
  Het logboek toont dan alleen `off (game)`.
- **Een laadbeurt die niemand aankondigde** (een beeld van meer dan 100 ms met
  meer dan 100 nieuwe opens): boost aan. Na precies 2 rustige beelden gaat hij
  uit; het 3e beeld loopt al zonder boost (was 15; op 19-10 volgden daardoor op
  elke laadbeurt 15-16 beelden van 150-183 ms). **Maar niet als FastLoad zodra
  het spel zelf al eens `[nx] boost` zei**: dan kondigt het spel zijn laadbeurten
  aan, en wat het niet aankondigt laadt het met opzet naast een getekend scherm.
  [M] Test 4: na de `boost 0` van het menu (beeld 34) zette het achtergrond-laden
  op beeld 79 FastLoad aan, met beelden van 151-166 ms. De CPU-boost
  (`load_boost 2`) mag wel: die kost de GPU niets.
- **Opstarten.** De lader start met FastLoad aan (vóór `config.txt` gelezen is);
  met `load_boost 2` wisselt hij meteen daarna naar de CPU-boost. Hij telt geen
  rustige beelden tot het grote opstartbeeld voorbij is (het eerste beeld met
  meer dan 100 opens; op 19-10 beeld 2, 11,3 s) en nooit in de eerste 3 beelden.
  Komt zo'n beeld niet, dan wacht hij hoogstens 10 beelden. Daarna geldt de
  staart hierboven.
- Met `cpu_clock 1785` is een boost overbodig: dan is `[boost]` alleen een
  markering en blijft de GPU op volle snelheid.

## Draden en kernen

De Switch heeft 4 kernen; kern 3 is van het systeem. [B] De lader maakt zijn
eigen draden (de spel-draad, `main()`, de pad-sampler en de audio-feeder) met
`threadCreate(..., 0x2C, -2)`: allemaal op kern 0. [M] Test 4 (19-10, de
`[thread]`-regels): de draden van Godot (WorkerThread 0-2) en Mesa krijgen mask
0x7 (kern 0-2) en draaiden op kern 1, 2 en 0. Hun prioriteit is 0x3B [B, libnx]:
lager dan die van de spel-draad.

Draden met dezelfde prioriteit op één kern wisselen elkaar alleen af als de
lopende draad wacht (Horizon wisselt alleen prioriteit 59 = 0x3B om de 10 ms af [A]).
De audio-feeder mixt de hele klank van een buffer (Godot's callback). Op kern 0
pakt hij de kern zodra de spel-draad even wacht (Jolt, GPU) en houdt hem tot hij
zelf klaar is, ook als de spel-draad al verder kon [A]. Een lagere draad (0x3B) op
kern 0 houdt de spel-draad niet op: die wordt meteen onderbroken.

- `thread_cores 1` (standaard sinds 19-10): de feeder naar kern 2, `main()` en
  de pad-sampler naar kern 1. De spel-draad houdt kern 0. De draden van Godot en
  Mesa houden kern 0-2: zo helpen ze ook op kern 0 als de spel-draad wacht (bv.
  op de Jolt-taken).
- `thread_cores 2`: ook de draden van Godot en Mesa alleen op kern 1 en 2 (het
  oude `thread_cores 1`). Dan staat kern 0 stil als de spel-draad wacht.
- `thread_cores 0`: niets verplaatsen.
- `audio_core` / `main_core` 1 of 2: die kern voor de feeder / voor `main()` en
  de pad-sampler, wat `thread_cores` ook zegt.

Waarom `thread_cores 1` veilig de standaard kan zijn: de draden die verhuizen
roepen de nep-JNI niet aan, en de engine alleen via Godot's meng-callback; die
draait op Android zelf ook op een eigen draad (OpenSL). De draden van Godot die
wel JNI kunnen gebruiken, draaiden al naast de spel-draad op kern 1-2 [M]. Wel was
de JNI-lijst van lokale verwijzingen één stapel voor alle draden: een
`PopLocalFrame` van de ene draad kon verwijzingen van een andere draad vrijgeven.
Die lijst is nu per draad (`source/jni_locals.c`; de host-test bewijst het met
8 draden: met de oude manier gaf 63 % van de vrijgaven een verwijzing van een
andere draad vrij). Of `libgodot_android.so` `PushLocalFrame` gebruikt, is [O].
Niet op de Switch getest. Kijk na een run: staat de feeder op kern 2 (`[thread]
audio ... -> core 2`)? Een run van 10 minuten met een zwerm, HOME in en uit, en
een keer afsluiten. Problemen: `thread_cores 0`, of alleen `audio_core 2`.

## Logboek

`save/megabonk_debug.log`; het wordt ongeveer elke seconde weggeschreven (regels
met `ERROR`, `FAIL` of `!!` meteen) en elke gelijke regel staat er hoogstens 20
keer in. `save/boot_stats.txt` heeft de opstartfasen en elk beeld boven 100 ms.

**De vorige 5 runs blijven staan** (sinds 25-10, `source/log_keep.c`): bij elke start
schuift de lader de oude bestanden een plek op, vóór hij een nieuw logboek begint:
`megabonk_debug.log` wordt `megabonk_debug.1.log` (de vorige run), `.1` wordt `.2`, ...
tot `.5`; de oudste (`.5`) gaat weg. Net zo `boot_stats.txt` -> `boot_stats.1.txt` ...
`boot_stats.5.txt`. Let op: elke start telt, ook een start die meteen vastliep. Kopieer
dus na hoogstens 5 starts.

| Regel | Betekenis |
|---|---|
| `[godot 41234ms #1180] ...` | een regel van de engine; ms op de klok van `boot_stats.txt`, `#` = beeldnummer zoals in de stall-regels |
| `[perf] stall 312 ms @frame 1181 (asset opens=..., from pack=...) io +12 opens (10 ram), 3 miss, open 4 ms, read 20 ms` | een beeld boven 80 ms, met wat dat beeld aan bestanden deed: nieuwe opens (waarvan uit RAM), missers (bestanden die er niet zijn, bv. `x.remap`) en de tijd in `AAssetManager_open` en `AAsset_read` (`open` bevat ook het eerste lezen van een bestand dat in de RAM-cache komt: dat gebeurt binnen `AAssetManager_open`). Hoogstens 80 per fase (de teller begint opnieuw als een laad-boost afloopt), 2000 per sessie |
| `[perf] frame 600: ... N stalls > 80 ms since the last line (worst X ms @frame F)` | om de 600 beelden: totalen en de haperingen die geen eigen regel meer kregen |
| `[fps] 120 frames: ...` | gemiddelde beeldtijd van gewone beelden (hoogstens 100 ms) |
| `[boost] on\|off @frame N (game\|load\|calm\|HOME) (CPU 1785 MHz, the GPU keeps its clock)` | de laad-boost gaat aan of uit, met de reden; bij aan ook hoe (`(FastLoad: the GPU on 76.8 MHz)`, of alleen een markering) |
| `[thread] <soort> ...: core N (ideal I, mask 0x..) -> core M` | op welke kern een draad draait, en waar hij heen ging (`thread_cores`, `audio_core`, `main_core`) |
| `[audio] mix X ms/s, max Y ms; N calls/s, resample Z ms/s, dry D, core C (10.0 s)` | om de 10 s: de tijd in Godot's meng-callback (X ms per seconde = X/10 % van één kern), het langste mixen, hoe vaak, het omzetten naar 48 kHz, `dry` = buffers die de hardware leeg aantroffen (een gat in de klank), en op welke kern de feeder draait |
| `[clock] ...` | `cpu_clock` en `load_boost 2`: gelukt of niet, en hoe vaak het systeem de klok terugzette |
| `[jni] ...` | de lijst van lokale JNI-verwijzingen is vol (8192), of meer dan 32 draden of frames tegelijk (één keer per soort) |
| `[pack] pack_shared_fd ...`, `[ovr] override.cfg: ...` | welke stand van het pakket en welke Godot-instellingen gelden |
| `[cfg] profiel: ...` | welke sleutels uit `save/config_test.txt` kwamen (zie "Testprofiel"), of `geen` |
| `[log] earlier runs kept: ...` | de oude logboeken schoven een plek op (`megabonk_debug.1.log` = de vorige run); hoeveel er verschoven |

## Rust-extensies (GDExtension)

De namaak doet zwaar rekenwerk in Rust: `game/native/mb_core`, een GDExtension. De
Android-versie bouw je op de pc met `game/native/build_mb_core_android.ps1` (Android NDK r27c,
API 24); dat geeft `bin/libmb_core.android.arm64.so` en controleert of de lader hem kan laden.
`maak_switch_build.ps1 -SD` zet hem naast de `.nro`.

De engine vraagt de library op met `dlopen`. De lader (`source/ext_loader.c`) laadt hem dan zelf: eerst
naast de `.nro` (`<data_root>/<naam>`, dan `/switch/megabonk_nx/<naam>`), anders uit het asset-pakket (als
het pakket de `.so` bevat). Hij vult de relocaties in (alleen RELATIVE, GLOB_DAT, JUMP_SLOT en ABS64; geen
ELF-TLS), koppelt de imports aan de eigen tabel en draait de init-array. Voor de extensie regelt hij ook:
pthread-sleutels in één libnx-TLS-plek (libnx heeft er maar 12 per draad), futex voor Rust's
Mutex/Condvar (via svcWaitForAddress), getrandom, en stdout/stderr van Rust naar het logboek.

In het logboek staan regels met `[ext]`: waar de `.so` vandaan kwam en op welk adres hij staat; bij een
fout staat er `!! [ext]` met de reden. Ontbreekt de `.so`, dan start het spel zonder de extensie (de engine
meldt "Can't open dynamic library").

## Bouwen

Bouwen met `make` vraagt devkitA64, libnx, de portlibs `switch-zlib` en `switch-libexpat`
(devkitPro-pacman) en een Mesa-SDK voor Horizon, uitgepakt in `mesa-sdk/` (zie
[danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch); gebruikt: Mesa 26.2.4).

## Herkomst en licentie

MIT, zie `LICENSE`. Gebaseerd op:

- [artslay/galaxian_nx](https://github.com/artslay/galaxian_nx): de Godot 4.7-lader (Galaxy on Fire);
- [delsonazevedo](https://github.com/delsonazevedo): de oorspronkelijke Godot 4-lader voor Switch;
- TheFloW, fgsfds en Rinnegatamante: de so-loader-techniek;
- [danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch) en NaGaa95: Mesa (NVK, nvc0, EGL) voor Horizon;
- Godot Engine (MIT).
