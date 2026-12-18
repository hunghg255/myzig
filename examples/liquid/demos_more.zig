//! The demos of the kit's menus, panels and fields: what `demos.zig`
//! hands on.
const std = @import("std");
const ui = @import("myzig").ui;
const liquid = @import("liquid");
const theme = @import("theme.zig");
const Look = theme.Look;

/// The kit's search demo's layers.
const layers = [_]liquid.SearchLayer{
    .{ .label = "Apps", .icon = ui.lucide.svg("layout-grid"), .items = &.{ "Calendar", "Maps", "Notes", "Prayer times", "Qibla", "Quran" } },
    .{ .label = "Files", .icon = ui.lucide.svg("folder"), .items = &.{ "Notes from Medina.pdf", "Budget 2026.xlsx", "Ramadan plan.docx" } },
    .{ .label = "People", .icon = ui.lucide.svg("users"), .items = &.{ "Bilal ibn Rabah", "Muadh ibn Jabal", "Musab ibn Umayr", "Umar ibn al-Khattab" } },
};

const pillars = [_]liquid.AccordionItem{
    .{ .title = "Shahada", .text = "The testimony that there is no god but Allah, and that Muhammad is His messenger." },
    .{ .title = "Salah", .text = "Five prayers a day, at dawn, noon, afternoon, sunset and night, facing the Kaaba." },
    .{ .title = "Zakat", .text = "One fortieth of the savings held for a year, given to those in need." },
    .{ .title = "Sawm", .text = "The fast of Ramadan: no food or drink from dawn until sunset, for a month." },
    .{ .title = "Hajj", .text = "The pilgrimage to Mecca, once in a lifetime for those who are able to make it." },
};

const news = [_]liquid.ToastNews{
    .{ .title = "Event created", .description = "Friday, June 12 at 10:00", .action = "Undo" },
    .{ .title = "Message sent", .description = "To the whole design team", .action = "Undo" },
    .{ .title = "Hollis joined the board", .description = "They can edit the launch plan", .action = "Open" },
    .{ .title = "Invoice sent", .description = "Inès Moreau · $240.00", .action = "View" },
};

const Time = struct { label: []const u8, icon: []const u8 };
const times = [_]Time{
    .{ .label = "In an hour", .icon = ui.lucide.svg("alarm-clock") },
    .{ .label = "Tonight at 8", .icon = ui.lucide.svg("moon") },
    .{ .label = "Tomorrow morning", .icon = ui.lucide.svg("sunrise") },
};

pub const More = struct {
    speed: ?usize = null,
    select: liquid.SelectState = .{},
    dropdown: liquid.PopupState = .{},
    menu: liquid.PopupState = .{},
    popover: liquid.PopupState = .{},
    reminder: ?usize = null,
    dialog: bool = false,
    board: ui.TextBuffer = .{},
    name: ui.TextBuffer = .{},
    open: ?usize = null,
    toast: liquid.ToastState = .{},
    notified: usize = 0,
    query: ui.TextBuffer = .{},
    finder: liquid.SearchState = .{},
    opened: ?liquid.SearchPick = null,
    email: ui.TextBuffer = .{},
    /// When Subscribe last found the email wrong, and what was wrong.
    email_bad: ?f64 = null,
    email_why: []const u8 = "",
    subscribed: bool = false,

    /// Draws the demo of `slug`; false if it has none here.
    pub fn draw(m: *More, c: *ui.Context, slug: []const u8, look: Look) bool {
        const k = theme.of(look);
        const tone: liquid.Tone = .{ .tokens = if (look == .dark) .dark else .light, .dark = look == .dark };
        const opts: liquid.PopupOptions = .{ .tokens = tone.tokens, .dark = tone.dark };
        if (eq(slug, "select")) {
            _ = c.open(.{ .gap = 8 }, "select-demo");
            ui.text(c, "Delivery", .{ .size = 13, .weight = .medium, .color = k.foreground });
            m.speed = liquid.select(c, &m.select, &.{ "Standard", "Express", "Same day", "Pickup (closed today)" }, m.speed, "Choose a speed", .{ .tokens = tone.tokens, .dark = tone.dark, .disabled = &.{3} });
            c.end();
        } else if (eq(slug, "dropdown-menu")) {
            var o = opts;
            o.over = true;
            o.key = "options";
            _ = liquid.menu(c, &m.dropdown, .{ .label = "Options", .chevron = true, .height = 48, .padding = 24, .weight = .semibold }, &.{
                .{ .label = "Rename", .icon = ui.lucide.svg("pencil") },
                .{ .label = "Duplicate", .icon = ui.lucide.svg("copy") },
                .{ .label = "Share", .icon = ui.lucide.svg("share-2") },
                .{ .separator = true },
                .{ .label = "Delete", .icon = ui.lucide.svg("trash-2"), .destructive = true },
            }, o);
        } else if (eq(slug, "menu")) {
            var o = opts;
            o.center = true;
            o.key = "more";
            _ = liquid.menu(c, &m.menu, .{ .icon = ui.lucide.svg("ellipsis"), .round = true, .height = 48 }, &.{
                .{ .label = "Save to library", .icon = ui.lucide.svg("heart") },
                .{ .label = "Share", .icon = ui.lucide.svg("share-2") },
                .{ .label = "Download", .icon = ui.lucide.svg("download") },
                .{ .label = "Move to", .icon = ui.lucide.svg("folder-input"), .items = &.{ .{ .label = "Favourites" }, .{ .label = "Archive" }, .{ .label = "New folder…" } } },
                .{ .separator = true },
                .{ .label = "Delete", .icon = ui.lucide.svg("trash-2"), .destructive = true },
            }, o);
        } else if (eq(slug, "popover")) {
            var o = opts;
            o.width = 288;
            o.over = true;
            o.padding = 16;
            o.spacing = 12;
            o.key = "remind";
            const label = if (m.reminder) |r| times[r].label else "Remind me";
            if (liquid.popup(c, &m.popover, .{ .label = label, .icon = ui.lucide.svg("alarm-clock"), .height = 48 }, o)) |p| {
                _ = c.open(.{ .padding = .xy(4, 0), .gap = 4 }, "words");
                ui.text(c, "Remind me", .{ .size = 16, .weight = .semibold, .color = tone.tokens.text });
                ui.text(c, "We will send one notification, then leave you alone.", .{ .size = 14, .color = tone.tokens.text.alpha(0.7), .wrap = true, .leading = 1.35 });
                c.end();
                _ = c.open(.{ .width = .fill, .gap = 6 }, "times");
                for (times, 0..) |t, i| {
                    c.keyed(i);
                    if (liquid.quietButton(c, .{ .label = t.label, .icon = t.icon }, tone.tokens)) {
                        m.reminder = i;
                        m.popover.open = false;
                        c.changed = true;
                    }
                }
                c.end();
                p.end();
            }
        } else if (eq(slug, "dialog")) {
            if (m.board.len == 0) m.board.set("Spring launch");
            const b = liquid.button(c, m.board.text(), .{ .material = liquid.pill(tone.dark), .color = tone.tokens.text, .size = 15, .padding = .xy(24, 14.5), .icon = ui.lucide.svg("pencil"), .key = "board" });
            if (b.clicked) {
                m.dialog = true;
                m.name.set(m.board.text());
                c.changed = true;
            }
            if (liquid.dialog(c, &m.dialog, .{ .look = tone })) |_| {
                ui.text(c, "Rename Board", .{ .size = 18, .weight = .bold, .color = tone.tokens.text });
                ui.text(c, "Everyone on the team will see the new name.", .{ .size = 14, .color = tone.tokens.muted, .wrap = true });
                const f = liquid.field(c, &m.name, .{ .look = tone, .width = 332, .key = "name" });
                _ = c.open(.{ .direction = .row, .gap = 8, .justify = .end, .width = .fill, .padding = .{ .top = 8 } }, "footer");
                if (liquid.button(c, "Cancel", .{ .material = liquid.pill(tone.dark), .color = tone.tokens.text, .size = 14, .padding = .xy(18, 10) }).clicked) m.dialog = false;
                var solid = liquid.Material.tinted(.hex(0x0b0b0c));
                solid.tint.a = 1;
                solid.blur = 0;
                if (liquid.button(c, "Rename", .{ .material = solid, .color = .white, .size = 14, .padding = .xy(18, 10) }).clicked or f.submitted) {
                    m.board.set(m.name.text());
                    m.dialog = false;
                }
                c.end();
                c.end();
                c.end();
            }
        } else if (eq(slug, "accordion")) {
            // As wide as the kit's preview less its padding (48 a side).
            m.open = liquid.accordion(c, &pillars, m.open, .{ .look = tone, .width = 556, .height = 544 });
        } else if (eq(slug, "toast")) {
            const b = liquid.button(c, "Notify", .{ .material = liquid.pill(tone.dark), .color = tone.tokens.text, .size = 15, .padding = .xy(22, 12), .icon = ui.lucide.svg("bell") });
            if (b.clicked) {
                // As the kit's demo: the news in turn, from the first.
                m.toast.since = c.time;
                m.toast.shown = m.notified % news.len;
                m.notified += 1;
                c.changed = true;
            }
            _ = liquid.toast(c, &m.toast, news[m.toast.shown], .{ .look = tone });
        } else if (eq(slug, "search")) {
            if (liquid.search(c, &m.finder, &m.query, &layers, .{ .look = tone, .limit = 3, .key = "search" })) |p| m.opened = p;
        } else if (eq(slug, "input")) {
            _ = c.open(.{ .gap = 8 }, "input-demo");
            ui.text(c, "Email", .{ .size = 13, .weight = .medium, .color = k.foreground });
            _ = c.open(.{ .direction = .row, .gap = 8, .align_items = .center }, "row");
            const f = liquid.field(c, &m.email, .{ .look = tone, .width = 300, .height = 48, .placeholder = "you@example.com", .icon = ui.lucide.svg("mail"), .clearable = false, .invalid_at = m.email_bad, .message = m.email_why, .key = "email" });
            if (f.changed) m.subscribed = false;
            var blue = liquid.Material.tinted(.hex(0x0a6cff));
            blue.tint.a = 1;
            blue.blur = 0;
            blue.shadow = .{ .color = ui.Color.hex(0x0a6cff).alpha(0.35), .blur = 16, .y = 6 };
            if (liquid.button(c, if (m.subscribed) "Subscribed" else "Subscribe", .{ .material = blue, .color = .white, .size = 15, .padding = .xy(20, 14) }).clicked or f.submitted) {
                // As the kit's demo: an empty field, or one without an @, fails.
                const text = m.email.text();
                m.email_why = if (text.len == 0) "Enter your email address." else if (std.mem.indexOfScalar(u8, text, '@') == null) "Enter a valid email address." else "";
                m.email_bad = if (m.email_why.len > 0) c.time else null;
                m.subscribed = m.email_why.len == 0;
                c.changed = true;
            }
            c.end();
            c.end();
        } else return false;
        return true;
    }
};

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
