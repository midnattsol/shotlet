#!/usr/bin/python3
"""A frame counter for rec-motion. Each GTK tick paints eight binary bars."""
import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gtk  # noqa: E402


def activate(app):
    window = Gtk.ApplicationWindow(application=app)
    area = Gtk.DrawingArea()
    number = 0

    def tick(widget, clock):
        nonlocal number
        number += 1
        widget.queue_draw()
        return True

    def draw(widget, context, width, height):
        for i in range(8):
            value = (number >> i) & 1
            context.set_source_rgb(value, value, value)
            context.rectangle(width / 2 - 160 + i * 40, 0, 40, height)
            context.fill()

    area.set_draw_func(draw)
    area.add_tick_callback(tick)
    window.set_child(area)
    window.fullscreen()
    window.present()


app = Gtk.Application(application_id="io.github.midnattsol.Shotlet.FrameTarget")
app.connect("activate", activate)
app.run()
