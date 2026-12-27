"""Renders the looping animations the app plays, one per mood, from crow.blend. Checks every frame for clipping first.
Run:  /Applications/Blender.app/Contents/MacOS/Blender -b design/mascot/crow.blend -P design/mascot/animate.py -- <mood> <frames folder> [every nth frame]
"""
import bpy, math, os, sys
from mathutils import Euler, Matrix, Vector
from mathutils.bvhtree import BVHTree

args = sys.argv[sys.argv.index("--") + 1:]; mood, out = args[0], args[1]; step = int(args[2]) if len(args) > 2 else 1
sc, FPS, PX = bpy.context.scene, 24, 1024
os.makedirs(out, exist_ok=True)
STAND = ["body", "beak", "tuft", "feet", "wingL"]
SHOWN = {"watch": ["wingR", "eyes_open"], "scan": ["eyes_scan", "glass", "grip"], "caught": ["wingR", "eyes_wow", "bug"], "asleep": ["wingR", "eyes_shut"], "sweep": ["eyes_open", "broom", "sweepgrip", "dust"],
         "mode_none": ["wingR", "eyes_ads", "cards"], "mode_optimal": ["eyes_open", "heater", "shieldarm", "bounced"]}[mood]
LENGTH = {"watch": 120, "scan": 120, "caught": 72, "asleep": 96, "sweep": 96, "mode_none": 96, "mode_optimal": 96}[mood]
R, TAU = math.radians, math.tau
G = {o.name: o for o in sc.objects if o.type == "EMPTY"}
REST = {o: o.matrix_basis.copy() for o in sc.objects}
def ob(n): return bpy.data.objects[n]

# ---------------------------------------------------------------- timing helpers: t runs 0..1 and every curve ends where it starts
def wave(t, times=1, late=0): return math.sin(TAU * (t * times - late))
def bump(t, at, width):
    """0, up to 1 and back to 0 around `at`"""
    d = abs((t - at + .5) % 1 - .5) / (width / 2)
    return 0 if d >= 1 else (1 + math.cos(math.pi * d)) / 2
def hold(t, a, b, ease=.03):
    """eases to 1 at `a`, stays, eases back at `b`"""
    s = lambda x: max(0, min(1, x)) ** 2 * (3 - 2 * max(0, min(1, x)))
    return s((t - a) / ease) * (1 - s((t - b) / ease))

def around(o, pivot, rot=(0, 0, 0), move=(0, 0, 0), scale=(1, 1, 1)):
    p = Matrix.Translation(pivot)
    o.matrix_basis = Matrix.Translation(move) @ p @ Euler(rot).to_matrix().to_4x4() @ Matrix.Diagonal((*scale, 1)) @ p.inverted() @ REST[o]

FLOOR = (0, 0, -1.0)
UPPER = [g for g in G if g != "feet"]
def breathe(amount, lean=0, hop=0, extra=None):
    """squash and stretch from the ground up, for everything but the feet"""
    s = (1 - amount * .5, 1 - amount * .5, 1 + amount)
    for g in UPPER: around(G[g], FLOOR, (0, R(lean), 0), (0, 0, hop), s)
    around(G["feet"], FLOOR, move=(0, 0, hop))
def turn_group(g, pivot, rot):
    """on top of what breathe() did"""
    p = Matrix.Translation(pivot); G[g].matrix_basis = G[g].matrix_basis @ p @ Euler(rot).to_matrix().to_4x4() @ p.inverted()
def tufts(sway):
    for i, k in enumerate((1.2, 1.0, .7)): o = ob(f"Tuft{i}"); around(o, REST[o].translation - Vector((0, 0, .12)), (0, R(sway * k), 0))
SHOULDER = {"wingL": (-.62, -.30, .10), "wingR": (.62, -.30, .10)}
def wings(lift):
    for g, k in (("wingL", 1), ("wingR", -1)): turn_group(g, SHOULDER[g], (0, R(lift * k), 0))

# ---------------------------------------------------------------- blinking: a lid that closes over the painted eye
LIDS = []
def lids_for(tag):
    """the shut eye is already modelled, so a blink swaps to it while the eye is squeezed flat"""
    for s in (-1, 1): LIDS.append((ob(f"Eye_{tag}{s}"), ob(f"Shut{s}")))
def blink(amount):
    for eye, shut in LIDS:
        c = REST[eye].translation; closed = amount > .72
        squeeze = max(.16, 1 - amount * .84)
        around(eye, c, scale=(1 + amount * .05, 1, squeeze)); eye["off"] = closed; shut["on"] = closed
        shut.matrix_basis = Matrix.Translation(c - REST[shut].translation) @ REST[shut]

def look(tag, x, z):
    """slides the painted pupil by moving the eye texture"""
    for s, side in ((-1, "L"), (1, "R")):
        n = next(n for n in bpy.data.materials[f"eye_{tag}_{side}"].node_tree.nodes if n.type == "TEX_IMAGE")
        tree = bpy.data.materials[f"eye_{tag}_{side}"].node_tree
        m = next((n for n in tree.nodes if n.type == "MAPPING"), None)
        if not m:
            m, c = tree.nodes.new("ShaderNodeMapping"), tree.nodes.new("ShaderNodeTexCoord"); tree.links.new(c.outputs["UV"], m.inputs["Vector"]); tree.links.new(m.outputs["Vector"], n.inputs["Vector"])
        m.inputs["Location"].default_value = (-x, -z, 0)

if mood in ("watch", "sweep", "mode_optimal"): lids_for("open")
if mood == "mode_none": lids_for("ads")

def pose(t):
    if mood == "watch":      # breathes, blinks, glances both ways, ruffles its wings
        breathe(.012 * wave(t, 2), lean=1.6 * (hold(t, .16, .34, .05) - hold(t, .46, .64, .05)))
        glance = hold(t, .16, .34) - hold(t, .46, .64)
        look("open", .035 * glance, 0); blink(max(bump(t, .145, .07), bump(t, .40, .07), bump(t, .95, .07)))
        ruffle = hold(t, .74, .86, .03); wings(7 * ruffle * (.6 + .4 * wave(t, 20))); tufts(3 * wave(t, 2, .1) + 6 * ruffle * wave(t, 12))
    elif mood == "scan":     # sweeps the glass from side to side and leans after it
        side, up = wave(t), wave(t, 2)
        breathe(.010 * up, lean=1.5 * side)
        for g in ("glass", "grip"): G[g].matrix_basis = Matrix.Translation((.045 * side, 0, .022 * up)) @ G[g].matrix_basis
        look("scan", .026 * side, .012 * up); tufts(3.5 * wave(t, 1, .12))
    elif mood == "caught":   # bounces with pride while the beetle kicks
        beat = (1 - math.cos(TAU * 3 * t)) / 2
        breathe(.030 * beat - .012, hop=.035 * beat, lean=1.2 * wave(t))
        wings(9 * beat); tufts(6 * wave(t, 3, .15))
        turn_group("bug", (0, -1.10, -.24), (0, R(7 * wave(t, 3, .1)), 0))
        for i in range(3):
            for s in (-1, 1): o = ob(f"Leg{i}{s}"); around(o, Vector(((-.11, .01, .12)[i], 0, s * .13)), (0, R(13 * wave(t, 6, i * .08 + (s > 0) * .5)), 0))
    elif mood == "sweep":    # two strokes a loop, putting its weight into each one, dust flying after
        s = wave(t, 2); breathe(.012 * wave(t, 4), lean=-2.2 * s)
        turn_group("broom", (0, 0, 0), (0, R(13 * s), 0)); look("open", .030 - .020 * s, -.035); blink(bump(t, .62, .08))
        tufts(-4 * wave(t, 2, .08)); G["dust"].matrix_basis = REST[G["dust"]]
        for i, middle in enumerate(((.10, -1.42, -.93), (-.16, -1.42, -.95))):
            u = (t * 2 - .18 - i * .10) % 1; size = max(.001, math.sin(math.pi * u / .7) ** .6) if 0 < u < .7 else .001
            for j in range(4): around(ob(f"Dust{i}{j}"), middle, move=(-.26 * u, 0, .15 * u), scale=(size,) * 3)
    elif mood == "mode_none":    # peeks around the ads stuck to it, which flap and won't come off
        shake = hold(t, .52, .66, .03) * wave(t, 12)
        breathe(.012 * wave(t, 2), lean=1.0 * wave(t) + 2.4 * shake); tufts(3 * wave(t, 2, .1) + 7 * shake); wings(3 * shake)
        down = hold(t, .20, .40, .04); look("ads", .012 - .035 * down, -.050 * down); blink(max(bump(t, .19, .07), bump(t, .59, .14), bump(t, .88, .07)))
        for i, (n, k) in enumerate((("CardEye", 1), ("CardBelly", -1), ("CardHead", 1))):
            o = ob(n); around(o, REST[o].translation, (0, R(k * (2.6 * wave(t, 2, i * .21) + 5 * shake)), 0), (0, 0, .018 * wave(t, 2, .1 + i * .3)))
    elif mood == "mode_optimal": # an ad flies in, meets the shield and tumbles off
        hit = bump(t, .575, .13); fly = max(0, min(1, (t - .30) / .25)); off = ((t - .55) % 1) / .60
        breathe(.011 * wave(t, 2) - .020 * hit, lean=-1.8 * hit); tufts(3 * wave(t, 2, .1) - 7 * hit)
        for g in ("heater", "shieldarm"): turn_group(g, (.95, -.6, -.40), (R(-3 * hit), R(2.5 * hit + 1.2 * wave(t, 2, .15)), 0))
        look("open", .030 * hold(t, .28, .98, .05), .030 * hold(t, .30, .42, .05) - .030 * hold(t, .47, .62, .04) + .030 * hold(t, .74, .98, .05)); blink(max(bump(t, .57, .08), bump(t, .14, .07)))
        card = ob("CardBounced"); home = REST[card].translation
        if .30 <= t < .55: at, size, spin = Vector((.80, -1.66 + .32 * fly, .98 - 1.02 * fly ** 1.6)), min(1, fly * 3), 30 * (1 - fly)
        elif off < 1: at, size, spin = Vector((.80 + .133 * off, -1.34 + .187 * off, -.04 + 2.1 * off - .951 * off ** 2)), min(1, (1 - off) / .2), 210 * (off - .75)
        else: at, size, spin = home, 0, 0
        around(card, home, (0, R(spin), 0), at - home, (max(.001, size),) * 3)
    else:                    # slow, deep breaths
        breathe(.026 * wave(t), lean=.8 * wave(t, 1, .25)); tufts(4 * wave(t, 1, .2)); wings(2.2 * wave(t, 1, .1))
    bpy.context.view_layer.update()

def visible():
    keep = []
    for o in sc.objects:
        if o.type != "MESH": continue
        on = o.parent.name in STAND + SHOWN and not o.get("off", False) or bool(o.get("on", False))
        o.hide_render = not on
        if on: keep.append(o)
    return keep

# ---------------------------------------------------------------- the same clipping rules as crow.py, on moving parts
GROWS = {"tuft", "beak", "wingL", "wingR", "foot-1", "foot1", "eye-1", "eye1", "lid-1", "lid1", "arm"}
MEANT = [{"lid-1", "eye-1"}, {"lid1", "eye1"}, {"ring", "handle"}, {"finger", "handle"}, {"finger", "arm"}, {"bugshell", "bughead"}, {"beak", "bugshell"}, {"stick", "finger"}, {"stick", "bristles"}, {"stick", "band"}, {"band", "bristles"}, {"dust", "bristles"}, {"shield", "arm"}]
def fine(a, b): return a == b or ("body" in (a, b) and {a, b} - {"body"} <= GROWS) or {a, b} in MEANT or ("bugshell" in (a, b) and "leg" in a + b)
def clips(objects):
    trees = [(o, BVHTree.FromPolygons([o.matrix_world @ v.co for v in o.data.vertices], [p.vertices for p in o.data.polygons])) for o in objects]
    return {tuple(sorted((a["part"], b["part"]))) for i, (a, x) in enumerate(trees) for b, y in trees[i + 1:] if not fine(a["part"], b["part"]) and x.overlap(y)}

frames, bad = range(0, LENGTH, step), {}
for f in range(0, LENGTH, 5):
    pose(f / LENGTH)
    for c in clips(visible()): bad.setdefault(c, []).append(f)
print("AUDIT", mood, "clips:", bad or "none")

sc.camera = ob("Full"); sc.eevee.taa_render_samples = 32
sc.render.resolution_x = sc.render.resolution_y = PX if step == 1 else 400
for f in frames:
    pose(f / LENGTH); visible(); sc.render.filepath = f"{out}/{f:04d}.png"; bpy.ops.render.render(write_still=True)
print("DONE", mood, len(frames)); sys.stdout.flush(); os._exit(1 if bad else 0)
