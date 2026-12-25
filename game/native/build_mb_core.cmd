@echo off
rem Bouwt de Rust-kern van de vijanden (native\mb_core, Rust + godot-rust) naar ..\bin\mb_core.windows.x86_64.dll.
rem Nodig: Rust (https://rustup.rs, de standaard MSVC-toolchain). De eerste keer haalt cargo de godot-crate (~3 min).
rem Een draaiend spel houdt zijn oude DLL vast: die gaat naar mb_core\target\old (dat mag van Windows), en het spel
rem neemt de nieuwe bij de volgende start.
rem Android/arm64 (Switch-lader): zie README.md "Rust-kern (mb_core)"; dat bestand heet bin\libmb_core.android.arm64.so.
setlocal
set GODOT=C:\Godot\Godot_v4.7.2-stable_win64_console.exe
set HERE=%~dp0
set PROJECT=%HERE%..
set OUT=%PROJECT%\bin\mb_core.windows.x86_64.dll

pushd "%HERE%mb_core"
cargo build --release
if errorlevel 1 (
  popd
  echo Bouwen mislukt.
  exit /b 1
)
popd

if not exist "%PROJECT%\bin" mkdir "%PROJECT%\bin"
if exist "%OUT%" (
  if not exist "%HERE%mb_core\target\old" mkdir "%HERE%mb_core\target\old"
  move /y "%OUT%" "%HERE%mb_core\target\old\mb_core_%RANDOM%%RANDOM%.dll" >nul
)
copy /y "%HERE%mb_core\target\release\mb_core.dll" "%OUT%" >nul
if errorlevel 1 (
  echo Kopieren naar bin\mb_core.windows.x86_64.dll mislukt.
  exit /b 1
)
echo bin\mb_core.windows.x86_64.dll is klaar.

rem Godot kent een extensie pas als het project geimporteerd is (.godot\extension_list.cfg); de editor doet dat zelf.
findstr /c:"mb_core.gdextension" "%PROJECT%\.godot\extension_list.cfg" >nul 2>nul
if errorlevel 1 (
  if exist "%GODOT%" (
    echo Project importeren zodat Godot de extensie kent...
    "%GODOT%" --headless --path "%PROJECT%" --import >nul 2>nul
  ) else (
    echo Open het project een keer in de Godot-editor, dan kent Godot de extensie.
  )
)
endlocal
