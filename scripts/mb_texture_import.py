"""Zet de import-instellingen van de omgezette texturen gelijk aan het origineel (filter en mipmaps).

Het origineel gebruikt voor bijna alle texturen FilterMode Point (scherpe, blokkerige pixels); ongeveer de helft heeft
mipmaps. De Godot-namaak had overal "geen mipmaps" en de shaders filterden lineair (wazig van dichtbij).

Stap 1 leest elke Texture2D uit de spelbestanden (filter, mipmaps) en schrijft data/_unity/texture_settings.json.
Stap 2 zet in game/assets/mb/{textures,sprites}/*.png.import `mipmaps/generate` en schrijft een lijst van
texturen met FilterMode Bilinear/Trilinear (die blijven lineair; de rest wordt in de shaders nearest).
Daarna in Godot: `godot --headless --path game --import` om opnieuw te importeren.

Gebruik: venv/Scripts/python.exe -I scripts/mb_texture_import.py [--skip-read]
"""
import glob
import json
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]                       # megabonk/
GAME = Path(os.environ.get('MEGABONK_DATA') or ROOT / 're' / 'game_21750826' / 'Megabonk_Data')
OUT = ROOT / 'data' / '_unity' / 'texture_settings.json'
GODOT = ROOT / 'game'


def read_settings():
    import UnityPy
    res = {}
    files = sorted(glob.glob(str(GAME / '*.assets'))) + sorted(glob.glob(str(GAME / 'level*')))
    for f in files:
        if f.endswith('.resS'):
            continue
        env = UnityPy.load(f)
        for o in env.objects:
            if o.type.name != 'Texture2D':
                continue
            try:
                tt = o.read_typetree()
            except Exception:
                continue
            ts = tt.get('m_TextureSettings', {})
            res['%s @%d' % (tt.get('m_Name', ''), o.path_id)] = {
                'filter': ts.get('m_FilterMode', 1), 'mips': int(tt.get('m_MipCount', 1)) > 1,
                'wrap': ts.get('m_WrapU', 0), 'w': tt.get('m_Width', 0), 'h': tt.get('m_Height', 0),
                'file': os.path.basename(f)}
        print('gelezen', os.path.basename(f), len(res), flush=True)
    OUT.write_text(json.dumps(res, indent=0, sort_keys=True), encoding='utf-8')
    return res


def patch_imports(settings):
    changed = 0
    linear = []
    for folder in ('textures', 'sprites'):
        for imp in (GODOT / 'assets' / 'mb' / folder).glob('*.png.import'):
            key = imp.name[:-len('.png.import')]
            s = settings.get(key)
            if s is None:
                continue
            if s['filter'] != 0:
                linear.append('res://assets/mb/%s/%s.png' % (folder, key))
            txt = imp.read_text(encoding='utf-8')
            want = 'mipmaps/generate=%s' % ('true' if s['mips'] else 'false')
            new = re.sub(r'mipmaps/generate=(true|false)', want, txt)
            if new != txt:
                imp.write_text(new, encoding='utf-8')
                changed += 1
    (GODOT / 'data' / 'texture_linear.json').write_text(json.dumps(sorted(linear), indent=0), encoding='utf-8')
    print('import-bestanden aangepast:', changed, '| lineaire texturen:', len(linear))


def main():
    if '--skip-read' in sys.argv and OUT.exists():
        settings = json.loads(OUT.read_text(encoding='utf-8'))
    else:
        settings = read_settings()
    pts = sum(1 for v in settings.values() if v['filter'] == 0)
    print('texturen:', len(settings), '| Point:', pts, '| met mipmaps:', sum(1 for v in settings.values() if v['mips']))
    patch_imports(settings)


if __name__ == '__main__':
    main()
