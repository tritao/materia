package app;

import bimkit.core.Wall;
import bimkit.core.Storey;
import framingkit.SteelFraming;
import framingkit.SteelPreset;
import std.bytes.Bytes;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import framingkit.FramingMachining.MemberSchedule;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import std.fs.Files;
import std.fs.Path;

class FramingInspector {
  static function resolved(state:ArchitectureSession):framingkit.ResolvedFraming {
    final current = state.geometry.framing;
    return current != null
      && current.building == state.plan.building ? current : new framingkit.ResolvedFraming(state.plan.building);
  }

  public static function audit(state:ArchitectureSession):framingkit.ConnectionAudit
    return new framingkit.ConnectionAudit(resolved(state));

  static function host(state:ArchitectureSession, selected:String):Null<{wall:Wall, storey:Storey}> {
    if (!selected.startsWith("hxd:")) return null;
    final id = ArchitectureGeometry.sourceId(selected);
    for (storey in state.plan.building.storeys)
      for (wall in storey.walls)
        if (wall.id == id && wall.assembly.wallContribution == SteelFraming.ID)
          return {wall: wall, storey: storey};
    return null;
  }

  static function floorHost(state:ArchitectureSession, selected:String):Null<bimkit.core.Slab> {
    final id = ArchitectureGeometry.sourceId(selected);
    for (level in state.plan.building.storeys) for (panel in level.horizontalPanels())
      if (panel.id == id && panel.floorProfile != "") return panel;
    return null;
  }

  static function roofHost(state:ArchitectureSession, selected:String):Null<bimkit.core.Roof> {
    final id = ArchitectureGeometry.sourceId(selected);
    return state.plan.building.roofs.find(r -> r.spec.id == id && r.spec.cassettePattern != "");
  }

  public static function member(state:ArchitectureSession, selected:String):Null<MemberSchedule> {
    final parent = host(state, selected);
    final split = selected.indexOf(":derived:");
    if (split < 0) return null;
    final id = selected.substr(split + ":derived:".length);
    final building = state.plan.building;
    final connected = framingkit.ResolvedFraming.connected(building)
      ? resolved(state) : null;
    if (parent == null) {
      final roof = roofHost(state, selected);
      if (roof != null && connected != null) for (unit in connected.cassettes) if (unit.roof.spec.id == roof.spec.id) {
        final prefix = "cassette/" + unit.index + "/";
        if (id.startsWith(prefix)) return unit.schedule.find(e -> prefix + e.member.component.id == id);
      }
      final panel = floorHost(state, selected);
      if (panel != null && connected != null) for (floor in connected.floors) if (floor.panel.id == panel.id)
        return floor.schedule.find(e -> e.member.component.id == id);
      return panel == null ? null : framingkit.FloorFraming.machining(panel).find(e -> e.member.component.id == id);
    }
    if (connected != null) for (run in connected.walls) if (run.wall.id == parent.wall.id)
      return run.schedule.find(entry -> entry.member.component.id == id);
    return SteelFraming.machining(parent.wall, parent.storey,
      head: framingkit.SteelRoofHead.resolve(state.plan.building, parent.wall,
      parent.storey)).find(entry -> entry.member.component.id == id);
  }

  public static function setPreset(state:ArchitectureSession, wallId:String, profile:String,
      name:String = "steelPreset"):Bool {
    final plan = state.plan;
    final block = plan.wallBlock(wallId);
    if (block == null) return false;
    final field = block.field(name);
    if (field != null) {
      final target = block.id;
      if (target == null) return false;
      state.write(target, name, Text(profile));
      return state.message == "";
    }
    final source = Bytes.ofString(plan.binding.document.source);
    final first = block.fields[0];
    final literal = std.json.Json.print(Text(profile));
    return state.create(archkit.Plan.load(source.getString(0, first.end) + ' $name = $literal'
      + source.getString(first.end, source.length - first.end)));
  }

  public static function appendProperties(state:ArchitectureSession, selected:String,
      result:Array<PropertyDescriptor>):Void {
    final parent = host(state, selected);
    if (parent != null || floorHost(state, selected) != null || roofHost(state, selected) != null) {
      final audit = FramingInspector.audit(state);
      final options = new PropertyDescriptorOptions();
      options.category = "Connection audit";
      options.readOnly = true;
      options.recordHistory = false;
      result.push(new PropertyDescriptor("steel.audit", "Building connections", PropertyType.Text,
        () -> PropertyValue.Text(audit.summary()), (_, _) -> {}, options));
      final hostId = ArchitectureGeometry.sourceId(selected);
      final parts = selected.split(":derived:");
      final key = parts.length > 1 ? hostId + "/" + parts[1] : "";
      final finding = audit.findings.find(row -> key == ""
        ? (row.host == hostId || row.host.startsWith(hostId + "/cassette/")) && row.severity != "info"
        : row.host + "/" + row.member == key || row.connection == key);
      if (finding != null) {
        final summary = finding.code + " · " + finding.detail;
        result.push(new PropertyDescriptor("steel.connection", "First finding", PropertyType.Text,
          () -> PropertyValue.Text(summary), (_, _) -> {}, options));
      }
    }
    if (selected.indexOf(":derived:") < 0) {
      if (parent == null) return;
      final wall = parent.wall;
      final block = state.plan.wallBlock(wall.id);
      final field = block?.field("steelPreset");
      final options = new PropertyDescriptorOptions();
      options.category = "Steel framing";
      options.recordHistory = false;
      options.readOnly = block == null || state.draft != state.accepted || (field != null && switch field.expression {
        case Text(_): false;
        default: true;
      });
      for (preset in SteelPreset.studs()) if (wall.assembly.coreThickness > 0
        ? preset.web == (wall.assembly.coreThickness == 153 ? 150 : wall.assembly.coreThickness) : preset.web
        <= wall.assembly.thickness)
        options.options.push(new PropertyOption(preset.profile, preset.profile));
      options.commit = (_, value, _) -> switch value {
        case Enum(profile) if (setPreset(state, wall.id, profile)): Applied;
        default: Rejected(state.message);
      };
      result.push(new PropertyDescriptor("steel.preset", "Stud profile", PropertyType.Enum,
        () -> PropertyValue.Enum(SteelFraming.preset(wall).profile), (_, _) -> {}, options));
      final rail = new PropertyDescriptorOptions();
      rail.category = "Steel framing";
      rail.recordHistory = false;
      final trackField = block?.field("steelTrack");
      rail.readOnly = block == null || state.draft != state.accepted
        || (trackField != null && switch trackField.expression {
          case Text(_): false;
          default: true;
        });
      final stud = SteelFraming.preset(wall);
      for (s in SteelPreset.catalog()) if (SteelPreset.compatible(stud, s) && s.web <= wall.assembly.thickness
        && (wall.assembly.coreThickness == 0 || wall.assembly.coreThickness == s.web))
        rail.options.push(new PropertyOption(s.profile, s.profile));
      rail.commit = (_, value, _) -> switch value {
        case Enum(profile) if (setPreset(state, wall.id, profile == stud.profile ? "" : profile, "steelTrack"))
          : Applied;
        default: Rejected(state.message);
      };
      result.push(new PropertyDescriptor("steel.track", "Track profile", PropertyType.Enum,
        () -> PropertyValue.Enum(SteelFraming.track(wall).profile), (_, _) -> {}, rail));
      if (wall.owner != "" && wall.neighbor == "") {
        final plan = state.plan;
        final fit = new PropertyDescriptorOptions();
        fit.category = "Steel framing";
        fit.recordHistory = false;
        final roofField = block?.field("steelRoofHead");
        final automatic = plan.building.roofs.exists(r -> r.spec.form == "mono" && r.spec.cassettePattern != ""
          && r.heads.exists(wall.id)) && framingkit.SteelRoofHead.resolve(plan.building, wall, parent.storey) != null;
        fit.readOnly = automatic || state.draft != state.accepted || (roofField != null && switch roofField.expression {
          case Boolean(_): false;
          default: true;
        });
        fit.commit = (_, value, _) -> switch value {
          case Bool(enabled) if (plan == state.plan):
            state.create(archkit.Authoring.fitSteelToRoof(plan, wall, enabled)) ? Applied : Rejected(state.message);
          default: Rejected("Select the current steel wall");
        };
        result.push(new PropertyDescriptor("steel.roofHead",
          automatic ? "Fit steel to roof (automatic)" : "Fit steel to roof", PropertyType.Bool,
          () -> PropertyValue.Bool(automatic || wall.steelRoofHead), (_, _) -> {}, fit));
      }
      return;
    }
    final entry = member(state, selected);
    function append(key:String, label:String, value:String):Void {
      final options = new PropertyDescriptorOptions();
      options.category = "Steel machining";
      options.readOnly = true;
      options.recordHistory = false;
      result.push(new PropertyDescriptor("steel." + key, label, PropertyType.Text, () -> PropertyValue.Text(value),
        (_, _) -> {}, options));
    }
    if (entry == null) {
      if (parent == null) return;
      final key = selected.substr(4).replace(":derived:", "/");
      final row = resolved(state).walls.find(r -> r.wall.id == parent.wall.id);
      if (row == null) return;
      final pin = row.rivets.find(p -> p.id == key);
      if (pin == null) return;
      append("fastener", "Fastener ID", pin.id);
      append("diameter", "Diameter", pin.spec().diameter + " mm");
      append("grip", "Grip", pin.grip() + " mm");
      append("first", "First member", parent.wall.id + "/" + pin.first);
      append("second", "Second member", (pin.secondHost == "" ? parent.wall.id : pin.secondHost) + "/" + pin.second);
      return;
    }
    append("member", "Member ID", entry.member.component.id);
    append("mark", "Member mark", entry.member.mark());
    if (entry.member.bayEnd != "" && entry.member.panel != "eave") append("bay-end", "Bay end", entry.member.bayEnd);
    append("profile", "Profile", entry.member.profile);
    append("length", "Cut length", entry.member.length + " mm");
    final piece = entry.member.sheetPiece;
    if (piece != null) {
      append("strip", "Nominal strip width", Math.round(piece.blank * 1000) / 1000 + " mm");
      if (entry.member.panel == "eave") append("bearing", "Bearing wall", entry.member.bayEnd);
      if (piece.fold > 0) append("fold", "Inside fold", Math.round(piece.fold * 1000) / 1000 + "°");
      if (piece.bevel > 0) append("bevel", "Long edge bevel", Math.round(piece.bevel * 1000) / 1000 + "°");
    }
    function degrees(slope:Float):String return Math.round(Math.atan(slope) * 18000 / Math.PI) / 100 + "°";
    if (entry.member.trackSlope != 0) append("trackAngle", "Track angle", degrees(entry.member.trackSlope));
    if (entry.member.headSlope != 0) append("headAngle", "Head cut angle", degrees(entry.member.headSlope));
    append("flipped", "Flipped", entry.member.flipped ? "Yes" : "No");
    for (i in 0...entry.operations.length) {
      final op = entry.operations[i];
      final details = [op.station + " mm"];
      if (op.length != null) details.push("length " + op.length + " mm");
      if (op.diameter != null) details.push("diameter " + op.diameter + " mm");
      if (op.step != null) details.push("step " + op.step + " mm");
      if (op.lead != null) details.push("lead " + op.lead + " mm");
      if (op.bore != null) details.push(op.bore.id);
      if (op.reversed) details.push("reversed");
      final kind:String = op.kind;
      append("operation." + i, kind, details.join(" · "));
    }
  }

  public static function appendActions(state:ArchitectureSession, selected:String, actions:Array<Keyed>,
      files:Null<SceneFileDialogs>):Void {
    final parent = host(state, selected);
    var hasCore = false;
    if (parent != null) {
      final wall = parent.wall;
      final wallId = wall.id;
      final detailed = state.detailedFramingWall == wallId;
      hasCore = wall.assembly.coreThickness > 0;
      if (detailed || hasCore || wall.machining != null || wall.openings.exists(opening -> opening.sill > 0))
        actions.push(new Keyed("framing-detail", new Button(detailed ? "Nominal framing" : "Show machining", null,
          () -> state.showFramingDetail(detailed ? null : wallId))));
    } else if (floorHost(state, selected) == null && roofHost(state, selected) == null) return;
    if (files == null) return;
    function export(key:String, label:String, filename:String, csv:bimkit.core.Building->String):Void {
      actions.push(new Keyed(key, new Button(label, null, () -> {
        if (state.draft != state.accepted) {
          state.reportFramingStatus("Apply the HXD draft before exporting.");
          return;
        }
        final plan = state.plan;
        files?.chooseExport(label, filename, (path, error) -> {
          if (error != null) state.reportFramingStatus(error);
          else if (path != null) {
            if (state.plan != plan || state.draft != state.accepted) {
              state.reportFramingStatus("The building changed. Start the export again.");
              return;
            }
            switch Files.writeAtomicText(Path.of(path), csv(plan.building)) {
              case Ok(_): state.reportFramingStatus("Saved " + path);
              case Err(failure): state.reportFramingStatus("Export failed: " + failure);
            }
          }
        });
      })));
    }
    export("framing-audit", "Export connection audit", "connection-audit.csv",
      building -> new framingkit.ConnectionAudit(new framingkit.ResolvedFraming(building)).csv());
    export("framing-cuts", "Export cut list", "framing-cuts.csv", building -> SteelFraming.cutList(building));
    export("framing-export", "Export machining CSV", "framing-machining.csv",
      building -> SteelFraming.machiningSchedule(building));
    if (parent == null || hasCore) export("framing-takeoff", "Export material takeoff",
      "framing-materials.csv", building -> framingkit.WallSheathing.takeoff(building));
  }
}
