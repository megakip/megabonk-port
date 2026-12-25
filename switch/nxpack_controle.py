# Controleert assets.nxpack + assets.nxidx zoals de lader (asset_pack.c load_pair) en vergelijkt een paar bestanden
# met de losse assets. Gebruik: python -I nxpack_controle.py <map met nxpack> [<assets-map>]
import os, struct, sys
FNV_OFFSET, PRIME, MASK = 1469598103934665603, 1099511628211, (1 << 64) - 1
def fnv(h, data):
    for b in data:
        h ^= b; h = (h * PRIME) & MASK
    return h
d = sys.argv[1]; assets = sys.argv[2] if len(sys.argv) > 2 else None
pp, ip = os.path.join(d, 'assets.nxpack'), os.path.join(d, 'assets.nxidx')
ps, isz = os.path.getsize(pp), os.path.getsize(ip)
with open(pp, 'rb') as f: ph = f.read(40)
with open(ip, 'rb') as f: idx = f.read()
assert ph[:8] == b'SSNXPAK1' and idx[:8] == b'SSNXIDX1'
pver, _, pid, fsize, pdc = struct.unpack('<IIQQQ', ph[8:40])
iver, cnt, iid, psize, pathsz, chk, idc = struct.unpack('<IIQQQQQ', idx[8:56])
ok = [pver == 2, iver == 2, pid == iid, fsize == ps, pdc == idc, psize == ps, 0 < cnt <= 100000, 0 < pathsz <= 64 << 20,
      56 + cnt * 24 + pathsz == isz]
print('koppen', ok)
ents = idx[56:56 + cnt * 24]; paths = idx[56 + cnt * 24:]
ok.append(fnv(fnv(FNV_OFFSET, ents), paths) == chk)
print('checksum', ok[-1])
prev = None; bad = 0; table = {}
for i in range(cnt):
    off, size, po, pl = struct.unpack('<QQII', ents[i * 24:i * 24 + 24])
    p = paths[po:po + pl]
    if pl == 0 or paths[po + pl] != 0 or off < 40 or off > psize or size > psize - off or (prev is not None and prev >= p): bad += 1
    prev = p; table[p.decode()] = (off, size)
print('foute regels', bad, 'aantal', cnt)
if assets:
    with open(pp, 'rb') as f:
        mb = [k for k in sorted(table) if k.startswith('mb/fonts/') or k.startswith('assets/mb/fonts/')][:1]
        for name in ['project.binary', sorted(table)[0], sorted(table)[len(table) // 2], sorted(table)[-1]] + mb:
            off, size = table[name]; f.seek(off); a = f.read(size)
            lp = os.path.join(assets, *name.split('/'))
            if not os.path.exists(lp):                        # pakketnaam "mb/x" = los "assets/mb/x" (loader_name)
                lp = os.path.join(assets, 'assets', *name.split('/'))
            b = open(lp, 'rb').read()
            print('gelijk aan los bestand:', a == b, name[:70])
sys.exit(0 if all(ok) and not bad else 1)
