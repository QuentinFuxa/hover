# dmgbuild settings: Hover.app on the left, Applications on the right, the drawn background behind.
import os

app = defines["app"]
files = [app]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
icon_size = 112
text_size = 13
window_rect = ((200, 160), (660, 420))
background = defines["background"]
icon_locations = {os.path.basename(app): (180, 210), "Applications": (480, 210)}
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
default_view = "icon-view"
