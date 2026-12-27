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

/// Of a button with a menu below it.
pub const pull_down: Picture = .{ .rows = &.{
    "=#######=",
    "=%===== =",
    "==%=== ==",
    "==%=== ==",
    "===%= ===",
    "===%= ===",
    "====%====",
} };

pub const check_mark: Picture = .{ .rows = &.{
    "========",
    "======= ",
    "====== #",
    "===== #%",
    " #== #%=",
    " #% #%==",
    " % #%===",
    "  #%====",
    " #%=====",
    "#%======",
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

pub const left = turned(up);
pub const pushed_left = turned(pushed_up);
pub const right = turned(down);
pub const pushed_right = turned(pushed_down);

/// The rows are the columns of the other one.
fn turned(comptime picture: Picture) Picture {
    comptime {
        var rows: [picture.rows[0].len][]const u8 = undefined;
        for (&rows, 0..) |*row, x| {
            var characters: [picture.rows.len]u8 = undefined;
            for (&characters, picture.rows) |*character, other| character.* = other[x];
            const done = characters;
            row.* = &done;
        }
        const done = rows;
        return .{ .rows = &done };
    }
}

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

pub const radio_on: Picture = .{ .rows = &.{
    ".....%%%%%.....",
    "...%%#####%%...",
    "..%##.....%.%..",
    ".%#%..    .....",
    ".%#.        ...",
    "%#..        .. ",
    "%#.          . ",
    "%#.          . ",
    "%#.          . ",
    "%#.          . ",
    ".%%.        . .",
    ".%..        . .",
    "..%...    .. ..",
    ".... .....  ...",
    ".....     .....",
} };

pub const radio_off: Picture = .{ .rows = &.{
    ".....%%%%%.....",
    "...%%#####%%...",
    "..%##.......%..",
    ".%#%...........",
    ".%#............",
    "%#............ ",
    "%#............ ",
    "%#............ ",
    "%#............ ",
    "%#............ ",
    ".%%.......... .",
    ".%........... .",
    "..%......... ..",
    ".... .....  ...",
    ".....     .....",
} };
