# Maakt het asset-pakket van de Switch-lader (megabonk-nx, source/asset_pack.c, PACK_VERSION 2) op de pc,
# rechtstreeks uit een Godot 4.7 game.pck. Zo hoeft de Switch het niet zelf te bouwen (dat duurt daar uren).
#
# Gebruik:  python -I pck_naar_nxpack.py <game.pck> <map> [--oude-namen]
#   schrijft <map>/assets.nxpack en <map>/assets.nxidx (bv. G:/switch/megabonk_nx).
#   Paden zoals in de pck ("assets/mb/x.png"): voor de lader vanaf megabonk-nx 3950b8d (die leest ook nog oude
#   pakketten). --oude-namen: voor de oude lader (afgeknipte namen, zie loader_name).
# De lader gebruikt het pakket als het niet "stale" is: assets/project.binary mag niet nieuwer zijn dan het pakket
# (schrijf het pakket dus NA de losse assets), en de verpakte project.binary moet gelijk zijn aan de losse.
#
# Formaat (asset_pack.c):
#   PackHeader  "SSNXPAK1", u32 versie 2, u32 0, u64 pack_id, u64 file_size, u64 data_checksum   (40 bytes)
#   data: per bestand op een 16-byte grens na de kop, in strcmp-volgorde van het pad
#   IndexHeader "SSNXIDX1", u32 versie 2, u32 aantal, u64 pack_id, u64 pack_size, u64 paths_size, u64 checksum,
#               u64 data_checksum   (56 bytes), dan per bestand DiskEntry (u64 offset, u64 size, u32 path_offset,
#               u32 path_length) en de paden met een 0 erachter.
#   checksum = FNV-1a 64 over de DiskEntries en daarna de paden. data_checksum vergelijkt de lader alleen tussen de
#   twee koppen (de inhoud telt hij nooit na); hier FNV-1a over de md5's uit de pck (snel, en hoort bij deze pck).
import os
import struct
import sys

FNV_OFFSET = 1469598103934665603
FNV_PRIME = 1099511628211
MASK = (1 << 64) - 1


def fnv(h, data):
    for b in data:
        h ^= b
        h = (h * FNV_PRIME) & MASK
    return h


def loader_name(rel):
    """Alleen voor de OUDE lader (tot megabonk-nx 05ace8b, --oude-namen). Die zocht (normalize_asset_path) alles na de
    LAATSTE "/assets/" van "<data_root>/assets/<pad>". Megabonk heeft zelf een map res://assets, dus
    "assets/mb/x.png" wordt "mb/x.png" (de lader stript beide "assets"). Zonder deze omzetting vindt de lader niets
    onder res://assets (lettertypes, plaatjes, prefabs) en crasht het spel na het Godot-logo."""
    temp = '/switch/megabonk_nx/assets/' + rel
    relative = None
    i = 0
    while True:
        j = temp.find('/assets', i)
        if j < 0:
            break
        if j + 7 == len(temp):
            relative = ''
        elif temp[j + 7] == '/':
            relative = temp[j + 8:]
        i = j + 1
    return '/'.join(x for x in relative.split('/') if x and x != '.')


def read_pck(path, old_names=False):
    with open(path, 'rb') as f:
        assert f.read(4) == b'GDPC', 'geen Godot-pck'
        ver, ma, mi, pa = struct.unpack('<4I', f.read(16))
        assert ver == 4, 'pck-versie %d, verwacht 4 (Godot 4.7)' % ver
        flags, = struct.unpack('<I', f.read(4))
        file_base, = struct.unpack('<Q', f.read(8))
        dir_off, = struct.unpack('<Q', f.read(8))
        f.seek(dir_off)
        count, = struct.unpack('<I', f.read(4))
        ents = []
        for _ in range(count):
            ln, = struct.unpack('<I', f.read(4))
            p = f.read(ln).rstrip(b'\0')
            off, size = struct.unpack('<QQ', f.read(16))
            md5 = f.read(16)
            struct.unpack('<I', f.read(4))
            name = loader_name(p.decode('utf-8')).encode('utf-8') if old_names else p
            ents.append((name, file_base + off, size, md5))
    return ents


def main():
    pck, out = sys.argv[1], sys.argv[2]
    ents = sorted(read_pck(pck, '--oude-namen' in sys.argv), key=lambda e: e[0])          # bytes-volgorde = strcmp
    assert len(ents) <= 100000 and len(set(e[0] for e in ents)) == len(ents)
    # plekken in het pakket
    pos = 40
    layout = []
    for p, src, size, md5 in ents:
        pos = (pos + 15) & ~15
        layout.append((p, src, size, md5, pos))
        pos += size
    pack_size = pos
    data_checksum = FNV_OFFSET
    for e in ents:
        data_checksum = fnv(data_checksum, e[3])
    pack_id = fnv(FNV_OFFSET, os.path.basename(pck).encode() + struct.pack('<Q', pack_size) +
                  struct.pack('<Q', data_checksum)) or 1
    tmp_pack = os.path.join(out, 'assets.nxpack.tmp')
    tmp_idx = os.path.join(out, 'assets.nxidx.tmp')
    with open(pck, 'rb') as src, open(tmp_pack, 'wb') as dst:
        dst.write(b'SSNXPAK1' + struct.pack('<IIQQQ', 2, 0, pack_id, pack_size, data_checksum))
        cur = 40
        for i, (p, s, size, md5, off) in enumerate(layout):
            if off > cur:
                dst.write(b'\0' * (off - cur))
            src.seek(s)
            left = size
            while left:
                b = src.read(min(left, 1 << 20))
                dst.write(b)
                left -= len(b)
            cur = off + size
            if i % 4000 == 0:
                print('pakket', i, '/', len(layout), flush=True)
        assert dst.tell() == pack_size
        dst.flush()
        os.fsync(dst.fileno())
    entries = b''
    paths = b''
    for p, s, size, md5, off in layout:
        entries += struct.pack('<QQII', off, size, len(paths), len(p))
        paths += p + b'\0'
    checksum = fnv(fnv(FNV_OFFSET, entries), paths)
    with open(tmp_idx, 'wb') as f:
        f.write(b'SSNXIDX1' + struct.pack('<IIQQQQQ', 2, len(layout), pack_id, pack_size, len(paths), checksum,
                                          data_checksum))
        f.write(entries)
        f.write(paths)
        f.flush()
        os.fsync(f.fileno())
    for t, final in ((tmp_pack, 'assets.nxpack'), (tmp_idx, 'assets.nxidx')):
        dest = os.path.join(out, final)
        if os.path.exists(dest):
            os.remove(dest)
        os.replace(t, dest)
    print('klaar: %d bestanden, pakket %d bytes, index %d bytes' % (len(layout), pack_size,
                                                                    56 + len(entries) + len(paths)))


if __name__ == '__main__':
    main()
