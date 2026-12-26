"""Paints the seamless brush grain that lies over every background.
Run: /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P design/mascot/grain.py -- <output.png>
"""
import bpy, numpy as np, sys
N = 640; rng = np.random.default_rng(11)
fy, fx = np.meshgrid(np.fft.fftfreq(N), np.fft.fftfreq(N), indexing="ij")
def noise(sx, sy, tilt=0):
    """filtered in frequency space, so it wraps around without a seam"""
    a, b = fx * np.cos(tilt) + fy * np.sin(tilt), fy * np.cos(tilt) - fx * np.sin(tilt)
    v = np.real(np.fft.ifft2(np.fft.fft2(rng.standard_normal((N, N))) * np.exp(-((a * sx) ** 2 + (b * sy) ** 2)))); return v / v.std()
strokes = noise(150, 9, .10) * .75 + noise(70, 5, -.06) * .55      # long dry brush strokes
paper = noise(3.2, 3.2) * .38                                     # tooth of the paper
blot = noise(130, 130) * .45                                      # where the paint pooled
v = strokes + paper + blot; v = np.clip(v / 3.0, -1, 1); v = np.sign(v) * np.maximum(0, np.abs(v) - .10)
px = np.zeros((N, N, 4), np.float32); px[..., :3] = np.where(v[..., None] > 0, 1.0, np.array([.08, .10, .30])); px[..., 3] = np.where(v > 0, v * .42, -v * .20)
im = bpy.data.images.new("grain", N, N, alpha=True); im.pixels = px.ravel(); im.filepath_raw = sys.argv[-1]; im.file_format = "PNG"; im.save()
