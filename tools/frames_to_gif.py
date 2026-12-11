"""Render captured TermLib frames (tools/capture.lua) into a GIF and PNGs.

Documentation tooling only; the product itself is pure Lua.
    python3 tools/frames_to_gif.py docs/captures/hello.frames docs/captures/hello.gif
"""

import sys
from PIL import Image, ImageDraw, ImageFont

FONT_PATH = "/usr/share/fonts/liberation/LiberationMono-Regular.ttf"
FONT_SIZE = 14
BACKGROUND = (16, 20, 24)
FOREGROUND = (208, 214, 220)
MARGIN = 12
DURATION = 450


def read_frames(path):
    frames, current = [], []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if line.startswith("--- frame "):
                if current:
                    frames.append("".join(current))
                    current = []
            else:
                current.append(line)
    if current:
        frames.append("".join(current))
    return frames


def main():
    if len(sys.argv) < 3:
        print("usage: frames_to_gif.py input.frames output.gif")
        return 1
    frames = read_frames(sys.argv[1])
    if not frames:
        print("no frames found")
        return 1

    font = ImageFont.truetype(FONT_PATH, FONT_SIZE)
    probe = ImageDraw.Draw(Image.new("RGB", (8, 8)))
    bbox = probe.textbbox((0, 0), "M", font=font)
    cell_w = bbox[2] - bbox[0]
    cell_h = bbox[3] - bbox[1] + 6
    cols = max(len(line) for frame in frames for line in frame.split("\n"))
    rows = max(len(frame.split("\n")) for frame in frames)
    width = cols * cell_w + MARGIN * 2
    height = rows * cell_h + MARGIN * 2

    images = []
    for frame in frames:
        img = Image.new("RGB", (width, height), BACKGROUND)
        draw = ImageDraw.Draw(img)
        y = MARGIN
        for line in frame.split("\n"):
            draw.text((MARGIN, y), line, font=font, fill=FOREGROUND)
            y += cell_h
        images.append(img)

    output = sys.argv[2]
    palette = [img.convert("P", palette=Image.ADAPTIVE) for img in images]
    palette[0].save(output, save_all=True, append_images=palette[1:],
                   duration=DURATION, loop=0, optimize=True)

    # key screenshots: first and last frame as PNG
    base = output.rsplit(".", 1)[0]
    images[0].save(base + "-start.png")
    images[-1].save(base + "-end.png")
    print("wrote %s (%d frames, %dx%d)" % (output, len(images), width, height))
    return 0


if __name__ == "__main__":
    sys.exit(main())
