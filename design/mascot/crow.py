"""Builds the Crow mascot: paints textures, models + unwraps, cel-shades, audits clipping, renders every pose.
Run:  /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P design/mascot/crow.py [-- [draft] [poses to render, or all]]
"""
import base64, bpy, bmesh, math, os, random, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from mathutils import Vector, Euler, Matrix
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
TEX, OUT = HERE + "/textures", HERE + "/renders"
DRAFT = "draft" in sys.argv
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"  # rasterises the painted SVG textures
R = math.radians
for d in (TEX, OUT): os.makedirs(d, exist_ok=True)

# ---------------------------------------------------------------- shape + unwrap
BODY = dict(scale=(1.0, .72, 1.0), pf=4.6, pd=2.6)

def surf(d, scale=(1, 1, 1), pf=2, pd=2):
    x, y, z = np.abs(d[..., 0]), np.abs(d[..., 1]), np.abs(d[..., 2])
    n = ((x**pf + z**pf)**(pd / pf) + y**pd)**(1 / pd)
    return d / n[..., None] * np.array(scale)

def unwrap(d, scale=(1, 1, 1), pf=2, pd=2):
    """One island, unrolled from the front pole by real surface distance. Unit 1 = the silhouette seen from the front."""
    th, ph = np.arccos(np.clip(-d[:, 1], -1, 1)), np.arctan2(d[:, 2], d[:, 0])
    rim = 1 / (np.abs(np.cos(ph))**pf + np.abs(np.sin(ph))**pf)**(1 / pf)
    def arc(t):
        k = t[:, None] * np.linspace(0, 1, 49)
        p = surf(np.stack([np.sin(k) * np.cos(ph)[:, None], -np.cos(k), np.sin(k) * np.sin(ph)[:, None]], -1), scale, pf, pd)
        return np.linalg.norm(np.diff(p, axis=1), axis=-1).sum(1)
    a, half, full = arc(th), arc(np.full_like(th, math.pi / 2)), arc(np.full_like(th, math.pi))
    r = np.where(th <= math.pi / 2, rim * a / half, rim + (a - half) / (full - half) * (2 - rim))
    return np.stack([r * np.cos(ph), r * np.sin(ph)], -1)

def front(x, z):
    q = (abs(x)**BODY["pf"] + abs(z)**BODY["pf"])**(BODY["pd"] / BODY["pf"])
    return -.72 * max(0, 1 - q)**(1 / BODY["pd"])

def on_body(x, z):
    """world position on the front of the body -> texture units (svg y points down)"""
    c = np.array([[x, front(x, z) / .72, z]]); u = unwrap(c / np.linalg.norm(c), **BODY)[0]
    return u[0], -u[1]

# ---------------------------------------------------------------- painted textures (viewBox -2..2, silhouette = radius 1)
rnd = random.Random(7)
INK, BASE = "#141830", "#38436A"

def paint(name, inner, bg, px=2048, view="-2 -2 4 4"):
    grain = ('<filter id="g" x="0" y="0" width="1" height="1"><feTurbulence type="fractalNoise" baseFrequency=".012 .03" numOctaves="3" seed="4"/>'
             '<feColorMatrix values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  1.6 0 0 0 -.74"/></filter>')
    svg = (f'<body style="margin:0;background:{bg}"><svg xmlns="http://www.w3.org/2000/svg" width="{px}" height="{px}" viewBox="{view}" style="display:block">'
           f'{inner}</svg><svg width="{px}" height="{px}" style="position:absolute;inset:0;opacity:.10">{grain}<rect width="100%" height="100%" filter="url(#g)"/></svg>')
    src = f"{TEX}/{name}.html"
    if os.path.exists(f"{TEX}/{name}.png") and os.path.exists(src) and open(src).read() == svg: return
    with tempfile.TemporaryDirectory() as t:
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--user-data-dir={t}/c", f"--window-size={px},{px}",
                        f"--screenshot={TEX}/{name}.png", "data:text/html;base64," + base64.b64encode(svg.encode()).decode()], check=True, capture_output=True, timeout=120)
    open(src, "w").write(svg)

def body_art():
    tones = ["#3F4C78", "#434F7D", "#3C4A78", "#414A7C"]
    s = "".join(f'<linearGradient id="f{i}" x1="0" y1="0" x2="0" y2="1"><stop offset=".25" stop-color="{c}" stop-opacity="0"/><stop offset=".6" stop-color="{c}"/></linearGradient>' for i, c in enumerate(tones))
    for row in range(7, -1, -1):                       # breast feathers, lowest row first so upper rows overlap
        z = -.34 - row * .095
        half = .30 + .05 * row
        n = 4 + row // 2
        for i in range(n + row % 2):
            x = -half + (i + (0 if row % 2 else .5)) * 2 * half / n
            if abs(x) > .74: continue
            X, Y = on_body(x + rnd.uniform(-.008, .008), z); w, h = .068, .10
            fill = f"url(#f{rnd.randrange(4)})"
            s += (f'<path d="M{X-w} {Y-h*.5} C{X-w} {Y+h*.5} {X-w*.4} {Y+h} {X} {Y+h} C{X+w*.4} {Y+h} {X+w} {Y+h*.5} {X+w} {Y-h*.5} Z" fill="{fill}"/>'
                  f'<path d="M{X-w*.92} {Y+h*.12} C{X-w*.75} {Y+h*.75} {X-w*.4} {Y+h} {X} {Y+h} C{X+w*.4} {Y+h} {X+w*.75} {Y+h*.75} {X+w*.92} {Y+h*.12}" fill="none" stroke="#28315A" stroke-width=".016" stroke-linecap="round"/>'
                  f'<path d="M{X} {Y+h*.25} L{X} {Y+h*.66}" stroke="#5C73A8" stroke-width=".011" stroke-linecap="round"/>')
    for x, z, a in ((-.50, .84, -18), (-.30, .88, -8), (.30, .88, 8), (.50, .84, 18), (-.80, .62, -40), (.80, .62, 40)):   # crown strokes
        X, Y = on_body(x, z); s += f'<path d="M-.035 0 Q0 .05 .035 0" transform="translate({X} {Y}) rotate({a})" fill="none" stroke="#5469A0" stroke-width=".014" stroke-linecap="round"/>'
    for sx in (-1, 1):                                  # cheeks
        X, Y = on_body(sx * .60, -.08)
        s += f'<ellipse cx="{X}" cy="{Y}" rx=".105" ry=".072" fill="#C46A8A"/>'
        for k in (-1, 0, 1): s += f'<path d="M{X+k*.045-.012} {Y+.026} L{X+k*.045+.012} {Y-.026}" stroke="#F0A3B4" stroke-width=".013" stroke-linecap="round"/>'
    return s

def feather_art(edge, barb, shaft):
    s = f'<path d="M0 1.05 C-1.0 .9 -1.1 -.4 0 -1.15 C1.1 -.4 1.0 .9 0 1.05" fill="none" stroke="{edge}" stroke-width=".34"/>'
    for i in range(9):
        y = .78 - i * .19; L = .62 * math.sin(math.pi * min(.95, .18 + i * .1)) + .12
        for k in (-1, 1): s += f'<path d="M{k*.05} {y} Q{k*L*.6} {y-.08} {k*L} {y-.30}" fill="none" stroke="{barb[i % len(barb)]}" stroke-width=".045" stroke-linecap="round"/>'
    return s + f'<path d="M0 .95 Q.03 0 0 -.92" fill="none" stroke="{shaft}" stroke-width=".06" stroke-linecap="round"/>'

def eye_art(px, pz, p, gl=(-.36, -.40), brow=.0):
    """whole eye in one texture, highlights included, so nothing sits on top of it that could clip"""
    X, Y = px, -pz
    return (f'<path d="M-1.6 -1.6 H1.6 V-.30 Q0 {-.98+brow} -1.6 -.30 Z" fill="#CBD3EA"/>'
            f'<circle cx="{X}" cy="{Y}" r="{p}" fill="#3A56B4"/><circle cx="{X}" cy="{Y}" r="{p*.97}" fill="none" stroke="{INK}" stroke-width="{p*.16}"/>'
            f'<circle cx="{X}" cy="{Y-p*.08}" r="{p*.74}" fill="{INK}"/><path d="M{X-p*.52} {Y+p*.50} Q{X} {Y+p*.98} {X+p*.52} {Y+p*.50} Q{X} {Y+p*.74} {X-p*.52} {Y+p*.50} Z" fill="#7FA6F2"/>'
            f'<circle cx="{X+p*gl[0]}" cy="{Y+p*gl[1]}" r="{p*.27}" fill="#fff"/><circle cx="{X+p*.40}" cy="{Y+p*.26}" r="{p*.12}" fill="#fff"/>')

def horn_art(nostrils=True):
    s = '<circle r=".34" fill="#7C88AE"/>'
    for r in (.52, .70, .88): s += f'<path d="M{-r*.80} {-r*.55} A{r} {r} 0 0 1 {-r*.22} {-r*.97} M{r*.22} {-r*.97} A{r} {r} 0 0 1 {r*.80} {-r*.55}" fill="none" stroke="#8C99BE" stroke-width=".035" stroke-linecap="round"/>'
    s += '<path d="M0 -1.1 L0 -.20" stroke="#D5DCF0" stroke-width=".07" stroke-linecap="round"/>'
    for k in (-1, 1) if nostrils else (): s += f'<ellipse cx="{k*.42}" cy="-.62" rx=".10" ry=".055" transform="rotate({k*38} {k*.42} -.62)" fill="#3E4870"/>'
    return s

def shell_art():
    s = '<circle r="1.25" fill="none" stroke="#6FA02E" stroke-width=".62"/><path d="M-1.4 0 H1.4" stroke="#33501C" stroke-width=".075"/>'
    for x, y, r in ((-.45, .46, .20), (.22, .50, .22), (-.42, -.46, .20), (.26, -.50, .20), (-.02, .0, 0)):
        if r: s += f'<circle cx="{x}" cy="{y}" r="{r}" fill="#33501C"/><circle cx="{x-.05}" cy="{y-.05}" r="{r*.45}" fill="#4B6F2A"/>'
    return s

def bughead_art():
    s = ""
    for k in (-1, 1): s += f'<circle cx=".12" cy="{k*.44}" r=".38" fill="#FBF8F1"/><circle cx=".00" cy="{k*.40}" r=".19" fill="{INK}"/>'
    return s

def wood_art():
    return "".join(f'<path d="M{x} -2 C{x+.12} -.8 {x-.12} .6 {x+.05} 2" fill="none" stroke="{c}" stroke-width="{w}"/>' for x, c, w in
                   ((-.8, "#8A4A2B", .10), (-.45, "#C98352", .06), (-.15, "#8A4A2B", .07), (.15, "#C98352", .09), (.45, "#8A4A2B", .06), (.75, "#8A4A2B", .11)))

def gold_art():
    return "".join(f'<rect x="{-2+i*.5}" y="-2" width="{.10+.05*(i%3)}" height="4" fill="{"#FFDF8A" if i%2 else "#D99A2B"}" transform="skewX(-14)"/>' for i in range(9))

def straw_art():
    s = "".join(f'<path d="M{x*.35} -1.3 Q{x*.7} -.2 {x*1.25} 1.4" fill="none" stroke="{c}" stroke-width="{w}" stroke-linecap="round"/>' for x, c, w in
                ((-1.0, "#C4913A", .07), (-.75, "#F6DC95", .06), (-.5, "#C4913A", .08), (-.25, "#F6DC95", .05), (0, "#C4913A", .07), (.25, "#F6DC95", .07), (.5, "#C4913A", .06), (.75, "#F6DC95", .05), (1.0, "#C4913A", .08)))
    return s + '<path d="M-1.2 -.30 Q0 -.14 1.2 -.30" fill="none" stroke="#D8573C" stroke-width=".13"/>'

def edge(k, pf):
    """the outline seen from the front, k times as big"""
    pts = [(math.cos(a), math.sin(a)) for a in np.linspace(0, math.tau, 97)[:-1]]
    return "M" + " L".join(f"{x*k/(abs(x)**pf+abs(y)**pf)**(1/pf):.3f} {y*k/(abs(x)**pf+abs(y)**pf)**(1/pf):.3f}" for x, y in pts) + " Z"

def rim_art(pf, metal, shine, n=14):
    s = f'<path d="{edge(1.02, pf)}" fill="none" stroke="{INK}" stroke-width=".46"/><path d="{edge(1.02, pf)}" fill="none" stroke="{metal}" stroke-width=".40"/>'
    for i in range(n):
        a = math.tau * (i + .5) / n; x, y = math.cos(a), math.sin(a); k = .915 / (abs(x)**pf + abs(y)**pf)**(1 / pf)
        s += f'<circle cx="{x*k:.3f}" cy="{y*k:.3f}" r=".040" fill="{INK}"/><circle cx="{x*k-.008:.3f}" cy="{y*k-.010:.3f}" r=".026" fill="{shine}"/>'
    return s

def round_art():
    return "".join(f'<path d="M{x} -2 V2" stroke="#6E371E" stroke-width=".035"/>' for x in (-.62, -.21, .21, .62)) + wood_art() + rim_art(2, "#A9B5D3", "#F4F7FF", 12)

def heater_art(light, dark, line):
    """quartered, with one of the crow's own feathers on it"""
    s = f'<rect x="-2" y="-2" width="4" height="4" fill="{light}"/><path d="M0 -2 H2 V-.10 H0 Z M-2 -.10 H0 V2 H-2 Z" fill="{dark}"/><path d="M0 -2 V2 M-2 -.10 H2" stroke="{line}" stroke-width=".045"/>'
    s += (f'<g transform="translate(.02 -.12) rotate(28) scale(.56)" stroke="{INK}" stroke-linejoin="round" stroke-linecap="round"><path d="M.10 1.42 Q.02 1.1 0 .72" fill="none" stroke-width=".15"/>'
          f'<path d="M0 .82 C-.26 .84 -.42 .70 -.46 .46 L-.24 .40 L-.52 .26 C-.56 -.14 -.40 -.82 .10 -1.24 C.42 -.90 .52 -.52 .48 -.20 L.24 -.10 L.47 .02 C.44 .42 .28 .74 0 .82 Z" fill="#FBF8F1" stroke-width=".13"/>'
          f'<path d="M0 .82 Q-.04 -.10 .08 -.80" fill="none" stroke-width=".085"/></g>')
    return s + rim_art(5, "#F3B93F", "#FFF6D6")

def card_art(bar, back, word="AD"):
    """somebody else's window: a bar with a cross to close it, and an ad nobody asked for"""
    return (f'<rect x="-2" y="-2" width="4" height="4" fill="#FBF8F1"/><rect x="-2" y="-2" width="4" height="1.46" fill="{bar}"/><path d="M-2 -.54 H2" stroke="{INK}" stroke-width=".07"/>'
            + "".join(f'<circle cx="{x}" cy="-.76" r=".075" fill="#FBF8F1"/>' for x in (-.74, -.50)) + f'<path d="M.60 -.86 L.78 -.66 M.78 -.86 L.60 -.66" stroke="{INK}" stroke-width=".085" stroke-linecap="round"/>'
            f'<rect x="-.74" y="-.34" width="1.48" height="1.10" rx=".14" fill="{back}"/><text transform="translate(0 .56) scale(.78 1)" text-anchor="middle" font-family="ui-rounded, system-ui" font-weight="900" font-size=".98" fill="{INK}">{word}</text>')

def steel_art():
    s = "".join(f'<path d="{edge(k, 4)}" fill="none" stroke="#DCE4F4" stroke-width=".03"/>' for k in (.45, .72)) + '<path d="M0 -2 V2" stroke="#8C99BE" stroke-width=".16"/><path d="M-.03 -2 V2" stroke="#E6ECF8" stroke-width=".05"/>'
    return s

EYES = {  # name: (pupil x, z, radius, highlight offset, brow shade)
    "eye_open_L": (.10, .03, .66), "eye_open_R": (-.10, .03, .66), "eye_wow_L": (.32, -.36, .44), "eye_wow_R": (-.32, -.36, .44),
    "eye_scan_L": (.18, -.20, .56, (-.38, -.02)), "eye_scan_R": (-.06, .0, .60),
    "eye_ads_L": (.36, .06, .50), "eye_ads_R": (.10, -.10, .50), "eye_brave_L": (.16, -.10, .60), "eye_brave_R": (-.16, -.10, .60)}

PAINT = []
def add(*a): PAINT.append(a)
add("body", body_art(), BASE, 4096)
add("feather", feather_art("#36426C", ["#5570A6", "#5E64AE", "#4F7DA8"], "#8397C8"), "#45527F")
add("feather_dark", feather_art("#2C365C", ["#455C90", "#4E5298", "#416A92"], "#6E81B4"), "#38446C")
add("horn", horn_art(), "#A9B5D3"); add("toe", horn_art(nostrils=False), "#A9B5D3"); add("lid", '<path d="M-1.6 -.62 Q0 -1.05 1.6 -.62" fill="none" stroke="#5C73A8" stroke-width=".06"/>', "#45527F")
add("lid_shut", f'<path d="M-.68 .10 Q0 .86 .68 .10" fill="none" stroke="{INK}" stroke-width=".13" stroke-linecap="round"/><path d="M-1.0 -.45 Q0 -.95 1.0 -.45" fill="none" stroke="#5C73A8" stroke-width=".06" stroke-linecap="round"/>', "#45527F")
add("shell", shell_art(), "#A6D544"); add("bughead", bughead_art(), "#33501C"); add("bugleg", "", "#33501C", 64)
add("wood", wood_art(), "#A9643C"); add("gold", gold_art(), "#F3B93F")
add("straw", straw_art(), "#E6BE62", 1024); add("dust", "", "#EFE9DA", 64)
add("shield_round", round_art(), "#A9643C"); add("shield", heater_art("#8CCBFF", "#2F62C8", INK), "#8CCBFF"); add("shield_strong", heater_art("#FF8B6B", "#B8323C", INK), "#FF8B6B"); add("steel", steel_art(), "#B4C0DA"); add("plume", feather_art("#A32A36", ["#FF8B6B", "#FFB39B", "#F47250"], "#FFD9CC"), "#D24A44")
add("card_a", card_art("#FF8B6B", "#FFD766"), "#D8CFBF", 1024); add("card_b", card_art("#A6D544", "#F0A3B4"), "#D8CFBF", 1024); add("card_c", card_art("#8CCBFF", "#A6D544", "%"), "#D8CFBF", 1024)
for n, a in EYES.items(): add(n, eye_art(*a), "#FBF8F1", 1024)
with ThreadPoolExecutor(5) as ex: list(ex.map(lambda a: paint(*a), PAINT))

# ---------------------------------------------------------------- cel materials: same light steps everywhere, highlight differs by substance
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene; sc.name = "Crow"
def lin(h):
    c = [int(h[i:i+2], 16) / 255 for i in (1, 3, 5)]
    return tuple(x / 12.92 if x <= .04045 else ((x + .055) / 1.055)**2.4 for x in c) + (1,)
KEY = Vector((-3, -5.2, 5)).normalized(); RIM = Vector((.80, .10, .62)).normalized()

def cel(name, tex, spec=None, thr=.985, rim=.0):
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear(); N, L = nt.nodes.new, nt.links.new
    def node(t, **k):
        n = N(t)
        for a, v in k.items(): setattr(n, a, v)
        return n
    def math_(op, a, b):
        n = node("ShaderNodeMath", operation=op)
        for i, v in enumerate((a, b)):
            if isinstance(v, (int, float)): n.inputs[i].default_value = v
            else: L(v, n.inputs[i])
        return n.outputs[0]
    def vec(op, a, b=None):
        n = node("ShaderNodeVectorMath", operation=op)
        for i, v in enumerate((a, b)):
            if v is None: continue
            if isinstance(v, Vector): n.inputs[i].default_value = v
            else: L(v, n.inputs[i])
        return n.outputs["Value" if op == "DOT_PRODUCT" else "Vector"]
    def mix(blend, fac, a, b):
        n = node("ShaderNodeMix", data_type="RGBA", blend_type=blend); s = [i for i in n.inputs if i.enabled]
        for sk, v in zip((s[0], s[1], s[2]), (fac, a, b)):
            if isinstance(v, (int, float)): sk.default_value = v
            elif isinstance(v, tuple): sk.default_value = v
            else: L(v, sk)
        return next(o for o in n.outputs if o.enabled)
    img = node("ShaderNodeTexImage"); img.image = bpy.data.images.load(f"{TEX}/{tex}.png", check_existing=True)
    dif = node("ShaderNodeBsdfDiffuse"); dif.inputs[0].default_value = (1, 1, 1, 1); s2r = node("ShaderNodeShaderToRGB"); L(dif.outputs[0], s2r.inputs[0])
    ramp = node("ShaderNodeValToRGB"); ramp.color_ramp.interpolation = "CONSTANT"; L(s2r.outputs[0], ramp.inputs[0]); e = ramp.color_ramp.elements
    e[0].position, e[0].color = 0, (.40, .42, .68, 1); e[1].position, e[1].color = .46, (1, 1, 1, 1); h = e.new(.24); h.color = (.66, .68, .88, 1)
    col = mix("MULTIPLY", 1.0, img.outputs[0], ramp.outputs[0])
    geo = node("ShaderNodeNewGeometry"); nrm, inc = geo.outputs["Normal"], geo.outputs["Incoming"]
    lit = math_("GREATER_THAN", s2r.outputs[0], .46)
    if spec:
        hv = vec("NORMALIZE", vec("ADD", inc, KEY)); col = mix("MIX", math_("MULTIPLY", math_("MULTIPLY", math_("GREATER_THAN", vec("DOT_PRODUCT", nrm, hv), thr), lit), spec[1]), col, lin(spec[0]))
    if rim:
        f = math_("LESS_THAN", vec("DOT_PRODUCT", nrm, inc), .42); g = math_("GREATER_THAN", vec("DOT_PRODUCT", nrm, RIM), .62)
        col = mix("MIX", math_("MULTIPLY", math_("MULTIPLY", f, g), rim), col, lin("#8FB6F0"))
    em = node("ShaderNodeEmission"); L(col, em.inputs[0]); o = node("ShaderNodeOutputMaterial"); L(em.outputs[0], o.inputs[0]); return m

def flat(name, hexc, cull=False):
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear(); em = nt.nodes.new("ShaderNodeEmission"); em.inputs[0].default_value = lin(hexc)
    nt.links.new(em.outputs[0], nt.nodes.new("ShaderNodeOutputMaterial").inputs[0])
    if cull: m.use_backface_culling = m.use_backface_culling_shadow = True
    return m
OUTLINE = flat("Ink outline", INK, cull=True)
M = {"body": cel("Plumage body", "body", rim=.8), "feather": cel("Plumage", "feather", ("#7C97D0", .6), .975, rim=.8), "feather_dark": cel("Plumage dark", "feather_dark", ("#6E88C2", .5), .975, rim=.6),
     "horn": cel("Horn", "horn", ("#F4F7FF", .85), .986), "toe": cel("Horn toe", "toe", ("#F4F7FF", .85), .986), "lid": cel("Eyelid", "lid", ("#7C97D0", .5), .98), "lid_shut": cel("Eyelid shut", "lid_shut", ("#7C97D0", .5), .98),
     "shell": cel("Beetle shell", "shell", ("#F6FFD8", .95), .975), "bughead": cel("Beetle head", "bughead"), "bugleg": cel("Beetle leg", "bugleg"),
     "straw": cel("Straw", "straw"), "dust": cel("Dust", "dust"),
     "wood": cel("Walnut", "wood", ("#F0B58A", .7), .985), "gold": cel("Brass", "gold", ("#FFF6D6", .95), .965)}
M |= {"shield_round": cel("Shield round", "shield_round", ("#F0B58A", .5), .985), "shield": cel("Shield", "shield", ("#E9F6FF", .85), .985), "shield_strong": cel("Shield strong", "shield_strong", ("#FFE3D8", .85), .985), "steel": cel("Steel", "steel", ("#FFFFFF", .9), .975), "plume": cel("Plume", "plume", ("#FFC9B8", .6), .975)}
for n in ("card_a", "card_b", "card_c"): M[n] = cel(n, n)
for n in EYES: M[n] = cel(n, n)

# ---------------------------------------------------------------- modelling
def link(o, part, parent, line):
    sc.collection.objects.link(o); o.parent = parent; o["part"] = part; o.data.materials.append(OUTLINE) if line else None
    if line:
        s = o.modifiers.new("Ink", "SOLIDIFY"); s.thickness, s.offset, s.use_flip_normals, s.material_offset, s.use_rim = line, 1, True, 1, False
    return o
def blob(name, part, scale, loc, m, rot=(0, 0, 0), pf=2, pd=2, warp=None, cuts=26, parent=None, line=.014, cut=None):
    bm = bmesh.new(); bmesh.ops.create_cube(bm, size=2); bmesh.ops.subdivide_edges(bm, edges=bm.edges[:], cuts=cuts, use_grid_fill=True)
    d = np.array([v.co.normalized()[:] for v in bm.verts]); c = surf(d, (1, 1, 1), pf, pd); uv = .5 + .25 * unwrap(d, scale, pf, pd); lay = bm.loops.layers.uv.new("UVMap")
    for v, p in zip(bm.verts, c):
        p = Vector(p); p = warp(p) if warp else p; v.co = (p.x * scale[0], p.y * scale[1], p.z * scale[2])
    bm.verts.index_update()
    for f in bm.faces:
        f.smooth = True
        for l in f.loops: l[lay].uv = uv[l.vert.index]
    if cut is not None:
        e = bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, cut * scale[2]), plane_no=(0, 0, -1), clear_outer=True)["geom_cut"]
        bmesh.ops.edgeloop_fill(bm, edges=[x for x in e if isinstance(x, bmesh.types.BMEdge)])
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free(); me.materials.append(M[m])
    if cut is not None: me.set_sharp_from_angle(angle=R(40))
    o = bpy.data.objects.new(name, me); o.location, o.rotation_euler = loc, Euler(rot); return link(o, part, parent, line)
def tube(name, part, pts, m, th, parent, line=.010):
    cu = bpy.data.curves.new(name, "CURVE"); cu.dimensions = "3D"; cu.bevel_depth, cu.bevel_resolution, cu.use_fill_caps = th, 5, True
    sp = cu.splines.new("BEZIER"); sp.bezier_points.add(len(pts) - 1)
    for q, p in zip(sp.bezier_points, pts): q.co = p; q.handle_left_type = q.handle_right_type = "AUTO"
    t = bpy.data.objects.new("tmp", cu); sc.collection.objects.link(t); me = bpy.data.meshes.new_from_object(t.evaluated_get(bpy.context.evaluated_depsgraph_get())); bpy.data.objects.remove(t)
    me.materials.clear(); me.materials.append(M[m]); me.name = name; me.polygons.foreach_set("use_smooth", [True] * len(me.polygons)); return link(bpy.data.objects.new(name, me), part, parent, line)
def group(n):
    e = bpy.data.objects.new(n, None); sc.collection.objects.link(e); return e
G = {n: group(n) for n in "body tuft beak wingL wingR feet eyes_open eyes_wow eyes_scan eyes_shut eyes_ads eyes_brave bug glass grip broom sweepgrip dust cards bounced round heater strong shieldarm strongarm helmet".split()}

def tear(c): k = 1 - .42 * ((c.z + 1) / 2)**2.4; return Vector((c.x * k, c.y * k, c.z))
def beak_top(c): t = max(0, -c.y); k = 1 - .80 * t**1.7; return Vector((c.x * k, c.y, c.z * (1 - .55 * t * t) - 1.45 * t**2.2))
def beak_low(c): t = max(0, -c.y); k = 1 - .70 * t**1.6; return Vector((c.x * k, c.y, c.z * k - 1.2 * t * t))

blob("Body", "body", BODY["scale"], (0, 0, 0), "body", pf=BODY["pf"], pd=BODY["pd"], cuts=56, parent=G["body"], line=.018)
for i, (x, a, s) in enumerate([(-.15, -34, .17), (.15, 28, .18), (0, -3, .25)]):
    blob(f"Tuft{i}", "tuft", (.105, .10, s), (x, -.05 - .05 * (i == 2), .98 + s * .45), "feather_dark" if i < 2 else "feather", rot=(R(10), R(a), 0), warp=tear, parent=G["tuft"])
blob("BeakTop", "beak", (.28, .60, .20), (0, front(0, .02) + .08, .02), "horn", pf=2.3, warp=beak_top, cuts=34, parent=G["beak"])
blob("BeakLow", "beak", (.19, .36, .11), (0, front(0, -.17) + .07, -.17), "horn", warp=beak_low, parent=G["beak"])
for s, n in ((-1, "wingL"), (1, "wingR")):
    for i, (x, z, L, a, w) in enumerate([(.62, -.60, .25, 52, .13), (.72, -.50, .33, 36, .15), (.84, -.30, .44, 16, .18)]):
        blob(f"{n}{i}", n, (w, .12, L), (s * x, front(x, z) + .02 - .035 * i, z), "feather_dark" if i == 1 else "feather", rot=(R(4), R(180 + s * a), R(s * 32)), warp=tear, parent=G[n])
for s in (-1, 1):
    for i, a in enumerate((-30, 30, 0)):
        blob(f"Toe{s}{i}", f"foot{s}", (.085, .17, .075), (s * .36 + math.sin(R(a)) * .13, -.50 - math.cos(R(a)) * .07, -.94), "toe", rot=(0, 0, R(a)), parent=G["feet"], line=.012)

def eye(tag, s, x, z, r, lid=None, shut=False, frown=0):
    y = front(x, z); rot = (R(-7), 0, R(s * 10)); side = "L" if s < 0 else "R"; g = G["eyes_" + tag]
    if shut: return blob(f"Shut{s}", f"eye{s}", (r, .13, r), (x, y + .02, z), "lid_shut", rot=rot, parent=g, line=.012)
    blob(f"Eye_{tag}{s}", f"eye{s}", (r, .10, r * 1.05), (x, y + .01, z), f"eye_{tag}_{side}", rot=rot, parent=g, line=.013)
    if lid is not None: blob(f"Lid_{tag}{s}", f"lid{s}", (r * 1.08, .17, r * 1.13), (x, y + .01, z), "lid", rot=(rot[0], R(s * frown), rot[2]), cut=lid, cuts=40, parent=g, line=.012)
for s in (-1, 1):
    eye("open", s, s * .42, .42, .285); eye("wow", s, s * .43, .44, .30); eye("shut", s, s * .42, .40, .28, shut=True)
eye("scan", -1, -.42, .40, .26, lid=.26); eye("scan", 1, .46, .45, .30)
for s in (-1, 1): eye("ads", s, s * .42, .42, .285); eye("brave", s, s * .40, .36, .265, lid=.34, frown=-15)

# the catch: hangs head-down from the beak tip
G["bug"].location, G["bug"].rotation_euler, G["bug"].scale = (0, -1.13, -.405), Euler((0, R(82), 0)), (.92,) * 3
blob("BugShell", "bugshell", (.21, .13, .175), (0, 0, 0), "shell", parent=G["bug"], line=.012); blob("BugHead", "bughead", (.115, .10, .115), (.215, -.01, 0), "bughead", parent=G["bug"], line=.012)
for i, x in enumerate((-.11, .01, .12)):
    for s in (-1, 1): tube(f"Leg{i}{s}", f"leg{i}{s}", [(x, 0, s * .13), (x + .02, -.02, s * .22), (x - .035, -.03, s * .28)], "bugleg", .016, G["bug"], .008)

# the magnifier: held a full step in front of the beak
cx, cz, cy, r = .417, .452, -1.46, .36; ux, uz = .407, -.914
bpy.ops.mesh.primitive_torus_add(major_radius=r, minor_radius=.046, major_segments=128, minor_segments=24, location=(cx, cy, cz), rotation=(R(90), 0, 0)); o = bpy.context.object; o.name = "Ring"
sc.collection.objects.unlink(o); o.data.materials.append(M["gold"]); o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons)); link(o, "ring", G["glass"], .012)
blob("Handle", "handle", (.072, .072, .27), (cx + (r + .28) * ux, cy, cz + (r + .28) * uz), "wood", pf=2.6, pd=2.2, rot=(0, R(-24), 0), parent=G["glass"], line=.012)
hx, hz = cx + (r + .41) * ux, cz + (r + .41) * uz
blob("Arm", "arm", (.16, .50, .18), (hx + .235, -.99, hz - .01), "feather", rot=(0, 0, R(-6)), parent=G["grip"])
for i, (dz, a) in enumerate(((.115, 80), (0, 90), (-.115, 100))): blob(f"Grip{i}", "finger", (.075, .085, .19), (hx - .01, cy - .03, hz + dz), "feather_dark" if i == 1 else "feather", rot=(0, R(-a), 0), warp=tear, parent=G["grip"], line=.011)

# the broom: hangs from the hand, so the whole thing can swing around it
bx, by, bz = .66, -1.17, -.08
G["broom"].location, G["broom"].rotation_euler = (bx, by, bz), Euler((0, R(12), 0))
def flare(c): k = 1 - .48 * ((c.z + 1) / 2)**1.3; return Vector((c.x * k, c.y * k, c.z))
blob("Broomstick", "stick", (.046, .046, .54), (0, 0, -.02), "wood", pf=9, pd=2.2, parent=G["broom"], line=.012)
blob("Bristles", "bristles", (.27, .13, .20), (0, 0, -.73), "straw", pf=3.6, pd=2.4, warp=flare, parent=G["broom"], line=.012)
blob("Band", "band", (.115, .085, .05), (0, 0, -.545), "gold", pf=3, parent=G["broom"], line=.011)
blob("SweepArm", "arm", (.16, .42, .18), (bx + .27, -.80, bz - .01), "feather", rot=(0, 0, R(-6)), parent=G["sweepgrip"])
for i, (dz, a) in enumerate(((.115, 80), (0, 90), (-.115, 100))): blob(f"SweepGrip{i}", "finger", (.075, .085, .19), (bx - .01, by - .03, bz + dz), "feather_dark" if i == 1 else "feather", rot=(0, R(-a), 0), warp=tear, parent=G["sweepgrip"], line=.011)
for i, (px, pz, k) in enumerate(((.10, -.93, 1), (-.16, -.95, .72))):       # little clouds, each a clump of balls
    for j, (x, y, z, r) in enumerate(((-.085, 0, 0, .062), (0, -.02, .035, .085), (.085, 0, .005, .066), (.01, -.05, -.02, .07))):
        blob(f"Dust{i}{j}", "dust", (r * k, r * k * .8, r * k), (px + x * k, -1.42 + y, pz + z * k), "dust", parent=G["dust"], line=.010, cuts=14)

# the ad blocker: pop-up windows, and better armour the stricter it gets
def card(name, tex, at, turn, size=1, g="cards"): blob(name, name.lower(), (.33 * size, .035, .26 * size), at, tex, pf=9, pd=5, rot=[R(a) for a in turn], parent=G[g], line=.013)
card("CardEye", "card_a", (.47, -.98, .44), (-6, -9, 8)); card("CardBelly", "card_b", (-.44, -.96, -.50), (4, 11, -6), .92); card("CardHead", "card_c", (-.74, -.80, .98), (0, -16, -10), .80); card("CardBounced", "card_a", (.90, -1.20, 1.00), (10, 24, -14), .70, "bounced")
def bend(c): return Vector((c.x, c.y + 1.1 * c.x**2, c.z))
def heater(c): c = Vector((c.x * (1 - .80 * max(0, -c.z)**2.6), c.y, c.z)); return bend(c)
def shield(name, g, tex, scale, at, lean, **k): blob(name, "shield", scale, at, tex, rot=(R(-3), R(lean), R(7)), parent=G[g], line=.015, cuts=40, **k)
shield("ShieldRound", "round", "shield_round", (.33, .10, .33), (.62, -1.06, -.44), 0); blob("Boss", "shield", (.095, .075, .095), (.608, -1.155, -.445), "steel", parent=G["round"], line=.012)
shield("ShieldHeater", "heater", "shield", (.41, .075, .49), (.66, -1.10, -.42), 5, pf=5, pd=2.6, warp=heater)
shield("ShieldStrong", "strong", "shield_strong", (.46, .080, .54), (.68, -1.14, -.43), 5, pf=5, pd=2.6, warp=heater)
for g, x in (("shieldarm", .95), ("strongarm", 1.03)): blob("Arm_" + g, "arm", (.17, .40, .20), (x, -.50, -.38), "feather", rot=(0, 0, R(-6)), parent=G[g])
CUT, K = .70, 1.045                                  # a helmet the shape of its head
def dome(c): return Vector((c.x, c.y, c.z + .10 * max(0, 1 - c.x**2) * max(0, c.z)))
blob("Helmet", "helm", (K, .72 * K, K), (0, 0, 0), "steel", pf=BODY["pf"], pd=BODY["pd"], warp=dome, cut=CUT, cuts=56, parent=G["helmet"], line=.018)
wide = (1 - CUT**BODY["pf"])**(1 / BODY["pf"]) * .999; ring = [(wide * math.sin(a), front(wide * math.sin(a), CUT) * (1 if math.cos(a) > 0 else -1)) for a in np.linspace(-math.pi, math.pi, 49)]
tube("HelmetBand", "helm", [(x * 1.015, y * 1.02, CUT * K) for x, y in ring + ring[1:3]], "gold", .052, G["helmet"], .012)
blob("HelmetNose", "helm", (.075, .055, .25), (0, front(0, .55) * K - .02, .56), "gold", pf=3, rot=(R(-8), 0, 0), parent=G["helmet"], line=.012)
for s in (-1, 1): blob(f"HelmetCheek{s}", "helm", (.12, .06, .30), (s * .84, front(.84, .42) - .03, .44), "steel", pf=3.4, rot=(R(-6), 0, R(s * 42)), parent=G["helmet"], line=.012)
for i, (x, a, s) in enumerate([(-.11, -38, .13), (.11, 32, .14), (0, -3, .18)]):
    blob(f"Plume{i}", "helm", (.09, .085, s), (x, -.05 - .05 * (i == 2), 1.13 + s * .45), "plume", rot=(R(10), R(a), 0), warp=tear, parent=G["helmet"])

core = ["body", "beak"]; stand = core + ["tuft", "feet", "wingL"]
POSES = {"watch": stand + ["wingR", "eyes_open"], "scan": stand + ["eyes_scan", "glass", "grip"], "caught": stand + ["wingR", "eyes_wow", "bug"], "asleep": stand + ["wingR", "eyes_shut"], "sweep": stand + ["eyes_open", "broom", "sweepgrip", "dust"],
         "mode_none": stand + ["wingR", "eyes_ads", "cards"], "mode_basic": stand + ["eyes_open", "round", "shieldarm"], "mode_optimal": stand + ["eyes_open", "heater", "shieldarm", "bounced"], "mode_complete": core + ["feet", "wingL", "eyes_brave", "strong", "strongarm", "helmet"],
         "icon_watch": core + ["wingL", "wingR", "eyes_open"], "icon_scan": core + ["wingL", "eyes_scan", "glass", "grip"], "icon_caught": core + ["wingL", "wingR", "eyes_wow", "bug"]}

# ---------------------------------------------------------------- clipping audit: every touching pair must be on this list
GROWS_FROM_BODY = {"tuft", "beak", "wingL", "wingR", "foot-1", "foot1", "eye-1", "eye1", "lid-1", "lid1", "arm", "helm"}
MEANT = {("lid-1", "eye-1"): "lid wraps eye", ("lid1", "eye1"): "lid wraps eye", ("ring", "handle"): "handle joins ring", ("finger", "handle"): "gripping",
         ("finger", "arm"): "same wing", ("bugshell", "bughead"): "same bug", ("beak", "bugshell"): "held in beak",
         ("stick", "finger"): "gripping", ("stick", "bristles"): "same broom", ("stick", "band"): "same broom", ("band", "bristles"): "same broom", ("dust", "bristles"): "dust off the broom",
         ("shield", "arm"): "strapped on"}
def why(a, b):
    if a == b: return "one piece"
    if "body" in (a, b) and (a if b == "body" else b) in GROWS_FROM_BODY: return "grows from body"
    if "bugshell" in (a, b) and (a + b).count("leg"): return "same bug"
    return MEANT.get((a, b)) or MEANT.get((b, a))
def audit():
    bpy.context.view_layer.update(); trees, bad, seen = {}, set(), {}
    for o in sc.objects:
        if o.type == "MESH": trees[o] = BVHTree.FromPolygons([o.matrix_world @ v.co for v in o.data.vertices], [p.vertices for p in o.data.polygons])
    for pose, on in POSES.items():
        vis = [o for o in trees if o.parent.name in on]
        for i, a in enumerate(vis):
            for b in vis[i + 1:]:
                n = len(trees[a].overlap(trees[b]))
                if not n: continue
                w = why(a["part"], b["part"])
                if w: seen[w] = seen.get(w, 0) + 1
                else: bad.add((pose, a.name, b.name, n))
    print("AUDIT ok:", seen); [print("AUDIT CLIP:", *x) for x in sorted(bad)]; return bad
bad = audit()

# ---------------------------------------------------------------- light, cameras, render
sun = bpy.data.lights.new("Key", "SUN"); sun.energy, sun.angle = math.pi, 0; so = bpy.data.objects.new("Key", sun); so.rotation_euler = (-KEY).to_track_quat("-Z", "Y").to_euler(); sc.collection.objects.link(so)
sun.shadow_maximum_resolution = .0005; sun.use_shadow_jitter = True; sun.shadow_filter_radius = .6
def camera(n, lens, loc, look):
    c = bpy.data.cameras.new(n); c.lens = lens; o = bpy.data.objects.new(n, c); o.location = loc; o.rotation_euler = (Vector(look) - Vector(loc)).to_track_quat("-Z", "Y").to_euler(); sc.collection.objects.link(o); return o
full, icon, side = camera("Full", 110, (0, -8.6, .55), (0, 0, .06)), camera("Icon", 164, (0, -8.6, 0), (0, 0, 0)), camera("Side", 100, (5.2, -7, 1.6), (0, -.3, .02))
w = bpy.data.worlds.new("Black"); sc.world = w; w.color = (0, 0, 0)
try: sc.render.engine = "BLENDER_EEVEE"
except TypeError: sc.render.engine = "BLENDER_EEVEE_NEXT"
sc.eevee.taa_render_samples = 16 if DRAFT else 96
sc.render.film_transparent = True; sc.view_settings.view_transform = "Standard"; sc.render.image_settings.file_format = "PNG"
def shoot(pose, cam, px, name):
    for o in sc.objects:
        if o.type == "MESH": o.hide_render = o.parent.name not in POSES[pose]
    sc.camera = cam; sc.render.resolution_x = sc.render.resolution_y = px; sc.render.filepath = f"{OUT}/{name}.png"; bpy.ops.render.render(write_still=True)
px = 560 if DRAFT else 1024
WANT = [p for p in POSES if p in sys.argv] or list(POSES)
for p in WANT: shoot(p, icon if p.startswith("icon") else full, px, p)
for p in {"scan", "caught"} & set(WANT): shoot(p, side, 560, "check_side_" + p)
bpy.ops.wm.save_as_mainfile(filepath=HERE + "/crow.blend", relative_remap=True)
print("DONE", "clips:", len(bad)); sys.exit(1 if bad else 0)
