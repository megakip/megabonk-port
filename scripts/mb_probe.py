# Quick probe: read a few MonoBehaviours of one script class with the il2cpp-generated type tree.
#   venv/Scripts/python.exe -I scripts/mb_probe.py <Megabonk_Data> <ClassName> [max]
import json, sys
from pathlib import Path
import UnityPy
from UnityPy.helpers.TypeTreeGenerator import TypeTreeGenerator

data_dir = Path(sys.argv[1])
cls = sys.argv[2]
limit = int(sys.argv[3]) if len(sys.argv) > 3 else 2
root = Path(__file__).resolve().parent.parent
gen = TypeTreeGenerator('2023.2.22f1', 'AssetStudio')
gen.load_il2cpp((root / 're/bin/GameAssembly.dll').read_bytes(), (root / 're/bin/global-metadata.dat').read_bytes())
env = UnityPy.load(str(data_dir))
env.typetree_generator = gen
scripts = {}
n = 0
for o in env.objects:
    if o.type.name != 'MonoBehaviour':
        continue
    head = o.parse_monobehaviour_head()
    pid = head.m_Script.m_PathID
    key = (o.assets_file.name, head.m_Script.m_FileID, pid)
    if key not in scripts:
        try:
            scripts[key] = head.m_Script.deref_parse_as_object().m_ClassName
        except Exception as e:
            scripts[key] = '?'
    if scripts[key] != cls:
        continue
    print(json.dumps(o.read_typetree(), indent=1, default=str)[:4000])
    n += 1
    if n >= limit:
        break
