# Pakt een Godot 4.7 PCK (versie 4) uit naar losse bestanden: <out>/<pad>. Gebruik: pck_extract.py <pck> <out> [--check]
import struct, sys, os, re
p, out = sys.argv[1], sys.argv[2]
check = '--check' in sys.argv
bad = re.compile(r'[<>:"|?*\x00-\x1f]')
with open(p, 'rb') as f:
    assert f.read(4) == b'GDPC'
    ver, ma, mi, pa = struct.unpack('<4I', f.read(16)); flags, = struct.unpack('<I', f.read(4))
    file_base, = struct.unpack('<Q', f.read(8)); dir_off, = struct.unpack('<Q', f.read(8))
    if flags & 2: file_base += 0
    f.seek(dir_off); count, = struct.unpack('<I', f.read(4)); ents = []
    for i in range(count):
        ln, = struct.unpack('<I', f.read(4)); path = f.read(ln).rstrip(b'\0').decode('utf-8')
        off, size = struct.unpack('<QQ', f.read(16)); f.read(16); fl, = struct.unpack('<I', f.read(4))
        ents.append((path, off, size, fl))
    probs = [e[0] for e in ents if bad.search(e[0]) or e[0].startswith('/') or '..' in e[0].split('/') or len(e[0]) > 220]
    print('bestanden', len(ents), 'probleemnamen', len(probs), probs[:10])
    if check: sys.exit(0)
    n = 0
    for path, off, size, fl in ents:
        dst = os.path.join(out, *path.split('/'))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        f.seek(file_base + off)
        with open(dst, 'wb') as o:
            left = size
            while left:
                b = f.read(min(left, 1 << 20)); o.write(b); left -= len(b)
        n += 1
        if n % 2000 == 0: print(n, flush=True)
    print('klaar', n)
