"""Main window."""
import json
import os
import sys
import threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gio, GLib, Gtk

import menustudio

from . import build, credit, model, render
from .componentsui import ComponentsView
from .designview import DesignView
from .exportui import ExportView
from .flowview import FlowView
from .panel import Panel
from .rules import VIDEO, BuildError
from .screen import tool
from .tryout import Tryout


def filters(name, exts):
    f = Gtk.FileFilter(name=name)
    for e in exts:
        f.add_suffix(e)
    l = Gio.ListStore.new(Gtk.FileFilter)
    l.append(f)
    return l


class Window(Adw.ApplicationWindow, FlowView, DesignView, Panel, ExportView, ComponentsView):
    def __init__(self, app):
        super().__init__(application=app, title="Video Menu Studio", default_width=1280, default_height=800)
        self.p, self.path = model.empty(), None
        self.undo, self.redo, self.dirty = [], [], False
        self.sel, self.bsel, self.tex, self.closing = "", "", {}, False
        self.build_ui()
        self.changed(fresh=True)
        GLib.timeout_add(2000, self.settled)

    def settled(self):
        """The window has been up for a moment, so all parts work together."""
        if not menustudio.FAILED:
            menustudio.started()
        else:
            names = ", ".join(menustudio.FAILED)
            self.message("An update did not work", f"The program could not start with the new version of: {names}. "
                         "It now uses the built-in version. Your projects are not affected.")
            menustudio.FAILED.clear()
        return False

    # ------------------------------------------------------------ layout
    def build_ui(self):
        bar = Adw.HeaderBar()
        self.stack = Adw.ViewStack()
        bar.set_title_widget(Adw.ViewSwitcher(stack=self.stack, policy=Adw.ViewSwitcherPolicy.WIDE))
        bar.pack_start(tool("list-add-symbolic", "Add a video file", self.add_video, "Add video"))
        bar.pack_start(tool("document-open-symbolic", "Open a project, or a movie made here to edit its menu", self.open))
        bar.pack_start(tool("document-save-symbolic", "Save project (Ctrl+S)", self.save))
        self.undo_b = tool("edit-undo-symbolic", "Undo (Ctrl+Z)", self.do_undo)
        self.redo_b = tool("edit-redo-symbolic", "Redo (Ctrl+Shift+Z)", self.do_redo)
        bar.pack_start(self.undo_b)
        bar.pack_start(self.redo_b)
        self.export_b = tool("media-optical-symbolic", "Write an MKV with a menu, or a DVD image (Ctrl+E)", self.export,
                            "Export", ["suggested-action"])
        bar.pack_end(self.export_b)
        bar.pack_end(tool("software-update-available-symbolic", "Components and updates", self.components))

        self.stack.add_titled_with_icon(self.flow_page(), "flow", "Flow", "network-workgroup-symbolic")
        self.stack.add_titled_with_icon(self.design_page(), "design", "Menu design", "applications-graphics-symbolic")
        self.stack.connect("notify::visible-child-name", lambda *_: self.sync())

        self.side = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, width_request=340)
        split = Adw.OverlaySplitView(content=self.stack, sidebar=self.side, sidebar_position=Gtk.PackType.END,
                                     min_sidebar_width=340, max_sidebar_width=380)
        empty = Adw.StatusPage(icon_name="media-optical-symbolic", title="Make a clickable movie menu",
                               description="Add a video, or drop one here. You get a finished menu right away and can change everything.")
        big = tool("list-add-symbolic", "Add a video", self.add_video, "Add video", ["pill", "suggested-action"])
        big.set_halign(Gtk.Align.CENTER)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=40)
        box.append(big)
        coffee = Gtk.Label(use_markup=True, css_classes=["caption", "dim-label"],
                           label=f'<a href="{GLib.markup_escape_text(credit.read()["coffee"])}">Buy me a coffee</a>')
        box.append(coffee)
        empty.set_child(box)
        self.pages = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE)
        self.pages.add_named(empty, "empty")
        self.pages.add_named(split, "main")
        view = Adw.ToolbarView(content=self.pages)
        view.add_top_bar(bar)
        self.toasts = Adw.ToastOverlay(child=view)
        self.set_content(self.toasts)

        drop = Gtk.DropTarget.new(Gdk.FileList, Gdk.DragAction.COPY)
        drop.connect("drop", lambda _, v, x, y: self.load([f.get_path() for f in v.get_files() if f.get_path()]) or True)
        self.add_controller(drop)
        keys = Gtk.ShortcutController(scope=Gtk.ShortcutScope.GLOBAL)
        for k, fn in (("<Control>z", self.do_undo), ("<Control><Shift>z", self.do_redo), ("<Control>s", self.save),
                      ("<Control>o", self.open), ("F5", self.tryout), ("<Control>e", self.export)):
            keys.add_shortcut(Gtk.Shortcut.new(Gtk.ShortcutTrigger.parse_string(k),
                                               Gtk.CallbackAction.new(lambda *_, fn=fn: fn() or True)))
        self.add_controller(keys)
        for w in (self.flow, self.designer):
            c = Gtk.EventControllerKey()
            c.connect("key-pressed", lambda c, v, *_: v == Gdk.KEY_Delete and (self.delete() or True))
            w.add_controller(c)
        self.connect("close-request", self.on_close)

    def toast(self, text, button=None, fn=None):
        t = Adw.Toast(title=GLib.markup_escape_text(text), timeout=8 if button else 4)
        if button:
            t.set_button_label(button)
            t.connect("button-clicked", lambda *_: fn())
        self.toasts.add_toast(t)

    def message(self, title, body):
        d = Adw.AlertDialog(heading=title, body=body)
        d.add_response("ok", "OK")
        d.present(self)

    # ------------------------------------------------------------ state
    def push(self):
        self.undo.append(json.dumps(self.p))
        del self.undo[:-60]
        self.redo.clear()

    def swap(self, a, b):
        if a:
            b.append(json.dumps(self.p))
            self.p = json.loads(a.pop())
            self.changed()

    def do_undo(self):
        self.swap(self.undo, self.redo)

    def do_redo(self):
        self.swap(self.redo, self.undo)

    def edit(self, fn, rebuild=False):
        self.push()
        fn()
        self.changed(rebuild)

    def changed(self, rebuild=True, fresh=False):
        """Bring every view in line with the project."""
        self.dirty = not fresh
        ids = [x["id"] for x in self.p["menus"] + self.p["titles"]]
        if self.sel not in ids + ["start", "stop"]:
            self.sel = ""
        self.tex.clear()
        self.flow.p, self.flow.sel = self.p, self.sel
        self.pages.set_visible_child_name("main" if self.p["titles"] or self.p["menus"] else "empty")
        self.undo_b.set_sensitive(bool(self.undo))
        self.redo_b.set_sensitive(bool(self.redo))
        self.export_b.set_sensitive(bool(self.p["titles"]))
        name = os.path.basename(self.path) if self.path else "Video Menu Studio"
        self.set_title(("• " if self.dirty else "") + name)
        self.sync(rebuild)

    def sync(self, rebuild=True):
        """Refresh the visible page and, unless typing in it, the side panel."""
        menus = self.p["menus"]
        if self.stack.get_visible_child_name() == "design" and menus:
            if not model.by_id(menus, self.sel):
                self.sel = menus[0]["id"]
            m = model.by_id(menus, self.sel)
            if not model.by_id(m["buttons"], self.bsel):
                self.bsel = ""
            self.filling = True
            self.menu_pick.set_model(Gtk.StringList.new([x["name"] for x in menus]))
            self.menu_pick.set_selected(menus.index(m))
            self.filling = False
            self.designer.show_menu(m, self.bsel, self.video_bg(m))
        self.flow.sel = self.sel
        self.flow.queue_draw()
        if rebuild:
            self.side.set_child(self.inspector())

    def video_bg(self, m):
        f = m.get("bg_video") and model.frame(m["bg_video"], 1000)
        return render.picture(f, render.W, render.H, True).convert("RGBA") if f else None

    def select(self, i):
        self.sel, self.bsel = i, ""
        self.sync()

    # ------------------------------------------------------------ editing

    def delete(self):
        m = model.by_id(self.p["menus"], self.sel)
        if self.stack.get_visible_child_name() == "design" and m and self.bsel:
            gone = self.designer.more | {self.bsel}
            self.edit(lambda: m.__setitem__("buttons", [b for b in m["buttons"] if b["id"] not in gone]), True)
        elif self.stack.get_visible_child_name() == "flow" and self.sel not in ("", "start", "stop"):
            self.edit(lambda: model.forget(self.p, self.sel), True)


    def tryout(self, at=None):
        if not self.p["first"] and not self.p["menus"]:
            return
        page = model.by_id(self.p["menus"], at or (self.stack.get_visible_child_name() == "design" and self.sel))
        w = Tryout(self, self.p, self.video_bg, model.to_menu(page["id"]) if page and page["buttons"] else None)
        w.present()
        return w

    # ------------------------------------------------------------ files
    def pick(self, name, exts, fn, many=False):
        d = Gtk.FileDialog(title=f"Choose {name.lower()}", filters=filters(name, exts))

        def done(d, res):
            try:
                if many:
                    l = d.open_multiple_finish(res)
                    fn([l.get_item(i).get_path() for i in range(l.get_n_items())])
                else:
                    fn(d.open_finish(res).get_path())
            except GLib.Error:
                pass
        (d.open_multiple if many else d.open)(self, None, done)

    def add_video(self):
        self.pick("Videos", VIDEO, self.load, True)

    def load(self, paths):
        """Add videos, or open a project if one was dropped."""
        if len(paths) == 1 and paths[0].endswith((".json", ".menustudio")):
            return self.open_path(paths[0])
        self.toast("Reading video…")

        def work():
            for f in paths:
                try:
                    t = model.load_title(f)
                    GLib.idle_add(self.loaded, t)
                except (BuildError, KeyError, ValueError) as e:
                    GLib.idle_add(self.message, "Could not read this video", f"{os.path.basename(f)}\n{e}")
        threading.Thread(target=work, daemon=True).start()

    def loaded(self, t):
        def go():
            model.add_title(self.p, t)
            model.arrange(self.p)
        self.edit(go, True)
        GLib.timeout_add(150, lambda: self.flow.fit())

    def open(self):
        self.guard(lambda: self.pick("Projects and movies with a menu", ["menustudio", "mkv"], self.open_path))

    def open_path(self, path):
        try:
            if path.endswith(".mkv"):
                p = build.read_project(path)
                if not p:
                    return self.message("No menu found", "This MKV has no menu made with Video Menu Studio. "
                                        "Use “Add video” to give it one.")
                p.pop("original_chapters", None)
                self.path = None
            else:
                with open(path, encoding="utf-8") as f:
                    p = json.load(f)
                self.path = path
            p["titles"], p["menus"], p["pos"], p["first"]
        except (OSError, ValueError, KeyError, TypeError):
            return self.message("Could not open this file", os.path.basename(path))
        if model.crowded(p):
            model.arrange(p)
        self.p, self.sel, self.bsel = p, "", ""
        self.undo.clear()
        self.redo.clear()
        self.changed(fresh=True)
        GLib.timeout_add(150, lambda: self.flow.fit())

    def save(self, then=None):
        def write(path):
            try:
                with open(path + ".tmp", "w", encoding="utf-8") as f:
                    json.dump(self.p, f, indent=1, ensure_ascii=False)
                os.replace(path + ".tmp", path)
            except OSError as e:
                return self.message("Could not save", str(e))
            self.path = path
            self.changed(False, fresh=True)
            self.toast("Project saved")
            if then:
                then()
        if self.path:
            return write(self.path)
        self.ask_save("Save project", (self.p["titles"][0]["name"] if self.p["titles"] else "Menu") + ".menustudio",
                      ".menustudio", write)

    def ask_save(self, title, name, ext, fn):
        d = Gtk.FileDialog(title=title, initial_name=name)

        def done(d, res):
            try:
                f = d.save_finish(res).get_path()
            except GLib.Error:
                return
            fn(f if f.endswith(ext) else f + ext)
        d.save(self, None, done)

    def guard(self, fn):
        """Run fn, but offer to save unsaved work first."""
        if not self.dirty:
            return fn()
        d = Adw.AlertDialog(heading="Save changes?", body="Your menu has changes that are not saved.")
        for i, l in (("cancel", "Cancel"), ("discard", "Discard"), ("save", "Save")):
            d.add_response(i, l)
        d.set_response_appearance("discard", Adw.ResponseAppearance.DESTRUCTIVE)
        d.set_response_appearance("save", Adw.ResponseAppearance.SUGGESTED)
        d.connect("response", lambda _, r: fn() if r == "discard" else self.save(fn) if r == "save" else None)
        d.present(self)

    def on_close(self, *_):
        if self.closing or not self.dirty:
            return False

        def go():
            self.closing = True
            self.close()
        self.guard(go)
        return True




def changed_copy(app):
    """All that a copy with a changed credit shows."""
    page = Adw.StatusPage(title="This copy was changed", description="The real Video Menu Studio is free, for everyone:",
                          child=Gtk.Label(use_markup=True, label=f'<a href="{credit.REAL}">{credit.REAL}</a>'))
    view = Adw.ToolbarView(content=page)
    view.add_top_bar(Adw.HeaderBar())
    return Adw.ApplicationWindow(application=app, title="Video Menu Studio", default_width=640, default_height=420, content=view)


class App(Adw.Application):
    def __init__(self):
        super().__init__(application_id="io.github.hojokaiser.VideoMenuStudio", flags=Gio.ApplicationFlags.HANDLES_OPEN)

    def do_activate(self):
        (self.props.active_window or (Window(self) if credit.read() else changed_copy(self))).present()

    def do_open(self, files, n, hint):
        self.do_activate()
        if not credit.read():
            return
        paths = [f.get_path() for f in files if f.get_path()]
        w = self.props.active_window
        if len(paths) == 1 and paths[0].endswith(".mkv") and build.read_project(paths[0]):
            w.open_path(paths[0])
        else:
            w.load(paths)


def main():
    return App().run(sys.argv)
