//! The showcase's pages: the liquid-glass kit's components, in the order
//! of its sidebar, each with the kit's own words for it.
pub const Page = struct {
    slug: []const u8,
    title: []const u8,
    description: []const u8,
    /// The demo stands on a grid, which its glass bends.
    grid: bool = false,
    /// The stage's height (the kit's demo, with its 48 points above and
    /// below).
    stage: f32 = 420,
};

pub const all = [_]Page{
    .{ .slug = "button", .title = "Button", .description = "A button made of glass. Clear glass bends the page behind it; tinted glass takes your background colour.", .grid = true },
    .{ .slug = "action-button", .title = "Action Button", .description = "A button for one async action. Its arrow floats apart as a glass droplet; press it and the droplet melts into the body, and stays." },
    .{ .slug = "tabs", .title = "Tabs", .description = "A segmented control whose selection travels as a glass lens." },
    .{ .slug = "badge", .title = "Badge", .description = "A small glass badge with its text flowing through the lens." },
    .{ .slug = "slide-to-confirm", .title = "Slide to Confirm", .description = "A slide-to-confirm track. Drag its glass thumb to the end to run one deliberate action; let go early and it springs back." },
    .{ .slug = "card", .title = "Card", .description = "A card made of frosted glass. Your content sits on it; its face blurs and tints whatever lies behind so the text stays readable, and its rim pulls it towards the centre." },
    .{ .slug = "slider", .title = "Slider", .description = "A range slider with a glass thumb: a small pill at rest that opens into a wide lens while you hold it." },
    .{ .slug = "switch", .title = "Switch", .description = "An on/off toggle whose knob swells into a clear lens while it crosses the track." },
    .{ .slug = "checkbox", .title = "Checkbox", .description = "A checkbox under a cap of clear glass: the box and its mark are always seen through the lens." },
    .{ .slug = "select", .title = "Select", .description = "A select whose list swells out of its button as one body of glass, holds on by a neck that stretches and snaps, and closes by the same motion played backwards.", .grid = true },
    .{ .slug = "button-group", .title = "Button Group", .description = "Related actions in one body of glass. The buttons share a single lens: point at any of them and the whole body swells.", .grid = true },
    .{ .slug = "dropdown-menu", .title = "Dropdown Menu", .description = "A menu of actions that swells out of the control that opens it as one body of glass: a button of its own, or a whole Button Group.", .grid = true },
    .{ .slug = "menu", .title = "Menu", .description = "A menu its button grows into: the button's own glass is thrown towards where the menu lies, swells into it and settles, and shrinks back into the button to close.", .grid = true },
    .{ .slug = "popover", .title = "Popover", .description = "A small surface its button unfolds into, right where the button is: its glass grows over it into the popover and settles, and closing folds it back.", .grid = true },
    .{ .slug = "dialog", .title = "Dialog", .description = "A pane of glass that rises over the whole page: the page dims and waits, the pane comes up in the middle of the screen, a little past its size, then settled.", .grid = true },
    .{ .slug = "accordion", .title = "Accordion", .description = "A list of glass pills that each open into a card: the pill grows into a card with its content while the others make room.", .grid = true, .stage = 640 },
    .{ .slug = "toast", .title = "Toast", .description = "News that arrives on the page: the page leans in towards the place where a toast is about to stand, the toast comes up out of it, and a ripple runs out as the page lets go.", .grid = true },
    .{ .slug = "date-reel", .title = "Date Reel", .description = "A date and time picker of wheels that turn like a drum." },
    .{ .slug = "search", .title = "Search", .description = "A search field that looks in several layers at once. Left empty, it lets its layers bud off its end as droplets; typed in, they melt back.", .grid = true },
    .{ .slug = "input", .title = "Input", .description = "A text field of frosted glass. Type in it and its clear button pinches off its end as a droplet; a value that fails its check shakes the field, and its message rises in under it.", .grid = true },
    .{ .slug = "carousel", .title = "Carousel", .description = "A row of slides you browse by stepping through. The current slide sits in the middle and its neighbours wait at the sides, smaller and dimmer." },
    .{ .slug = "sweep", .title = "Sweep", .description = "A page that turns behind a band of colour: the page leans in towards what was pressed, and the band crosses the screen with the new page behind it.", .grid = true },
};

pub fn index(slug: []const u8) ?usize {
    for (all, 0..) |p, i| if (@import("std").mem.eql(u8, p.slug, slug)) return i;
    return null;
}
