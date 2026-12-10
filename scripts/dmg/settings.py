# dmgbuild layout for the disk image. make-dmg.sh passes -Dapp=<path to the .app> -Dbackground=<png> -Dicon=<icns>.
# The window is 640 x 420 points with its title bar; background.swift draws the content in the same coordinates,
# a little taller than the window so it still fills it when Finder hides the path bar.
import os.path

app = defines["app"]
name = os.path.basename(app)

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = defines["background"]

window_rect = ((200, 120), (640, 420))
icon_size = 128
text_size = 13
icon_locations = {name: (180, 150), "Applications": (460, 150)}
