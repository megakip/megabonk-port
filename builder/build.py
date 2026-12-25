"""Makes the Switch files of the Megabonk port from the player's own copy of the game.

MAKE-SWITCH-FILES.bat starts this through setup.ps1. Options (all of them optional):
  --game <folder>   the folder with Megabonk.exe (normally found through Steam)
  --out <folder>    where the result goes (normally SD-CARD, next to the .bat)
  --again           forget earlier progress and do every step again

Every step writes a log in work/logs and is skipped the next time once it is done, so a stopped run can simply be started again.
"""
import concurrent.futures as cf
import hashlib, json, os, re, shutil, struct, subprocess, sys, threading, time, urllib.request, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / 'builder'
TOOLS, WORK, GAME_DIR = ROOT / 'tools', ROOT / 'work', ROOT / 'game'
LOGS, DONE, NX = WORK / 'logs', WORK / 'done', WORK / 'nx'
MB = GAME_DIR / 'assets/mb'
APP = '3405340'
HELP = 'https://github.com/megakip/megabonk-port/issues'

# name: (url, checksum, what to keep: None = everything, else a pattern for the names in the zip)
DOWNLOADS = {
    'dotnet': ('https://builds.dotnet.microsoft.com/dotnet/aspnetcore/Runtime/10.0.16/aspnetcore-runtime-10.0.16-win-x64.zip',
               'f269067d5c062825b6fde8a098fe04454827dc33f61a553214526b436199d717dd800e601e4c357deb49662614ce30a1cc7e809b6d12ee0e6c8bacf94beb6c8f', None),
    'inspector': ('https://github.com/LukeFZ/Il2CppInspectorRedux/releases/download/2026.2/Il2CppInspectorRedux.CLI-win-x64.zip',
                  '65c697bf79e03f1d530f98db5efd77b88831109cb7e91513bf132e56571358ef', None),
    'assetstudio': ('https://github.com/aelurum/AssetStudioMod/releases/download/v0.19.0/AssetStudioModCLI_net472_win32_64.zip',
                    'cad5b9e2084dda85007012f94c6d3ad1944ba153796c4e80027792d0ba7be285', None),
    'ffmpeg': ('https://github.com/GyanD/codexffmpeg/releases/download/8.1.2/ffmpeg-8.1.2-essentials_build.zip',
               'db580001caa24ac104c8cb856cd113a87b0a443f7bdf47d8c12b1d740584a2ec', r'(ffmpeg|ffprobe)\.exe$|LICENSE'),
    'godot': ('https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip',
              '731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953', None),
    'godot-switch': ('https://github.com/godotengine/godot/releases/download/4.7.2-stable/godot-lib.4.7.2.stable.template_release.aar',
                     '8791eecfe7c96a4de2d188a0bccfe9b83b92589a5a6825847473416a990e8629', r'^jni/arm64-v8a/.*\.so$'),
}
PNG_IMPORT = '''[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="res://%s"

[params]

mipmaps/generate=false
detect_3d/compress_to=1
'''


class Stop(Exception):
    """A problem to show to the player as it is."""


T0 = time.time()
say_lock = threading.Lock()


def say(msg):
    with say_lock:
        t = int(time.time() - T0)
        print('[%2d:%02d] %s' % (t // 60, t % 60, msg), flush=True)


# ------------------------------------------------------------------------------------------------ the game
def steam_libraries():
    import winreg
    roots = []
    for hive, key, name in ((winreg.HKEY_CURRENT_USER, r'Software\Valve\Steam', 'SteamPath'),
                            (winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\WOW6432Node\Valve\Steam', 'InstallPath')):
        try:
            with winreg.OpenKey(hive, key) as k:
                roots.append(Path(winreg.QueryValueEx(k, name)[0]))
        except OSError:
            pass
    libs = list(roots)
    for r in roots:
        vdf = r / 'steamapps/libraryfolders.vdf'
        if vdf.exists():
            libs += [Path(p.replace('\\\\', '\\')) for p in re.findall(r'"path"\s+"([^"]+)"', vdf.read_text(encoding='utf-8', errors='replace'))]
    return libs


def find_game(given):
    if given:
        p = Path(given.strip('" '))
        p = p.parent if p.name.lower() in ('megabonk_data', 'megabonk.exe') else p
        if not (p / 'Megabonk_Data').is_dir():
            raise Stop('There is no Megabonk in this folder: %s' % p)
        return p
    for lib in steam_libraries():
        acf = lib / 'steamapps' / ('appmanifest_%s.acf' % APP)
        name = 'Megabonk'
        if acf.exists():
            m = re.search(r'"installdir"\s+"([^"]+)"', acf.read_text(encoding='utf-8', errors='replace'))
            name = m.group(1) if m else name
        p = lib / 'steamapps/common' / name
        if (p / 'Megabonk_Data').is_dir():
            return p
    print('\nMegabonk was not found through Steam.')
    print('Drag the folder with Megabonk.exe onto this window and press Enter:')
    try:
        given = input('> ').strip()
    except EOFError:
        given = ''
    if not given:
        raise Stop('Install Megabonk with Steam first, then start this again.')
    return find_game(given)


def check_game(game):
    v = json.loads((HERE / 'game_version.json').read_text(encoding='utf-8'))
    wrong = [n for n, size in v['size'].items() if not (game / n).exists() or (game / n).stat().st_size != size]
    wrong += [n for n, h in v['sha256'].items() if not (game / n).exists() or sha(game / n, 'sha256') != h]
    if wrong:
        raise Stop('Your Megabonk is a different version than this program knows (Steam build %s), or files are changed.\n'
                   'In Steam: right-click Megabonk > Properties > Installed Files > Verify integrity of game files. Then start this again.\n'
                   'Still stopping? Then the game got an update that this program does not support yet. Tell me: %s\n'
                   'Different: %s' % (v['build'], HELP, ', '.join(wrong[:5])))


# ------------------------------------------------------------------------------------------------ tools
def sha(path, kind):
    h = hashlib.new(kind)
    with open(path, 'rb') as f:
        while b := f.read(1 << 20):
            h.update(b)
    return h.hexdigest()


def get_tool(name):
    url, check, keep = DOWNLOADS[name]
    dst = TOOLS / name
    if (dst / 'ready.txt').exists() and (dst / 'ready.txt').read_text() == check:
        return
    shutil.rmtree(dst, ignore_errors=True)
    tmp = TOOLS / (name + '.zip')
    for attempt in range(3):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': 'megabonk-port-builder'})
            with urllib.request.urlopen(req, timeout=60) as r, open(tmp, 'wb') as f:
                shutil.copyfileobj(r, f, 1 << 20)
            if sha(tmp, 'sha512' if len(check) == 128 else 'sha256') == check:
                break
            err = 'the file is damaged'
        except OSError as e:
            err = str(e)
        time.sleep(3)
    else:
        raise Stop('Could not download %s (%s).\nCheck the internet connection and start this again.\n%s' % (name, err, url))
    with zipfile.ZipFile(tmp) as z:
        z.extractall(dst, [n for n in z.namelist() if not keep or re.search(keep, n)])
    tmp.unlink()
    (dst / 'ready.txt').write_text(check)


def tool(name, pattern):
    hits = sorted((TOOLS / name).rglob(pattern))
    if not hits:
        raise Stop('A tool is missing: %s. Delete the folder %s and start this again.' % (pattern, TOOLS / name))
    return str(hits[0])


# ------------------------------------------------------------------------------------------------ steps
def run(step, cmd, env=None, ok=(0,), cwd=ROOT):
    log = LOGS / (step + '.txt')
    with open(log, 'ab') as f:
        f.write(('\n> %s\n' % ' '.join(map(str, cmd))).encode('utf-8'))
        f.flush()
        code = subprocess.run([str(c) for c in cmd], cwd=cwd, stdout=f, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                              env={**os.environ, **(env or {})}).returncode
    if code not in ok:
        raise Stop('Step "%s" failed (code %s). The log is here:\n%s\nStart this again to retry. If it fails again, send me that log: %s'
                   % (step, code, log, HELP))


class Builder:
    def __init__(self, game, out):
        self.data, self.out = game / 'Megabonk_Data', out
        self.env = {'MEGABONK_DATA': str(self.data), 'PYTHONUTF8': '1'}

    def py(self, step, script, *args):
        run(step, [sys.executable, '-I', '-X', 'utf8', ROOT / script, *args], self.env)

    # -- reading the game
    def tools(self):
        TOOLS.mkdir(exist_ok=True)
        with cf.ThreadPoolExecutor(3) as ex:
            for f in [ex.submit(get_tool, n) for n in DOWNLOADS]:
                f.result()
        self.env['MEGABONK_FFMPEG'] = tool('ffmpeg', 'ffmpeg.exe')

    def types(self):
        d = str(TOOLS / 'dotnet')
        run('types', [tool('inspector', 'Il2CppInspector.Redux.CLI.exe'), 'process', self.data.parent / 'GameAssembly.dll',
                      self.data / 'il2cpp_data/Metadata/global-metadata.dat', '-o', ROOT / 're/inspector', '-s',
                      '--unity-version', '2023.2.22f1'],
            {'DOTNET_ROOT': d, 'DOTNET_ROOT_X64': d, 'DOTNET_CLI_TELEMETRY_OPTOUT': '1'})

    def rules(self):
        self.py('rules', 'scripts/mb_dump_data.py', '--components')

    def scenes(self):
        self.py('scenes', 'scripts/mb_dump_unity.py')
        self.py('scenes', 'scripts/mb_material_keywords.py')

    def files(self):
        exe = tool('assetstudio', 'AssetStudioModCLI.exe')
        run('files', [exe, self.data, '-m', 'export', '-t', 'tex2d,sprite,textAsset,font,audio,video,mesh', '-g', 'type',
                      '-f', 'assetName_pathID',
                      '--max-export-tasks', '1',        # with more at a time it sometimes swaps two pictures
                      '-o', ROOT / 'assets/export'])

    def figures(self):
        run('figures', [tool('assetstudio', 'AssetStudioModCLI.exe'), self.data, '-m', 'animator', '--fbx-animation', 'auto',
                        '-o', ROOT / 'assets/models'])

    # -- making the Godot project
    def convert(self):
        self.py('convert', 'scripts/mb_mesh_bounds.py')
        self.py('convert', 'scripts/mb_godot_export.py', '--only', 'data,textures,meshes,materials,models,fonts,audio')
        self.py('convert', 'scripts/mb_terrain_export.py')
        self.py('convert', 'scripts/mb_combined_export.py')
        self.py('convert', 'scripts/mb_godot_export.py', '--only', 'prefabs')
        for kind in ('textures', 'sprites'):
            for p in (MB / kind).glob('*.png'):
                imp = p.with_name(p.name + '.import')
                if not imp.exists():
                    imp.write_text(PNG_IMPORT % p.relative_to(GAME_DIR).as_posix(), encoding='utf-8', newline='\n')
        self.py('convert', 'scripts/mb_texture_import.py')

    def effects(self):
        self.py('effects', 'scripts/mb_fx_export.py')

    def animations(self):
        self.py('animations', 'scripts/mb_clip_euler.py')

    def sounds(self):
        self.py('sounds', 'scripts/mb_prefab_audio.py')
        shutil.copy2(ROOT / 'data/_audio/prefab_audio.json', GAME_DIR / 'data/prefab_audio.json')
        self.py('sounds', 'scripts/mb_audio_wav.py', '--ffmpeg', self.env['MEGABONK_FFMPEG'])

    def sky(self):
        self.py('sky', 'builder/sky.py', self.data)

    def menus(self):
        self.py('menus', 'builder/menus.py')
        self.py('menus', 'scripts/mb_ui_prestatie_melding.py')

    # -- making the Switch files
    def godot(self, step, *args):
        exe = tool('godot', '*_console.exe')
        (Path(exe).parent / '_sc_').touch()                # keep the settings of this Godot in its own folder
        run(step, [exe, '--headless', '--path', GAME_DIR, *args], {'MB_NO_MODS': '1'})

    def godot_import(self):
        shutil.copyfile(HERE / 'switch/libmb_core.android.arm64.so', GAME_DIR / 'bin/libmb_core.android.arm64.so')
        self.godot('import', '--import')

    def pack(self):
        NX.mkdir(parents=True, exist_ok=True)
        pck = NX / 'game.pck'
        pck.unlink(missing_ok=True)
        self.godot('pack', '--export-pack', 'Switch (NX-lader)', pck)
        if not pck.exists():
            raise Stop('Godot did not make the game file. The log is here:\n%s' % (LOGS / 'pack.txt'))
        self.py('pack', 'switch/pck_naar_nxpack.py', pck, NX)
        self.py('pack', 'switch/nxpack_controle.py', NX)
        (NX / 'project.binary').write_bytes(from_pck(pck, b'project.binary'))
        pck.unlink()

    def card(self):
        dst = self.out / 'switch/megabonk_nx'
        (dst / 'assets').mkdir(parents=True, exist_ok=True)
        for p in sorted((HERE / 'switch').iterdir()):
            shutil.copyfile(p, dst / p.name)
        for name in ('libgodot_android.so', 'libc++_shared.so'):
            shutil.copyfile(tool('godot-switch', name), dst / name)
        for name in ('assets.nxpack', 'assets.nxidx'):
            shutil.copyfile(NX / name, dst / name)
        # the loader wants project.binary to be older than the pack
        pb = dst / 'assets/project.binary'
        shutil.copyfile(NX / 'project.binary', pb)
        old = time.time() - 3 * 86400
        os.utime(pb, (old, old))


def from_pck(pck, wanted):
    with open(pck, 'rb') as f:
        f.seek(24)
        base, start = struct.unpack('<QQ', f.read(16))
        f.seek(start)
        for _ in range(struct.unpack('<I', f.read(4))[0]):
            path = f.read(struct.unpack('<I', f.read(4))[0]).rstrip(b'\0')
            off, size = struct.unpack('<QQ', f.read(16))
            f.read(20)
            if path.removeprefix(b'res://') == wanted:
                f.seek(base + off)
                return f.read(size)
    raise Stop('%s is missing in the game file.' % wanted.decode())


# step: (what the player sees, steps that must be done first)
STEPS = {
    'tools': ('Getting the tools (about 500 MB, only the first time)', ()),
    'types': ('Reading how the game stores its data', ('tools',)),
    'rules': ('Reading weapons, enemies, items and rules', ('types',)),
    'scenes': ('Reading levels and menus', ('tools',)),
    'files': ('Taking pictures, sounds and shapes out of the game', ('tools',)),
    'figures': ('Taking characters and their movements out of the game', ('tools',)),
    'convert': ('Converting everything for the port', ('rules', 'scenes', 'files', 'figures')),
    'effects': ('Converting the effects', ('convert',)),
    'animations': ('Converting the animations', ('convert',)),
    'sounds': ('Converting the sounds', ('convert',)),
    'sky': ('Making the skies', ('convert',)),
    'menus': ('Putting the menus together', ('convert',)),
    'godot_import': ('Loading everything into Godot', ('effects', 'animations', 'sounds', 'sky', 'menus')),
    'pack': ('Packing the game for the Switch', ('godot_import',)),
    'card': ('Putting the files for the SD card in place', ('pack',)),
}


def main():
    args = sys.argv[1:]
    opt = lambda n: args[args.index(n) + 1] if n in args else None
    print('\nMegabonk for Switch\n===================')
    print('This makes the Switch files from your own copy of Megabonk. You can keep using your PC.\n')
    if not (HERE / 'switch/megabonk_nx.nro').exists():
        raise Stop('This is only the source code. Download megabonk-switch-builder.zip instead:\n'
                   'https://github.com/megakip/megabonk-port/releases/latest')
    game = find_game(opt('--game'))
    say('Found Megabonk: %s' % game)
    check_game(game)
    if '--again' in args:
        for p in (DONE, NX, ROOT / 'data', ROOT / 'assets', ROOT / 're', GAME_DIR / 'assets', GAME_DIR / 'data', GAME_DIR / '.godot'):
            shutil.rmtree(p, ignore_errors=True)
    for p in (LOGS, DONE):
        p.mkdir(parents=True, exist_ok=True)
    free = shutil.disk_usage(ROOT).free
    if free < 6e9 and not (DONE / 'pack').exists():
        raise Stop('There is not enough room on this drive: 6 GB is needed, %.1f GB is free.' % (free / 1e9))
    out = Path(opt('--out') or ROOT / 'SD-CARD').resolve()
    b = Builder(game, out)
    always = {'tools', 'card'}
    done = {s for s in STEPS if s not in always and (DONE / s).exists()}
    todo = [s for s in STEPS if s not in done]
    failed = None
    running = {}
    with cf.ThreadPoolExecutor(3) as ex:
        while todo or running:
            for s in list(todo):
                if not failed and len(running) < 3 and all(d in done for d in STEPS[s][1]):
                    todo.remove(s)
                    say('%2d/%d  %s...' % (list(STEPS).index(s) + 1, len(STEPS), STEPS[s][0]))
                    (LOGS / (s + '.txt')).unlink(missing_ok=True)
                    running[ex.submit(getattr(b, s))] = (s, time.time())
            if not running:
                break
            for f in cf.wait(running, return_when=cf.FIRST_COMPLETED)[0]:
                s, t = running.pop(f)
                if f.exception():
                    failed = failed or f.exception()
                    continue
                done.add(s)
                (DONE / s).write_text('%.0f s\n' % (time.time() - t))
                say('       done: %s (%.0f s)' % (STEPS[s][0], time.time() - t))
    if failed:
        raise failed
    print('\nREADY!\n')
    print('1. Put the SD card of your Switch in this PC.')
    print('2. Copy the folder "switch" from here to the SD card (say yes to merging):\n   %s' % out)
    print('3. Put the card back. Hold R while you start any game, and pick Megabonk in the homebrew menu.\n')
    if '--quiet' not in args:
        os.startfile(out)


if __name__ == '__main__':
    try:
        main()
    except Stop as e:
        print('\nSTOPPED: %s' % e)
        sys.exit(1)
    except KeyboardInterrupt:
        print('\nStopped. Start this again to go on where it was.')
        sys.exit(1)
