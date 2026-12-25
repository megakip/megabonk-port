# Maakt de Switch-build van de Megabonk-namaak en zet hem (optioneel) op de SD-kaart.
#
#   pwsh -NoProfile -File switch\maak_switch_build.ps1 [-SkipExport] [-Nro] [-SD] [-Drive G:] [-NoMods]
#
# Stappen:
#   1. (tenzij -SkipExport) export "Switch (NX-lader)" van game naar megabonk_nx\game.pck
#   2. assets.nxpack + assets.nxidx uit game.pck (pck_naar_nxpack.py): het pakket dat de lader leest. Op de Switch
#      zelf bouwen duurt uren (22.677 bestanden), daarom op de pc.
#   3. (met -Nro) de zelf gebouwde loader\megabonk_nx.nro
#   4. (met -SD) naar <Drive>\switch\megabonk_nx\: de lader, de .so's, het pakket en assets\project.binary.
#      Ook de Rust-extensies van de namaak (game/bin/*.android.arm64.so, bv. libmb_core.android.arm64.so,
#      gebouwd met game/native/build_mb_core_android.ps1): de lader laadt die zelf van naast de .nro (ext_loader.c).
#      De lader bouwt het pakket opnieuw als de losse assets\project.binary niet gelijk is aan de verpakte of nieuwer
#      is dan het pakket (asset_pack_stale); daarom eerst project.binary, dan het pakket. Andere losse assets zijn niet
#      nodig (alles komt uit het pakket); een oude losse map wordt opgeruimd.
#
# Mods (eigen toevoeging, megakips wens: Charizard ook op de Switch testen): game/mods gaat standaard mee (de preset
# exporteert all_resources en *.json). Ontbreekt het model van een mod (game/mods/<id>/model, niet in git), dan maakt
# stap 0 het eerst met game/mods/<id>/bron/maak_mod.py (kopieert uit ../pokemon-champions-3d). Aan of uit zet megakip in
# het spel (Instellingen, rij Mods); zonder aangezette mod verandert er niets. Met -NoMods gaat game/mods niet mee: voor
# de export krijgt de preset tijdelijk "mods/*" in exclude_filter (daarna komt export_presets.cfg byte voor byte terug),
# en MB_NO_MODS=1 laat res://mods ook uit de datapack (scripts/tools/build_bundles.gd).
param([switch]$SkipExport, [switch]$Nro, [switch]$SD, [string]$Drive = "G:", [switch]$NoMods)
$ErrorActionPreference = "Stop"
$godot = "C:\Godot\Godot_v4.7.2-stable_win64_console.exe"
$proj = (Join-Path $PSScriptRoot "..\game" | Resolve-Path).Path   # de namaak in deze repo
$here = $PSScriptRoot
$out = Join-Path $here "megabonk_nx"
$pck = Join-Path $out "game.pck"
$preset = "Switch (NX-lader)"
New-Item -ItemType Directory -Force $out | Out-Null
$t0 = Get-Date

# 0. eventuele voorbereiding van de namaak (bundels e.d.): game/tools/switch_prebuild.ps1 als die bestaat
$pre = Join-Path $proj "tools\switch_prebuild.ps1"
if ((-not $SkipExport) -and (Test-Path $pre)) {
  "voorbereiding: $pre"
  pwsh -NoProfile -File $pre
  if ($LASTEXITCODE -ne 0) { throw "voorbereiding mislukt ($LASTEXITCODE)" }
}

# 0b. mods (zie boven): standaard mee, ontbrekende modellen eerst maken; -NoMods: niet mee
$modsRoot = Join-Path $proj "mods"
if ($SkipExport) {
  if ($NoMods) { "mods: -NoMods doet niets met -SkipExport (game.pck blijft zoals hij is)" }
} elseif ($NoMods) {
  "mods: niet mee (-NoMods)"
} elseif (Test-Path $modsRoot) {
  $list = Join-Path $modsRoot "_mods.json"
  foreach ($m in @(Get-ChildItem $modsRoot -Directory)) {
    $maak = Join-Path $m.FullName "bron\maak_mod.py"
    if ((Test-Path $maak) -and -not ((Test-Path (Join-Path $m.FullName "model")) -and (Test-Path $list))) {
      "mods: $($m.Name) maken ($maak) ..."
      python -I $maak
      if ($LASTEXITCODE -ne 0) { "mods: $($m.Name) niet gemaakt (exit $LASTEXITCODE); de build gaat door zonder dat model" }
    }
  }
  $ids = @(Get-ChildItem $modsRoot -Directory | Where-Object { Test-Path (Join-Path $_.FullName "mod.json") } | ForEach-Object { $_.Name })
  if (Test-Path $list) { "mods: mee ($($ids -join ', '))" }
  else { "mods: geen game\mods\_mods.json (maak_mod.py niet gelukt?): de mod-code gaat mee, maar het spel ziet geen mod" }
}

# -NoMods: exclude_filter van de preset tijdelijk met "mods/*" (alleen voor deze export)
function Set-ExcludeMods([string]$file, [string]$name) {
  $text = [System.IO.File]::ReadAllText($file)
  $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = $text -split "`r?`n"
  $section = ""; $inPreset = $false; $done = $false
  for ($i = 0; $i -lt $lines.Count; $i++) {
    $l = $lines[$i]
    if ($l -match '^\[(.+)\]\s*$') { $section = $Matches[1]; $inPreset = $false; continue }
    if ($section -match '^preset\.\d+$' -and $l -eq "name=`"$name`"") { $inPreset = $true; continue }
    if ($inPreset -and -not $done -and $l -match '^exclude_filter="(.*)"$') {
      $v = $Matches[1]
      $lines[$i] = 'exclude_filter="' + $(if ($v -ne "") { "$v, mods/*" } else { "mods/*" }) + '"'
      $done = $true
    }
  }
  if (-not $done) { throw "-NoMods: exclude_filter van preset '$name' niet gevonden in $file" }
  [System.IO.File]::WriteAllText($file, ($lines -join $nl), (New-Object System.Text.UTF8Encoding($false)))
}

# 1. export
if (-not $SkipExport) {
  "export naar $pck ..."
  $log = Join-Path $out "export.txt"
  $presets = Join-Path $proj "export_presets.cfg"
  $presetsBytes = $null
  try {
    if ($NoMods) {
      $presetsBytes = [System.IO.File]::ReadAllBytes($presets)
      Set-ExcludeMods $presets $preset
      $env:MB_NO_MODS = "1"            # build_bundles.gd (de export-plugin draait hem als kindproces): geen res://mods
    }
    & $godot --headless --path $proj --export-pack $preset $pck *> $log
    $code = $LASTEXITCODE
  } finally {
    if ($null -ne $presetsBytes) { [System.IO.File]::WriteAllBytes($presets, $presetsBytes) }
    Remove-Item Env:MB_NO_MODS -ErrorAction SilentlyContinue
  }
  if ($code -ne 0 -or -not (Test-Path $pck)) { Get-Content $log -Tail 20; throw "export mislukt ($code)" }
  "export klaar: {0:N0} bytes" -f (Get-Item $pck).Length
}

# 2. pakket
"pakket maken ..."
python -I (Join-Path $here "pck_naar_nxpack.py") $pck $out
if ($LASTEXITCODE -ne 0) { throw "pakket maken mislukt" }
python -I (Join-Path $here "nxpack_controle.py") $out | Select-Object -First 3
# project.binary los ernaast (voor de stale-controle op de Switch); en tellen wat er van game/mods in game.pck zit
python -I -c @"
import struct,sys
p=sys.argv[1]
mods=0; lst=False
with open(p,'rb') as f:
    f.read(24); base,=struct.unpack('<Q',f.read(8)); d,=struct.unpack('<Q',f.read(8)); f.seek(d); n,=struct.unpack('<I',f.read(4))
    pb=None
    for _ in range(n):
        ln,=struct.unpack('<I',f.read(4)); path=f.read(ln).rstrip(b'\0'); off,size=struct.unpack('<QQ',f.read(16)); f.read(20)
        if path.startswith(b'res://'): path=path[6:]
        if path==b'project.binary': pb=(off,size)
        if path.startswith(b'mods/'):
            mods+=1; lst=lst or path==b'mods/_mods.json'
    if pb: f.seek(base+pb[0]); open(sys.argv[2],'wb').write(f.read(pb[1]))
print('mods in game.pck: %d bestanden%s' % (mods, ', met mods/_mods.json' if lst else ''))
"@ $pck (Join-Path $out "project.binary")

# Rust-extensies (GDExtension, Android-arm64-build) naast de lader zetten
$extSo = @(Get-ChildItem (Join-Path $proj "bin") -Filter "*.android.arm64.so" -ErrorAction SilentlyContinue)
foreach ($f in $extSo) { Copy-Item $f.FullName (Join-Path $out $f.Name) -Force; "extensie: $($f.Name)" }

# 3. lader uit loader\ (zelf gebouwd)
if ($Nro) {
  $nroFile = Join-Path $here "..\loader\megabonk_nx.nro"
  if (-not (Test-Path $nroFile)) { throw "eerst de lader bouwen: make in loader\" }
  Copy-Item $nroFile (Join-Path $out "megabonk_nx.nro") -Force
}

# 4. SD-kaart
if ($SD) {
  $dst = Join-Path $Drive "switch\megabonk_nx"
  if (-not (Test-Path $Drive)) { throw "SD-kaart $Drive niet gevonden" }
  New-Item -ItemType Directory -Force $dst | Out-Null
  foreach ($f in @("megabonk_nx.nro", "libgodot_android.so", "libc++_shared.so") + @($extSo | ForEach-Object { $_.Name })) {
    Copy-Item (Join-Path $out $f) (Join-Path $dst $f) -Force
  }
  $adir = Join-Path $dst "assets"
  if (Test-Path $adir) {
    # oude losse bestanden weg (alles staat in het pakket); alleen project.binary blijft
    Get-ChildItem $adir -Force | Where-Object { $_.Name -ne "project.binary" } | Remove-Item -Recurse -Force
  } else {
    New-Item -ItemType Directory -Force $adir | Out-Null
  }
  Copy-Item (Join-Path $out "project.binary") (Join-Path $adir "project.binary") -Force
  foreach ($f in @("assets.nxpack", "assets.nxidx")) { Copy-Item (Join-Path $out $f) (Join-Path $dst $f) -Force }
  # Copy-Item houdt de oude datum van de bron: zet hem zelf, project.binary ouder dan het pakket (anders bouwt de
  # Switch het pakket opnieuw, asset_pack_stale)
  $now = Get-Date
  (Get-Item (Join-Path $adir "project.binary")).LastWriteTime = $now.AddMinutes(-10)
  foreach ($f in @("assets.nxpack", "assets.nxidx")) { (Get-Item (Join-Path $dst $f)).LastWriteTime = $now }
  # game.pck gebruikt de lader niet (de apk.pck-route werkt niet); oude kopie weg om ruimte te sparen
  if (Test-Path (Join-Path $dst "game.pck")) { Remove-Item (Join-Path $dst "game.pck") -Force }
  foreach ($t in @("assets.nxpack.tmp", "assets.nxidx.tmp")) { if (Test-Path (Join-Path $dst $t)) { Remove-Item (Join-Path $dst $t) -Force } }
  python -I (Join-Path $here "nxpack_controle.py") $dst | Select-Object -First 3
  "op de SD-kaart: $dst"
}
"klaar in {0:N0} s" -f ((Get-Date) - $t0).TotalSeconds
