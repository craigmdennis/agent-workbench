# dmgbuild settings for the Workbench DMG. make-dmg.sh passes -D app=<path> -D background=<path>.
# Coordinates are points from the top left, and must match dmg-background.swift.
app = defines["app"]

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = ["Workbench.app"]

background = defines["background"]
window_rect = ((200, 120), (640, 400))
icon_size = 128
text_size = 13
icon_locations = {"Workbench.app": (160, 180), "Applications": (480, 180)}

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
