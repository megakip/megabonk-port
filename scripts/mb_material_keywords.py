"""Shader-keywords per materiaal (m_ValidKeywords / m_InvalidKeywords / m_ShaderKeywords) naar
data/_unity/material_keywords.json: {"<bestand>#<pathID>": {"shader": "<naam>", "keywords": [...]}}.
De keywords kiezen de shadervariant (b.v. MK Toon: _MK_LIGHT_CEL, _MK_OUTLINE_HULL_CLIP, _MK_ALPHA_CLIPPING);
mb_godot_export.py (stap materials) gebruikt ze. Gebruik: venv/Scripts/python.exe -I scripts/mb_material_keywords.py
"""
import json
import os
from pathlib import Path

import UnityPy

ROOT = Path(__file__).resolve().parents[1]
GAME = Path(os.environ.get('MEGABONK_DATA') or ROOT / 're' / 'game_21750826' / 'Megabonk_Data')
FILES = ['globalgamemanagers.assets', 'resources.assets'] + sorted(p.name for p in GAME.glob('sharedassets*.assets')) \
    + sorted(p.name for p in GAME.glob('level*') if not p.suffix)


def main():
    shader_names = {}
    out = {}
    envs = {}
    for f in FILES:
        envs[f] = UnityPy.load(str(GAME / f))
        for o in envs[f].objects:
            if o.type.name == 'Shader':
                try:
                    shader_names[(f, o.path_id)] = o.read_typetree().get('m_ParsedForm', {}).get('m_Name', '')
                except Exception:
                    pass
    for f, env in envs.items():
        sf = list(env.files.values())[0]
        ext = [Path(e.path).name for e in sf.externals]
        for o in env.objects:
            if o.type.name != 'Material':
                continue
            tt = o.read_typetree()
            kws = list(tt.get('m_ValidKeywords') or [])
            if not kws and tt.get('m_ShaderKeywords'):
                kws = tt['m_ShaderKeywords'].split()
            sh = tt.get('m_Shader', {})
            sfile = ext[sh['m_FileID'] - 1] if sh.get('m_FileID', 0) > 0 and sh['m_FileID'] - 1 < len(ext) else f
            out['%s#%d' % (f, o.path_id)] = {'name': tt.get('m_Name', ''),
                                             'shader': shader_names.get((sfile, sh.get('m_PathID', 0)), ''),
                                             'keywords': sorted(kws)}
    p = ROOT / 'data' / '_unity' / 'material_keywords.json'
    p.write_text(json.dumps(out, indent=0, sort_keys=True), encoding='utf-8')
    print('%d materialen -> %s' % (len(out), p))


if __name__ == '__main__':
    main()
