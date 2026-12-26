//! How one gets from one workspace to another, and where the name of it appears.

const common = @import("common.zig");
const host_zig = @import("host.zig");
const settings = @import("settings.zig");
const ui = @import("ui");
const c = common.c;
const N_ = common.N_;
const Widget = ui.Widget;

export fn InitWorkspace(parent: ?*anyopaque) *c.Panel {
    return host_zig.Section(Workspace).add(parent);
}

const Workspace = struct {
    cycles: *Widget,
    /// Windows can be dragged to another workspace.
    links: *Widget,
    creates: *Widget,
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
        workspace.cycles = try group.addSwitch(group.at(75, 26, 410, 34), N_("Wrap to the first workspace from the last workspace"));
        try group.addImage(group.at(10, 12, 60, 60), "cycleworkspaces");
        workspace.links = try group.addSwitch(group.at(75, 73, 410, 34), N_("Switch workspaces while dragging windows"));
        try group.addImage(group.at(10, 77, 60, 40), "dontlinkworkspaces");
        workspace.creates = try group.addSwitch(group.at(75, 115, 410, 34), N_("Automatically create new workspaces"));
        try group.addImage(group.at(10, 123, 60, 20), "advancetonewworkspace");
        _ = try host.panel.addLabel(group.at(75, 161, 275, 30), .{ .text = common.tr("Position of workspace name display"), .font = host.font, .wrap = true });
        try group.addImage(group.at(10, 156, 60, 40), "workspacename");
        var items: [positions.len]ui.PopUp.Item = undefined;
        for (&items, positions) |*item, position| item.* = .{ .text = common.tr(position[1]) };
        workspace.position = try host.panel.addPopUp(group.at(350, 166, 125, 20), .{ .font = host.font, .items = &items }, null);
    }

    pub fn load(workspace: *Workspace) error{OutOfMemory}!void {
        workspace.links.setSelected(!settings.boolean("DontLinkWorkspaces"));
        workspace.cycles.setSelected(settings.boolean("CycleWorkspaces"));
        workspace.creates.setSelected(settings.boolean("AdvanceToNewWorkspace"));
        const wanted = settings.string("WorkspaceNameDisplayPosition") orelse "center";
        workspace.position.choose(for (positions, 0..) |position, i| {
            if (settings.eql(position[0], wanted)) break i;
        } else 1);
    }

    pub fn store(workspace: *Workspace) void {
        settings.setBoolean("DontLinkWorkspaces", !workspace.links.isSelected());
        settings.setBoolean("CycleWorkspaces", workspace.cycles.isSelected());
        settings.setBoolean("AdvanceToNewWorkspace", workspace.creates.isSelected());
        settings.setString("WorkspaceNameDisplayPosition", positions[workspace.position.choice()][0]);
    }
};
