# Bouwt mb_core voor de Switch: bin\libmb_core.android.arm64.so (release).
#
#   pwsh -NoProfile -File game\native\build_mb_core_android.ps1 [-NoCheck]
#
# De Switch-lader (megabonk-nx) draait de Android-versie van Godot 4.7 en laadt deze .so zelf
# (source/ext_loader.c). Nodig: de Android NDK r27c in C:\Android\ndk\27.2.12479018 en
# "rustup target add aarch64-linux-android". Linker-instellingen: native\.cargo\config.toml.
# Eigen bouwmap (mb_core\target\android), zodat dit niet wacht op een Windows-build die tegelijk loopt.
#
# Daarna controleert het script (tenzij -NoCheck) wat de lader nodig heeft:
#   - alleen relocaties (verwijzingen die de lader invult) van de soorten die so_util.c kent, geen ELF-TLS;
#   - elke geïmporteerde naam staat in de importtabel van de lader (imports.c + ext_loader.c) of in
#     libc++_shared.so. Ontbreekt er een, dan moet de lader die naam eerst leren (k_ext_overrides).
param([switch]$NoCheck)
$ErrorActionPreference = "Stop"
$ndkBin = "C:\Android\ndk\27.2.12479018\toolchains\llvm\prebuilt\windows-x86_64\bin"
$crate = Join-Path $PSScriptRoot "mb_core"
$targetDir = Join-Path $crate "target\android"
$binDir = Join-Path $PSScriptRoot "..\bin"
$out = Join-Path $binDir "libmb_core.android.arm64.so"
$loader = Join-Path $PSScriptRoot "..\..\loader\source"
$cxx = Join-Path $PSScriptRoot "..\..\switch\megabonk_nx\libc++_shared.so"

if (-not (Test-Path "$ndkBin\clang.exe")) { throw "Android NDK niet gevonden: $ndkBin" }

# cargo leest native\.cargo\config.toml alleen als hij vanuit (een map onder) native\ start
Push-Location $crate
try {
  cargo build --release --target aarch64-linux-android --target-dir $targetDir
  if ($LASTEXITCODE -ne 0) { throw "bouwen mislukt ($LASTEXITCODE)" }
} finally { Pop-Location }

New-Item -ItemType Directory -Force $binDir | Out-Null
$so = Join-Path $targetDir "aarch64-linux-android\release\libmb_core.so"
# --strip-unneeded: weg met .symtab en debug-info; .dynsym en de sectiekoppen blijven (die leest de lader)
& "$ndkBin\llvm-strip.exe" --strip-unneeded -o $out $so
if ($LASTEXITCODE -ne 0) { throw "strippen mislukt" }
"klaar: $out ({0:N0} bytes)" -f (Get-Item $out).Length
if ($NoCheck) { return }

# --- controle ---
$bad = 0
$relocs = & "$ndkBin\llvm-readelf.exe" -rW $out | Select-String "R_AARCH64_\w+" -AllMatches |
  ForEach-Object { $_.Matches.Value } | Group-Object | ForEach-Object { "{0} x{1}" -f $_.Name, $_.Count }
"relocaties: " + ($relocs -join ", ")
$known = "R_AARCH64_RELATIVE", "R_AARCH64_GLOB_DAT", "R_AARCH64_JUMP_SLOT", "R_AARCH64_ABS64"
foreach ($r in $relocs) { if ($known -notcontains ($r -split " ")[0]) { "  FOUT: de lader kent $r niet"; $bad++ } }
$phdrs = & "$ndkBin\llvm-readelf.exe" -lW $out
if ($phdrs | Select-String "^\s*TLS\s") { "  FOUT: ELF-TLS (PT_TLS); de lader kent alleen pthread-sleutels"; $bad++ }
$dyn = & "$ndkBin\llvm-readelf.exe" -dW $out
if ($dyn | Select-String "ANDROID_REL") { "  FOUT: ingepakte Android-relocaties (--pack-dyn-relocs)"; $bad++ }
"nodig: " + ((($dyn | Select-String "NEEDED") | ForEach-Object { ($_ -split "\[|\]")[1] }) -join ", ")
$entry = & "$ndkBin\llvm-nm.exe" -D --defined-only $out | Select-String " T gdext_rust_init$"
if (-not $entry) { "  FOUT: gdext_rust_init wordt niet geexporteerd"; $bad++ }

if (Test-Path $loader) {
  $have = @{}
  foreach ($f in "imports.c", "gl_imports.inc", "ext_loader.c") {
    Select-String -Path (Join-Path $loader $f) -Pattern '\{\s*"([A-Za-z_][A-Za-z0-9_]*)"\s*,' -AllMatches |
      ForEach-Object { foreach ($m in $_.Matches) { $have[$m.Groups[1].Value] = 1 } }
  }
  if (Test-Path $cxx) {
    & "$ndkBin\llvm-nm.exe" -D --defined-only $cxx | ForEach-Object { $have[($_ -split " ")[-1]] = 1 }
  }
  $und = & "$ndkBin\llvm-nm.exe" -D --undefined-only $out
  $missing = @()
  foreach ($line in $und) {
    $parts = $line.Trim() -split "\s+"
    $name = ($parts[-1] -split "@")[0]
    if (-not $have.ContainsKey($name)) { $missing += ("{0} ({1})" -f $name, ($(if ($parts[0] -eq "w") { "zwak, mag ontbreken" } else { "MOET erbij" }))) }
  }
  "imports: {0}, waarvan niet in de lader: {1}" -f $und.Count, $missing.Count
  foreach ($m in $missing) { "  $m"; if ($m -like "*MOET*") { $bad++ } }
} else {
  "(lader-bron $loader niet gevonden: imports niet gecontroleerd)"
}
if ($bad) { throw "$bad probleem/problemen voor de Switch-lader (zie boven)" }
"controle goed: de Switch-lader kan deze .so laden"
