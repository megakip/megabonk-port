"""Unity-terreinen (TerrainData) naar een OBJ-mesh voor de Godot-namaak.

Het hoofdmenu (level1, object Background/General/Terrain) staat op een Unity-terrein: een hoogtekaart, geen mesh.
Dit script leest elke TerrainData (hoogtes, maat) en het materiaal van het Terrain-object (m_MaterialTemplate) en schrijft
  game/assets/mb/meshes/terrain_<naam> @<pathID>.obj
met textuurcoördinaten zoals de triplanar terreinshader van het spel (bovenkant: wereld-xz × _BaseScale). X is gespiegeld
zoals overal in de namaak (Unity (x, y, z) -> Godot (-x, y, z)); de driehoeken zijn daarom omgedraaid.
Daarna zet mb_godot_export.py (stap prefabs) een MeshInstance3D onder elk object met een Terrain-component.
Index: "TerrainMesh:<bestand>#<pathID>" en "TerrainMaterial:<bestand>#<pathID>" in assets/mb/asset_index.json.

Gebruik: venv/Scripts/python.exe -I scripts/mb_terrain_export.py [stap]   (stap: elke hoeveelste
hoogtepunt, standaard 2 -> 257 x 257 punten)
"""
import json
import os
import sys
from pathlib import Path

import UnityPy

ROOT = Path(__file__).resolve().parents[1]
GAME = Path(os.environ.get('MEGABONK_DATA') or ROOT / 're' / 'game_21750826' / 'Megabonk_Data')
GODOT = ROOT / 'game'
DATA_MAT = ROOT / 'data' / '_unity' / 'Material'
MAX_H = 32766.0       # Unity TerrainData: hoogtes als int16, 32766 = de volle hoogte


def material_base_scale(mat_name):
    p = DATA_MAT / ('%s.json' % mat_name)
    if p.exists():
        d = json.loads(p.read_text(encoding='utf-8'))
        return float(d.get('floats', {}).get('_BaseScale', 0.04))
    return 0.04


def find_terrain_materials():
    """TerrainData-pathID -> (bestand, material-pathID) uit de Terrain-componenten van de scènes."""
    out = {}
    for scene in sorted(GAME.glob('level*')):
        if scene.suffix:
            continue
        env = UnityPy.load(str(scene))
        f = list(env.files.values())[0]
        ext = [os.path.basename(e.path) for e in f.externals]
        for o in env.objects:
            if o.type.name != 'Terrain':
                continue
            tt = o.read_typetree()
            td = tt['m_TerrainData']
            mt = tt.get('m_MaterialTemplate') or {}
            td_file = ext[td['m_FileID'] - 1] if td['m_FileID'] > 0 else scene.name
            mt_file = ext[mt['m_FileID'] - 1] if mt.get('m_FileID', 0) > 0 else scene.name
            out[(td_file, td['m_PathID'])] = (mt_file, mt.get('m_PathID', 0))
    return out


def export(step):
    mats = find_terrain_materials()
    idx_path = GODOT / 'assets' / 'mb' / 'asset_index.json'
    index = json.loads(idx_path.read_text(encoding='utf-8'))
    for f in sorted(GAME.glob('sharedassets*.assets')):
        env = UnityPy.load(str(f))
        for o in env.objects:
            if o.type.name != 'TerrainData':
                continue
            tt = o.read_typetree()
            hm = tt['m_Heightmap']
            res = int(hm['m_Resolution'])
            sc = hm['m_Scale']
            heights = hm['m_Heights']
            name = tt.get('m_Name', 'terrain')
            mat = mats.get((f.name, o.path_id))
            mat_key = 'Material:%s#%d' % mat if mat else None
            mat_name = None
            if mat_key and mat_key in index:
                mat_name = Path(index[mat_key]).stem.split(' @')[0].removeprefix('m_')
            base = material_base_scale('m_' + mat_name) if mat_name else 0.04
            pts = list(range(0, res, step))
            if pts[-1] != res - 1:
                pts.append(res - 1)
            n = len(pts)
            lines = ['# %s uit %s#%d (mb_terrain_export.py)' % (name, f.name, o.path_id)]
            for r in pts:              # rij = Unity-z
                for c in pts:          # kolom = Unity-x
                    ux, uz = c * sc['x'], r * sc['z']
                    uy = heights[r * res + c] / MAX_H * sc['y']
                    lines.append('v %.4f %.4f %.4f' % (-ux, uy, uz))
            for r in pts:
                for c in pts:
                    lines.append('vt %.5f %.5f' % (c * sc['x'] * base, r * sc['z'] * base))
            # normalen uit de buren (in Unity-ruimte, dan x gespiegeld)
            def h(ri, ci):
                ri = min(max(ri, 0), n - 1); ci = min(max(ci, 0), n - 1)
                return heights[pts[ri] * res + pts[ci]] / MAX_H * sc['y']
            dx = sc['x'] * step
            dz = sc['z'] * step
            for ri in range(n):
                for ci in range(n):
                    gx = (h(ri, ci + 1) - h(ri, ci - 1)) / (2 * dx)
                    gz = (h(ri + 1, ci) - h(ri - 1, ci)) / (2 * dz)
                    nx, ny, nz = -gx, 1.0, -gz
                    ln = (nx * nx + ny * ny + nz * nz) ** 0.5
                    lines.append('vn %.4f %.4f %.4f' % (-nx / ln, ny / ln, nz / ln))
            for ri in range(n - 1):
                for ci in range(n - 1):
                    a = ri * n + ci + 1
                    b = a + 1
                    cc = a + n
                    d = cc + 1
                    # tegen de klok in van boven gezien (x is gespiegeld, dus a -> b -> d), normaal omhoog
                    lines.append('f %d/%d/%d %d/%d/%d %d/%d/%d' % (a, a, a, b, b, b, d, d, d))
                    lines.append('f %d/%d/%d %d/%d/%d %d/%d/%d' % (a, a, a, d, d, d, cc, cc, cc))
            out = GODOT / 'assets' / 'mb' / 'meshes' / ('terrain_%s @%d.obj' % (name.replace(' ', '_'), o.path_id))
            out.write_text('\n'.join(lines) + '\n', encoding='utf-8')
            key = '%s#%d' % (f.name, o.path_id)
            index['TerrainMesh:' + key] = 'res://' + out.relative_to(GODOT).as_posix()
            if mat_key and mat_key in index:
                index['TerrainMaterial:' + key] = index[mat_key]
            print('terrein %s: %d x %d punten, materiaal %s, schaal %.3f -> %s' % (name, n, n, mat_key, base, out.name))
    idx_path.write_text(json.dumps(dict(sorted(index.items())), indent=0), encoding='utf-8')


if __name__ == '__main__':
    export(int(sys.argv[1]) if len(sys.argv) > 1 else 2)
