"""Grenzen (Mesh.m_LocalAABB) van de vijand-meshes naar data/mesh_bounds.json.

Gebruik:
  venv/Scripts/python.exe -I scripts/mb_mesh_bounds.py [--game <Megabonk_Data>] [--data data]

Enemy.InitEnemy leest Renderer.bounds van het eerste beeld (AnimatedMesh.SetAnimation: Animations[0], mesh 0) voor
meshHeight, de hoogte van de capsule en de plek van het model [B]. Unity neemt daarvoor de opgeslagen m_LocalAABB van de
mesh, en die is bij de gebakken animatie-meshes groter dan de punten zelf (GoblinNormal: halve hoogte 2,036 tegen 1,919;
gemeten meshHeight GoblinWeak 4,478 m [M] log_enemies). De namaak (game/scripts/enemies/enemy_types.gd) rekende
de grenzen uit de punten. Uitvoer: {"Mesh:<naam>@<bestand>#<pathID>": {"c": [x, y, z], "e": [x, y, z]}} in Unity-assen,
voor beeld 0 van elke animatie. mb_godot_export.py kopieert het mee naar game/data/.
"""
import glob, json, os, sys
import UnityPy

GAME = os.environ.get('MEGABONK_DATA') or r'C:\Program Files (x86)\Steam\steamapps\common\Megabonk\Megabonk_Data'
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def opt(name, default):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default


def main():
    game = opt('--game', GAME)
    data = opt('--data', os.path.join(HERE, 'data'))
    want = {}                                       # (bestand, pathID) -> verwijzing
    for p in glob.glob(os.path.join(data, 'AnimatedMeshScriptableObject', '*.json')):
        d = json.load(open(p, encoding='utf-8'))
        for an in d.get('Animations') or []:
            meshes = an.get('Meshes') or []
            if not meshes or not isinstance(meshes[0], str) or '@' not in meshes[0]:
                continue
            f, pid = meshes[0].split('@', 1)[1].split('#')
            want[(f, int(pid))] = meshes[0]
    out = {}
    for f in sorted({f for f, _ in want}):
        env = UnityPy.load(os.path.join(game, f))
        for obj in env.objects:
            if obj.type.name != 'Mesh' or (f, obj.path_id) not in want:
                continue
            aabb = obj.read().m_LocalAABB
            c, e = aabb.m_Center, aabb.m_Extent
            out[want[(f, obj.path_id)]] = {'c': [round(c.x, 5), round(c.y, 5), round(c.z, 5)],
                                           'e': [round(e.x, 5), round(e.y, 5), round(e.z, 5)]}
    dst = os.path.join(data, 'mesh_bounds.json')
    json.dump(dict(sorted(out.items())), open(dst, 'w', encoding='utf-8'), indent=1)
    print('mesh_bounds: %d van %d meshes -> %s' % (len(out), len(want), dst))


if __name__ == '__main__':
    main()
