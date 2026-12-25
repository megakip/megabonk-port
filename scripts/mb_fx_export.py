# Zet de effecten (ParticleSystem, TrailRenderer, LineRenderer, Light, effect-meshes) van de Megabonk-prefabs om naar
# JSON voor het Godot-project (game). In Godot bouwt scripts/fx/unity_fx.gd daar GPU-deeltjes van
# (shaders/fx/unity_particles.gdshader + een teken-shader per materiaal).
#   venv/Scripts/python.exe -I scripts/mb_fx_export.py [--game <Megabonk_Data>] [--godot <project>]
# Uitvoer:
#   <godot>/assets/mb/fx/<bestand>/<root>.json   één prefab (of scène-root) met alle effect-onderdelen
#   <godot>/assets/mb/fx/_index.json             "GameObject:<bestand>#<pathID>" en "<root>" -> res://-pad
#   venv/Scripts/python.exe -I scripts/mb_fx_export.py --opacity   (alleen dit, snel; 19-10)
#   <godot>/assets/mb/fx/_opacity.json           per ParticleOpacity-script ("<bestand>#<pathID>" van het script) de
#       lijsten van het script als GameObject-ids (de "id" van de nodes hierboven), met de standaard-alfa's, de curve en
#       de auto-opacity; voor scripts/fx/unity_fx.gd (Effects > Particle Opacity) en projectile_base.gd prefab_visual
# Alleen lezen uit de spelbestanden (standaard de kopie in re/game_21750826); niets wordt gestart.
#
# Omzetting (zelfde regel als mb_godot_export.py en scripts/core/unity.gd): X gespiegeld.
#   positie/richting (x,y,z) -> (-x,y,z); quaternion (x,y,z,w) -> (x,-y,-z,w); hoeksnelheid/rol (pseudovector)
#   (x,y,z) -> (x,-y,-z). Schaal blijft.
# Curves (AnimationCurve, MinMaxCurve) worden hier al uitgerekend: N_SAMPLES punten op t = 0..1 (Hermite met de
# tangenten, gewogen tangenten als Bezier, wrap-modus buiten de sleutels). Gradiënten idem, als [r,g,b,a] in de
# opgeslagen (gamma-)kleur; de teken-shader zet ze om naar lineair (ParticleSystemRenderer.m_ApplyActiveColorSpace).
# Compact formaat van een MinMaxCurve: getal (constante), [a, b] (willekeurig tussen twee constanten),
# {"k": [...]} (curve × multiplier), {"k0": [...], "k": [...]} (willekeurig tussen twee curves).
# MinMaxGradient: {"c": rgba} | {"c0": rgba, "c": rgba} | {"g": [...]} | {"g0": [...], "g": [...]} | {"g": [...], "rnd": 1}.
import json, math, os, re, sys, time
from pathlib import Path
import UnityPy

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT.parent
GAME = Path(os.environ.get('MEGABONK_DATA') or ROOT / 're' / 'game_21750826' / 'Megabonk_Data')
GODOT = ROOT / 'game'                 # de namaak (Godot-project) in deze repo
FILES = ('sharedassets1.assets', 'sharedassets2.assets', 'sharedassets4.assets', 'level2', 'level4')
LOAD = ('globalgamemanagers.assets', 'resources.assets', 'sharedassets0.assets', 'sharedassets1.assets',
        'sharedassets2.assets', 'sharedassets3.assets', 'sharedassets4.assets', 'level2', 'level4',
        'Resources/unity default resources', 'Resources/unity_builtin_extra')
# ingebouwde meshes van Unity ("unity default resources"): in Godot een eigen primitief (scripts/fx/unity_fx.gd)
BUILTIN_MESHES = {10202: 'builtin:Cube', 10206: 'builtin:Cylinder', 10207: 'builtin:Sphere', 10208: 'builtin:Capsule',
                  10209: 'builtin:Plane', 10210: 'builtin:Quad'}
FX_TYPES = ('ParticleSystem', 'TrailRenderer', 'LineRenderer')
N_SAMPLES = 33
BAD = re.compile(r'[<>:"/\\|?*]')
T0 = time.time()


def log(msg):
    print('[%5.0f s] %s' % (time.time() - T0, msg), flush=True)


def r4(v):
    f = float(v)
    if math.isnan(f):
        return 0.0
    if math.isinf(f):
        return 1e9 if f > 0 else -1e9      # JSON kent geen Infinity (bv. _CameraFadeParams)
    return round(f, 5)


# ------------------------------------------------------------------------------------------------ curves
def _wrap(t, t0, t1, mode):
    """Unity InternalWrapMode: 0 PingPong, 1 Repeat, 2 Clamp."""
    if t1 <= t0:
        return t0
    if mode == 1:
        return t0 + (t - t0) % (t1 - t0)
    if mode == 0:
        L = t1 - t0
        x = (t - t0) % (2 * L)
        return t0 + (x if x <= L else 2 * L - x)
    return min(max(t, t0), t1)


def _bezier_y(k0, k1, t):
    """Gewogen tangenten (weightedMode): kubische Bezier in (tijd, waarde), t opgelost met Newton/bisectie."""
    dt = k1['time'] - k0['time']
    w0 = k0['outWeight'] if k0.get('weightedMode', 0) & 2 else 1.0 / 3.0
    w1 = k1['inWeight'] if k1.get('weightedMode', 0) & 1 else 1.0 / 3.0
    p0x, p3x = 0.0, 1.0
    p1x, p2x = w0, 1.0 - w1
    os_, is_ = k0['outSlope'], k1['inSlope']
    p0y, p3y = k0['value'], k1['value']
    p1y = p0y + w0 * dt * os_
    p2y = p3y - w1 * dt * is_
    x = (t - k0['time']) / dt
    lo, hi, u = 0.0, 1.0, x
    for _ in range(40):
        bx = (1 - u) ** 3 * p0x + 3 * (1 - u) ** 2 * u * p1x + 3 * (1 - u) * u * u * p2x + u ** 3 * p3x
        if abs(bx - x) < 1e-6:
            break
        if bx < x:
            lo = u
        else:
            hi = u
        u = (lo + hi) / 2
    return (1 - u) ** 3 * p0y + 3 * (1 - u) ** 2 * u * p1y + 3 * (1 - u) * u * u * p2y + u ** 3 * p3y


def curve_eval(curve, t):
    keys = curve.get('m_Curve') or []
    if not keys:
        return 0.0
    if len(keys) == 1:
        return keys[0]['value']
    t0, t1 = keys[0]['time'], keys[-1]['time']
    if t < t0:
        t = _wrap(t, t0, t1, curve.get('m_PreInfinity', 2))
    elif t > t1:
        t = _wrap(t, t0, t1, curve.get('m_PostInfinity', 2))
    for i in range(len(keys) - 1):
        a, b = keys[i], keys[i + 1]
        if t <= b['time'] or i == len(keys) - 2:
            dt = b['time'] - a['time']
            if dt <= 0:
                return b['value']
            if math.isinf(a['outSlope']) or math.isinf(b['inSlope']):
                return a['value'] if t < b['time'] else b['value']
            if (a.get('weightedMode', 0) & 2) or (b.get('weightedMode', 0) & 1):
                return _bezier_y(a, b, t)
            s = (t - a['time']) / dt
            m0 = a['outSlope'] * dt
            m1 = b['inSlope'] * dt
            s2, s3 = s * s, s * s * s
            return (2 * s3 - 3 * s2 + 1) * a['value'] + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * b['value'] + (s3 - s2) * m1
    return keys[-1]['value']


def sample_curve(curve, mult=1.0):
    return [r4(curve_eval(curve, i / (N_SAMPLES - 1)) * mult) for i in range(N_SAMPLES)]


def mmc(c, mult=1.0):
    """MinMaxCurve -> compact. minMaxState: 0 Constant, 1 Curve, 2 TwoCurves, 3 TwoConstants."""
    if not isinstance(c, dict):
        return None
    st = c.get('minMaxState', 0)
    s = c.get('scalar', 0.0)
    if st == 0:
        return r4(s * mult)
    if st == 3:
        return [r4(c.get('minScalar', 0.0) * mult), r4(s * mult)]
    if st == 1:
        return {'k': sample_curve(c['maxCurve'], s * mult)}
    if st == 2:
        return {'k0': sample_curve(c['minCurve'], s * mult), 'k': sample_curve(c['maxCurve'], s * mult)}
    return r4(s * mult)


def is_zero(v):
    if v is None:
        return True
    if isinstance(v, (int, float)):
        return abs(v) < 1e-9
    if isinstance(v, list):
        return all(abs(x) < 1e-9 for x in v)
    return all(is_zero(x) for x in v.values())


def grad_eval(g, t):
    nc, na = g.get('m_NumColorKeys', 2), g.get('m_NumAlphaKeys', 2)
    ck = [(g['ctime%d' % i] / 65535.0, g['key%d' % i]) for i in range(nc)]
    ak = [(g['atime%d' % i] / 65535.0, g['key%d' % i]['a']) for i in range(na)]
    fixed = g.get('m_Mode', 0) == 1

    def pick(keys, get):
        if t <= keys[0][0]:
            return get(keys[0][1])
        for i in range(len(keys) - 1):
            (ta, a), (tb, b) = keys[i], keys[i + 1]
            if t <= tb:
                if fixed:
                    return get(b)
                f = 0.0 if tb <= ta else (t - ta) / (tb - ta)
                va, vb = get(a), get(b)
                if isinstance(va, tuple):
                    return tuple(x + (y - x) * f for x, y in zip(va, vb))
                return va + (vb - va) * f
        return get(keys[-1][1])
    rgb = pick(ck, lambda k: (k['r'], k['g'], k['b']))
    a = pick(ak, lambda x: x)
    return [r4(rgb[0]), r4(rgb[1]), r4(rgb[2]), r4(a)]


def sample_grad(g):
    return [grad_eval(g, i / (N_SAMPLES - 1)) for i in range(N_SAMPLES)]


def col(c):
    c = c or {}
    return [r4(c.get('r', 1)), r4(c.get('g', 1)), r4(c.get('b', 1)), r4(c.get('a', 1))]


def mmg(g):
    """MinMaxGradient. minMaxState: 0 Color, 1 Gradient, 2 TwoColors, 3 TwoGradients, 4 RandomColor."""
    st = g.get('minMaxState', 0)
    if st == 0:
        return {'c': col(g['maxColor'])}
    if st == 2:
        return {'c0': col(g['minColor']), 'c': col(g['maxColor'])}
    if st == 1:
        return {'g': sample_grad(g['maxGradient'])}
    if st == 3:
        return {'g0': sample_grad(g['minGradient']), 'g': sample_grad(g['maxGradient'])}
    return {'g': sample_grad(g['maxGradient']), 'rnd': 1}


def is_white(g):
    if 'c' in g and len(g) == 1:
        return g['c'] == [1, 1, 1, 1]
    return False


# ------------------------------------------------------------------------------------------ coordinates
def g_vec(v):
    v = v or {}
    return [r4(-float(v.get('x', 0))), r4(float(v.get('y', 0))), r4(float(v.get('z', 0)))]


def g_quat(q):
    q = q or {}
    x, y, z, w = float(q.get('x', 0)), -float(q.get('y', 0)), -float(q.get('z', 0)), float(q.get('w', 1))
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    return [r4(x / n), r4(y / n), r4(z / n), r4(w / n)]


def euler_to_quat(e):
    """Unity Euler (graden), volgorde Z, X, Y (q = qy * qx * qz) -> Unity-quaternion."""
    def axis(ax, deg):
        h = math.radians(deg) / 2
        s = math.sin(h)
        return [s if ax == 0 else 0.0, s if ax == 1 else 0.0, s if ax == 2 else 0.0, math.cos(h)]

    def mul(a, b):
        ax, ay, az, aw = a
        bx, by, bz, bw = b
        return [aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
                aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz]
    e = e or {}
    q = mul(mul(axis(1, e.get('y', 0)), axis(0, e.get('x', 0))), axis(2, e.get('z', 0)))
    return {'x': q[0], 'y': q[1], 'z': q[2], 'w': q[3]}


# ---------------------------------------------------------------------------------------------- dumper
class FxDumper:
    def __init__(self, game, godot):
        self.godot = godot
        self.env = UnityPy.load(*[str(game / f) for f in LOAD if (game / f).exists()])
        self.files = {}
        for name, f in self.env.files.items():
            if isinstance(getattr(f, 'objects', None), dict):
                self.files[os.path.basename(name).lower()] = f
        self.scripts, self.shader_cache, self.mat_cache = {}, {}, {}
        ts = ROOT / 'data' / '_unity' / 'texture_settings.json'      # mb_texture_import.py: filter, mipmaps, wrap
        self.tex_settings = json.load(open(ts, encoding='utf-8')) if ts.exists() else {}
        self.missing = set()
        log('geladen: %d bestanden' % len(self.files))

    def file_of(self, af, file_id):
        if file_id == 0:
            return af
        try:
            ext = af.externals[file_id - 1].path
        except IndexError:
            return None
        return self.files.get(os.path.basename(ext.replace('\\', '/')).lower())

    def obj(self, af, ptr):
        if not ptr or ptr.get('m_PathID', 0) == 0:
            return None
        f = self.file_of(af, ptr.get('m_FileID', 0))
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

    # ---- assets
    def tex_res(self, o):
        if o is None:
            return None
        name = o.peek_name() or ''
        for sub in ('textures', 'sprites'):
            p = self.godot / 'assets/mb' / sub / ('%s @%d.png' % (name, o.path_id))
            if p.exists():
                return 'res://assets/mb/%s/%s @%d.png' % (sub, name, o.path_id)
        self.missing.add('Texture2D %s @%d' % (name, o.path_id))
        return None

    def mesh_res(self, o):
        if o is None:
            return None
        if 'default resources' in o.assets_file.name and o.path_id in BUILTIN_MESHES:
            return BUILTIN_MESHES[o.path_id]
        name = o.peek_name() or ''
        p = self.godot / 'assets/mb/meshes' / ('%s @%d.obj' % (name, o.path_id))
        if p.exists():
            return 'res://assets/mb/meshes/%s @%d.obj' % (name, o.path_id)
        self.missing.add('Mesh %s @%d' % (name, o.path_id))
        return None

    def shader_info(self, o):
        if o is None:
            return {'name': ''}
        key = (o.assets_file.name, o.path_id)
        if key in self.shader_cache:
            return self.shader_cache[key]
        info = {'name': ''}
        try:
            tt = o.read_typetree()
            pf = tt.get('m_ParsedForm', {})
            info['name'] = pf.get('m_Name', '')
            ss = (pf.get('m_SubShaders') or [{}])[0]
            tags = dict(ss.get('m_Tags', {}).get('tags', []))
            info['queue'] = tags.get('QUEUE') or tags.get('Queue') or ''
            info['render_type'] = tags.get('RenderType', '')
            passes = []
            for p in ss.get('m_Passes', []):
                st = p.get('m_State', {})
                b = st.get('rtBlend0', {})
                ptags = dict(st.get('m_Tags', {}).get('tags', []))

                def fv(x):
                    # waarde, of de naam van de materiaal-eigenschap die hem zet
                    if not isinstance(x, dict):
                        return x
                    n = x.get('name', '')
                    return n if n and n != '<noninit>' else x.get('val')
                passes.append({'light_mode': ptags.get('LIGHTMODE', ''), 'src': fv(b.get('srcBlend')),
                               'dst': fv(b.get('destBlend')), 'src_a': fv(b.get('srcBlendAlpha')),
                               'dst_a': fv(b.get('destBlendAlpha')), 'op': fv(b.get('blendOp')),
                               'zwrite': fv(st.get('zWrite')), 'ztest': fv(st.get('zTest')),
                               'cull': fv(st.get('culling')), 'colmask': fv(b.get('colMask'))})
            info['passes'] = passes
            info['props'] = [p.get('m_Name') for p in pf.get('m_PropInfo', {}).get('m_Props', [])]
        except Exception as e:
            info['_error'] = str(e)[:200]
        self.shader_cache[key] = info
        return info

    def material(self, af, ptr):
        o = self.obj(af, ptr)
        if o is None:
            return None
        key = (o.assets_file.name, o.path_id)
        if key in self.mat_cache:
            return self.mat_cache[key]
        tt = o.read_typetree()
        sp = tt.get('m_SavedProperties', {})
        tex = {}
        for k, v in sp.get('m_TexEnvs', []):
            to = self.obj(o.assets_file, v.get('m_Texture'))
            if to is None:
                continue
            tset = self.tex_settings.get('%s @%d' % (to.peek_name() or '', to.path_id), {})
            tex[k] = {'path': self.tex_res(to), 'scale': [r4(v['m_Scale']['x']), r4(v['m_Scale']['y'])],
                      'offset': [r4(v['m_Offset']['x']), r4(v['m_Offset']['y'])],
                      'filter': tset.get('filter', 1), 'wrap': tset.get('wrap', 0), 'mips': tset.get('mips', True)}
        kws = tt.get('m_ValidKeywords') or (tt.get('m_ShaderKeywords') or '').split()
        m = {'name': tt.get('m_Name'), 'source': '%s#%d' % (o.assets_file.name, o.path_id),
             'shader': self.shader_info(self.obj(o.assets_file, tt.get('m_Shader'))),
             'queue': tt.get('m_CustomRenderQueue', -1), 'keywords': kws, 'textures': tex,
             'floats': {k: r4(v) for k, v in sp.get('m_Floats', [])},
             'colors': {k: col(v) for k, v in sp.get('m_Colors', [])}}
        self.mat_cache[key] = m
        return m

    # ---- components
    def particle_system(self, o, tt):
        af = o.assets_file
        im = tt['InitialModule']
        ps = {'duration': r4(tt['lengthInSec']), 'looping': bool(tt['looping']), 'prewarm': bool(tt['prewarm']),
              'play_on_awake': bool(tt['playOnAwake']), 'start_delay': mmc(tt['startDelay']),
              'sim_space': tt.get('moveWithTransform', 0), 'scaling': tt.get('scalingMode', 0),
              'sim_speed': r4(tt.get('simulationSpeed', 1.0)), 'stop_action': tt.get('stopAction', 0),
              'emitter_velocity_mode': tt.get('emitterVelocityMode', 1),
              'lifetime': mmc(im['startLifetime']), 'speed': mmc(im['startSpeed']), 'color': mmg(im['startColor']),
              'size': mmc(im['startSize']), 'max_particles': im.get('maxNumParticles', 1000),
              'gravity': mmc(im['gravityModifier']), 'flip_rotation': r4(im.get('randomizeRotationDirection', 0))}
        if im.get('size3D'):
            ps['size3d'] = [mmc(im['startSize']), mmc(im['startSizeY']), mmc(im['startSizeZ'])]
        if im.get('rotation3D'):
            # pseudovector: x blijft, y en z omgekeerd door de X-spiegeling
            ps['rotation3d'] = [mmc(im['startRotationX']), mmc(im['startRotationY'], -1), mmc(im['startRotation'], -1)]
        else:
            ps['rotation'] = mmc(im['startRotation'], -1)
        em = tt['EmissionModule']
        if em.get('enabled'):
            bursts = []
            for b in em.get('m_Bursts', [])[:em.get('m_BurstCount', 0)]:
                bursts.append({'time': r4(b['time']), 'count': mmc(b['countCurve']), 'cycles': b.get('cycleCount', 1),
                               'interval': r4(b.get('repeatInterval', 0.01)), 'probability': r4(b.get('probability', 1.0))})
            ps['emission'] = {'rate': mmc(em['rateOverTime']), 'rate_distance': mmc(em['rateOverDistance']),
                              'bursts': bursts}
        else:
            ps['emission'] = {'rate': 0, 'rate_distance': 0, 'bursts': []}
        sh = tt['ShapeModule']
        if sh.get('enabled'):
            ps['shape'] = {'type': sh['type'], 'radius': r4(sh['radius']['value']), 'radius_mode': sh['radius']['mode'],
                           'radius_thickness': r4(sh.get('radiusThickness', 1.0)), 'angle': r4(sh['angle']),
                           'length': r4(sh['length']), 'arc': r4(sh['arc']['value']), 'arc_mode': sh['arc']['mode'],
                           'arc_spread': r4(sh['arc'].get('spread', 0)), 'box_thickness': g_vec(sh['boxThickness']),
                           'donut_radius': r4(sh.get('donutRadius', 0.2)), 'position': g_vec(sh['m_Position']),
                           'rotation': g_quat(euler_to_quat(sh['m_Rotation'])),
                           'scale': [r4(sh['m_Scale']['x']), r4(sh['m_Scale']['y']), r4(sh['m_Scale']['z'])],
                           'align': bool(sh.get('alignToDirection')),
                           'random_direction': r4(sh.get('randomDirectionAmount', 0)),
                           'spherical_direction': r4(sh.get('sphericalDirectionAmount', 0)),
                           'random_position': r4(sh.get('randomPositionAmount', 0))}
            mo = self.obj(af, sh.get('m_Mesh'))
            if sh['type'] in (6, 13, 14):
                ps['shape']['mesh'] = self.mesh_res(mo) if mo is not None else None
                ps['shape']['mesh_mode'] = sh.get('placementMode', 0)
        m = tt['SizeModule']
        if m.get('enabled'):
            ps['size_over_lifetime'] = [mmc(m['curve']), mmc(m['y']), mmc(m['z'])] if m.get('separateAxes') else mmc(m['curve'])
        m = tt['RotationModule']
        if m.get('enabled'):
            ps['rotation_over_lifetime'] = [mmc(m['x']), mmc(m['y'], -1), mmc(m['curve'], -1)] if m.get('separateAxes') else mmc(m['curve'], -1)
        m = tt['ColorModule']
        if m.get('enabled'):
            ps['color_over_lifetime'] = mmg(m['gradient'])
        m = tt['UVModule']
        if m.get('enabled'):
            ps['texture_sheet'] = {'mode': m['mode'], 'time_mode': m.get('timeMode', 0), 'fps': r4(m.get('fps', 30)),
                                   'tiles': [m['tilesX'], m['tilesY']], 'type': m['animationType'],
                                   'row_mode': m.get('rowMode', 0), 'row': m.get('rowIndex', 0),
                                   'frame': mmc(m['frameOverTime']), 'start_frame': mmc(m['startFrame']),
                                   'cycles': r4(m.get('cycles', 1)), 'flip': [r4(m.get('flipU', 0)), r4(m.get('flipV', 0))],
                                   'speed_range': [r4(m['speedRange']['x']), r4(m['speedRange']['y'])]}
        m = tt['VelocityModule']
        if m.get('enabled'):
            v = {'linear': [mmc(m['x'], -1), mmc(m['y']), mmc(m['z'])], 'world': bool(m.get('inWorldSpace')),
                 'orbital': [mmc(m['orbitalX']), mmc(m['orbitalY'], -1), mmc(m['orbitalZ'], -1)],
                 'offset': [mmc(m['orbitalOffsetX'], -1), mmc(m['orbitalOffsetY']), mmc(m['orbitalOffsetZ'])],
                 'radial': mmc(m['radial']), 'speed_modifier': mmc(m['speedModifier'])}
            ps['velocity_over_lifetime'] = v
        m = tt['ClampVelocityModule']
        if m.get('enabled'):
            ps['limit_velocity'] = {'separate': bool(m.get('separateAxis')), 'world': bool(m.get('inWorldSpace')),
                                    'limit': [mmc(m['x']), mmc(m['y']), mmc(m['z'])] if m.get('separateAxis') else mmc(m['magnitude']),
                                    'dampen': r4(m.get('dampen', 0)), 'drag': mmc(m['drag']),
                                    'drag_size': bool(m.get('multiplyDragByParticleSize')),
                                    'drag_velocity': bool(m.get('multiplyDragByParticleVelocity'))}
        m = tt['ForceModule']
        if m.get('enabled'):
            ps['force_over_lifetime'] = {'force': [mmc(m['x'], -1), mmc(m['y']), mmc(m['z'])],
                                         'world': bool(m.get('inWorldSpace')), 'random_per_frame': bool(m.get('randomizePerFrame'))}
        m = tt['InheritVelocityModule']
        if m.get('enabled'):
            ps['inherit_velocity'] = {'mode': m['m_Mode'], 'curve': mmc(m['m_Curve'])}
        m = tt['NoiseModule']
        if m.get('enabled'):
            ps['noise'] = {'strength': [mmc(m['strength']), mmc(m['strengthY']), mmc(m['strengthZ'])] if m.get('separateAxes') else mmc(m['strength']),
                           'frequency': r4(m['frequency']), 'damping': bool(m.get('damping')), 'octaves': m.get('octaves', 1),
                           'scroll': mmc(m['scrollSpeed']), 'position': mmc(m['positionAmount']),
                           'rotation': mmc(m['rotationAmount']), 'size': mmc(m['sizeAmount'])}
        m = tt['SizeBySpeedModule']
        if m.get('enabled'):
            ps['size_by_speed'] = {'curve': mmc(m['curve']), 'range': [r4(m['range']['x']), r4(m['range']['y'])]}
        m = tt['RotationBySpeedModule']
        if m.get('enabled'):
            ps['rotation_by_speed'] = {'curve': mmc(m['curve'], -1), 'range': [r4(m['range']['x']), r4(m['range']['y'])]}
        m = tt['ColorBySpeedModule']
        if m.get('enabled'):
            ps['color_by_speed'] = {'gradient': mmg(m['gradient']), 'range': [r4(m['range']['x']), r4(m['range']['y'])]}
        m = tt['CollisionModule']
        if m.get('enabled'):
            ps['collision'] = {'type': m['type'], 'dampen': mmc(m['m_Dampen']), 'bounce': mmc(m['m_Bounce']),
                               'lifetime_loss': mmc(m['m_EnergyLossOnCollision']), 'min_kill_speed': r4(m.get('minKillSpeed', 0)),
                               'radius_scale': r4(m.get('radiusScale', 1))}
        m = tt['SubModule']
        if m.get('enabled'):
            subs = []
            for s in m.get('subEmitters', []):
                eo = self.obj(af, s.get('emitter'))
                go = None
                if eo is not None:
                    try:
                        go = eo.read_typetree()['m_GameObject']['m_PathID']
                    except Exception:
                        go = None
                if go is None:
                    continue    # lege verwijzing: doet in Unity niets (bv. FireballExplosion)
                subs.append({'node': go, 'type': s.get('type', 0), 'inherit': s.get('properties', 0),
                             'probability': r4(s.get('emitProbability', 1.0))})
            if subs:
                ps['sub_emitters'] = subs
        m = tt['LightsModule']
        if m.get('enabled'):
            lo = self.obj(af, m.get('light'))
            ps['lights'] = {'ratio': r4(m.get('ratio', 0)), 'max': m.get('maxLights', 20),
                            'light': self.light(lo.read_typetree()) if lo is not None else None,
                            'use_color': bool(m.get('color')), 'range': mmc(m['rangeCurve']),
                            'intensity': mmc(m['intensityCurve'])}
        m = tt['TrailModule']
        if m.get('enabled'):
            ps['trails'] = {'mode': m['mode'], 'ratio': r4(m['ratio']), 'lifetime': mmc(m['lifetime']),
                            'min_vertex_distance': r4(m['minVertexDistance']), 'texture_mode': m['textureMode'],
                            'world': bool(m['worldSpace']), 'die_with_particles': bool(m['dieWithParticles']),
                            'size_affects_width': bool(m['sizeAffectsWidth']),
                            'size_affects_lifetime': bool(m['sizeAffectsLifetime']),
                            'inherit_color': bool(m['inheritParticleColor']), 'ribbons': m.get('ribbonCount', 1),
                            'color_over_lifetime': mmg(m['colorOverLifetime']),
                            'width': mmc(m['widthOverTrail']), 'color_over_trail': mmg(m['colorOverTrail'])}
        m = tt['CustomDataModule']
        if m.get('enabled'):
            ps['custom_data'] = True
        m = tt['ExternalForcesModule']
        if m.get('enabled'):
            ps['external_forces'] = True
        return ps

    def renderer(self, o, tt):
        af = o.assets_file
        r = {'enabled': bool(tt.get('m_Enabled', True)), 'mode': tt.get('m_RenderMode', 0),
             'materials': [self.material(af, p) for p in tt.get('m_Materials', [])],
             'sort_mode': tt.get('m_SortMode', 0), 'sorting_fudge': r4(tt.get('m_SortingFudge', 0)),
             'sorting_order': tt.get('m_SortingOrder', 0), 'min_size': r4(tt.get('m_MinParticleSize', 0)),
             'max_size': r4(tt.get('m_MaxParticleSize', 0.5)), 'length_scale': r4(tt.get('m_LengthScale', 2)),
             'velocity_scale': r4(tt.get('m_VelocityScale', 0)), 'camera_velocity_scale': r4(tt.get('m_CameraVelocityScale', 0)),
             'alignment': tt.get('m_RenderAlignment', 0), 'pivot': g_vec(tt.get('m_Pivot')),
             'flip': [r4(tt['m_Flip']['x']), r4(tt['m_Flip']['y']), r4(tt['m_Flip']['z'])] if tt.get('m_Flip') else [0, 0, 0],
             'allow_roll': bool(tt.get('m_AllowRoll', True)), 'freeform_stretching': bool(tt.get('m_FreeformStretching', False)),
             'rotate_with_stretch': bool(tt.get('m_RotateWithStretchDirection', True)),
             'normal_direction': r4(tt.get('m_NormalDirection', 1)),
             'color_space': bool(tt.get('m_ApplyActiveColorSpace', True)),
             'cast_shadows': tt.get('m_CastShadows', 0)}
        meshes = []
        for k in ('m_Mesh', 'm_Mesh1', 'm_Mesh2', 'm_Mesh3'):
            mo = self.obj(af, tt.get(k))
            if mo is not None:
                meshes.append(self.mesh_res(mo))
        if meshes:
            r['meshes'] = meshes
            r['mesh_distribution'] = tt.get('m_MeshDistribution', 0)
        return r

    def light(self, tt):
        return {'type': tt.get('m_Type'), 'color': col(tt.get('m_Color')), 'intensity': r4(tt.get('m_Intensity', 1)),
                'range': r4(tt.get('m_Range', 10)), 'spot_angle': r4(tt.get('m_SpotAngle', 30)),
                'enabled': bool(tt.get('m_Enabled', 1))}

    def line_params(self, p):
        return {'width_multiplier': r4(p.get('widthMultiplier', 1)), 'width': sample_curve(p['widthCurve']),
                'color': sample_grad(p['colorGradient']), 'alignment': p.get('alignment', 0),
                'texture_mode': p.get('textureMode', 0), 'texture_scale': [r4(p['textureScale']['x']), r4(p['textureScale']['y'])] if p.get('textureScale') else [1, 1],
                'corner_vertices': p.get('numCornerVertices', 0), 'cap_vertices': p.get('numCapVertices', 0)}

    def component(self, o, node, ps_index):
        t = o.type.name
        if t in ('Transform', 'RectTransform'):
            return
        if t == 'MonoBehaviour':
            head = o.parse_monobehaviour_head()
            node.setdefault('scripts', []).append({'class': self.script_class(o), 'enabled': bool(head.m_Enabled),
                                                   'source': '%s#%d' % (o.assets_file.name, o.path_id)})
            return
        try:
            tt = o.read_typetree()
        except Exception as e:
            node.setdefault('errors', []).append('%s: %s' % (t, str(e)[:120]))
            return
        af = o.assets_file
        if t == 'ParticleSystem':
            node['ps'] = self.particle_system(o, tt)
            ps_index[o.path_id] = node['id']
        elif t == 'ParticleSystemRenderer':
            node['renderer'] = self.renderer(o, tt)
        elif t == 'TrailRenderer':
            node['trail'] = dict(self.line_params(tt['m_Parameters']), time=r4(tt.get('m_Time', 1)),
                                 min_vertex_distance=r4(tt.get('m_MinVertexDistance', 0.1)),
                                 emitting=bool(tt.get('m_Emitting', True)), enabled=bool(tt.get('m_Enabled', True)),
                                 materials=[self.material(af, p) for p in tt.get('m_Materials', [])],
                                 color_space=bool(tt.get('m_ApplyActiveColorSpace', True)))
        elif t == 'LineRenderer':
            node['line'] = dict(self.line_params(tt['m_Parameters']), positions=[g_vec(p) for p in tt.get('m_Positions', [])],
                                world=bool(tt.get('m_UseWorldSpace')), loop=bool(tt.get('m_Loop')),
                                enabled=bool(tt.get('m_Enabled', True)),
                                materials=[self.material(af, p) for p in tt.get('m_Materials', [])],
                                color_space=bool(tt.get('m_ApplyActiveColorSpace', True)))
        elif t == 'Light':
            node['light'] = self.light(tt)
        elif t == 'MeshFilter':
            node['mesh'] = self.mesh_res(self.obj(af, tt.get('m_Mesh')))
        elif t == 'MeshRenderer':
            node['mesh_renderer'] = {'enabled': bool(tt.get('m_Enabled', True)),
                                     'materials': [self.material(af, p) for p in tt.get('m_Materials', [])]}
        elif t == 'SkinnedMeshRenderer':
            node['skinned'] = {'mesh': self.mesh_res(self.obj(af, tt.get('m_Mesh'))), 'enabled': bool(tt.get('m_Enabled', True)),
                               'materials': [self.material(af, p) for p in tt.get('m_Materials', [])]}
        elif t == 'Animator':
            c = self.obj(af, tt.get('m_Controller'))
            node['animator'] = (c.peek_name() if c is not None else None)
        elif t == 'AudioSource':
            node['audio'] = True

    def node(self, tr_obj, ps_index):
        tr = tr_obj.read_typetree()
        af = tr_obj.assets_file
        go_obj = self.obj(af, tr['m_GameObject'])
        go = go_obj.read_typetree() if go_obj is not None else {}
        n = {'name': go.get('m_Name', ''), 'id': go_obj.path_id if go_obj is not None else 0,
             'active': bool(go.get('m_IsActive', True)), 'layer': go.get('m_Layer', 0),
             'pos': g_vec(tr.get('m_LocalPosition')), 'rot': g_quat(tr.get('m_LocalRotation')),
             'scale': [r4(tr['m_LocalScale']['x']), r4(tr['m_LocalScale']['y']), r4(tr['m_LocalScale']['z'])]}
        for c in go.get('m_Component', []):
            co = self.obj(go_obj.assets_file, c['component'])
            if co is not None:
                self.component(co, n, ps_index)
        kids = []
        for ch in tr.get('m_Children', []):
            co = self.obj(af, ch)
            if co is not None:
                kids.append(self.node(co, ps_index))
        if kids:
            n['children'] = kids
        return n

    @staticmethod
    def has_fx(n):
        if any(k in n for k in ('ps', 'trail', 'line')):
            return True
        return any(FxDumper.has_fx(c) for c in n.get('children', []))

    def run(self, files, out):
        index = {}
        total = 0
        for fname in files:
            f = self.files.get(fname)
            if f is None:
                log('niet gevonden: %s' % fname)
                continue
            # alleen roots waar ergens een effect onder hangt
            fx_go = set()
            for o in f.objects.values():
                if o.type.name in FX_TYPES:
                    try:
                        fx_go.add(o.read_typetree()['m_GameObject']['m_PathID'])
                    except Exception:
                        pass
            parent = {}
            roots = []
            for o in f.objects.values():
                if o.type.name not in ('Transform', 'RectTransform'):
                    continue
                try:
                    tr = o.read_typetree()
                except Exception:
                    continue
                go = tr['m_GameObject']['m_PathID']
                fa = tr.get('m_Father', {}).get('m_PathID', 0)
                parent[go] = (fa, o)
                if fa == 0:
                    roots.append(o)
            tr_to_go = {v[1].path_id: k for k, v in parent.items()}
            wanted_roots = set()
            for go in fx_go:
                cur = go
                for _ in range(64):
                    fa, o = parent.get(cur, (0, None))
                    if o is None:
                        break
                    if fa == 0:
                        wanted_roots.add(o.path_id)
                        break
                    cur = tr_to_go.get(fa)
                    if cur is None:
                        break
            used = set()
            n_file = 0
            for o in roots:
                if o.path_id not in wanted_roots:
                    continue
                ps_index = {}
                try:
                    n = self.node(o, ps_index)
                except Exception as e:
                    log('  %s#%d: %s' % (fname, o.path_id, str(e)[:200]))
                    continue
                # sub-emitters: ParticleSystem-pathID -> GameObject-id is al goed (node), niets te doen
                base = BAD.sub('_', n['name'] or str(o.path_id))
                if base.lower() in used:
                    base = '%s @%d' % (base, o.path_id)
                used.add(base.lower())
                p = out / fname / (base + '.json')
                p.parent.mkdir(parents=True, exist_ok=True)
                doc = {'_source': '%s#%d' % (fname, n['id']), 'name': n['name'], 'root': n}
                p.write_text(json.dumps(doc, separators=(',', ':'), ensure_ascii=False), encoding='utf-8')
                rp = 'res://assets/mb/fx/%s/%s.json' % (fname, base)
                index['GameObject:%s#%d' % (fname, n['id'])] = rp
                if fname.startswith('shared'):
                    index.setdefault(n['name'], rp)
                n_file += 1
            log('%s: %d effect-prefabs' % (fname, n_file))
            total += n_file
        (out / '_index.json').write_text(json.dumps(index, indent=0, ensure_ascii=False), encoding='utf-8')
        log('klaar: %d prefabs, %d materialen, %d shaders' % (total, len(self.mat_cache), len(self.shader_cache)))
        if self.missing:
            log('ontbrekende assets (%d): %s' % (len(self.missing), ', '.join(sorted(self.missing)[:30])))
        # overzicht van de shaders, voor de teken-shaders in Godot
        shaders = {}
        for m in self.mat_cache.values():
            s = m['shader'].get('name', '')
            shaders.setdefault(s, {'materials': [], 'passes': m['shader'].get('passes'), 'queue': m['shader'].get('queue')})
            shaders[s]['materials'].append(m['name'])
        (out / '_shaders.json').write_text(json.dumps(shaders, indent=1, ensure_ascii=False), encoding='utf-8')


# ------------------------------------------------------------------------------------------ ParticleOpacity
OPACITY_CURVES = {'Linear': 0, 'OutCirc': 1, 'Custom': 2}
OPACITY_SAMPLES = 101          # eigen curve (Custom): zoveel punten op 0..1 (unity_fx.gd interpoleert lineair) [A]


def export_opacity(game, out):
    """Het script ParticleOpacity (72 prefabs) [B] data/_components/ParticleOpacity: zijn lijsten (particleSystems,
    trails, lines, meshRenderer) verwijzen naar componenten; hier naar de GameObject-id van hun node (de "id" in de
    effect-export en "mb_source" van de prefabs), met de standaard-alfa's in dezelfde volgorde. Alleen lezen."""
    comp_dir = ROOT / 'data' / '_components' / 'ParticleOpacity'
    comps = [json.load(open(f, encoding='utf-8')) for f in sorted(comp_dir.glob('*.json'))]
    files = sorted({str(c.get('_source', '')).split('#')[0] for c in comps if c.get('_source')})
    env = UnityPy.load(*[str(game / f) for f in files if (game / f).exists()])
    objs = {}
    for name, f in env.files.items():
        if isinstance(getattr(f, 'objects', None), dict):
            objs[os.path.basename(name).lower()] = f.objects

    def go_of(ref):
        """'MeshRenderer:@sharedassets1.assets#6074' -> GameObject-id (None = leeg of niet gevonden)."""
        if not ref or '@' not in ref or '#' not in ref:
            return None
        fname, pid = ref.split('@', 1)[1].rsplit('#', 1)
        o = objs.get(fname.lower(), {}).get(int(pid))
        if o is None:
            return None
        try:
            return o.read_typetree()['m_GameObject']['m_PathID']
        except Exception:
            return None

    def pairs(refs, *defaults):
        rows = []
        for i, r in enumerate(refs or []):
            row = [go_of(r)]
            for dl in defaults:
                dl = dl or []
                row.append(r4(dl[i]) if i < len(dl) else None)     # None: de huidige alfa (TryValidate) [B]
            rows.append(row)
        return rows

    res = {}
    missing = 0
    for c in comps:
        src = str(c.get('_source', ''))
        e = {'ps': pairs(c.get('particleSystems'), c.get('defaultOpacitiesParticles')),
             'trail': pairs(c.get('trails'), c.get('defaultOpacitiesTrailsStart'), c.get('defaultOpacitiesTrailsEnd')),
             'line': pairs(c.get('lines'), c.get('defaultOpacitiesLinesStart'), c.get('defaultOpacitiesLinesEnd')),
             'mesh': [go_of(r) for r in (c.get('meshRenderer') or [])],
             'curve': OPACITY_CURVES.get(str(c.get('opacityCurve', 'Linear')), 0),
             'sub': bool(c.get('subscribeToOpacityChange', False))}
        if e['curve'] == 2:
            e['custom'] = [r4(curve_eval(c.get('customCurve') or {}, i / (OPACITY_SAMPLES - 1))) for i in range(OPACITY_SAMPLES)]
        if c.get('useProjectileAutoOpacity'):
            # GetAutoOpacity [B]: alleen met een projectileBase (of constantAttack bij useScaleWithoutProjectileData)
            has_src = bool(c.get('constantAttack')) if c.get('useScaleWithoutProjectileData') else bool(c.get('projectileBase'))
            if has_src:
                e['auto'] = [r4(c.get('autoMinSize', 4.0)), r4(c.get('autoMaxSize', 8.0)), r4(c.get('minOpacity', 0.1))]
        for k in ('ps', 'trail', 'line'):
            missing += sum(1 for row in e[k] if row[0] is None)
        missing += sum(1 for g in e['mesh'] if g is None)
        res[src] = e
    (out / '_opacity.json').write_text(json.dumps(res, indent=0, ensure_ascii=False), encoding='utf-8')
    log('_opacity.json: %d scripts, %d verwijzingen niet gevonden' % (len(res), missing))


def main():
    args = sys.argv[1:]
    game = Path(args[args.index('--game') + 1]) if '--game' in args else GAME
    godot = Path(args[args.index('--godot') + 1]) if '--godot' in args else GODOT
    out = godot / 'assets' / 'mb' / 'fx'
    out.mkdir(parents=True, exist_ok=True)
    if '--opacity' in args:
        export_opacity(game, out)
        return
    FxDumper(game, godot).run(FILES, out)
    export_opacity(game, out)


if __name__ == '__main__':
    main()
