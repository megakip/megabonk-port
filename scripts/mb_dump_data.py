# Dump Megabonk's game data to JSON: every ScriptableObject (WeaponData, EnemyData, ItemData, CharacterData, ...)
# and, with --components, every MonoBehaviour on a GameObject (prefab settings). The MonoBehaviour layout comes from
# the il2cpp code (TypeTreeGeneratorAPI, AssetStudio backend), so no dummy DLLs are needed.
#   venv/Scripts/python.exe -I scripts/mb_dump_data.py [--game <Megabonk_Data>] [--out data] [--only A,B] [--components]
# Output: data/<Class>/<m_Name>.json (scriptable objects), data/_components/<Class>/<GameObject>.json (--components),
# data/_index.json (class -> names), data/enums.json (every enum of Assembly-CSharp).
# Enum fields are written as their name ("SizeMultiplier"), references to other assets as
# "<Type>:<Name>@<file>#<pathID>" (Type = script class for MonoBehaviours).
import json, os, re, sys, time
from collections import defaultdict
from pathlib import Path
import UnityPy
from UnityPy.helpers.TypeTreeGenerator import TypeTreeGenerator

ROOT = Path(__file__).resolve().parent.parent
GAME = os.environ.get('MEGABONK_DATA') or r'C:\Program Files (x86)\Steam\steamapps\common\Megabonk\Megabonk_Data'
UNITY = '2023.2.22f1'
LOCALE = 'en'
BAD = re.compile(r'[<>:"/\\|?*]')
LEFTOVER = re.compile(r'Expected to read (\d+) bytes, but only read (\d+) bytes')


def decode_spline_container(b):
    """Unity.Splines 2.x SplineContainer from its raw bytes (the generated type tree leaves the knots out):
    {splines: [{knots: [{position, tangentIn, tangentOut, rotation}], meta: [{mode, tension}], closed}]}."""
    import struct

    def spline(p):
        mode, cnt = struct.unpack_from('<ii', b, p)
        p += 8
        knots = []
        for _ in range(cnt):
            v = struct.unpack_from('<13f', b, p)
            p += 52
            knots.append({'position': v[0:3], 'tangentIn': v[3:6], 'tangentOut': v[6:9], 'rotation': v[9:13]})
        nmeta = struct.unpack_from('<i', b, p)[0]
        p += 4
        meta = [dict(zip(('mode', 'tension'), struct.unpack_from('<if', b, p + 8 * i))) for i in range(nmeta)]
        p += 8 * nmeta
        closed = bool(b[p])
        p += 4 + 16                     # bool (aligned) + 4 empty SplineData dictionaries
        return {'editMode': mode, 'knots': knots, 'meta': meta, 'closed': closed}, p

    p = 12 + 4 + 12                     # m_GameObject, m_Enabled (aligned), m_Script
    n = struct.unpack_from('<i', b, p)[0]
    p = (p + 4 + n + 3) & ~3            # m_Name
    _, p = spline(p)                    # m_Spline: the old single spline, empty in this build
    count = struct.unpack_from('<i', b, p)[0]
    p += 4
    out = []
    for _ in range(count):
        s, p = spline(p)
        out.append(s)
    return {'splines': out, '_decoded': 'raw bytes, Unity.Splines 2.x layout'}


def parse_cs(path, lo, hi):
    """Enums and field types of the types with TypeDefIndex lo..hi (Assembly-CSharp) from il2cpp.cs."""
    TYPE = re.compile(r'^(\t*)(?:\[.*\]\s*)?[\w ]*\b(class|struct|enum|interface)\s+([^\s<:]+)(?:<[^>]*>)?\s*(?::\s*([\w.]+))?.*// TypeDefIndex: (\d+)')
    FIELD = re.compile(r'^\s*(?:\[.*\]\s*)?(?:public|private|protected|internal)\s+(?:readonly\s+)?([\w.<>\[\], ]+?)\s+(\w+); // 0x')
    ENUMV = re.compile(r'^\s*(\w+) = (-?\d+),?$')
    enums, fields, bases, flags = {}, {}, {}, set()
    cur, kind, depth = None, None, -1
    pending_flags = False
    for line in open(path, encoding='utf-8'):
        line = line.rstrip('\n')
        m = TYPE.match(line)
        if m:
            tdi = int(m.group(5))
            cur = m.group(3) if lo <= tdi <= hi else None
            kind, depth = m.group(2), len(m.group(1))
            if cur:
                if kind == 'enum':
                    enums.setdefault(cur, {})
                    if pending_flags or '[Flags]' in line:
                        flags.add(cur)
                else:
                    fields.setdefault(cur, {})
                    if m.group(4):
                        bases[cur] = m.group(4).split('.')[-1]
            pending_flags = False
            continue
        if line.strip().startswith('[Flags]'):
            pending_flags = True
        if not cur:
            continue
        if kind == 'enum':
            e = ENUMV.match(line)
            if e and e.group(1) != 'value__':
                enums[cur][int(e.group(2))] = e.group(1)
        else:
            f = FIELD.match(line)
            if f:
                fields[cur].setdefault(f.group(2), f.group(1).split('.')[-1])
    return enums, fields, bases, flags


class Dumper:
    def __init__(self, game, out):
        t0 = time.time()
        self.out = out
        self.gen = TypeTreeGenerator(UNITY, 'AssetStudio')
        dll, meta = ROOT / 're/bin/GameAssembly.dll', ROOT / 're/bin/global-metadata.dat'
        if not dll.exists():                                # no copies in re/bin: read them from the game itself
            dll, meta = Path(game).parent / 'GameAssembly.dll', Path(game) / 'il2cpp_data/Metadata/global-metadata.dat'
        self.gen.load_il2cpp(dll.read_bytes(), meta.read_bytes())
        self.env = UnityPy.load(game)
        self.env.typetree_generator = self.gen
        print('loaded %d files in %.0f s' % (len(self.env.files), time.time() - t0), flush=True)
        cs = ROOT / 're/inspector/cs/il2cpp.cs'
        lo, hi = map(int, re.search(r'Assembly-CSharp\.dll .* Types (\d+)-(\d+)', open(cs, encoding='utf-8').read(400000)).groups())
        self.enums, self.fields, self.bases, self.flags = parse_cs(cs, lo, hi)
        self.files = {}
        self._collect(self.env.files)
        self.scripts, self.names, self.warn = {}, {}, []
        self.strings = self.load_strings(LOCALE)

    def load_strings(self, locale):
        """{(table GUID, key id): text} for one locale, from the Unity Localization string tables."""
        shared, tables = {}, []
        for o in self.env.objects:
            if o.type.name != 'MonoBehaviour':
                continue
            try:
                (cls, _), head = self.script_class(o)
                if cls == 'SharedTableData':
                    d = o.read_typetree(check_read=False)
                    shared[(o.assets_file.name, o.path_id)] = d
                elif cls == 'StringTable' and head.m_Name.endswith('_' + locale):
                    tables.append((o.assets_file, o.read_typetree(check_read=False)))
            except Exception:
                pass
        out, keys = {}, {}
        for d in shared.values():
            for e in d['m_Entries']:
                keys[e['m_Id']] = '%s/%s' % (d['m_TableCollectionName'], e['m_Key'])
        for af, t in tables:
            sp = t['m_SharedData']
            f = self.file_of(af, sp['m_FileID'])
            sd = shared.get((f.name, sp['m_PathID'])) if f else None
            if not sd:
                continue
            guid = sd['m_TableCollectionNameGuidString']
            for e in t['m_TableData']:
                out[(guid, e['m_Id'])] = e['m_Localized']
        self.string_keys = keys
        return out

    def _collect(self, files):
        for name, f in files.items():
            if hasattr(f, 'objects') and isinstance(getattr(f, 'objects'), dict):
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

    def script_class(self, o):
        head = o.parse_monobehaviour_head()
        key = (o.assets_file.name, head.m_Script.m_FileID, head.m_Script.m_PathID)
        if key not in self.scripts:
            try:
                s = head.m_Script.deref_parse_as_object()
                self.scripts[key] = (s.m_ClassName, s.m_Namespace)
            except Exception:
                self.scripts[key] = ('?', '')
        return self.scripts[key], head

    def ref_name(self, af, file_id, path_id):
        if path_id == 0:
            return None
        f = self.file_of(af, file_id)
        if f is None or path_id not in f.objects:
            return '?@%d#%d' % (file_id, path_id)
        key = (f.name, path_id)
        if key not in self.names:
            o = f.objects[path_id]
            t, n = o.type.name, ''
            try:
                if t == 'MonoBehaviour':
                    (t, _), head = self.script_class(o)
                    n = head.m_Name or ''
                    if not n and head.m_GameObject.m_PathID:
                        n = self.ref_name(o.assets_file, head.m_GameObject.m_FileID, head.m_GameObject.m_PathID).split(':', 1)[1].split('@')[0]
                elif t in ('GameObject', 'Transform', 'MonoScript'):
                    d = o.parse_as_dict()
                    n = d.get('m_Name') or d.get('m_ClassName') or ''
                    if t == 'Transform':
                        n = self.ref_name(o.assets_file, d['m_GameObject']['m_FileID'], d['m_GameObject']['m_PathID']).split(':', 1)[1].split('@')[0]
                else:
                    n = o.peek_name() or ''
            except Exception:
                pass
            self.names[key] = '%s:%s@%s#%d' % (t, n, f.name, path_id)
        return self.names[key]

    def field_type(self, cls, name):
        while cls:
            t = self.fields.get(cls, {}).get(name)
            if t:
                return t
            cls = self.bases.get(cls)
        return None

    def label(self, enum, v):
        vals = self.enums[enum]
        if v in vals:
            return vals[v]
        if enum in self.flags and isinstance(v, int) and v > 0:
            parts = [n for k, n in sorted(vals.items()) if k > 0 and v & k == k]
            if parts:
                return '|'.join(parts)
        return v

    def clean(self, af, v, cls=None, key=None):
        """Walk the typetree dict: PPtrs -> reference strings, enum ints -> names (field type from il2cpp.cs)."""
        if isinstance(v, dict):
            if set(v) == {'m_FileID', 'm_PathID'}:
                return self.ref_name(af, v['m_FileID'], v['m_PathID'])
            if 'm_TableReference' in v and 'm_TableEntryReference' in v:      # LocalizedString -> its English text
                guid = v['m_TableReference'].get('m_TableCollectionName', '').replace('GUID:', '')
                kid = v['m_TableEntryReference'].get('m_KeyId', 0)
                if (guid, kid) in self.strings:
                    return self.strings[(guid, kid)]
                if not kid and not v['m_TableEntryReference'].get('m_Key'):
                    return None
            sub = self.field_type(cls, key) if cls and key else None
            return {k: self.clean(af, x, self._elem(sub) if sub else (cls if key is None else None), k) for k, x in v.items()}
        if isinstance(v, list):
            return [self.clean(af, x, cls, key) for x in v]
        if isinstance(v, int) and not isinstance(v, bool) and cls and key:
            t = self._elem(self.field_type(cls, key) or '')
            if t in self.enums:
                return self.label(t, v)
        return v

    @staticmethod
    def _elem(t):
        """List<StatModifier> / StatModifier[] -> StatModifier."""
        m = re.match(r'(?:List|HashSet)<(\w+)>$', t or '')
        if m:
            return m.group(1)
        return (t or '').rstrip('[]')

    def read(self, o, cls=''):
        try:
            return o.read_typetree()
        except ValueError as e:
            m = LEFTOVER.search(str(e))
            if not m:
                raise
            # objects with a [SerializeReference] type somewhere (LocalizedString) end in an 8-byte empty
            # ManagedReferencesRegistry that the generated tree leaves out; anything else is a real mismatch
            short = int(m.group(1)) - int(m.group(2))
            if short != 8:
                self.warn.append('%s %s#%d: %d bytes left (read with check_read=False)' % (cls, o.assets_file.name, o.path_id, short))
            return o.read_typetree(check_read=False)

    def dump(self, only, components):
        t0 = time.time()
        index = defaultdict(list)
        used = set()
        stats = defaultdict(int)
        for o in self.env.objects:
            if o.type.name != 'MonoBehaviour':
                continue
            try:
                (cls, ns), head = self.script_class(o)
            except Exception as e:
                stats['head failed'] += 1
                continue
            if only and cls not in only:
                continue
            on_go = head.m_GameObject.m_PathID != 0
            if on_go and not components:
                continue
            try:
                raw = decode_spline_container(o.get_raw_data()) if cls == 'SplineContainer' else self.read(o, cls)
                # the generated tree misreads m_Script (m_Enabled is not aligned in it); _class says the same
                for k in ('m_GameObject', 'm_Enabled', 'm_Script'):
                    raw.pop(k, None)
                d = self.clean(o.assets_file, raw, cls)
            except Exception as e:
                stats['read failed'] += 1
                self.warn.append('%s %s#%d: %s' % (cls, o.assets_file.name, o.path_id, str(e)[:200]))
                continue
            if on_go:
                name = self.ref_name(o.assets_file, head.m_GameObject.m_FileID, head.m_GameObject.m_PathID).split(':', 1)[1].split('@')[0]
                folder = self.out / '_components' / BAD.sub('_', cls)
            else:
                name = head.m_Name or str(o.path_id)
                folder = self.out / BAD.sub('_', cls)
            base = BAD.sub('_', name)
            p = folder / (base + '.json')
            if str(p).lower() in used:
                p = folder / ('%s @%d.json' % (base, o.path_id))
            used.add(str(p).lower())
            folder.mkdir(parents=True, exist_ok=True)
            d = {'_class': (ns + '.' if ns else '') + cls, '_source': '%s#%d' % (o.assets_file.name, o.path_id), **d}
            p.write_text(json.dumps(d, indent=1, ensure_ascii=False, default=str), encoding='utf-8')
            index[('_components/' if on_go else '') + cls].append(p.stem)
            stats['written'] += 1
            if stats['written'] % 500 == 0:
                print('[%5.0f s] %d written' % (time.time() - t0, stats['written']), flush=True)
        self.out.mkdir(parents=True, exist_ok=True)
        (self.out / '_index.json').write_text(json.dumps({k: sorted(v) for k, v in sorted(index.items())}, indent=1), encoding='utf-8')
        (self.out / 'enums.json').write_text(json.dumps({k: {str(a): b for a, b in sorted(v.items())} for k, v in sorted(self.enums.items())}, indent=1), encoding='utf-8')
        texts = {self.string_keys.get(kid, '%s/%d' % (guid, kid)): t for (guid, kid), t in self.strings.items()}
        (self.out / ('strings_%s.json' % LOCALE)).write_text(json.dumps(dict(sorted(texts.items())), indent=1, ensure_ascii=False), encoding='utf-8')
        (self.out / '_warnings.txt').write_text('\n'.join(self.warn) + '\n', encoding='utf-8')
        print('done in %.0f s: %s, %d classes, %d warnings -> %s' % (time.time() - t0, dict(stats), len(index), len(self.warn), self.out), flush=True)


def main():
    args = sys.argv[1:]
    def opt(name, default):
        if name in args:
            i = args.index(name)
            v = args[i + 1]
            del args[i:i + 2]
            return v
        return default
    game = opt('--game', GAME)
    out = Path(opt('--out', str(ROOT / 'data')))
    only = set(filter(None, opt('--only', '').split(',')))
    Dumper(game, out).dump(only, '--components' in args)


if __name__ == '__main__':
    main()
