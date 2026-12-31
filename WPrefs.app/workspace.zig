//! How one gets from one workspace to another, and where the name of it appears.

const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const N_ = common.N_;
const Widget = ui.Widget;

pub const Workspace = struct {
    cycles: *Widget,
    /// Windows can be dragged to another workspace.
    links: *Widget,
    creates: *Widget,
    /// Every monitor has its own.
    separates: *Widget,
    position: *Widget,

    pub const title = N_("Workspace Preferences");
    pub const description = N_("Workspace navigation features\nand workspace name display settings.");
    pub const icon = "workspace";

    /// The settings and what they are called here.
    const positions = [_][2][:0]const u8{
        .{ "none", N_("Disable") },
        .{ "center", N_("Center") },
        .{ "top", N_("Top") },
        .{ "bottom", N_("Bottom") },
        .{ "topleft", N_("Top/Left") },
        .{ "topright", N_("Top/Right") },
        .{ "bottomleft", N_("Bottom/Left") },
        .{ "bottomright", N_("Bottom/Right") },
    };

    pub fn create(workspace: *Workspace, host: *host_zig.Host) error{OutOfMemory}!void {
        const group = try host.addFrame(.{ .x = 15, .y = 8, .w = 490, .h = 210 }, N_("Workspace Navigation"));
        workspace.cycles = try group.addSwitch(group.at(75, 19, 410, 34), N_("Wrap to the first workspace from the last workspace"));
        try group.addImage(group.at(10, 6, 60, 60), "cycleworkspaces");
        workspace.links = try group.addSwitch(group.at(75, 63, 410, 34), N_("Switch workspaces while dragging windows"));
        try group.addImage(group.at(10, 67, 60, 40), "dontlinkworkspaces");
        workspace.creates = try group.addSwitch(group.at(75, 98, 410, 34), N_("Automatically create new workspaces"));
        try group.addImage(group.at(10, 109, 60, 20), "advancetonewworkspace");
        workspace.separates = try group.addSwitch(group.at(75, 132, 410, 34), N_("Separate workspaces for every monitor"));
        try group.addImage(group.at(10, 139, 60, 20), "separateworkspaces");
        _ = try host.panel.addLabel(group.at(75, 170, 275, 30), .{ .text = common.tr("Position of workspace name display"), .font = host.font, .wrap = true });
        try group.addImage(group.at(10, 165, 60, 40), "workspacename");
        var items: [positions.len]ui.PopUp.Item = undefined;
        for (&items, positions) |*item, position| item.* = .{ .text = common.tr(position[1]) };
        workspace.position = try host.panel.addPopUp(group.at(350, 175, 125, 20), .{ .font = host.font, .items = &items }, null);
    }

    pub fn load(workspace: *Workspace) error{OutOfMemory}!void {
        workspace.links.setSelected(!settings.boolean("DontLinkWorkspaces"));
        workspace.cycles.setSelected(settings.boolean("CycleWorkspaces"));
        workspace.creates.setSelected(settings.boolean("AdvanceToNewWorkspace"));
        // It is on if nobody has set it
        workspace.separates.setSelected(!settings.isSet("SeparateWorkspaces") or settings.boolean("SeparateWorkspaces"));
        const wanted = settings.string("WorkspaceNameDisplayPosition") orelse "center";
        workspace.position.choose(for (positions, 0..) |position, i| {
            if (settings.eql(position[0], wanted)) break i;
        } else 1);
    }

    pub fn store(workspace: *Workspace) void {
        settings.setBoolean("DontLinkWorkspaces", !workspace.links.isSelected());
        settings.setBoolean("CycleWorkspaces", workspace.cycles.isSelected());
        settings.setBoolean("AdvanceToNewWorkspace", workspace.creates.isSelected());
        settings.setBoolean("SeparateWorkspaces", workspace.separates.isSelected());
        settings.setString("WorkspaceNameDisplayPosition", positions[workspace.position.choice()][0]);
    }
};
