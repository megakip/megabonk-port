"""Puts the menu layouts in place: builder/menus/*.json -> game/data/ui/*.json.

The layouts are measurements: where every part of a screen is, how big it is and which colour it has. The texts of the game
are not in them, only their names ({"k": "Weapons/AEGIS_NAME"}). They are filled in here from the player's own copy.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    strings = json.loads((ROOT / 'data/strings_en.json').read_text(encoding='utf-8'))
    out = ROOT / 'game/data/ui'
    out.mkdir(parents=True, exist_ok=True)

    def fill(v):
        if isinstance(v, dict):
            if set(v) == {'c'}:                             # a text that is part of a menu in the game itself
                part = json.loads((ROOT / 'data/_components' / (v['c'] + '.json')).read_text(encoding='utf-8'))
                return part['m_text'].replace('\r\n', '\n')
            if 'k' in v and set(v) <= {'pre', 'k', 'post'}:
                return v.get('pre', '') + strings[v['k']] + v.get('post', '')
            return {k: fill(x) for k, x in v.items()}
        return [fill(x) for x in v] if isinstance(v, list) else v

    files = sorted((ROOT / 'builder/menus').glob('*.json'))
    for p in files:
        d = fill(json.loads(p.read_text(encoding='utf-8')))
        (out / p.name).write_text(json.dumps(d, separators=(',', ':'), ensure_ascii=False), encoding='utf-8', newline='\n')
    print('menus: %d layouts' % len(files))


if __name__ == '__main__':
    main()
