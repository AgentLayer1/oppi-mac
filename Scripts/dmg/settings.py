# The disk image's window, for dmgbuild: Oppi on the left, Applications on the right, an arrow between them.
from pathlib import Path

app = defines["app"]  # noqa: F821 (dmgbuild hands it in)

files = [app]
symlinks = {"Applications": "/Applications"}
icon = str(Path(app) / "Contents/Resources/AppIcon.icns")

# background@2x.png beside it is picked up for Retina screens.
background = str(Path(defines["here"]) / "background.png")  # noqa: F821
window_rect = ((200, 160), (640, 400))
icon_size = 128
text_size = 13
icon_locations = {"Oppi.app": (160, 220), "Applications": (480, 220)}
