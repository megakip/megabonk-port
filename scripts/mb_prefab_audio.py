# Index of every AudioSource in the scenes and prefabs of Megabonk, for the Godot remake (sounds that start when a
# prefab is switched on: weapons, hits, explosions, footsteps, map objects). Read-only on the game files.
#   venv/Scripts/python.exe -I scripts/mb_prefab_audio.py [--game <Megabonk_Data>] [--out <file.json>]
# Default game: re/game_21750826/Megabonk_Data (the copy the meter measures). Default output: data/_audio/prefab_audio.json
# (copy it to game/data/prefab_audio.json).
# Per AudioSource: the root GameObject of its prefab/scene object ("GameObject:<name>@<file>#<id>"), the path below it,
# whether every GameObject on that path is active, the AudioSource fields that matter for the sound (clip, volume, pitch,
# loop, playOnAwake, enabled, rolloffMode 0 log / 1 linear / 2 custom, min/max distance, spatialBlend = the first key of
# panLevelCustomCurve, the custom rolloff curve), and the RandomSfx / AudioSpamFilter on the same GameObject (fields from
# data/_components, made by mb_dump_data.py --components).
import json, os, sys, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from mb_dump_unity import UnityDumper  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
GAME = os.environ.get('MEGABONK_DATA') or str(ROOT / 're' / 'game_21750826' / 'Megabonk_Data')


def components_by_source(cls):
    out = {}
    for f in (ROOT / 'data' / '_components' / cls).glob('*.json'):
        try:
            d = json.loads(f.read_text(encoding='utf-8'))
        except Exception:
            continue
        if isinstance(d, dict) and d.get('_source'):
            out[d['_source']] = d
    return out


def curve_keys(c):
    if not isinstance(c, dict):
        return []
    return [[round(k.get('time', 0.0), 5), round(k.get('value', 0.0), 5), round(k.get('inSlope', 0.0), 5),
             round(k.get('outSlope', 0.0), 5)] for k in c.get('m_Curve', [])]


def main():
    args = sys.argv[1:]
    game = args[args.index('--game') + 1] if '--game' in args else GAME
    out = Path(args[args.index('--out') + 1]) if '--out' in args else ROOT / 'data' / '_audio' / 'prefab_audio.json'
    rsfx = components_by_source('RandomSfx')
    spam = components_by_source('AudioSpamFilter')
    d = UnityDumper(game, ROOT / 'data')
    t0 = time.time()
    entries = []
    for fname, f in sorted(d.files.items()):
        if not (fname.startswith('level') or fname.startswith('sharedassets')) or fname.endswith(('.ress', '.resource')):
            continue
        for o in list(f.objects.values()):
            if o.type.name != 'AudioSource':
                continue
            try:
                tt = o.read_typetree()
                af = o.assets_file
                go_obj = d.obj(af, tt['m_GameObject'])
                go = go_obj.read_typetree()
            except Exception as e:
                print('  %s#%d: %s' % (fname, o.path_id, str(e)[:120]), flush=True)
                continue
            # walk up to the root, remembering names and active flags
            names, active = [], True
            g_obj, g = go_obj, go
            root_ptr = tt['m_GameObject']
            same = []
            for c in go.get('m_Component', []):
                co = d.obj(go_obj.assets_file, c['component'])
                if co is not None and co.type.name == 'MonoBehaviour':
                    try:
                        same.append((d.script_class(co).split('.')[-1], '%s#%d' % (co.assets_file.name, co.path_id)))
                    except Exception:
                        pass
            while True:
                names.append(g.get('m_Name', ''))
                active = active and bool(g.get('m_IsActive', 1))
                tr_obj = None
                for c in g.get('m_Component', []):
                    co = d.obj(g_obj.assets_file, c['component'])
                    if co is not None and co.type.name in ('Transform', 'RectTransform'):
                        tr_obj = co
                        break
                if tr_obj is None:
                    break
                tr = tr_obj.read_typetree()
                father = tr.get('m_Father', {})
                if father.get('m_PathID', 0) == 0:
                    root_ptr = tr['m_GameObject']
                    root_file = tr_obj.assets_file
                    break
                ftr = d.obj(tr_obj.assets_file, father)
                if ftr is None:
                    break
                ftt = ftr.read_typetree()
                g_obj = d.obj(ftr.assets_file, ftt['m_GameObject'])
                if g_obj is None:
                    break
                g = g_obj.read_typetree()
            else:
                pass
            names.reverse()
            root_ref = d.ref(g_obj.assets_file, {'m_FileID': 0, 'm_PathID': g_obj.path_id})
            rs = next((rsfx.get(src) for cls, src in same if cls == 'RandomSfx'), None)
            sp = next((spam.get(src) for cls, src in same if cls == 'AudioSpamFilter'), None)
            pan = curve_keys(tt.get('panLevelCustomCurve'))
            e = {
                'src': '%s#%d' % (af.name, o.path_id),
                'root': root_ref,
                'root_name': names[0] if names else '',
                'path': '/'.join(names[1:]),
                'active': active,
                'enabled': bool(tt.get('m_Enabled', 1)),
                'clip': d.ref(af, tt.get('m_audioClip')),
                'vol': round(tt.get('m_Volume', 1.0), 5),
                'pitch': round(tt.get('m_Pitch', 1.0), 5),
                'loop': bool(tt.get('Loop', False)),
                'awake': bool(tt.get('m_PlayOnAwake', False)),
                'rolloff': int(tt.get('rolloffMode', 0)),
                'min': round(tt.get('MinDistance', 1.0), 5),
                'max': round(tt.get('MaxDistance', 500.0), 5),
                'blend': pan[0][1] if pan else 0.0,
                'curve': curve_keys(tt.get('rolloffCustomCurve')) if int(tt.get('rolloffMode', 0)) == 2 else [],
                'mixer': d.ref(af, tt.get('OutputAudioMixerGroup')),
            }
            if rs:
                e['random'] = {'sounds': rs.get('sounds') or [], 'min_pitch': rs.get('minPitch', 1.0),
                               'max_pitch': rs.get('maxPitch', 1.0), 'random_volume': rs.get('randomVolume', 0.0),
                               'play_on_awake': bool(rs.get('playOnAwake', False))}
            if sp:
                e['spam'] = {'delay': sp.get('spamDelay', 0.06), 'min_mult': sp.get('minVolumeMultiplier', 0.5),
                             'max_interval': sp.get('maxInterval', 0.4), 'override_min': sp.get('overrideMinInterval', 0.0)}
            entries.append(e)
    out.parent.mkdir(parents=True, exist_ok=True)
    by_root = {}
    for e in entries:
        by_root.setdefault(e['root'], []).append(e)
    out.write_text(json.dumps({'by_root': by_root}, indent=1, ensure_ascii=False), encoding='utf-8')
    print('%d AudioSources in %d roots -> %s (%.0f s)' % (len(entries), len(by_root), out, time.time() - t0), flush=True)


if __name__ == '__main__':
    main()
