# Dump the Unity side of Megabonk that mb_dump_data.py leaves out: project settings, scene and prefab hierarchies
# (GameObjects with their components and key values), physics materials, animator controllers and animation clips
# (length, loop, events). Read-only on the game files; nothing is started.
#   venv/Scripts/python.exe -I scripts/mb_dump_unity.py [--game <Megabonk_Data>] [--out data]
# Output:
#   data/_settings/<Manager>.json        TimeManager, PhysicsManager, TagManager, BuildSettings, InputManager, ...
#   data/_hierarchy/<file>/<root>.json   one file per root GameObject (scenes level0-4 and prefabs in sharedassets*)
#   data/_hierarchy/_index.json          file -> scene name (BuildSettings) and its roots
#   data/_unity/<Type>/<name>.json       PhysicMaterial, AnimatorController, AnimationClip (curves left out), Material
# MonoBehaviours in a hierarchy are listed by class with "_source" = the same "<file>#<pathID>" as their JSON in
# data/_components/<Class>/ (made by mb_dump_data.py --components).
import json, os, re, sys, time
from collections import defaultdict
from pathlib import Path
import UnityPy

ROOT = Path(__file__).resolve().parent.parent
GAME = os.environ.get('MEGABONK_DATA') or r'C:\Program Files (x86)\Steam\steamapps\common\Megabonk\Megabonk_Data'
BAD = re.compile(r'[<>:"/\\|?*]')
SETTINGS = ('TimeManager', 'PhysicsManager', 'TagManager', 'BuildSettings', 'InputManager', 'QualitySettings',
            'AudioManager', 'NavMeshProjectSettings', 'GraphicsSettings', 'PlayerSettings', 'MonoManager')
# key fields kept per built-in component type (everything else is visual noise for the blueprint)
KEEP = {
    'Rigidbody': ['m_Mass', 'm_Drag', 'm_AngularDrag', 'm_UseGravity', 'm_IsKinematic', 'm_Interpolate',
                  'm_Constraints', 'm_CollisionDetection', 'm_CenterOfMass', 'm_ImplicitCom', 'm_IncludeLayers',
                  'm_ExcludeLayers'],
    'CapsuleCollider': ['m_IsTrigger', 'm_Enabled', 'm_Material', 'm_Center', 'm_Radius', 'm_Height', 'm_Direction'],
    'SphereCollider': ['m_IsTrigger', 'm_Enabled', 'm_Material', 'm_Center', 'm_Radius'],
    'BoxCollider': ['m_IsTrigger', 'm_Enabled', 'm_Material', 'm_Center', 'm_Size'],
    'MeshCollider': ['m_IsTrigger', 'm_Enabled', 'm_Material', 'm_Convex', 'm_Mesh'],
    'TerrainCollider': ['m_IsTrigger', 'm_Enabled', 'm_Material', 'm_TerrainData'],
    'CharacterController': ['m_Height', 'm_Radius', 'm_SlopeLimit', 'm_StepOffset', 'm_SkinWidth', 'm_Center'],
    'Camera': ['m_Enabled', 'field of view', 'near clip plane', 'far clip plane', 'orthographic', 'm_Depth',
               'm_CullingMask'],
    'Light': ['m_Enabled', 'm_Type', 'm_Color', 'm_Intensity', 'm_Range', 'm_SpotAngle', 'm_Shadows'],
    'AudioSource': ['m_Enabled', 'm_audioClip', 'm_Volume', 'm_Pitch', 'Loop', 'm_PlayOnAwake', 'MinDistance',
                    'MaxDistance', 'panLevelCustomCurve', 'OutputAudioMixerGroup'],
    'Animator': ['m_Enabled', 'm_Controller', 'm_Avatar', 'm_ApplyRootMotion', 'm_UpdateMode', 'm_CullingMode'],
    'NavMeshObstacle': ['m_Enabled', 'm_Shape', 'm_Center', 'm_Extents', 'm_Carve'],
    'MeshFilter': ['m_Mesh'],
    'MeshRenderer': ['m_Enabled', 'm_Materials'],
    'SkinnedMeshRenderer': ['m_Enabled', 'm_Mesh', 'm_Materials', 'm_RootBone'],
    'ParticleSystem': ['lengthInSec', 'looping', 'prewarm', 'playOnAwake'],
    'TrailRenderer': ['m_Time'],
    'LineRenderer': [],
    'VideoPlayer': ['m_VideoClip'],
    'Terrain': ['m_TerrainData'],
}
CLIP_KEEP = ['m_Name', 'm_Legacy', 'm_SampleRate', 'm_WrapMode', 'm_Events', 'm_MuscleClipSize']


class UnityDumper:
    def __init__(self, game, out):
        t0 = time.time()
        self.out = out
        self.env = UnityPy.load(game)
        self.files = {}
        self._collect(self.env.files)
        self.names, self.scripts = {}, {}
        print('loaded %d files in %.0f s' % (len(self.files), time.time() - t0), flush=True)

    def _collect(self, files):
        for name, f in files.items():
            if isinstance(getattr(f, 'objects', None), dict):
                self.files[os.path.basename(name).lower()] = f
            if isinstance(getattr(f, 'files', None), dict):
                self._collect(f.files)

    def file_of(self, af, file_id):
        if file_id == 0:
            return af
        try:
            ext = af.externals[file_id - 1].path
        except IndexError:
            return None
        return self.files.get(os.path.basename(ext.replace('\\', '/')).lower())

    def obj(self, af, ptr):
        f = self.file_of(af, ptr['m_FileID'])
        if f is None or ptr['m_PathID'] not in f.objects:
            return None
        return f.objects[ptr['m_PathID']]

    def script_class(self, o):
        head = o.parse_monobehaviour_head()
        key = (o.assets_file.name, head.m_Script.m_FileID, head.m_Script.m_PathID)
        if key not in self.scripts:
            try:
                s = head.m_Script.deref_parse_as_object()
                self.scripts[key] = (s.m_Namespace + '.' if s.m_Namespace else '') + s.m_ClassName
            except Exception:
                self.scripts[key] = '?'
        return self.scripts[key]

    def ref(self, af, v):
        """PPtr -> '<Type>:<Name>@<file>#<pathID>' (None for an empty reference)."""
        if not v or v.get('m_PathID', 0) == 0:
            return None
        o = self.obj(af, v)
        if o is None:
            return '?@%d#%d' % (v['m_FileID'], v['m_PathID'])
        key = (o.assets_file.name, o.path_id)
        if key not in self.names:
            t, n = o.type.name, ''
            try:
                if t == 'MonoBehaviour':
                    t = self.script_class(o).split('.')[-1]
                    n = o.parse_monobehaviour_head().m_Name or ''
                else:
                    n = o.peek_name() or ''
            except Exception:
                pass
            self.names[key] = '%s:%s@%s#%d' % (t, n, o.assets_file.name, o.path_id)
        return self.names[key]

    def clean(self, af, v):
        if isinstance(v, dict):
            if set(v) == {'m_FileID', 'm_PathID'}:
                return self.ref(af, v)
            return {k: self.clean(af, x) for k, x in v.items()}
        if isinstance(v, list):
            return [self.clean(af, x) for x in v]
        if isinstance(v, float):
            return round(v, 6)
        return v

    def write(self, path, data):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(data, indent=1, ensure_ascii=False, default=str), encoding='utf-8')

    # ---- settings
    def dump_settings(self):
        n = 0
        for o in self.env.objects:
            if o.type.name in SETTINGS:
                try:
                    d = self.clean(o.assets_file, o.read_typetree())
                except Exception as e:
                    d = {'_error': str(e)[:300]}
                self.write(self.out / '_settings' / (o.type.name + '.json'), d)
                n += 1
        # Script Execution Order (Project Settings): stored per MonoScript as m_ExecutionOrder
        order = []
        for o in self.env.objects:
            if o.type.name == 'MonoScript':
                s = o.read_typetree()
                if s.get('m_ExecutionOrder', 0):
                    order.append({'order': s['m_ExecutionOrder'], 'class': (s['m_Namespace'] + '.' if s['m_Namespace'] else '') + s['m_ClassName'],
                                  'assembly': s.get('m_AssemblyName')})
        self.write(self.out / '_settings' / 'ScriptExecutionOrder.json', sorted(order, key=lambda r: r['order']))
        print('settings: %d (+ ScriptExecutionOrder: %d scripts)' % (n, len(order)), flush=True)

    # ---- hierarchies
    def component(self, o):
        t = o.type.name
        if t == 'MonoBehaviour':
            head = o.parse_monobehaviour_head()
            return {'_type': 'MonoBehaviour', 'class': self.script_class(o), 'enabled': head.m_Enabled,
                    '_source': '%s#%d' % (o.assets_file.name, o.path_id)}
        if t in ('Transform', 'RectTransform'):
            return None
        d = {'_type': t}
        if t in KEEP:
            try:
                tt = o.read_typetree()
                for k in KEEP[t]:
                    if k in tt:
                        d[k] = self.clean(o.assets_file, tt[k])
                if t == 'ParticleSystem' and 'InitialModule' in tt:
                    d['startLifetime'] = self.clean(o.assets_file, tt['InitialModule'].get('startLifetime', {}).get('scalar'))
            except Exception as e:
                d['_error'] = str(e)[:200]
        return d

    def node(self, tr_obj, depth=0):
        tr = tr_obj.read_typetree()
        af = tr_obj.assets_file
        go_obj = self.obj(af, tr['m_GameObject'])
        go = go_obj.read_typetree() if go_obj else {}
        comps = []
        for c in go.get('m_Component', []):
            co = self.obj(go_obj.assets_file, c['component'])
            if co is None:
                continue
            try:
                cd = self.component(co)
            except Exception as e:
                cd = {'_type': co.type.name, '_error': str(e)[:200]}
            if cd:
                comps.append(cd)
        n = {'name': go.get('m_Name', ''), 'active': go.get('m_IsActive'), 'layer': go.get('m_Layer'),
             'tag': go.get('m_Tag'), '_source': '%s#%d' % (go_obj.assets_file.name, go_obj.path_id) if go_obj else None,
             'pos': self.clean(af, tr.get('m_LocalPosition')), 'rot': self.clean(af, tr.get('m_LocalRotation')),
             'scale': self.clean(af, tr.get('m_LocalScale')), 'components': comps}
        kids = []
        for ch in tr.get('m_Children', []):
            co = self.obj(af, ch)
            if co is not None:
                kids.append(self.node(co, depth + 1))
        if kids:
            n['children'] = kids
        return n

    def dump_hierarchies(self, scene_names):
        index = defaultdict(lambda: {'scene': None, 'roots': []})
        total = 0
        for fname, f in sorted(self.files.items()):
            if not (fname.startswith('level') or fname.startswith('sharedassets')):
                continue
            if fname.endswith('.ress') or fname.endswith('.resource'):
                continue
            roots = [o for o in f.objects.values() if o.type.name in ('Transform', 'RectTransform')]
            used = set()
            for o in roots:
                try:
                    tr = o.read_typetree()
                except Exception:
                    continue
                if tr.get('m_Father', {}).get('m_PathID', 0) != 0:
                    continue
                try:
                    n = self.node(o)
                except Exception as e:
                    print('  %s#%d: %s' % (fname, o.path_id, str(e)[:150]), flush=True)
                    continue
                base = BAD.sub('_', n['name'] or str(o.path_id))
                if base.lower() in used:
                    base = '%s @%d' % (base, o.path_id)
                used.add(base.lower())
                self.write(self.out / '_hierarchy' / fname / (base + '.json'), n)
                index[fname]['roots'].append(base)
                total += 1
            index[fname]['scene'] = scene_names.get(fname)
        self.write(self.out / '_hierarchy' / '_index.json', dict(sorted(index.items())))
        print('hierarchies: %d root objects' % total, flush=True)

    # ---- assets that matter for rules
    def dump_assets(self):
        n = defaultdict(int)
        used = set()
        for o in self.env.objects:
            t = o.type.name
            if t not in ('PhysicMaterial', 'AnimatorController', 'AnimationClip', 'Material'):
                continue
            try:
                tt = o.read_typetree()
            except Exception as e:
                tt = {'m_Name': str(o.path_id), '_error': str(e)[:200]}
            if t == 'AnimationClip':
                d = {k: tt.get(k) for k in CLIP_KEEP if k in tt}
                ms = tt.get('m_MuscleClip', {})
                d['startTime'] = ms.get('m_StartTime')
                d['stopTime'] = ms.get('m_StopTime')
                d['loopTime'] = ms.get('m_LoopTime')
                d = self.clean(o.assets_file, d)
            elif t == 'Material':
                sp = tt.get('m_SavedProperties', {})
                d = self.clean(o.assets_file, {'m_Name': tt.get('m_Name'), 'm_Shader': tt.get('m_Shader'),
                                               'textures': {k: v.get('m_Texture') for k, v in sp.get('m_TexEnvs', [])},
                                               'floats': dict(sp.get('m_Floats', [])),
                                               'colors': dict(sp.get('m_Colors', []))})
            else:
                d = self.clean(o.assets_file, tt)
            name = BAD.sub('_', str(tt.get('m_Name') or o.path_id))
            p = self.out / '_unity' / t / (name + '.json')
            if str(p).lower() in used:
                p = p.with_name('%s @%d.json' % (name, o.path_id))
            used.add(str(p).lower())
            d = {'_source': '%s#%d' % (o.assets_file.name, o.path_id), **d}
            self.write(p, d)
            n[t] += 1
        print('assets: %s' % dict(n), flush=True)

    def scene_names(self):
        for o in self.env.objects:
            if o.type.name == 'BuildSettings':
                scenes = o.read_typetree().get('scenes', [])
                return {'level%d' % i: s for i, s in enumerate(scenes)}
        return {}


def main():
    args = sys.argv[1:]
    def opt(name, default):
        if name in args:
            i = args.index(name)
            v = args[i + 1]
            del args[i:i + 2]
            return v
        return default
    d = UnityDumper(opt('--game', GAME), Path(opt('--out', str(ROOT / 'data'))))
    t0 = time.time()
    d.dump_settings()
    d.dump_hierarchies(d.scene_names())
    d.dump_assets()
    print('done in %.0f s' % (time.time() - t0), flush=True)


if __name__ == '__main__':
    main()
