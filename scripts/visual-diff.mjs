#!/usr/bin/env node
import { spawnSync } from 'node:child_process'

const [before, after, output, threshold, ...extra] = process.argv.slice(2)
const max = threshold === undefined ? 0.02 : Number(threshold.slice('--max='.length))
if (!before || !after || !output || extra.length ||
    (threshold !== undefined && !/^--max=(?:\d+(?:\.\d+)?|\.\d+)$/.test(threshold)) ||
    !Number.isFinite(max) || max < 0 || max > 1) {
  console.error('Usage: visual-diff.mjs <before.png> <after.png> <diff.png> [--max=0.02]')
  process.exit(2)
}

// Pillow handles PNG decoding and filters. Compare exact pixels after compositing transparency over white.
const compare = String.raw`
import sys
from PIL import Image, ImageChops, ImageOps

before, after, output, limit = sys.argv[1:]
def load(path):
    with Image.open(path) as source:
        if source.format != "PNG":
            raise ValueError(f"{path}: expected PNG")
        rgba = source.convert("RGBA")
        return Image.alpha_composite(Image.new("RGBA", rgba.size, "white"), rgba).convert("RGB")

try:
    a = load(before)
    b = load(after)
    if a.size != b.size:
        print(f"size mismatch: {a.size} vs {b.size}", file=sys.stderr)
        sys.exit(1)
    red, green, blue = ImageChops.difference(a, b).split()
    mask = ImageChops.lighter(red, ImageChops.lighter(green, blue)).point([0] + [255] * 255)
    ratio = mask.histogram()[255] / (a.width * a.height)
    context = ImageOps.colorize(ImageOps.grayscale(a), "#888888", "#ffffff")
    Image.composite(Image.new("RGB", a.size, "#e62958"), context, mask).save(output, format="PNG")
    print(f"diff={ratio:.8f}")
    sys.exit(1 if ratio > float(limit) else 0)
except (OSError, ValueError) as error:
    print(error, file=sys.stderr)
    sys.exit(2)
`
const result = spawnSync('python3', ['-c', compare, before, after, output, String(max)], { stdio: 'inherit' })
if (result.error) console.error(result.error.message)
process.exit(result.status ?? 2)
