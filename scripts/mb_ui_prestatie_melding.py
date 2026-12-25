# Maakt game/data/ui/spel_prestatie_melding.json: de UI-dump van de AchievementPopup (de melding "prestatie klaar").
#   venv/Scripts/python.exe -I scripts/mb_ui_prestatie_melding.py [--game <Megabonk_Data>] [--out <bestand>] [--vast]
# Waarom: de meter-dumps (data/ui/*.json) hebben alleen een leeg knooppunt "AchievementPopup", want het venster stond uit
# toen ze gemaakt werden. De scene van het origineel (level1; level2 en level4 zijn gelijk) bevat alles, dus bouwt dit
# script dezelfde dump (zelfde vorm als re/meter/src/Interop/UiDump.cs: canvas 1920 x 1080, oorsprong linksboven, y omlaag)
# uit de gegevens van het spel. scripts/progression/achievement_popup.gd bouwt de melding daarmee via unity_ui.gd.
# game/data/ is niet in git (komt uit het spel): maak het bestand dus opnieuw met dit script als data/ er nog niet is.
# Bronnen [B]:
#   data/_hierarchy/level1/AlwaysManagers.json  boomstructuur AlwaysUI/Canvas/AchievementPopup, actief/uit, welke
#                                               componenten (en of ze aan staan: de RawImage op Texts staat uit)
#   data/_components/<Klasse>/*.json            kleuren, plaatjes, ppuMul, tekst (via "_source" = level1#<pathID>);
#                                               CanvasScaler 1920 x 1080
#   level1 (UnityPy, alleen lezen)              RectTransform van elk onderdeel (ankers, draaipunt, plek, maat, schaal;
#                                               staat niet in data/) en Canvas.sortingOrder. Zonder het spel of UnityPy
#                                               (of met --vast) gelden de vaste waarden in RECTS hieronder: dezelfde
#                                               getallen, per onderdeel met pathID van het RectTransform.
# Vast in dit script (niet in data/ te lezen):
#   SPRITES   Border2 en BorderOnly (srect, rand, ppu): gelijk in alle meter-dumps [B] data/ui/koop_popup.json e.a.
#   FONT      faceInfo en materiaalwaarden van "alagard SDF": gelijk in alle meter-dumps met dit lettertype [B]
#   TEXTURES  maat van Shadowd, HatCrown, background_Gray (PNG-kop in game/assets/mb/textures); vaste waarde als die ontbreken
# Het venster "Popup" staat uit in de scene en gaat aan door de code (ShowAchievements) [B] AchievementPopup.c: daarom
# staat hij wel in de dump. Het tweede pictogram "Icon" (uit in de scene) en zijn Border blijven weg.
# Na afloop controleert het script de vaste waarden tegen de bestaande meter-dumps en meldt een verschil.
import argparse, glob, json, os, struct, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = Path(os.environ.get("MEGABONK_DATA") or ROOT / "re" / "game_21750826" / "Megabonk_Data")
OUT = ROOT / "game" / "data" / "ui" / "spel_prestatie_melding.json"
HIER = ROOT / "data" / "_hierarchy" / "level1" / "AlwaysManagers.json"
COMP = ROOT / "data" / "_components"
TEXTURES = ROOT / "game" / "assets" / "mb" / "textures"
UI_DUMPS = ROOT / "game" / "data" / "ui"
SCREEN = "spel_prestatie_melding"
CANVAS_NAME = "Canvas"
POPUP_SRC = "level1#1632"            # GameObject AchievementPopup (vult het canvas)
CANVAS_SRC = "level1#1423"           # GameObject AlwaysUI/Canvas (Overlay, CanvasScaler 1920 x 1080)
ACTIVE_BY_CODE = {"level1#1242"}     # Popup: uit in de scene, aan door ShowAchievements [B] AchievementPopup.c
CANVAS_ORDER = 1                     # Canvas.m_SortingOrder (alle andere Overlay-canvassen hebben 0) [B] level1
CANVAS_SIZE = (1920.0, 1080.0)       # CanvasScaler.m_ReferenceResolution [B] data/_components/CanvasScaler/Canvas @8964.json

# Klassenaam in de hierarchy -> map in data/_components
CLASS_DIR = {"UnityEngine.UI.Image": "Image", "UnityEngine.UI.RawImage": "RawImage", "TMPro.TextMeshProUGUI": "TextMeshProUGUI"}
MASKS = ("UnityEngine.UI.Mask", "UnityEngine.UI.RectMask2D")

SPRITES = {
    "Border2": {"tex": "Border2", "srect": [0, 0, 64, 64], "border": [20, 20, 20, 20], "ppu": 64},
    "BorderOnly": {"tex": "BorderOnly", "srect": [0, 0, 64, 64], "border": [20, 20, 20, 20], "ppu": 64},
}
FONT = {"font": "alagard SDF", "mat": "alagard SDF Material",
        "fpt": 142, "fscale": 1, "fline": 145.883, "fasc": 106.5, "fdesc": -26.625, "fpad": 12,
        "_OutlineWidth": 0, "_FaceDilate": 0, "_UnderlayOffsetX": 1, "_UnderlayOffsetY": -1, "_UnderlayDilate": 1,
        "_UnderlaySoftness": 0, "_GradientScale": 13, "_OutlineColor": [0, 0, 0, 1], "_UnderlayColor": [0, 0, 0, 1],
        "_FaceColor": [1, 1, 1, 1], "keywords": "UNDERLAY_ON"}
TEXTURE_SIZE = {"Shadowd": (64, 64), "HatCrown": (32, 32), "background_Gray": (32, 32)}

# RectTransform per GameObject (pathID in level1): (ankerMin, ankerMax, anchoredPosition, sizeDelta, pivot, schaal) [B]
# gelezen uit level1 met UnityPy (RectTransform-pathID tussen haakjes); alleen gebruikt zonder het spel of met --vast.
RECTS = {
    1632: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # AchievementPopup (5830)
    1242: ((0, 1), (0, 1), (0, 0), (400, 130), (0, 1), 1.0),                                          # Popup (5804)
    1243: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # Background (6210)
    1971: ((0, 0.5), (0, 0.5), (15, 0), (100, 100), (0, 0.5), 0.9998981952667236),                    # UnlockContainer (2) (5896)
    1218: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # BackgroundTexture (1) (6320)
    1683: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # BackgroundTexture (6064)
    1255: ((0.5, 0.5), (0.5, 0.5), (6.103515625e-05, -38.79999923706055),
           (170.89999389648438, 33.540000915527344), (0.5, 0.5), 1.0),                                # Shadow (5819)
    1397: ((0, 0), (1, 1), (0, 0), (-10, -10), (0.5, 0.5), 1.0),                                      # Icon (5961)
    1834: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # UnlockContainer (2)/Border (5802)
    1241: ((0, 0.5), (0, 0.5), (135, 0), (250, 100), (0, 0.5), 1.0),                                  # Texts (6041)
    1818: ((0, 1), (0, 1), (70.12999725341797, -26.584999084472656),
           (140.25999450683594, 20.6299991607666), (0.5, 0.5), 1.0),                                  # T_Title (6061)
    2147: ((0, 1), (0, 1), (118.9000015258789, -66.31500244140625),
           (237.8000030517578, 34.83000183105469), (0.5, 0.5), 1.0),                                  # T_Desc (6381)
    1516: ((0, 0), (1, 1), (0, 0), (0, 0), (0.5, 0.5), 1.0),                                          # Popup/Border (5672)
}


def num(v, nd=3):
    """Getal zoals UiDump.cs (hooguit nd decimalen, heel getal zonder komma)."""
    v = round(float(v), nd)
    return int(v) if v == int(v) else v


def col(c):
    return [num(c["r"], 6), num(c["g"], 6), num(c["b"], 6), num(c["a"], 6)]


def ref_name(r):
    """'Sprite:Border2@sharedassets1.assets#2346' -> 'Border2'."""
    return r.split(":", 1)[1].split("@")[0] if r else ""


def ref_pid(r):
    return int(r.rsplit("#", 1)[1]) if r else 0


def source_pid(src):
    return int(src.rsplit("#", 1)[1])


# ---------------------------------------------------------------------------------------------------- invoer
def load_hierarchy():
    d = json.loads(HIER.read_text(encoding="utf-8"))

    def find(n, want):
        if n.get("_source") == want:
            return n
        for c in n.get("children", []):
            r = find(c, want)
            if r:
                return r
        return None

    popup, canvas = find(d, POPUP_SRC), find(d, CANVAS_SRC)
    if not popup or not canvas:
        sys.exit("hierarchy mist AchievementPopup of Canvas: " + str(HIER))
    return popup, canvas


def component_index():
    """_source -> inhoud van het componentbestand, voor de klassen die de dump nodig heeft."""
    idx = {}
    for d in list(CLASS_DIR.values()) + ["CanvasScaler"]:
        for f in glob.glob(str(COMP / d / "*.json")):
            j = json.loads(Path(f).read_text(encoding="utf-8"))
            idx[j.get("_source")] = j
    return idx


def rects_from_game(game, wanted):
    """RectTransform van elk gevraagd GameObject (pathID) en de sortingOrder van het canvas, uit level1."""
    import UnityPy
    UnityPy.config.FALLBACK_UNITY_VERSION = "2023.2.22f1"
    env = UnityPy.load(str(Path(game) / "level1"))
    rects, order = {}, None
    for o in env.objects:
        if o.type.name == "RectTransform":
            t = o.read()
            gid = t.m_GameObject.path_id
            if gid in wanted:
                rects[gid] = ((t.m_AnchorMin.x, t.m_AnchorMin.y), (t.m_AnchorMax.x, t.m_AnchorMax.y),
                              (t.m_AnchoredPosition.x, t.m_AnchoredPosition.y), (t.m_SizeDelta.x, t.m_SizeDelta.y),
                              (t.m_Pivot.x, t.m_Pivot.y), t.m_LocalScale.x)
        elif o.type.name == "Canvas":
            t = o.read()
            if t.m_GameObject.path_id == source_pid(CANVAS_SRC):
                order = t.m_SortingOrder
    return rects, order


# ---------------------------------------------------------------------------------------------------- indeling
def world_rect(r, parent, ps):
    """Wereldrechthoek (xmin, ymin, b, h; y omhoog, oorsprong linksonder) en schaal van een RectTransform.
    Zelfde som als RectTransform.GetWorldCorners: anker-referentiepunt + anchoredPosition, maat = sizeDelta + ankerbereik."""
    amin, amax, apos, size, piv, sc = r
    px, py, pw, ph = parent
    ax = px + pw * (amin[0] + (amax[0] - amin[0]) * piv[0])
    ay = py + ph * (amin[1] + (amax[1] - amin[1]) * piv[1])
    s = ps * sc
    w = (size[0] + (amax[0] - amin[0]) * pw / ps) * s
    h = (size[1] + (amax[1] - amin[1]) * ph / ps) * s
    cx, cy = ax + apos[0] * ps, ay + apos[1] * ps
    return (cx - piv[0] * w, cy - piv[1] * h, w, h), s


# ---------------------------------------------------------------------------------------------------- onderdelen
def texture_size(name, pid):
    for f in glob.glob(str(TEXTURES / (name + " @" + str(pid) + ".png"))):
        b = Path(f).read_bytes()[:24]
        if b[:8] == b"\x89PNG\r\n\x1a\n":
            return struct.unpack(">II", b[16:24])
    return TEXTURE_SIZE[name]


def image_part(j):
    sp = ref_name(j.get("m_Sprite"))
    d = {"color": col(j["m_Color"]), "type": j["m_Type"], "fill": num(j["m_FillAmount"]), "fillMethod": j["m_FillMethod"],
         "fillOrigin": j["m_FillOrigin"], "preserveAspect": j["m_PreserveAspect"],
         "ppuMul": num(j["m_PixelsPerUnitMultiplier"])}
    if sp:
        if sp not in SPRITES:
            sys.exit("onbekende sprite " + sp + ": zet hem in SPRITES")
        s = SPRITES[sp]
        d.update({"sprite": sp, "tex": s["tex"], "srect": s["srect"], "border": s["border"], "ppu": s["ppu"]})
    return d


def raw_part(j):
    tex = ref_name(j.get("m_Texture"))
    w, h = texture_size(tex, ref_pid(j.get("m_Texture"))) if tex else (0, 0)
    uv = j["m_UVRect"]
    return {"color": col(j["m_Color"]), "tex": tex, "texw": w, "texh": h,
            "uv": [num(uv["m_XMin"]), num(uv["m_YMin"]), num(uv["m_Width"]), num(uv["m_Height"])]}


def text_part(j):
    font, mat = ref_name(j["m_fontAsset"]), ref_name(j["m_sharedMaterial"])
    if (font, mat) != (FONT["font"], FONT["mat"]):
        sys.exit("lettertype %s / %s staat niet in FONT" % (font, mat))
    d = {"t": j["m_text"], "font": font, "mat": mat, "size": num(j["m_fontSize"]), "auto": j["m_enableAutoSizing"],
         "min": num(j["m_fontSizeMin"]), "max": num(j["m_fontSizeMax"]), "color": col(j["m_fontColor"]),
         "align": j["m_HorizontalAlignment"] | j["m_VerticalAlignment"], "style": j["m_fontStyle"],
         "wrap": j["m_TextWrappingMode"], "overflow": j["m_overflowMode"], "spacing": num(j["m_characterSpacing"]),
         "line": num(j["m_lineSpacing"])}
    for k, v in FONT.items():
        if k not in ("font", "mat"):
            d[k] = v
    return d


def build_nodes(popup, rects, idx):
    nodes = []

    def walk(n, path, parent, ps):
        src = n["_source"]
        if not n["active"] and src not in ACTIVE_BY_CODE:
            return                                    # niet in beeld (activeInHierarchy), kinderen ook niet
        rect, s = world_rect(rects[source_pid(src)], parent, ps)
        node = {"path": path, "x": num(rect[0]), "y": num(CANVAS_SIZE[1] - rect[1] - rect[3]), "w": num(rect[2]),
                "h": num(rect[3]), "rot": 0, "s": num(s, 4)}
        parts = {}
        for c in n["components"]:
            cls = c.get("class")
            if cls in MASKS and c.get("enabled", 1):
                node["mask"] = True
            elif cls in CLASS_DIR and c.get("enabled", 1):
                parts[cls] = idx[c["_source"]]
        if "UnityEngine.UI.Image" in parts:
            node["image"] = image_part(parts["UnityEngine.UI.Image"])
        if "UnityEngine.UI.RawImage" in parts:
            node["raw"] = raw_part(parts["UnityEngine.UI.RawImage"])
        if "TMPro.TextMeshProUGUI" in parts:
            node["text"] = text_part(parts["TMPro.TextMeshProUGUI"])
        nodes.append(node)
        for ch in n.get("children", []):
            walk(ch, path + "/" + ch["name"], rect, s)

    walk(popup, popup["name"], (0.0, 0.0, CANVAS_SIZE[0], CANVAS_SIZE[1]), 1.0)
    return nodes


# ---------------------------------------------------------------------------------------------------- controle
def check_against_dumps(nodes):
    """De vaste waarden (SPRITES, FONT) tegen de meter-dumps die al bestaan. Geeft het aantal verschillen."""
    bad = 0
    seen = {"sprite": set(), "font": set()}
    for f in sorted(glob.glob(str(UI_DUMPS / "*.json"))):
        if Path(f).name == SCREEN + ".json":
            continue
        try:
            d = json.loads(Path(f).read_text(encoding="utf-8"))
        except ValueError:
            continue
        for cv in d.get("canvases", []):
            for n in cv.get("nodes", []):
                im, t = n.get("image"), n.get("text")
                if im and im.get("sprite") in SPRITES and im["sprite"] not in seen["sprite"]:
                    seen["sprite"].add(im["sprite"])
                    s = SPRITES[im["sprite"]]
                    if (im["tex"], im["srect"], im["border"], im["ppu"]) != (s["tex"], s["srect"], s["border"], s["ppu"]):
                        print("VERSCHIL sprite", im["sprite"], "in", Path(f).name)
                        bad += 1
                if t and (t.get("font"), t.get("mat")) == (FONT["font"], FONT["mat"]) and not seen["font"]:
                    seen["font"].add(1)
                    for k, v in FONT.items():
                        if t.get(k) != v:
                            print("VERSCHIL lettertype", k, t.get(k), "tegen", v, "in", Path(f).name)
                            bad += 1
    if not seen["sprite"] or not seen["font"]:
        print("let op: geen meter-dump gevonden om de vaste waarden mee te vergelijken")
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--game", default=str(GAME), help="Megabonk_Data van het spel (voor level1)")
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--vast", action="store_true", help="niets uit het spel lezen: de vaste RECTS gebruiken")
    a = ap.parse_args()
    popup, canvas = load_hierarchy()
    idx = component_index()
    scaler = [idx[c["_source"]] for c in canvas["components"] if c.get("class") == "UnityEngine.UI.CanvasScaler"]
    if not scaler or (scaler[0]["m_ReferenceResolution"]["x"], scaler[0]["m_ReferenceResolution"]["y"]) != CANVAS_SIZE:
        sys.exit("CanvasScaler is niet 1920 x 1080")
    rects, order, bron = RECTS, CANVAS_ORDER, "vaste RECTS"
    if not a.vast:
        try:
            wanted = set(RECTS)
            got, got_order = rects_from_game(a.game, wanted)
            if set(got) == wanted:
                rects, order, bron = got, got_order, "level1 (UnityPy)"
            else:
                print("let op: level1 mist RectTransforms", sorted(wanted - set(got)), "- vaste RECTS gebruikt")
        except Exception as e:                        # geen spel, geen UnityPy
            print("let op: level1 niet te lezen (%s) - vaste RECTS gebruikt" % e)
    nodes = build_nodes(popup, rects, idx)
    dump = {"screen": SCREEN, "canvases": [{"name": CANVAS_NAME, "order": order, "w": num(CANVAS_SIZE[0]),
                                            "h": num(CANVAS_SIZE[1]), "nodes": nodes}]}
    out = Path(a.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(dump, separators=(",", ":"), ensure_ascii=False), encoding="utf-8", newline="\n")
    print("%s: %d onderdelen uit %s" % (out, len(nodes), bron))
    if check_against_dumps(nodes):
        sys.exit(1)


if __name__ == "__main__":
    main()
