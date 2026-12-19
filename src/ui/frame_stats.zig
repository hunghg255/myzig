//! What a frame cost and what asked for it (`Context.stats`), and counts
//! of frames by cause since the window opened (`Context.seen.counts`):
//! for profiling, the inspector and the hill-climb benchmarks.

/// Why a frame ran. Several causes can hold at once.
pub const Cause = packed struct(u8) {
    /// The first frame of the context.
    first: bool = false,
    /// Input came: the pointer, the keys, the wheel, assistive technology.
    input: bool = false,
    /// The window's size, scale, theme or zoom changed.
    resize: bool = false,
    /// Something outside the view asked (`Window.redraw`, `Tester.frame`).
    redraw: bool = false,
    /// The box under a still pointer changed in the last frame.
    hot: bool = false,
    /// An animation asked for this frame (`Context.animating`).
    animation: bool = false,
    /// A frame asked for in a while came (`Context.frameIn`, or a clock's
    /// track's next step).
    timer: bool = false,
    _: u1 = 0,

    /// Only the clock asked: nothing the view reads changed. Such a frame
    /// is a motion frame when every animation is a track
    /// (`motion_track.zig`). A frame nothing asked for runs the view: a
    /// view that reads the time may draw it.
    pub fn onlyTime(c: Cause) bool {
        return !(c.first or c.input or c.resize or c.redraw or c.hot) and (c.animation or c.timer);
    }
};

/// What the last frame cost, for profiling and the hill-climb benchmarks.
pub const FrameStats = struct {
    build_ms: f64 = 0,
    layout_ms: f64 = 0,
    paint_ms: f64 = 0,
    /// Builds of the view: more than one when interactions changed state.
    /// None in a motion frame.
    passes: u32 = 0,
    nodes: usize = 0,
    instances: usize = 0,
    cause: Cause = .{},
    /// The frame kept the last tree and only moved tracks: no view, no
    /// layout (`frame_motion.zig`).
    motion: bool = false,
    /// Something the view or layout read asked for another frame
    /// (`Context.animationFrame`, `Context.animate`): the next frame runs
    /// the view.
    view_animating: bool = false,
};

/// Frames by cause since the context began.
pub const Counts = struct {
    frames: u64 = 0,
    /// Frames only the clock asked for (`Cause.onlyTime`).
    only_time: u64 = 0,
    /// Those that ran as motion frames.
    motion: u64 = 0,
    /// Frames whose animations were the view's own.
    view_animating: u64 = 0,
    input: u64 = 0,
    resize: u64 = 0,
    redraw: u64 = 0,
    hot: u64 = 0,
    animation: u64 = 0,
    timer: u64 = 0,

    pub fn add(n: *Counts, cause: Cause, motion: bool, view_animating: bool) void {
        n.frames += 1;
        if (cause.onlyTime()) n.only_time += 1;
        if (motion) n.motion += 1;
        if (view_animating) n.view_animating += 1;
        if (cause.input) n.input += 1;
        if (cause.resize) n.resize += 1;
        if (cause.redraw) n.redraw += 1;
        if (cause.hot) n.hot += 1;
        if (cause.animation) n.animation += 1;
        if (cause.timer) n.timer += 1;
    }
};
