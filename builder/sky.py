"""Makes the sky of every stage from the player's own copy of the game: game/assets/mb/textures/sky/<StageData>.png.

One strip of 6 faces per stage (+X, -X, +Y, -Y, +Z, -Z in Godot axes, so Unity's x is mirrored). It does what the
"Skybox/Cubemap Extended" material of the game does: exposure, tint, rotation, vertical offset and fog towards the horizon.
"""
import json, math, struct, sys
from pathlib import Path
import numpy as np
import UnityPy
from UnityPy.enums import TextureFormat
from UnityPy.export.Texture2DConverter import parse_image_data
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'data'
SIZE = 1024
TIME = 2.98             # seconds: the sky turns very slowly in the game, this is where we freeze it
IMPORT = '''[remap]

importer="cubemap_texture"
type="CompressedCubemap"

[deps]

source_file="res://assets/mb/textures/sky/{name}"

[params]

compress/mode=0
compress/high_quality=false
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/channel_pack=0
mipmaps/generate=false
mipmaps/limit=-1
slices/arrangement=3
'''


def to_linear(c):
    c = np.asarray(c, dtype=np.float32)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def directions(n):
    """Direction of every pixel of the 6 faces (graphics card convention), shape (6, n, n, 3)."""
    a = (np.arange(n, dtype=np.float32) + 0.5) / n * 2 - 1
    s, t = np.meshgrid(a, a)
    o = np.ones_like(s)
    return np.stack([np.stack(v, -1) for v in ((o, -t, -s), (-o, -t, s), (s, o, t), (s, -o, -t), (s, -t, o), (-s, -t, -o))])


def sample(cube, d, linear):
    """Look up directions d (..., 3) in cube (6, n, n, 3)."""
    n = cube.shape[1]
    x, y, z = d[..., 0], d[..., 1], d[..., 2]
    ax, ay, az = np.abs(x), np.abs(y), np.abs(z)
    isx = (ax >= ay) & (ax >= az)
    isy = ~isx & (ay >= az)
    face = np.where(isx, np.where(x > 0, 0, 1), np.where(isy, np.where(y > 0, 2, 3), np.where(z > 0, 4, 5)))
    m = np.where(isx, ax, np.where(isy, ay, az))
    s = np.where(isx, np.where(x > 0, -z, z), np.where(isy, x, np.where(z > 0, x, -x))) / m
    t = np.where(isx, -y, np.where(isy, np.where(y > 0, z, -z), -y)) / m
    u, v = (s + 1) / 2 * n, (t + 1) / 2 * n
    if not linear:
        return cube[face, np.clip(v.astype(int), 0, n - 1), np.clip(u.astype(int), 0, n - 1)]
    u, v = u - 0.5, v - 0.5
    u0, v0 = np.floor(u).astype(int), np.floor(v).astype(int)
    fu, fv = (u - u0)[..., None], (v - v0)[..., None]
    cl = lambda k: np.clip(k, 0, n - 1)
    return ((cube[face, cl(v0), cl(u0)] * (1 - fu) + cube[face, cl(v0), cl(u0 + 1)] * fu) * (1 - fv)
            + (cube[face, cl(v0 + 1), cl(u0)] * (1 - fu) + cube[face, cl(v0 + 1), cl(u0 + 1)] * fu) * fv)


def load_cubes(game, wanted):
    out = {}
    env = UnityPy.load(str(game / 'sharedassets1.assets'))
    for o in env.objects:
        if o.type.name != 'Cubemap' or o.path_id not in wanted:
            continue
        t = o.read_typetree()
        n = t['m_Width']
        data = bytes(t.get('image data') or b'')
        if not data:
            sd = t['m_StreamData']
            with open(game / Path(sd['path']).name, 'rb') as f:
                f.seek(sd['offset'])
                data = f.read(sd['size'])
        h, fmt = t['m_Height'], TextureFormat(t['m_TextureFormat'])
        if 'Crunched' in fmt.name:
            # one crunch stream holds all 6 faces, and the decoder only has room for 1. The stream stores the faces one after
            # the other as if it were a single tall image, so say that in its header: 1 face, 6 times as high.
            b = bytearray(data)
            if (struct.unpack_from('>HH', b, 12), b[17]) != ((n, h), 6):
                raise ValueError('unexpected sky texture %s' % t['m_Name'])
            struct.pack_into('>H', b, 14, h * 6)
            b[17] = 1
            tall = parse_image_data(bytes(b), n, h * 6, fmt, o.version, o.platform, flip=False)
        else:
            tall = parse_image_data(data, n, h * 6, fmt, o.version, o.platform, flip=False)
        img = np.asarray(tall.convert('RGB'), dtype=np.float32).reshape(6, h, n, 3) / 255
        out[o.path_id] = (to_linear(img) if t['m_ColorSpace'] == 1 else img, t['m_TextureSettings']['m_FilterMode'])
    return out


def bake(mat, cube, fog, size=SIZE):
    f, tint = mat['floats'], mat['colors']['_TintColor']
    d = directions(size)
    d = d / np.linalg.norm(d, axis=-1, keepdims=True)
    x, y, z = -d[..., 0], d[..., 1], d[..., 2]            # Godot -> Unity
    light = 4.594794 * to_linear([tint[k] for k in 'rgb']) * f['_Exposure']
    if cube is None:                                      # no texture set: Unity uses plain grey
        col = np.broadcast_to(to_linear(0.5) * light, d.shape)
    else:
        img, filt = cube
        a = 1.0 - math.radians(f['_Rotation'] + TIME * f['_RotationSpeed']) if f['_EnableRotation'] else 0.0
        c, s = math.cos(a), math.sin(a)
        look = np.stack([x * c + z * s, y - f["_CubemapPosition"], z * c - x * s], -1)
        col = sample(img, look, filt != 0) * light
    if f['_EnableFog']:
        m = np.minimum((np.abs(y - f['_FogPosition']) / f['_FogHeight']) ** (1 - f['_FogSmoothness']), 1)
        m = m * (1 - f['_FogFill'])
        m = (1 + f['_FogIntensity'] * (m - 1))[..., None]
        fc = to_linear([fog[k] for k in 'rgb'])
        col = fc + m * (col - fc)
    return (to_srgb(col) * 255 + 0.5).astype(np.uint8)


def main(game, out):
    stages = [json.loads(p.read_text(encoding='utf-8')) for p in sorted((DATA / 'StageData').glob('*.json'))]
    mats = {}
    for p in (DATA / '_unity' / 'Material').glob('Skybox_*.json'):
        m = json.loads(p.read_text(encoding='utf-8'))
        mats[m['_source']] = m
    pid = lambda r: int(r.rsplit('#', 1)[1]) if r else None
    cubes = load_cubes(game, {pid(m['textures'].get('_Tex')) for m in mats.values()})
    out.mkdir(parents=True, exist_ok=True)
    for st in stages:
        m = mats.get((st.get('skybox') or '').rsplit('@', 1)[-1])
        if m is None:
            continue
        img = bake(m, cubes.get(pid(m['textures'].get('_Tex'))), st['fogColor'])
        name = st['m_Name'] + '.png'
        Image.fromarray(np.concatenate(list(img), axis=1)).save(out / name)
        (out / (name + '.import')).write_text(IMPORT.format(name=name), encoding='utf-8', newline='\n')
        print('sky', name, flush=True)


if __name__ == '__main__':
    main(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / 'game/assets/mb/textures/sky')
