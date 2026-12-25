"""Static batching van Unity terug uit elkaar: per object zijn stuk van de "Combined Mesh (root: scene)".

Vaste objecten in een scène (bomen, ruïnes in het hoofdmenu) hebben geen eigen mesh meer in de build: Unity voegt ze
samen tot één mesh per scène (punten al in wereldcoördinaten) en elke MeshRenderer tekent een paar submeshes daarvan
(m_StaticBatchInfo: firstSubMesh, subMeshCount). De gewone omzetter vond daarom geen mesh ("missing meshes").
Dit script schrijft per renderer een OBJ met alleen zijn submeshes (x gespiegeld, driehoeken omgedraaid, zoals de
andere OBJ-meshes) naar game/assets/mb/meshes/batch_<scène>_<GameObject-pathID>.obj en zet in de index
"StaticBatch:<scène>#<GameObject-pathID>". mb_godot_export.py (prefabs) maakt daar een MeshInstance3D met
top_level = true van (de punten zijn al wereldcoördinaten).

Gebruik: venv/Scripts/python.exe -I scripts/mb_combined_export.py [scène ...]   (standaard level1)
"""
import json
import os
import sys
from pathlib import Path

import UnityPy
from UnityPy.helpers.MeshHelper import MeshHandler

ROOT = Path(__file__).resolve().parents[1]
GAME = Path(os.environ.get('MEGABONK_DATA') or ROOT / 're' / 'game_21750826' / 'Megabonk_Data')
GODOT = ROOT / 'game'


def export_scene(scene, index):
    env = UnityPy.load(str(GAME / scene))
    meshes = {}
    for o in env.objects:
        if o.type.name == 'Mesh':
            m = o.read()
            if m.m_Name.startswith('Combined Mesh'):
                h = MeshHandler(m)
                h.process()
                meshes[o.path_id] = (m, h, h.get_triangles())
    n = 0
    for o in env.objects:
        if o.type.name != 'MeshRenderer':
            continue
        tt = o.read_typetree()
        sbi = tt.get('m_StaticBatchInfo') or {}
        cnt = int(sbi.get('subMeshCount', 0))
        if cnt <= 0:
            continue
        go = tt['m_GameObject']['m_PathID']
        # de MeshFilter van hetzelfde GameObject wijst naar de combined mesh
        mesh_pid = None
        for o2 in env.objects:
            if o2.type.name == 'MeshFilter':
                t2 = o2.read_typetree()
                if t2['m_GameObject']['m_PathID'] == go:
                    mesh_pid = t2['m_Mesh']['m_PathID']
                    break
        if mesh_pid not in meshes:
            continue
        m, h, tris = meshes[mesh_pid]
        first = int(sbi.get('firstSubMesh', 0))
        used = sorted({i for s in range(first, first + cnt) for t in tris[s] for i in t})
        remap = {old: k + 1 for k, old in enumerate(used)}
        lines = ['# static batch %s GameObject %d, submeshes %d..%d (mb_combined_export.py)' % (scene, go, first, first + cnt - 1)]
        for i in used:
            v = h.m_Vertices[i]
            lines.append('v %.5f %.5f %.5f' % (-v[0], v[1], v[2]))
        for i in used:
            uv = h.m_UV0[i] if h.m_UV0 else (0, 0)
            lines.append('vt %.5f %.5f' % (uv[0], uv[1]))
        for i in used:
            nn = h.m_Normals[i] if h.m_Normals else (0, 1, 0)
            lines.append('vn %.5f %.5f %.5f' % (-nn[0], nn[1], nn[2]))
        for s in range(first, first + cnt):
            lines.append('g sub%d' % (s - first))
            for a, b, c in tris[s]:
                a, b, c = remap[a], remap[b], remap[c]
                # gespiegeld: volgorde omdraaien
                lines.append('f %d/%d/%d %d/%d/%d %d/%d/%d' % (a, a, a, c, c, c, b, b, b))
        out = GODOT / 'assets' / 'mb' / 'meshes' / ('batch_%s_%d.obj' % (scene, go))
        out.write_text('\n'.join(lines) + '\n', encoding='utf-8')
        index['StaticBatch:%s#%d' % (scene, go)] = 'res://' + out.relative_to(GODOT).as_posix()
        n += 1
    print('%s: %d objecten uit %d combined meshes' % (scene, n, len(meshes)))


def main():
    scenes = sys.argv[1:] or ['level1']
    idx_path = GODOT / 'assets' / 'mb' / 'asset_index.json'
    index = json.loads(idx_path.read_text(encoding='utf-8'))
    for sc in scenes:
        export_scene(sc, index)
    idx_path.write_text(json.dumps(dict(sorted(index.items())), indent=0), encoding='utf-8')


if __name__ == '__main__':
    main()
