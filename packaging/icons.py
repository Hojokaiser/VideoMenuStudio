"""Draws the Windows icons from the SVG (needs GTK): icons.py <svg> <assets folder> <ico>, or --portable <svg> <AppInfo folder>"""
import io, pathlib, sys
import gi
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf
from PIL import Image

portable = sys.argv[1] == "--portable"
svg, out, ico = sys.argv[2:4] + [""] if portable else sys.argv[1:4]
out = pathlib.Path(out)


def draw(n):
    ok, data = GdkPixbuf.Pixbuf.new_from_file_at_size(svg, n, n).save_to_bufferv("png", [], [])
    return Image.open(io.BytesIO(data)).convert("RGBA")


if portable:                              # for the PortableApps.com menu
    for n in (16, 32, 75, 128, 256):
        draw(n).save(out / f"appicon_{n}.png")
    sys.exit()
for name, w, h, n in (("Square150x150Logo", 150, 150, 110), ("Square44x44Logo", 44, 44, 44), ("StoreLogo", 50, 50, 50),
                      ("Wide310x150Logo", 310, 150, 120)):
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    im.paste(draw(n), ((w - n) // 2, (h - n) // 2))
    im.save(out / f"{name}.png")
draw(256).save(ico, sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
