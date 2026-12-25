# Korte klanken als 16-bit PCM-wav naast de ogg (Switch-test 4, 19-10-2026; takenlijst N-6).
#   python -I scripts/mb_audio_wav.py [--audio <map>] [--max-s 2.0] [--ffmpeg <pad>] [--dry] [--clean] [--peaks]
# Daarna importeren (headless, één keer): Godot_v4.7.2-stable_win64_console.exe --headless --path game --import
#
# Waarom: play() van een ogg kost op de pc 315-440 us (de Vorbis-decoder opzetten), van een wav 2-5 us; mengen per stem
# per seconde klank ogg 0,7-1,5 ms tegen PCM-wav 0,2-0,3 ms [M] (test4 logboek-snelheid, probe_audio). Het origineel
# laadt 303 van de 305 klanken als DecompressOnLoad, Vorbis, 16 bit [B] (AudioClip m_LoadType 0): ook 16-bit PCM in het
# geheugen, dus ook afgekapt boven 1 [A]. Geheugen: alle ogg tot 2,0 s samen ~28 MB PCM.
# Wat het doet: elke .ogg in game/assets/mb/audio die hoogstens --max-s seconden duurt, krijgt een "<naam>.wav" ernaast
# (ffmpeg, pcm_s16le, zelfde samplefrequentie en kanalen, geen trim of normalisatie: zelfde lengte en volume) en een
# "<naam>.wav.import" met compress/mode=0 (PCM; Godot kiest anders QOA). De ogg blijft staan: lussen en de rest van de
# code gebruiken hem nog; scripts/audio/sfx.gd stream_one() neemt de wav voor losse klanken als hij er is.
# Alleen lezen uit de ogg's; --clean haalt de wav's en hun .import weer weg (terug naar alleen ogg). Assets staan niet in
# git: maak eerst een back-up van de map.
import array, json, os, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
AUDIO = ROOT / 'game' / 'assets' / 'mb' / 'audio'
MAX_S = 2.0
IMPORT = '''[remap]

importer="wav"
type="AudioStreamWAV"

[params]

force/8_bit=false
force/mono=false
force/max_rate=false
force/max_rate_hz=44100
edit/trim=false
edit/normalize=false
edit/loop_mode=0
edit/loop_begin=0
edit/loop_end=-1
compress/mode=0
'''


def probe(ffprobe, path):
    """(duur in s, samplefrequentie, kanalen, aantal samples) van de eerste audiostroom."""
    out = subprocess.run([ffprobe, '-v', 'error', '-select_streams', 'a:0', '-count_packets', '-show_entries',
                          'stream=duration,sample_rate,channels,duration_ts', '-of', 'json', str(path)],
                         capture_output=True, text=True, check=True).stdout
    st = (json.loads(out).get('streams') or [{}])[0]
    return float(st.get('duration', 0) or 0), int(st.get('sample_rate', 0) or 0), int(st.get('channels', 0) or 0), \
        int(st.get('duration_ts', 0) or 0)


def peak(ffmpeg, path):
    """Hoogste |sample| van de ogg zoals de decoder hem geeft (float, kan boven 1 komen)."""
    raw = subprocess.run([ffmpeg, '-v', 'error', '-i', str(path), '-f', 'f32le', '-acodec', 'pcm_f32le', '-'],
                         capture_output=True, check=True).stdout
    a = array.array('f')
    a.frombytes(raw[:len(raw) // 4 * 4])
    return max((abs(x) for x in a), default=0.0)


def main():
    args = sys.argv[1:]
    audio = Path(args[args.index('--audio') + 1]) if '--audio' in args else AUDIO
    max_s = float(args[args.index('--max-s') + 1]) if '--max-s' in args else MAX_S
    ffmpeg = args[args.index('--ffmpeg') + 1] if '--ffmpeg' in args else (shutil.which('ffmpeg') or 'ffmpeg')
    ffprobe = str(Path(ffmpeg).with_name('ffprobe' + Path(ffmpeg).suffix)) if os.path.sep in ffmpeg or '/' in ffmpeg \
        else (shutil.which('ffprobe') or 'ffprobe')
    dry = '--dry' in args
    if '--clean' in args:
        n = 0
        for w in sorted(audio.glob('*.wav')):
            if w.with_suffix('.ogg').exists():
                if not dry:
                    w.unlink()
                    imp = Path(str(w) + '.import')
                    if imp.exists():
                        imp.unlink()
                n += 1
        print('weg: %d wav (met .import)%s' % (n, ' (droog)' if dry else ''))
        return
    made = skipped = long_ = 0
    pcm_bytes = 0
    bad = []
    dev = []
    clip = []
    for ogg in sorted(audio.glob('*.ogg')):
        dur, sr, ch, _ = probe(ffprobe, ogg)
        if dur <= 0 or dur > max_s:
            long_ += 1
            continue
        wav = ogg.with_suffix('.wav')
        if '--peaks' in args and peak(ffmpeg, ogg) > 1.0:
            # de Vorbis-decoder geeft hier samples boven 1; in 16 bit worden die afgekapt. Zo doet het origineel het ook:
            # 303 van de 305 AudioClips staan op DecompressOnLoad, Vorbis, 16 bit (m_LoadType 0, m_BitsPerSample 16) [B]
            # (UnityPy, sharedassets1/2), dus PCM16 in het geheugen [A]. Alleen ter informatie.
            clip.append(ogg.name)
        pcm_bytes += int(dur * sr * ch * 2)
        if wav.exists() and wav.stat().st_mtime >= ogg.stat().st_mtime:
            skipped += 1
        elif not dry:
            subprocess.run([ffmpeg, '-v', 'error', '-y', '-i', str(ogg), '-c:a', 'pcm_s16le', '-map_metadata', '-1',
                            str(wav)], check=True)
            made += 1
            # zelfde frequentie en kanalen; lengte binnen één Vorbis-blok (de ogg-duur komt uit de granule van de laatste
            # pagina, de wav is wat de decoder geeft: meestal 128 samples korter of tot één blok langer) [M] 19-10
            d2, sr2, ch2, _ = probe(ffprobe, wav)
            dev.append(d2 - dur)
            if sr2 != sr or ch2 != ch or abs(d2 - dur) > 0.025:
                bad.append('%s: ogg %.4f s %d Hz %d ch, wav %.4f s %d Hz %d ch' % (ogg.name, dur, sr, ch, d2, sr2, ch2))
        imp = Path(str(wav) + '.import')
        if not dry and not imp.exists():
            imp.write_text(IMPORT, encoding='utf-8', newline='\n')
    print('wav: %d nieuw, %d al goed, %d te lang (> %.1f s); PCM samen %.1f MB%s' % (
        made, skipped, long_, max_s, pcm_bytes / 1e6, ' (droog)' if dry else ''))
    if dev:
        print('lengte wav - ogg: %.1f .. %.1f ms' % (min(dev) * 1000, max(dev) * 1000))
    if clip:
        print('samples boven 1 (afgekapt in 16 bit, zoals het origineel met DecompressOnLoad): %d: %s' % (len(clip), ', '.join(clip)))
    for b in bad:
        print('  AFWIJKING ' + b)
    if bad:
        sys.exit(1)


if __name__ == '__main__':
    main()
