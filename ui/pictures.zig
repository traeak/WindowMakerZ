//! The small pictures of the widgets.

const render = @import("render");
const colors = @import("draw.zig").colors;

pub const Picture = struct {
    rows: []const []const u8,

    pub fn width(picture: Picture) i32 {
        return @intCast(picture.rows[0].len);
    }

    pub fn height(picture: Picture) i32 {
        return @intCast(picture.rows.len);
    }

    pub fn draw(picture: Picture, canvas: render.Canvas, x: i32, y: i32) void {
        for (picture.rows, 0..) |row, j| for (row, 0..) |character, i| {
            const color = switch (character) {
                '=' => continue,
                ' ' => colors.white,
                '.' => colors.gray,
                '%' => colors.dark_gray,
                '#' => colors.black,
                else => unreachable,
            };
            canvas.fill(.{ .x = x + @as(i32, @intCast(i)), .y = y + @as(i32, @intCast(j)), .w = 1, .h = 1 }, color);
        };
    }
};

pub const pop_up: Picture = .{ .rows = &.{
    "        #==",
    " ......%#==",
    " ......%#%%",
    " ......%#%%",
    " %%%%%%%#%%",
    "#########%%",
    "==%%%%%%%%%",
    "==%%%%%%%%%",
} };

pub const dimple: Picture = .{ .rows = &.{
    ".%###.",
    "%#%%%%",
    "#%%...",
    "#%..  ",
    "#%.   ",
    ".%.  .",
} };

pub const up: Picture = .{ .rows = &.{
    "....%....",
    "....#....",
    "...%#%...",
    "...###...",
    "..%###%..",
    "..#####..",
    ".%#####%.",
    ".#######.",
    "%#######%",
} };

pub const pushed_up: Picture = .{ .rows = &.{
    "    %    ",
    "    %    ",
    "   %%%   ",
    "   %%%   ",
    "  %%%%%  ",
    "  %%%%%  ",
    " %%%%%%% ",
    " %%%%%%% ",
    "%%%%%%%%%",
} };

pub const down: Picture = .{ .rows = &.{
    "%#######%",
    ".#######.",
    ".%#####%.",
    "..#####..",
    "..%###%..",
    "...###...",
    "...%#%...",
    "....#....",
    "....%....",
} };

pub const pushed_down: Picture = .{ .rows = &.{
    "%%%%%%%%%",
    " %%%%%%% ",
    " %%%%%%% ",
    "  %%%%%  ",
    "  %%%%%  ",
    "   %%%   ",
    "   %%%   ",
    "    %    ",
    "    %    ",
} };

pub const switch_off: Picture = .{ .rows = &.{
    "               %",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " .............%#",
    " %%%%%%%%%%%%%%#",
    "%###############",
} };

pub const switch_on: Picture = .{ .rows = &.{
    "               %",
    " .............%#",
    " ........... .%#",
    " .......... #.%#",
    " ......... #%.%#",
    " ........ #%..%#",
    " ... #.. #%...%#",
    " ... #% #%....%#",
    " ... % #%.....%#",
    " ...  #%......%#",
    " ... #%.......%#",
    " ...#%........%#",
    " .............%#",
    " .............%#",
    " %%%%%%%%%%%%%%#",
    "%###############",
} };

/// On the button that the return key presses.
pub const arrow: Picture = .{ .rows = &.{
    "..................",
    "....##....#### ...",
    "...#.%....#... ...",
    "..#..%#####... ...",
    ".#............ ...",
    "#............. ...",
    ".#............ ...",
    "..#..          ...",
    "...#. ............",
    "....# ............",
} };

pub const pushed_arrow: Picture = .{ .rows = &.{
    "                  ",
    "    ##    ####.   ",
    "   # %    #   .   ",
    "  #  %#####   .   ",
    " #            .   ",
    "#             .   ",
    " #            .   ",
    "  #  ..........   ",
    "   # .            ",
    "    #.            ",
} };
