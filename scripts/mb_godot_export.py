# Zet de uitgepakte Megabonk-bestanden om voor het Godot-project game (de speelbare basis).
#   venv/Scripts/python.exe -I scripts/mb_godot_export.py [--godot <projectmap>] [--no-audio] [--only data,prefabs,...]
# Stappen (elk kan los met --only):
#   data      megabonk/data (ScriptableObjects, _components, _settings, enums, strings) -> <godot>/data
#   textures  assets/export/Texture2D + Sprite -> assets/mb/textures, assets/mb/sprites
#   meshes    assets/export/Mesh (*.obj) -> assets/mb/meshes
#   materials data/_unity/Material -> assets/mb/materials/<bestand>/<naam @id>.tres (ShaderMaterial, toon-shader)
#   prefabs   data/_hierarchy (prefabs uit sharedassets1/2/4 en de scènes level1 (hoofdmenu)/level2/level4) -> assets/mb/prefabs/<bestand>/<root>.tscn
#   models    assets/models/FBX_Animator -> assets/mb/models
#   audio     assets/export/AudioClip (*.wav) -> assets/mb/audio (*.ogg via ffmpeg)
#   fonts     assets/export/Font -> assets/mb/fonts
# Daarna assets/mb/asset_index.json: "<Type>:<bestand>#<pathID>" -> res://-pad, gebruikt door Data.asset() in Godot.
#
# Coördinaten: AssetStudio spiegelt meshes in X; transforms worden daarom ook in X gespiegeld:
# positie (x,y,z) -> (-x,y,z), draaiing (x,y,z,w) -> (x,-y,-z,w) (zelfde regel als scripts/core/unity.gd).
# Scripts (MonoBehaviours) komen als metadata op de node: metadata/mb = {"Klasse": "<bestand>#<pathID>"}; hun
# instellingen staan in data/_components (zoek via data/_components/_by_source.json).
import concurrent.futures, json, math, os, re, shutil, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = ROOT.parent
DATA = ROOT / 'data'
EXPORT = ROOT / 'assets' / 'export'
MODELS = ROOT / 'assets' / 'models' / 'FBX_Animator'
FFMPEG = os.environ.get('MEGABONK_FFMPEG') or 'ffmpeg'
PREFAB_FILES = ('sharedassets1.assets', 'sharedassets2.assets', 'sharedassets4.assets', 'level1', 'level2', 'level4')
NODE_BAD = re.compile(r'[.:@/"%\\]')

index = {}          # "<Type>:<bestand>#<pathID>" -> res://...
stats = {}


def log(msg):
    print('[%5.0f s] %s' % (time.time() - T0, msg), flush=True)


def res(p: Path, godot: Path) -> str:
    return 'res://' + p.relative_to(godot).as_posix()


def copy_tree(src, dst):
    """shutil.copytree with several files at a time (thousands of small files, and the virus scanner looks at each one)."""
    todo = []

    def later(a, b):
        todo.append((a, b))
        return b
    shutil.copytree(src, dst, copy_function=later)
    with concurrent.futures.ThreadPoolExecutor(16) as ex:
        list(ex.map(lambda t: shutil.copyfile(*t), todo))


def parse_ref(r):
    """'Mesh:Castle@sharedassets1.assets#1883' -> ('Mesh', 'Castle', 'sharedassets1.assets', 1883)."""
    if not isinstance(r, str) or ':' not in r or '#' not in r:
        return None
    t, rest = r.split(':', 1)
    at = rest.rfind('@')
    if at < 0:
        return None
    name, src = rest[:at], rest[at + 1:]
    f, _, pid = src.rpartition('#')
    try:
        return t, name, f, int(pid)
    except ValueError:
        return None


def exported_name(name, pid):
    return '%s @%d' % (name, pid)


# ----------------------------------------------------------------------------------------------------- data
def step_data(godot):
    dst = godot / 'data'
    keep_dirs = [p for p in DATA.iterdir() if p.is_dir() and p.name not in ('_hierarchy', '_unity')]
    n = 0
    for d in keep_dirs:
        t = dst / d.name
        if t.exists():
            shutil.rmtree(t)
        copy_tree(d, t)
        n += sum(1 for _ in t.rglob('*.json'))
    for f in DATA.glob('*.json'):
        shutil.copy2(f, dst / f.name)
        n += 1
    # bron -> JSON-pad voor de scriptinstellingen op prefabs
    by_source = {}
    for p in (dst / '_components').rglob('*.json'):
        try:
            src = json.load(open(p, encoding='utf-8')).get('_source')
        except Exception:
            continue
        if src:
            by_source[src] = res(p, godot)
    (dst / '_components' / '_by_source.json').write_text(json.dumps(by_source, indent=0), encoding='utf-8')
    stats['data files'] = n
    log('data: %d bestanden, %d scriptinstellingen op bron' % (n, len(by_source)))
    step_animators(godot)


def step_animators(godot):
    """Animator-controllers en clip-gegevens (lengte, events) voor de spelers, plus per personage-prefab welke
    controller zijn Animator gebruikt (uit _hierarchy). scripts/player/unity_animator.gd speelt ze af."""
    dst = godot / 'data' / '_unity'
    for sub in ('AnimatorController', 'AnimationClip'):
        t = dst / sub
        if t.exists():
            shutil.rmtree(t)
        copy_tree(DATA / '_unity' / sub, t)
    mapping = {}
    for p in sorted((DATA / 'CharacterData').glob('*.json')):
        ref = json.load(open(p, encoding='utf-8')).get('prefab') or ''
        pr = parse_ref(ref)
        if not pr:
            continue
        name = pr[1]
        for h in (DATA / '_hierarchy').glob('*/%s.json' % name):
            txt = h.read_text(encoding='utf-8')
            m = re.search(r'"m_Controller":\s*"AnimatorController:([^"@]+)@[^"#]*#(\d+)"', txt)
            if m:
                # dubbele namen staan als "<naam> @<pathID>.json" in de export
                dup = '%s @%s' % (m.group(1), m.group(2))
                mapping[name] = dup if (dst / 'AnimatorController' / (dup + '.json')).exists() else m.group(1)
                break
    (dst / 'character_controllers.json').write_text(json.dumps(mapping, indent=1), encoding='utf-8')
    log('animators: %d controllers, %d clips, %d personages' % (
        len(list((dst / 'AnimatorController').glob('*.json'))), len(list((dst / 'AnimationClip').glob('*.json'))), len(mapping)))


# ------------------------------------------------------------------------------------------- textures, meshes
def copy_flat(src_dir: Path, dst_dir: Path, exts):
    dst_dir.mkdir(parents=True, exist_ok=True)
    n = 0
    for p in src_dir.iterdir():
        if p.suffix.lower() in exts:
            t = dst_dir / p.name
            if not t.exists() or t.stat().st_size != p.stat().st_size:
                shutil.copy2(p, t)
            n += 1
    return n


def step_textures(godot):
    a = copy_flat(EXPORT / 'Texture2D', godot / 'assets/mb/textures', {'.png'})
    b = copy_flat(EXPORT / 'Sprite', godot / 'assets/mb/sprites', {'.png'})
    stats['textures'], stats['sprites'] = a, b
    log('textures: %d, sprites: %d' % (a, b))


MAX_SURFACES = 256      # RenderingServer::MAX_MESH_SURFACES van Godot 4


def split_submeshes(text):
    """AssetStudio zet elke submesh in een eigen groep ('g Naam_0', 'g Naam_1' ...) maar schrijft geen 'usemtl'. De
    OBJ-import van Godot begint alleen bij 'usemtl' (of 'o') een nieuw vlak: zonder werd elke mesh één vlak, en van de
    materialen van de prefab (surface_material_override/0, /1, ...) bleef alleen het eerste over. Bush was zo zwart met
    witte vlekken (Sniperman @1530: lijf, bladeren, geweer), de gifles had één materiaal (Top @1884: drie). Nu een
    'usemtl submesh_<n>' onder elke groep met vlakken: vlak n = submesh n = materiaal n, zoals in Unity. Meer dan
    MAX_SURFACES submeshes kan Godot niet (alleen de ongebruikte Combined Mesh @14 en @169): die blijven één vlak."""
    if '\nusemtl ' in text:
        return text
    lines = text.split('\n')
    groups = []             # regelnummer van elke 'g' met vlakken, in volgorde
    cur = None
    for i, line in enumerate(lines):
        if line.startswith('g '):
            cur = i
        elif line.startswith('f ') and cur is not None and (not groups or groups[-1] != cur):
            groups.append(cur)
    if len(groups) < 2 or len(groups) > MAX_SURFACES:
        return text
    for n in range(len(groups) - 1, -1, -1):
        lines.insert(groups[n] + 1, 'usemtl submesh_%d' % n)
    return '\n'.join(lines)


def fix_obj(p: Path):
    """Geeft (UV/normalen gerepareerd, in vlakken gesplitst)."""
    text = p.read_text(encoding='utf-8', errors='replace')
    orig = text
    has_vt = '\nvt ' in text
    has_vn = '\nvn ' in text
    fixed_uv = not (has_vt and has_vn)
    if fixed_uv:
        # AssetStudio schrijft 'f a/b/c' ook als de mesh geen UV's (vt) of normalen (vn) heeft; Godot weigert dat.
        # Zonder UV's maakt Godot geen tangenten (generate_tangents staat aan in de import) en is de mesh ongeldig
        # (valid=false): dan ontbreekt hij in de scène (bv. Ladnmark1 @1499 in level1/Background, het hoofdmenu). Daarom
        # één UV (0, 0) voor elk punt; Unity leest een ontbrekende UV-set ook als (0, 0) [A].
        def face(m):
            out = []
            for tok in m.group(1).split():
                parts = (tok.split('/') + ['', ''])[:3]
                out.append(parts[0] + '/' + (parts[1] if has_vt else '1') + ('/' + parts[2] if has_vn else ''))
            return 'f ' + ' '.join(out)
        text = re.sub(r'^f ([^\n]+)', face, text, flags=re.M)
        if not has_vt:
            i = text.find('\nf ')
            text = (text[:i] + '\nvt 0 0' + text[i:]) if i >= 0 else text + '\nvt 0 0\n'
    before_split = text
    text = split_submeshes(text)
    if text != orig:
        p.write_text(text, encoding='utf-8')
    return fixed_uv, text != before_split


def step_meshes(godot):
    n = copy_flat(EXPORT / 'Mesh', godot / 'assets/mb/meshes', {'.obj'})
    res = [fix_obj(p) for p in (godot / 'assets/mb/meshes').glob('*.obj')]
    stats['meshes'] = n
    log('meshes: %d (%d zonder UV of normalen gerepareerd, %d in vlakken per submesh gesplitst)'
        % (n, sum(r[0] for r in res), sum(r[1] for r in res)))


def texture_path(godot, r):
    p = parse_ref(r)
    if not p:
        return None
    t = godot / 'assets/mb/textures' / (exported_name(p[1], p[3]) + '.png')
    if t.exists():
        index['Texture2D:%s#%d' % (p[2], p[3])] = res(t, godot)
        return t
    s = godot / 'assets/mb/sprites' / (exported_name(p[1], p[3]) + '.png')
    if s.exists():
        index['Texture2D:%s#%d' % (p[2], p[3])] = res(s, godot)
        return s
    return None


def mesh_path(godot, r):
    p = parse_ref(r)
    if not p:
        return None
    m = godot / 'assets/mb/meshes' / (exported_name(p[1], p[3]) + '.obj')
    if m.exists():
        index['Mesh:%s#%d' % (p[2], p[3])] = res(m, godot)
        return m
    return None


# ---------------------------------------------------------------------------------------------- materials
SHADER_VARIANTS = {
    # (dubbelzijdig, doorzichtig) -> naam
    (False, False): 'mb_toon', (True, False): 'mb_toon_double',
    (False, True): 'mb_toon_transparent', (True, True): 'mb_toon_double_transparent',
}
PREMUL_SHADER = 'mb_toon_premul'   # Unity Standard, Transparent (premultiplied): zie write_shaders
SHADER_TEMPLATE = '''// Toon-shader voor de materialen van Megabonk. Gemaakt door mb_godot_export.py.
// Nagebouwd uit de echte shader "MK/Toon/Built-in/Standard/Simple + Outline", ForwardBase-pass, variant
// _MK_LIGHT_CEL _MK_WRAPPED_DIFFUSE (+ _MK_SPECULAR_ISOTROPIC, _MK_RIM_DEFAULT) DIRECTIONAL FOG_EXP2
// (re/shaders/MK_Toon_Built-in_Standard_Simple_+_Outline: s0p0_pass_ps_b1596, b1601, b1606) [B]:
//   w = verzadigd(N.L) x 0,5 + 0,5; k = smoothstep(T - S/2 - fw, T + S/2 + fw, w^2)   (T _LightThreshold,
//   S _DiffuseSmoothness, fw = fwidth(w^2): een zachte rand van 1 pixel)
//   direct = lichtkleur x (albedo + glans) x mix(_GoochDarkColor, _GoochBrightColor, k)
//   indirect = albedo x omgevingslicht x mix(helderheid(direct), 1, _IndirectFade)
//   glans: pow(N.H, 2^(_Smoothness x 10 + 1)), cel op 0,5 (_SpecularSmoothness), x _SpecularColor x _SpecularIntensity
//   rand: pow(1 - N.V, _RimSize), cel op 0,5 (_RimSmoothness), mix naar _RimColor met _RimColor.a
//   daarna Unity-mist ExponentialSquared. Het licht komt per lamp uit light() (zon, en puntlichten zoals de
//   ForwardAdd-pass); het omgevingslicht telt Godot op (Environment.ambient_light), x AO (SSAO + _IndirectFade).
// Niet-MK-materialen (Unity Standard e.d.): cel = false -> gewoon Lambert.
shader_type spatial;
render_mode %s;

uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform sampler2D emission_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_black;
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool emission_map_on = true;
uniform float alpha_cutoff = 0.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform bool cel = true;
uniform bool wrapped = true;
uniform float light_threshold = 0.5;
uniform float diffuse_smoothness = 0.0;
uniform vec4 gooch_dark : source_color = vec4(0.501961, 0.501961, 0.501961, 1.0);
uniform vec4 gooch_bright : source_color = vec4(1.0);
uniform float indirect_fade = 1.0;
uniform bool specular_on = false;
uniform float smoothness = 0.0;
uniform float specular_smoothness = 0.0;
uniform vec4 specular_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float specular_intensity = 1.0;
uniform bool rim_on = false;
uniform float rim_size = 1.0;
uniform float rim_smoothness = 0.5;
uniform vec4 rim_color : source_color = vec4(1.0);
// Mist zoals Unity's RenderSettings in Megabonk: ExponentialSquared, f = exp(-(dichtheid x diepte)^2).
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;
// Het zonlicht (_WorldSpaceLightPos0 / _LightColor0) en het platte omgevingslicht (RenderSettings.ambientLight).
global uniform vec3 mb_light_dir;
global uniform vec4 mb_light_color : source_color;
global uniform float mb_light_energy;
global uniform vec4 mb_ambient_color : source_color;

float cel_step(float v, float edge, float soft) {
	float fw = fwidth(v);
	float lo = edge - soft * 0.5 - fw;
	float hi = max(edge + soft * 0.5 + fw, lo + 0.00001);
	return smoothstep(lo, hi, v);
}

// MK-cel per licht: geeft (diffuus, glans) zonder albedo
vec3 mk_diffuse(vec3 n, vec3 l, float ndl) {
	if (!cel) {
		return vec3(ndl);
	}
	float w = wrapped ? ndl * 0.5 + 0.5 : ndl;
	float k = cel_step(wrapped ? w * w : w, light_threshold, diffuse_smoothness);
	return mix(gooch_dark.rgb, gooch_bright.rgb, k);
}

float mk_specular(vec3 n, vec3 l, vec3 v) {
	float ndh = clamp(dot(n, normalize(l + v)), 0.0, 1.0);
	return cel_step(pow(ndh, exp2(smoothness * 10.0 + 1.0)), 0.5, specular_smoothness);
}

void fragment() {
	vec2 uv = UV * uv_scale + uv_offset;
	vec4 c = texture(albedo_tex, uv) * albedo_color;
	if (alpha_cutoff > 0.0 && c.a < alpha_cutoff) {
		discard;
	}
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	// _IndirectFade: het omgevingslicht x mix(helderheid(direct zonlicht), 1, fade); via AO, want Godot telt het
	// omgevingslicht (ambient_light, x albedo) zelf op. Het zonlicht zelf komt uit light().
	vec3 l = normalize((VIEW_MATRIX * vec4(mb_light_dir, 0.0)).xyz);
	float ndl = clamp(dot(n, l), 0.0, 1.0);
	vec3 g = mk_diffuse(n, l, ndl);
	vec3 spec = (cel && specular_on) ? specular_color.rgb * specular_intensity * mk_specular(n, l, v) * PI : vec3(0.0);
	vec3 direct = mb_light_color.rgb * mb_light_energy * (c.rgb + spec) * g;
	AO = mix(dot(direct, vec3(0.2126, 0.7152, 0.0722)), 1.0, indirect_fade);
	AO_LIGHT_AFFECT = 0.0;
	vec3 albedo = c.rgb;
	vec3 emit = (emission_map_on ? texture(emission_tex, uv).rgb : vec3(1.0)) * emission_color.rgb;
	if (rim_on) {
		float r = cel_step(pow(1.0 - clamp(dot(v, n), 0.0, 1.0), rim_size), 0.5, rim_smoothness) * rim_color.a;
		albedo *= 1.0 - r;
		emit += rim_color.rgb * r;
	}
	ALBEDO = albedo;
	EMISSION = emit;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	FOG = vec4(mb_fog_color.rgb, 1.0 - exp(-pow(mb_fog_density * -VERTEX.z, 2.0)));
	%s
}

void light() {
	// LIGHT_COLOR = kleur x sterkte x PI in Godot; Unity: _LightColor0 (zonder PI)
	vec3 lc = LIGHT_COLOR / PI;
	float atten = LIGHT_IS_DIRECTIONAL ? 1.0 : ATTENUATION;
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	DIFFUSE_LIGHT += lc * mk_diffuse(NORMAL, LIGHT, ndl) * atten;
	if (cel && specular_on) {
		SPECULAR_LIGHT += lc * specular_color.rgb * specular_intensity * mk_specular(NORMAL, LIGHT, VIEW) * PI
			* mk_diffuse(NORMAL, LIGHT, ndl) * atten;
	}
}
'''

OUTLINE_SHADER = '''// Outline van MK Toon zoals Megabonk hem gebruikt (pass 3 van "MK/Toon/Built-in/Standard/Simple + Outline",
// re/shaders/MK_Toon_Built-in_Standard_Simple_+_Outline: s0p3_pass_vs_b3366 / b3368 / b3372, ps b3444) [B].
// Gemaakt door mb_godot_export.py. Een "romp": dezelfde mesh met de achterkant naar voren, naar buiten geschoven.
//   _MK_OUTLINE_HULL_CLIP (bijna alles): in clip-ruimte, xy += normalize(VP x wereldnormaal).xy / scherm x 2 x
//     _OutlineSize x (1,7778 / beeldverhouding) x schermbreedte x 0,00026, zonder x w: ongeveer 25/afstand pixels
//     bij _OutlineSize 50 (dichtbij dik, ver weg dun)
//   zonder dat keyword: in objectruimte, positie += normaal x _OutlineSize x 0,0005
//   _MK_OUTLINE_NOISE: grootte x (1 + _OutlineNoise x (h - 1)), h = hash van de richting van het hoekpunt
//   kleur _OutlineColor, met Unity-mist; bij _MK_ALPHA_CLIPPING dezelfde alpha-cutoff als het materiaal
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_opaque;

uniform float outline_size = 50.0;
uniform vec4 outline_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform bool clip_space = true;
uniform float outline_noise = 0.0;
uniform sampler2D albedo_tex : source_color, filter_nearest_mipmap, repeat_enable, hint_default_white;
uniform float alpha_cutoff = 0.0;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
global uniform vec4 mb_fog_color : source_color;
global uniform float mb_fog_density;

varying float v_depth;

void vertex() {
	float size = outline_size;
	if (outline_noise != 0.0) {
		vec3 d = normalize(vec3(-VERTEX.x, VERTEX.y, VERTEX.z));
		float h = fract(sin(dot(d, vec3(26246.861328, 88296.117188, 8913.5625))) * 987654.5625);
		size = size * (1.0 + outline_noise * (h - 1.0));
	}
	if (clip_space) {
		vec4 view = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
		vec4 clip = PROJECTION_MATRIX * view;
		vec3 nw = normalize(MODEL_NORMAL_MATRIX * NORMAL);
		vec3 nc = normalize(mat3(PROJECTION_MATRIX) * (mat3(VIEW_MATRIX) * nw));
		float aspect = VIEWPORT_SIZE.x / VIEWPORT_SIZE.y;
		clip.xy += nc.xy / VIEWPORT_SIZE * (2.0 * size) * (1.777778 / aspect) * (VIEWPORT_SIZE.x * 0.00026);
		POSITION = clip;
		v_depth = -view.z;
	} else {
		VERTEX += normalize(NORMAL) * size * 0.0005;
		v_depth = -(MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	}
}

void fragment() {
	if (alpha_cutoff > 0.0 && texture(albedo_tex, UV * uv_scale + uv_offset).a < alpha_cutoff) {
		discard;
	}
	ALBEDO = mix(mb_fog_color.rgb, outline_color.rgb, exp(-pow(mb_fog_density * v_depth, 2.0)));
}
'''


ICON_SHADER = '''// Pictogrammen van de minimap en boven shrines: "Custom/MinimapIconInstancedCutoutColor" en
// "Custom/WorldIconInstancedCutoutColor" (re/shaders/Custom_MinimapIconInstancedCutoutColor, ps b0006) [B]:
// geen licht, geen mist; kleur = textuur x _Color, weg onder _Cutoff. Gemaakt door mb_godot_export.py.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable, hint_default_white;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float alpha_cutoff = 0.5;

void fragment() {
	vec4 c = texture(albedo_tex, UV) * albedo_color;
	if (c.a < alpha_cutoff) {
		discard;
	}
	ALBEDO = c.rgb;
}
'''
ICON_SHADERS = ('Custom/MinimapIconInstancedCutoutColor', 'Custom/WorldIconInstancedCutoutColor')

FORCEFIELD_SHADER = '''// Krachtveld-bol van Megabonk: "Kaima/Depth/ForceField" (re/shaders/Kaima_Depth_ForceField, ps b0006) [B]:
// rand = 1 - |dot(normaal, kijkrichting)| x _RimPower, snijlijn = (1 - (scènediepte - diepte)) x _IntersectionPower,
// kleur = max(snijlijn, rand) x _MainColor; blend SrcAlpha/OneMinusSrcAlpha (RenderDoc rd_objecten, rd_shrine_laden) [B].
// _IntersectionPower is 0 in alle 9 materialen (data/_unity/Material/Forcefield_*, WarningField) [B]: de snijlijn
// valt weg, dus geen dieptetextuur. Beide kanten (abs in de rand) [A]: cull uit, geen diepte schrijven.
// Gemaakt door mb_godot_export.py.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 main_color : source_color = vec4(1.0);
uniform float rim_power = 1.0;

void fragment() {
	float rim = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))) * rim_power;
	vec4 c = main_color * rim;
	ALBEDO = c.rgb;
	ALPHA = clamp(c.a, 0.0, 1.0);
}
'''
FORCEFIELD_SHADERS = ('Kaima/Depth/ForceField',)


def write_shaders(godot):
    d = godot / 'shaders'
    d.mkdir(parents=True, exist_ok=True)
    for (double, transp), name in SHADER_VARIANTS.items():
        modes = ['cull_disabled' if double else 'cull_back']
        if transp:
            modes += ['blend_mix', 'depth_draw_opaque']
        (d / (name + '.gdshader')).write_text(SHADER_TEMPLATE % (', '.join(modes), 'ALPHA = c.a;' if transp else ''), encoding='utf-8')
    # Unity Standard met _ALPHAPREMULTIPLY_ON (Blend One OneMinusSrcAlpha, ZWrite 0) [B]: diffuus x (1 - 0,04) x alfa,
    # alfa uit = 0,04 + 0,96 x alfa (PreMultiplyAlpha, lineaire kleur), en de mist daarna in volle sterkte (UNITY_APPLY_FOG
    # telt de alfa niet mee): doorzichtige bomen lichten in de mist op. Hier: ALBEDO voorvermenigvuldigd, Godot mengt
    # FOG na het licht, blend_premul_alpha. Glans (0,04 x lucht) valt weg [A].
    (d / (PREMUL_SHADER + '.gdshader')).write_text(SHADER_TEMPLATE % (
        'cull_back, blend_premul_alpha, depth_draw_opaque', 'ALBEDO *= 0.96 * c.a;\n\tALPHA = 0.04 + 0.96 * c.a;'),
        encoding='utf-8')
    (d / 'mb_outline.gdshader').write_text(OUTLINE_SHADER, encoding='utf-8')
    (d / 'mb_icon.gdshader').write_text(ICON_SHADER, encoding='utf-8')
    (d / 'mb_forcefield.gdshader').write_text(FORCEFIELD_SHADER, encoding='utf-8')


def color_str(c, default=(1, 1, 1, 1)):
    if not isinstance(c, dict):
        c = dict(zip('rgba', default))
    return 'Color(%.6g, %.6g, %.6g, %.6g)' % (c.get('r', 1), c.get('g', 1), c.get('b', 1), c.get('a', 1))


def step_materials(godot):
    write_shaders(godot)
    out = godot / 'assets/mb/materials'
    # shader-keywords per materiaal (mb_material_keywords.py): kiezen de MK Toon-variant en de outline
    kw_path = DATA / '_unity' / 'material_keywords.json'
    keywords = json.load(open(kw_path, encoding='utf-8')) if kw_path.exists() else {}
    n = 0
    n_outline = 0
    for p in (DATA / '_unity' / 'Material').glob('*.json'):
        d = json.load(open(p, encoding='utf-8'))
        src = d.get('_source', '')
        f, _, pid = src.rpartition('#')
        tex = d.get('textures') or {}
        fl = d.get('floats') or {}
        col = d.get('colors') or {}
        info = keywords.get(src, {})
        kws = set(info.get('keywords', []))
        shader_name = info.get('shader', '')
        mk = shader_name.startswith('MK/Toon')
        double = fl.get('_RenderFace', 2.0) == 0.0 or fl.get('_Cull', 2.0) == 0.0
        transp = fl.get('_Surface', 0.0) == 1.0
        # Unity Standard "Transparent" (_Mode 3, keyword _ALPHAPREMULTIPLY_ON, ZWrite 0): de *Fade-materialen van
        # CameraFadeObject (m_tree0Fade, alfa 0,25) [B] -> mb_toon_premul. "Fade" (_ALPHABLEND_ON: Black,
        # SandstormEdge) blijft nog dicht [O].
        premul = shader_name == 'Standard' and '_ALPHAPREMULTIPLY_ON' in kws
        transp = transp or premul
        shader = 'mb_icon' if shader_name in ICON_SHADERS else PREMUL_SHADER if premul else SHADER_VARIANTS[(double, transp)]
        if shader_name in FORCEFIELD_SHADERS:
            t = out / f / (exported_name(d.get('m_Name') or 'Material', int(pid or 0)) + '.tres')
            t.parent.mkdir(parents=True, exist_ok=True)
            t.write_text('\n'.join([
                '[gd_resource type="ShaderMaterial" load_steps=2 format=3]', '',
                '[ext_resource type="Shader" path="res://shaders/mb_forcefield.gdshader" id="1"]', '',
                '[resource]', 'shader = ExtResource("1")',
                'shader_parameter/main_color = %s' % color_str(col.get('_MainColor')),
                'shader_parameter/rim_power = %.6g' % fl.get('_RimPower', 1.0), '']), encoding='utf-8')
            index['Material:%s' % src] = res(t, godot)
            n += 1
            continue
        albedo = texture_path(godot, tex.get('_AlbedoMap') or tex.get('_MainTex') or tex.get('_BaseMap'))
        emis = texture_path(godot, tex.get('_EmissionMap'))
        ext, lines, subs = [], [], []
        ext.append('[ext_resource type="Shader" path="res://shaders/%s.gdshader" id="1"]' % shader)
        if albedo:
            ext.append('[ext_resource type="Texture2D" path="%s" id="2"]' % res(albedo, godot))
            lines.append('shader_parameter/albedo_tex = ExtResource("2")')
        emission_on = ('_MK_EMISSION' in kws) if mk else ('_EMISSION' in kws or emis is not None)
        if emis and emission_on:
            ext.append('[ext_resource type="Texture2D" path="%s" id="3"]' % res(emis, godot))
            lines.append('shader_parameter/emission_tex = ExtResource("3")')
            lines.append('shader_parameter/emission_color = %s' % color_str(col.get('_EmissionColor'), (1, 1, 1, 1)))
        elif emission_on and col.get('_EmissionColor'):
            lines.append('shader_parameter/emission_map_on = false')
            lines.append('shader_parameter/emission_color = %s' % color_str(col.get('_EmissionColor'), (0, 0, 0, 1)))
        lines.append('shader_parameter/albedo_color = %s' % color_str(col.get('_AlbedoColor') or col.get('_Color') or col.get('_BaseColor')))
        clip = fl.get('_AlphaClipping', 0.0) == 1.0 or '_MK_ALPHA_CLIPPING' in kws
        cutoff = fl.get('_AlphaCutoff', fl.get('_Cutoff', 0.5))
        if clip or shader == 'mb_icon':
            lines.append('shader_parameter/alpha_cutoff = %.6g' % cutoff)
        if shader == 'mb_icon':
            pass
        elif mk and kws:
            # MK Toon (cel): waarden zoals de shader ze leest (zie SHADER_TEMPLATE)
            lines.append('shader_parameter/cel = %s' % ('true' if '_MK_LIGHT_CEL' in kws else 'false'))
            lines.append('shader_parameter/wrapped = %s' % ('true' if '_MK_WRAPPED_DIFFUSE' in kws else 'false'))
            lines.append('shader_parameter/light_threshold = %.6g' % fl.get('_LightThreshold', 0.5))
            lines.append('shader_parameter/diffuse_smoothness = %.6g' % fl.get('_DiffuseSmoothness', 0.0))
            lines.append('shader_parameter/gooch_dark = %s' % color_str(col.get('_GoochDarkColor'), (0.501961, 0.501961, 0.501961, 1)))
            lines.append('shader_parameter/gooch_bright = %s' % color_str(col.get('_GoochBrightColor')))
            lines.append('shader_parameter/indirect_fade = %.6g' % fl.get('_IndirectFade', 1.0))
            if '_MK_SPECULAR_ISOTROPIC' in kws:
                lines.append('shader_parameter/specular_on = true')
                lines.append('shader_parameter/smoothness = %.6g' % fl.get('_Smoothness', 0.0))
                lines.append('shader_parameter/specular_smoothness = %.6g' % fl.get('_SpecularSmoothness', 0.0))
                lines.append('shader_parameter/specular_color = %s' % color_str(col.get('_SpecularColor'), (0, 0, 0, 1)))
                lines.append('shader_parameter/specular_intensity = %.6g' % fl.get('_SpecularIntensity', 1.0))
            if '_MK_RIM_DEFAULT' in kws:
                lines.append('shader_parameter/rim_on = true')
                lines.append('shader_parameter/rim_size = %.6g' % fl.get('_RimSize', 1.0))
                lines.append('shader_parameter/rim_smoothness = %.6g' % fl.get('_RimSmoothness', 0.5))
                lines.append('shader_parameter/rim_color = %s' % color_str(col.get('_RimColor')))
        elif not mk:
            lines.append('shader_parameter/cel = false')
        if shader_name == 'MK/Toon/Built-in/Standard/Simple + Outline' and not transp:
            # pass 3 (Outline) tekent altijd mee
            ext.append('[ext_resource type="Shader" path="res://shaders/mb_outline.gdshader" id="4"]')
            sub = ['[sub_resource type="ShaderMaterial" id="outline"]', 'shader = ExtResource("4")',
                   'shader_parameter/outline_size = %.6g' % fl.get('_OutlineSize', 50.0),
                   'shader_parameter/outline_color = %s' % color_str(col.get('_OutlineColor'), (0, 0, 0, 1)),
                   'shader_parameter/clip_space = %s' % ('true' if '_MK_OUTLINE_HULL_CLIP' in kws else 'false')]
            if '_MK_OUTLINE_NOISE' in kws:
                sub.append('shader_parameter/outline_noise = %.6g' % fl.get('_OutlineNoise', 0.0))
            if clip and albedo:
                sub.append('shader_parameter/albedo_tex = ExtResource("2")')
                sub.append('shader_parameter/alpha_cutoff = %.6g' % cutoff)
            subs.append('\n'.join(sub))
            lines.append('next_pass = SubResource("outline")')
            n_outline += 1
        text = '[gd_resource type="ShaderMaterial" load_steps=%d format=3]\n\n%s\n\n%s[resource]\nshader = ExtResource("1")\n%s\n' % (
            len(ext) + len(subs) + 1, '\n'.join(ext), ''.join(x + '\n\n' for x in subs), '\n'.join(lines))
        t = out / f / (exported_name(d.get('m_Name') or 'Material', int(pid or 0)) + '.tres')
        t.parent.mkdir(parents=True, exist_ok=True)
        t.write_text(text, encoding='utf-8')
        index['Material:%s' % src] = res(t, godot)
        n += 1
    stats['materials'] = n
    log('materials: %d (%d met outline)' % (n, n_outline))


# ------------------------------------------------------------------------------------------------ prefabs
def quat_mat(q):
    x, y, z, w = q
    return [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]


def g_pos(v):
    v = v or {}
    return (-float(v.get('x', 0)), float(v.get('y', 0)), float(v.get('z', 0)))


def g_quat(q):
    q = q or {}
    x, y, z, w = float(q.get('x', 0)), -float(q.get('y', 0)), -float(q.get('z', 0)), float(q.get('w', 1))
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    return (x / n, y / n, z / n, w / n)


def transform_str(pos, rot, scale):
    m = quat_mat(g_quat(rot))
    s = scale or {}
    sx, sy, sz = float(s.get('x', 1)), float(s.get('y', 1)), float(s.get('z', 1))
    m = [[m[r][0] * sx, m[r][1] * sy, m[r][2] * sz] for r in range(3)]
    o = g_pos(pos)
    vals = [m[0][0], m[0][1], m[0][2], m[1][0], m[1][1], m[1][2], m[2][0], m[2][1], m[2][2], o[0], o[1], o[2]]
    return 'Transform3D(%s)' % ', '.join('%.6g' % v for v in vals)


class Scene:
    def __init__(self, godot):
        self.godot = godot
        self.ext = {}       # path -> (type, id)
        self.sub = []       # text blocks
        self.nodes = []     # text blocks
        self.nsub = 0

    def ext_id(self, typ, path):
        if path not in self.ext:
            self.ext[path] = (typ, str(len(self.ext) + 1))
        return self.ext[path][1]

    def sub_id(self, typ, props):
        self.nsub += 1
        sid = '%s_%d' % (typ, self.nsub)
        self.sub.append('[sub_resource type="%s" id="%s"]\n%s\n' % (typ, sid, '\n'.join(props)))
        return sid

    def node(self, name, typ, parent, props):
        head = '[node name="%s" type="%s"%s]' % (name, typ, '' if parent is None else ' parent="%s"' % parent)
        self.nodes.append(head + ('\n' + '\n'.join(props) if props else '') + '\n')

    def text(self):
        ext = ['[ext_resource type="%s" path="%s" id="%s"]' % (t, p, i) for p, (t, i) in self.ext.items()]
        return '[gd_scene load_steps=%d format=3]\n\n%s\n\n%s\n%s' % (
            len(self.ext) + len(self.sub) + 1, '\n'.join(ext), '\n'.join(self.sub), '\n'.join(self.nodes))


def node_name(n, used):
    base = NODE_BAD.sub('_', n or 'node') or 'node'
    name, i = base, 2
    while name in used:
        name = '%s_%d' % (base, i)
        i += 1
    used.add(name)
    return name


def vec3_str(v):
    return 'Vector3(%.6g, %.6g, %.6g)' % v


def add_collider(sc, comp, parent, layer, mask, used):
    t = comp['_type']
    trigger = bool(comp.get('m_IsTrigger'))
    if comp.get('m_Enabled') is False or comp.get('m_Enabled') == 0:
        return
    body = node_name(('trigger_' if trigger else 'col_') + t.replace('Collider', '').lower(), used)
    props = ['collision_layer = %d' % (1 << layer), 'collision_mask = %d' % mask, 'metadata/mb_collider = "%s"' % t]
    if trigger:
        props += ['monitoring = true', 'monitorable = true']
    sc.node(body, 'Area3D' if trigger else 'StaticBody3D', parent, props)
    shape_props = []
    center = g_pos(comp.get('m_Center'))
    if t == 'BoxCollider':
        s = comp.get('m_Size') or {}
        sid = sc.sub_id('BoxShape3D', ['size = Vector3(%.6g, %.6g, %.6g)' % (abs(float(s.get('x', 1))), abs(float(s.get('y', 1))), abs(float(s.get('z', 1))))])
    elif t == 'SphereCollider':
        sid = sc.sub_id('SphereShape3D', ['radius = %.6g' % float(comp.get('m_Radius', 0.5))])
    elif t == 'CapsuleCollider':
        r, h = float(comp.get('m_Radius', 0.5)), float(comp.get('m_Height', 2))
        sid = sc.sub_id('CapsuleShape3D', ['radius = %.6g' % r, 'height = %.6g' % max(h, 2 * r)])
        d = comp.get('m_Direction', 1)
        if d == 0:
            shape_props.append('transform = Transform3D(0, -1, 0, 1, 0, 0, 0, 0, 1, %.6g, %.6g, %.6g)' % center)
        elif d == 2:
            shape_props.append('transform = Transform3D(1, 0, 0, 0, 0, -1, 0, 1, 0, %.6g, %.6g, %.6g)' % center)
    elif t == 'MeshCollider':
        m = mesh_path(sc.godot, comp.get('m_Mesh'))
        if not m:
            return
        script = sc.ext_id('Script', 'res://scripts/core/mb_mesh_collider.gd')
        sc.node('shape', 'CollisionShape3D', parent + '/' + body, [
            'script = ExtResource("%s")' % script, 'mesh_path = "%s"' % res(m, sc.godot),
            'convex = %s' % ('true' if comp.get('m_Convex') else 'false')])
        return
    else:
        return
    if center != (0.0, 0.0, 0.0) and not any(p.startswith('transform') for p in shape_props):
        shape_props.append('position = %s' % vec3_str(center))
    sc.node('shape', 'CollisionShape3D', parent + '/' + body, ['shape = SubResource("%s")' % sid] + shape_props)


def walk_node(sc, n, parent, used_siblings, matrix, counts):
    name = node_name(n.get('name'), used_siblings)
    if parent is None:
        # Instantiate(prefab, pos, rot) zet positie en draaiing van de root; alleen de schaal blijft.
        # De originele plek (voor scène-objecten uit level2/level4) staat in metadata/mb_root_transform.
        props = ['transform = ' + transform_str(None, None, n.get('scale')),
                 'metadata/mb_root_transform = ' + transform_str(n.get('pos'), n.get('rot'), n.get('scale'))]
    else:
        props = ['transform = ' + transform_str(n.get('pos'), n.get('rot'), n.get('scale'))]
    if n.get('active') is False or n.get('active') == 0:
        props.append('visible = false')
    mb = {}
    layer = int(n.get('layer') or 0)
    for c in n.get('components', []):
        if c['_type'] == 'MonoBehaviour':
            mb[c['class'].split('.')[-1]] = c['_source']
    props.append('metadata/mb_layer = %d' % layer)
    if n.get('tag'):
        props.append('metadata/mb_tag = %d' % int(n['tag']))
    if n.get('_source'):
        props.append('metadata/mb_source = "%s"' % n['_source'])
    if mb:
        props.append('metadata/mb = ' + json.dumps(mb))
    sc.node(name, 'Node3D', parent, props)
    if parent is None:
        path = '.'
    elif parent == '.':
        path = name
    else:
        path = parent + '/' + name
    used = set()
    comps = {c['_type']: c for c in n.get('components', [])}
    # Unity-laag 14 "Minimap": alleen de minimap-camera (cullingMask 16384) ziet die renderers; de spelerscamera
    # (cullingMask 245759) niet [B] data/_hierarchy/level2/PlayerCamera.json. In Godot render-laag 20 (1 << 19,
    # scripts/ui/minimap.gd). Zo staat het in elke prefab, ook als die niet via ObjectPlacer wordt gemaakt
    # (bv. OpenChest uit pickups.gd: anders lag het roze kist-pictogram van 12 m plat om de kist heen).
    vis = ['layers = %d' % (1 << 19)] if layer == 14 else []
    mesh_ref = (comps.get('MeshFilter') or {}).get('m_Mesh') or (comps.get('SkinnedMeshRenderer') or {}).get('m_Mesh')
    renderer = comps.get('MeshRenderer') or comps.get('SkinnedMeshRenderer')
    # static batching: het stuk van de "Combined Mesh" voor dit object (scripts/mb_combined_export.py); punten zijn al
    # wereldcoördinaten, dus top_level met een lege transform
    batch_key = 'StaticBatch:%s' % n.get('_source', '')
    if mesh_ref and renderer and str(mesh_ref).startswith('Mesh:Combined Mesh') and batch_key in index             and renderer.get('m_Enabled') not in (False, 0):
        bprops = ['top_level = true', 'mesh = ExtResource("%s")' % sc.ext_id('ArrayMesh', index[batch_key])] + vis
        for i, mat in enumerate(renderer.get('m_Materials') or []):
            p = parse_ref(mat)
            if p and ('Material:%s#%d' % (p[2], p[3])) in index:
                bprops.append('surface_material_override/%d = ExtResource("%s")' % (i, sc.ext_id('Material', index['Material:%s#%d' % (p[2], p[3])])))
        sc.node(node_name('batch', used), 'MeshInstance3D', path, bprops)
        counts['meshes'] += 1
        mesh_ref = None
    if mesh_ref and renderer and renderer.get('m_Enabled') not in (False, 0):
        m = mesh_path(sc.godot, mesh_ref)
        if m:
            mid = sc.ext_id('ArrayMesh', res(m, sc.godot))
            mprops = ['mesh = ExtResource("%s")' % mid] + vis
            for i, mat in enumerate(renderer.get('m_Materials') or []):
                p = parse_ref(mat)
                if p and ('Material:%s#%d' % (p[2], p[3])) in index:
                    mprops.append('surface_material_override/%d = ExtResource("%s")' % (i, sc.ext_id('Material', index['Material:%s#%d' % (p[2], p[3])])))
            sc.node(node_name('mesh', used), 'MeshInstance3D', path, mprops)
            counts['meshes'] += 1
        else:
            counts['missing meshes'] += 1
    # Unity-terrein: de mesh komt uit scripts/mb_terrain_export.py (index "TerrainMesh:<bestand>#<pathID>")
    terr = comps.get('Terrain')
    if terr:
        p = parse_ref(terr.get('m_TerrainData'))
        key = ('%s#%d' % (p[2], p[3])) if p else ''
        if p and ('TerrainMesh:' + key) in index:
            tprops = ['mesh = ExtResource("%s")' % sc.ext_id('ArrayMesh', index['TerrainMesh:' + key])] + vis
            if ('TerrainMaterial:' + key) in index:
                tprops.append('surface_material_override/0 = ExtResource("%s")' % sc.ext_id('Material', index['TerrainMaterial:' + key]))
            sc.node(node_name('terrain', used), 'MeshInstance3D', path, tprops)
            counts['meshes'] += 1
    for t in ('BoxCollider', 'SphereCollider', 'CapsuleCollider', 'MeshCollider'):
        for c in n.get('components', []):
            if c['_type'] == t:
                add_collider(sc, c, path, layer, matrix[layer] if layer < len(matrix) else 0, used)
                counts['colliders'] += 1
    for ch in n.get('children', []):
        walk_node(sc, ch, path, used, matrix, counts)


def step_prefabs(godot):
    matrix = json.load(open(DATA / '_settings/PhysicsManager.json', encoding='utf-8')).get('m_LayerCollisionMatrix') or [0xFFFFFFFF] * 32
    out = godot / 'assets/mb/prefabs'
    counts = {'prefabs': 0, 'meshes': 0, 'colliders': 0, 'missing meshes': 0}
    for f in PREFAB_FILES:
        d = DATA / '_hierarchy' / f
        if not d.exists():
            continue
        for p in sorted(d.glob('*.json')):
            n = json.load(open(p, encoding='utf-8'))
            sc = Scene(godot)
            walk_node(sc, n, None, set(), matrix, counts)
            t = out / f / (p.stem + '.tscn')
            t.parent.mkdir(parents=True, exist_ok=True)
            t.write_text(sc.text(), encoding='utf-8')
            if n.get('_source'):
                index['GameObject:%s' % n['_source']] = res(t, godot)
            counts['prefabs'] += 1
    collider = godot / 'scripts/core/mb_mesh_collider.gd'
    collider.parent.mkdir(parents=True, exist_ok=True)
    collider.write_text('''@tool
extends CollisionShape3D
## Botsvorm uit een mesh (MeshCollider in Unity). Gemaakt door scripts/mb_godot_export.py.

@export var mesh_path := ""
@export var convex := false


func _ready() -> void:
	if shape or mesh_path == "":
		return
	var m := load(mesh_path) as Mesh
	if m:
		shape = m.create_convex_shape() if convex else m.create_trimesh_shape()
''', encoding='utf-8')
    stats.update(counts)
    log('prefabs: %s' % counts)


# ----------------------------------------------------------------------------------------- models, fonts
def step_models(godot):
    out = godot / 'assets/mb/models'
    n = 0
    for d in MODELS.iterdir():
        if d.is_dir():
            t = out / NODE_BAD.sub('_', d.name).replace(' ', '_')
            t.mkdir(parents=True, exist_ok=True)
            for f in d.iterdir():
                shutil.copy2(f, t / f.name)
            n += 1
    stats['models'] = n
    log('models: %d' % n)


def step_fonts(godot):
    n = copy_flat(EXPORT / 'Font', godot / 'assets/mb/fonts', {'.ttf', '.otf'})
    stats['fonts'] = n
    log('fonts: %d' % n)


# ------------------------------------------------------------------------------------------------- audio
def step_audio(godot):
    out = godot / 'assets/mb/audio'
    out.mkdir(parents=True, exist_ok=True)
    src = sorted((EXPORT / 'AudioClip').glob('*.wav'))
    todo = [p for p in src if not (out / (p.stem + '.ogg')).exists()]
    exe = FFMPEG

    def conv(p):
        r = subprocess.run([exe, '-v', 'error', '-y', '-i', str(p), '-c:a', 'libvorbis', '-q:a', '5', str(out / (p.stem + '.ogg'))],
                           capture_output=True)
        return r.returncode == 0

    with concurrent.futures.ThreadPoolExecutor(8) as ex:
        ok = sum(ex.map(conv, todo))
    stats['audio'] = len(src)
    log('audio: %d omgezet, %d bestonden al, %d mislukt' % (ok, len(src) - len(todo), len(todo) - ok))


def index_audio_and_rest(godot):
    """AudioClip-, Mesh- en Texture2D-verwijzingen uit alle speldata in de index zetten."""
    pat = re.compile(r'"((?:AudioClip|Mesh|Texture2D|Sprite):[^"@]*@[^"#]+#-?\d+)"')
    audio = godot / 'assets/mb/audio'
    for p in DATA.rglob('*.json'):
        if '_hierarchy' in p.parts:
            continue
        for r in pat.findall(p.read_text(encoding='utf-8', errors='replace')):
            q = parse_ref(r)
            if not q:
                continue
            if q[0] == 'AudioClip':
                a = audio / (exported_name(q[1], q[3]) + '.ogg')
                if a.exists():
                    index['AudioClip:%s#%d' % (q[2], q[3])] = res(a, godot)
            elif q[0] == 'Mesh':
                mesh_path(godot, r)
            else:
                texture_path(godot, r)


STEPS = ['data', 'textures', 'meshes', 'materials', 'prefabs', 'models', 'fonts', 'audio']


def main():
    global T0
    T0 = time.time()
    args = sys.argv[1:]
    godot = ROOT / 'game'
    if '--godot' in args:
        godot = Path(args[args.index('--godot') + 1])
    only = STEPS
    if '--only' in args:
        only = args[args.index('--only') + 1].split(',')
    if '--no-audio' in args:
        only = [s for s in only if s != 'audio']
    idx_path = godot / 'assets/mb/asset_index.json'
    if idx_path.exists():
        index.update(json.load(open(idx_path, encoding='utf-8')))
    for s in STEPS:
        if s in only:
            globals()['step_' + s](godot)
    index_audio_and_rest(godot)
    idx_path.parent.mkdir(parents=True, exist_ok=True)
    idx_path.write_text(json.dumps(dict(sorted(index.items())), indent=0), encoding='utf-8')
    log('index: %d verwijzingen -> %s; %s' % (len(index), idx_path, stats))


if __name__ == '__main__':
    main()
