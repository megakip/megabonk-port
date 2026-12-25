# Euler-draaiingen van de Unity-animatieclips, goed omgezet voor Godot (<godot>/data/_unity/AnimationEuler).
#   venv/Scripts/python.exe -I scripts/mb_clip_euler.py [--game <Megabonk_Data>] [--godot <projectmap>]
# Waarom: AssetStudio schrijft de Euler-curves van een clip (binding-attribuut 4, localEulerAnglesRaw) zonder omzetting
# als FBX "Lcl Rotation" (volgorde XYZ), terwijl Unity ze toepast als Quaternion.Euler: eerst z, dan x, dan y. Draait
# een bot om meer dan één as, dan klopt de FBX-animatie niet (de benen van veel personages, Hips van HoverGuy en
# Spaceman; docs/11 §11b). Quaternion-curves (attribuut 2) en posities zijn wel goed.
# Dit script leest de curves uit het spel (UnityPy, alleen lezen), rekent per beeld (30/s, zoals de Godot-import) de
# quaternion uit, spiegelt X ((x,y,z,w) -> (x,-y,-z,w), zelfde regel als mb_godot_export.py) en schrijft per clip van
# elke AnimatorController in <godot>/data/_unity/AnimatorController:
#   AnimationEuler/<clip> @<pathID>.json = {"name", "fps", "start", "stop", "bones": {"<bot>": [[x,y,z,w], ...]}}
#   plus "mixed" (alleen HoverGuy, zie mixed_bones): draaiing en plek van een bot waarop de FBX twee paden mengt.
# Het schrijft ook per clip de GameObject.SetActive-curves (m_IsActive) als regel "m_IsActive ...": die staan niet in de
# FBX; clip_euler.gd heeft ze als tabel ACTIVE (zwaard of bijl om op te glijden). Alleen die regels, niets schrijven:
#   venv/Scripts/python.exe -I scripts/mb_clip_euler.py --check-active
# scripts/core/clip_euler.gd vervangt daarmee de draai-tracks van die botten (spelers: unity_animator.gd, de kist:
# chest_opening_3d.gd). Draaien na mb_dump_unity.py (data/_hierarchy) en mb_godot_export.py.
import argparse, bisect, json, math, os, re, struct, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = os.environ.get('MEGABONK_DATA') or r'C:\Program Files (x86)\Steam\steamapps\common\Megabonk\Megabonk_Data'
FPS = 30.0
REF = re.compile(r'AnimationClip:(.*)@([^#@]+)#(\d+)$')
CTRL = re.compile(r'AnimatorController:(.*)@([^#@]+)#(\d+)$')
M_IS_ACTIVE = zlib.crc32(b'm_IsActive')                      # binding-attribuut van GameObject.SetActive (typeID 1)


def qmul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz)


def axis(i, deg):
    h = math.radians(deg) / 2.0
    s = math.sin(h)
    return (s if i == 0 else 0.0, s if i == 1 else 0.0, s if i == 2 else 0.0, math.cos(h))


def euler_unity(e):
    """Quaternion.Euler(x, y, z): eerst z, dan x, dan y."""
    return qmul(qmul(axis(1, e[1]), axis(0, e[0])), axis(2, e[2]))


class Clip:
    """De curves van één AnimationClip: streamed (kubische stukken), dense (vaste stap) en constant, in die volgorde
    genummerd; de genericBindings verdelen die nummers (positie 3, quaternion 4, schaal 3, Euler 3, rest 1)."""

    def __init__(self, tt):
        c = tt['m_MuscleClip']['m_Clip']['data']
        st = c['m_StreamedClip']
        self.n_st = st['curveCount']
        self.keys = [[] for _ in range(self.n_st)]          # per curve: [(tijd, a, b, c, d)] oplopend
        self.pre = {}                                       # per curve: de waarde vóór de eerste echte sleutel
        raw = struct.pack('<%dI' % len(st['data']), *st['data'])
        pos = 0
        while pos < len(raw):
            ft, nk = struct.unpack_from('<fi', raw, pos)
            pos += 8
            for _ in range(nk):
                idx, a, b, cc, d = struct.unpack_from('<i4f', raw, pos)
                pos += 20
                if not 0 <= idx < self.n_st:
                    continue
                # het eerste beeld staat op -FLT_MAX: een constante tot de eerste echte sleutel (het deksel van de
                # kist in Open staat stil tot 0,5 s; achteruit doorrekenen liet het rondtollen); +oneindig: geen sleutel
                if ft <= -1e30:
                    self.pre[idx] = d
                elif math.isfinite(ft):
                    self.keys[idx].append((ft, a, b, cc, d))
        self.ktimes = [[k[0] for k in ks] for ks in self.keys]
        self.dense = c['m_DenseClip']
        self.const = c['m_ConstantClip']['data']
        self.bindings = tt['m_ClipBindingConstant']['genericBindings']
        self.start = float(tt['m_MuscleClip']['m_StartTime'])
        self.stop = float(tt['m_MuscleClip']['m_StopTime'])

    def value(self, i, t):
        if i < self.n_st:
            ks = self.keys[i]
            if not ks or t + 1e-7 < ks[0][0]:
                return self.pre.get(i, ks[0][4] if ks else 0.0)
            j = bisect.bisect_right(self.ktimes[i], t + 1e-7) - 1
            ft, a, b, cc, d = ks[j]
            dt = t - ft
            return ((a * dt + b) * dt + cc) * dt + d
        i -= self.n_st
        de = self.dense
        n = de['m_CurveCount']
        if i < n:
            f = (t - de['m_BeginTime']) * de['m_SampleRate']
            f0 = min(max(int(math.floor(f)), 0), de['m_FrameCount'] - 1)
            f1 = min(f0 + 1, de['m_FrameCount'] - 1)
            w = min(max(f - f0, 0.0), 1.0)
            s = de['m_SampleArray']
            return s[f0 * n + i] * (1.0 - w) + s[f1 * n + i] * w
        return float(self.const[i - n])

    def active_bindings(self):
        """[(padhash, curvenummer)] van de GameObject.SetActive-curves (typeID 1, attribuut m_IsActive)."""
        out = []
        k = 0
        for b in self.bindings:
            if b['typeID'] == 1 and b['attribute'] == M_IS_ACTIVE:
                out.append((b['path'], k))
            k += {1: 3, 2: 4, 3: 3, 4: 3}.get(b['attribute'], 1) if b['typeID'] == 4 else 1
        return out

    def euler_bindings(self):
        """[(padhash, eerste curvenummer)] van de Euler-draaiingen van Transforms."""
        return [(h, k) for h, a, k in self.transform_bindings() if a == 4]

    def transform_bindings(self):
        """[(padhash, attribuut, eerste curvenummer)] van alle Transform-bindings (1 positie, 2 quaternion, 3 schaal,
        4 Euler)."""
        out = []
        k = 0
        for b in self.bindings:
            size = {1: 3, 2: 4, 3: 3, 4: 3}.get(b['attribute'], 1) if b['typeID'] == 4 else 1
            if b['typeID'] == 4:
                out.append((b['path'], b['attribute'], k))
            k += size
        return out


def bone_paths(defaults=None):
    """Per controller-naam: crc32(pad) -> pad, met de paden vanaf elk object in de prefabs en scènes (data/_hierarchy)
    met een Animator die die controller speelt. Unity zoekt een binding op vanaf de Animator; die zit niet altijd op de
    root (Microwave/Microwave, B_ChestRigged in de scène ChestOpening). Een pad dat daar niet bestaat doet niets
    (HoverGuy: "Hoverboard" naast "Rig/Hoverboard"). defaults (dict): vult per controller pad -> het object uit de
    hiërarchie (pos, rot: de waarde die Unity met Write Defaults schrijft als de clip dat object niet beweegt)."""
    paths = {}

    def sub(n, p, out, dflt):
        for ch in n.get('children', []):
            q = (p + '/' if p else '') + ch['name']
            out[zlib.crc32(q.encode())] = q
            if dflt is not None:
                dflt.setdefault(q, ch)
            sub(ch, q, out, dflt)

    def walk(n):
        for c in n.get('components') or []:
            m = CTRL.match(str(c.get('m_Controller'))) if isinstance(c, dict) and c.get('_type') == 'Animator' else None
            if m:
                sub(n, '', paths.setdefault(m.group(1), {}),
                    defaults.setdefault(m.group(1), {}) if defaults is not None else None)
        for ch in n.get('children', []):
            walk(ch)

    for f in sorted((ROOT / 'data' / '_hierarchy').rglob('*.json')):
        j = json.load(open(f, encoding='utf-8'))
        if isinstance(j, dict):
            walk(j)
    return paths


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--game', default=GAME)
    ap.add_argument('--godot', default=str(ROOT / 'game'))
    ap.add_argument('--check-active', action='store_true', help='alleen de m_IsActive-regels, niets schrijven')
    a = ap.parse_args()
    import UnityPy
    src = Path(a.godot) / 'data' / '_unity'
    dst = src / 'AnimationEuler'
    dst.mkdir(parents=True, exist_ok=True)
    want = {}                                                   # bestand -> {pathID: naam}
    ctrls = {}                                                  # (bestand, pathID) -> controller-namen
    for f in sorted((src / 'AnimatorController').glob('*.json')):
        for ref in json.load(open(f, encoding='utf-8')).get('m_AnimationClips', []):
            m = REF.match(str(ref))
            if m:
                want.setdefault(m.group(2), {})[int(m.group(3))] = m.group(1)
                ctrls.setdefault((m.group(2), int(m.group(3))), set()).add(f.stem.split(' @')[0])
    all_defaults = {}
    all_paths = bone_paths(all_defaults)
    n_clips = n_bones = n_mixed = n_active = 0
    unknown = set()
    for fname, ids in sorted(want.items()):
        env = UnityPy.load(str(Path(a.game) / fname))
        for o in env.objects:
            if o.type.name != 'AnimationClip' or o.path_id not in ids:
                continue
            clip = Clip(o.read_typetree())
            bones = {}
            n = max(int(round((clip.stop - clip.start) * FPS)), 0)
            times = [min(clip.start + i / FPS, clip.stop) for i in range(n + 1)]
            paths = {}
            for c in sorted(ctrls[(fname, o.path_id)]):
                paths.update(all_paths.get(c, {}))
            if not any(c in all_paths for c in ctrls[(fname, o.path_id)]):
                print('geen Animator met de controller van %s (%s)' % (ids[o.path_id], ', '.join(ctrls[(fname, o.path_id)])))
            n_active += print_active(clip, '%s @%d' % (ids[o.path_id], o.path_id), paths, ctrls[(fname, o.path_id)])
            if a.check_active:
                continue
            for ph, k in clip.euler_bindings():
                path = paths.get(ph)
                if path is None:
                    unknown.add(ph)
                    continue
                keys = []
                for t in times:
                    q = euler_unity([clip.value(k + c, t) for c in range(3)])
                    keys.append([round(q[0], 5), round(-q[1], 5), round(-q[2], 5), round(q[3], 5)])
                bones[path.split('/')[-1]] = keys
            name = ids[o.path_id]
            out = {'name': name, 'fps': FPS, 'start': clip.start, 'stop': clip.stop, 'bones': bones}
            dflt = {}
            for c in sorted(ctrls[(fname, o.path_id)]):
                dflt.update(all_defaults.get(c, {}))
            mixed = mixed_bones(clip, paths, dflt)
            if mixed:
                out['mixed'] = mixed
                n_mixed += len(mixed['rot'])
            (dst / ('%s @%d.json' % (name, o.path_id))).write_text(json.dumps(out, separators=(',', ':')), encoding='utf-8')
            n_clips += 1
            n_bones += len(bones)
    if a.check_active:
        print('m_IsActive: %d curves' % n_active)
        return
    print('AnimationEuler: %d clips, %d bot-tracks, %d onbekende paden, %d gemengde botten, %d m_IsActive-curves' % (
        n_clips, n_bones, len(unknown), n_mixed, n_active))


def print_active(clip, key, paths, ctrls):
    """Schrijft per GameObject.SetActive-curve van de clip een regel 'm_IsActive <clip @id> [<controllers>] <pad> = <waarde>'
    (gemeten op 0, 10, 25, 50, 75, 90 en 100 % van de clip; 'NIET CONSTANT' als de waarde verandert: dan klopt de tabel
    ACTIVE in clip_euler.gd, die één waarde per clip heeft, niet meer). Een pad dat vanaf de Animator niet bestaat doet in
    Unity niets (Athena: het handschild). Geeft het aantal curves."""
    act = clip.active_bindings()
    for h, k in act:
        vals = sorted({round(clip.value(k, clip.start + (clip.stop - clip.start) * f), 4)
                       for f in (0.0, 0.1, 0.25, 0.5, 0.75, 0.9, 1.0)})
        path = paths.get(h, 'onbekend pad %d (bestaat niet in het prefab: doet niets)' % h)
        print('m_IsActive %s [%s] %s = %s%s' % (key, ', '.join(sorted(ctrls)), path, 'aan' if vals[0] > 0.5 else 'uit',
                                                 '' if len(vals) == 1 else ' NIET CONSTANT %s' % vals))
    return len(act)


MIXED_FPS = 120.0


def mixed_bones(clip, paths, dflt):
    """Botten waarop AssetStudio ook de curves van een pad zette dat vanaf de Animator niet bestaat (op naam: HoverGuy
    "Hoverboard" naast "Rig/Hoverboard", alle vijf clips). Unity doet niets met dat pad (gemeten: docs/11 §11b); de
    FBX-track mengt beide (HoverJump: het board springt tussen sleutels 1,2-1,8 m weg, HoverFalling: draaiing van de
    verkeerde curve). Voor zo'n bot de hele lokale houding zoals Unity hem zet, uit het geldige pad: draaiing (Euler-
    of quaternion-curve) en plek; zonder curve de waarde uit de prefab (Write Defaults). 120 sleutels per s: de board-
    curves houden een stand vast en springen dan in 1/60 s 45° door (stop-motion); op 30/s werd dat een vloeiende draai.
    Geeft {"fps", "rot": {bot: [[x,y,z,w], ...]}, "pos": {bot: [[x,y,z], ...]}, "pos_rest": {bot: [x,y,z]}} (plek in
    Unity-eenheden, X gespiegeld; clip_euler.gd rekent de schaal van de FBX uit met de rust van het bot / pos_rest),
    of None."""
    cand = {}                                       # crc32 van elk achtervoegsel van een bestaand pad -> achtervoegsel
    for p in paths.values():
        parts = p.split('/')
        for i in range(1, len(parts)):
            cand.setdefault(zlib.crc32('/'.join(parts[i:]).encode()), '/'.join(parts[i:]))
    binds = clip.transform_bindings()
    hit = {cand[h].split('/')[-1] for h, _, _ in binds if h not in paths and h in cand}
    if not hit:
        return None
    n = max(int(round((clip.stop - clip.start) * MIXED_FPS)), 0)
    times = [min(clip.start + i / MIXED_FPS, clip.stop) for i in range(n + 1)]
    out = {'fps': MIXED_FPS, 'rot': {}, 'pos': {}, 'pos_rest': {}}
    for bone in sorted(hit):
        valid = [p for p in paths.values() if p.split('/')[-1] == bone]
        if len(valid) != 1 or valid[0] not in dflt:
            print('gemengd bot %s: geen eenduidig pad (%s)' % (bone, valid))
            continue
        vh = zlib.crc32(valid[0].encode())
        node = dflt[valid[0]]
        dp = node.get('pos') or {'x': 0.0, 'y': 0.0, 'z': 0.0}
        dr = node.get('rot') or {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0}
        attr = {a: k for h, a, k in binds if h == vh}
        rot, pos = [], []
        for t in times:
            if 4 in attr:
                q = euler_unity([clip.value(attr[4] + c, t) for c in range(3)])
            elif 2 in attr:
                q = [clip.value(attr[2] + c, t) for c in range(4)]
            else:
                q = [dr['x'], dr['y'], dr['z'], dr['w']]
            s = math.sqrt(sum(v * v for v in q)) or 1.0
            rot.append([round(q[0] / s, 5), round(-q[1] / s, 5), round(-q[2] / s, 5), round(q[3] / s, 5)])
            v = [clip.value(attr[1] + c, t) for c in range(3)] if 1 in attr else [dp['x'], dp['y'], dp['z']]
            pos.append([round(-v[0], 6), round(v[1], 6), round(v[2], 6)])
        out['rot'][bone] = rot
        out['pos'][bone] = pos
        out['pos_rest'][bone] = [-dp['x'], dp['y'], dp['z']]
    return out if out['rot'] else None


if __name__ == '__main__':
    main()
