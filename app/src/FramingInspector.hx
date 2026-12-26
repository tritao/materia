package app;

import bimkit.core.Building;
import bimkit.core.Storey;
import bimkit.core.Wall;
import framingkit.FramingMachining.MachiningOperation;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SteelFraming;
import framingkit.SteelPreset;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.text.Text as Label;
import std.Exception;
import std.bytes.Bytes;
import std.fs.Files;

class FramingInspector {
  /** The most characters of a path that fit a value field in a narrow Inspector. */
  static inline var PATH_LENGTH = 22;

  static function resolved(state:ArchitectureSession):framingkit.ResolvedFraming {
    final current = state.geometry.framing;
    return current != null
      && current.building == state.plan.building ? current : new framingkit.ResolvedFraming(state.plan.building);
  }

  public static function audit(state:ArchitectureSession):framingkit.ConnectionAudit
    return new framingkit.ConnectionAudit(resolved(state));

  static function host(state:ArchitectureSession, selected:String):Null<{wall:Wall, storey:Storey}> {
    if (!selected.startsWith("hxon:")) return null;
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
    final split = selected.find(":derived:");
    if (split == null) return null;
    final id = selected.slice(split).removePrefix(":derived:");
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
      + source.getString(first.end, source.length - first.end), plan.framing));
  }

  /** A code such as `LIP_NOTCH` as words: "Lip notch". */
  static function words(code:String):String {
    if (code == "") return "";
    final next = code.indexAfter(code.startIndex());
    return code.slice(code.startIndex(), next).toUpperCase() + code.slice(next).toLowerCase().replace("_", " ");
  }

  /** The end of a path, which tells its neighbours apart, in whole segments where they fit. */
  static function pathEnd(path:String):String {
    if (path.codePointCount() <= PATH_LENGTH) return path;
    final room = PATH_LENGTH - 1;
    var tailStart = path.endIndex();
    for (_ in 0...room) tailStart = path.indexBefore(tailStart);
    final slash = path.find("/", tailStart);
    return "…" + path.slice(slash == null ? tailStart : slash);
  }

  /** A length to 0.1 mm, for reading; the machining export has the exact one. */
  static function tenths(value:Float):String return "" + Math.round(value * 10) / 10;

  /** Where an operation is on its member and its size, short enough for a value field. */
  static function operationText(op:MachiningOperation):String {
    final station = tenths(op.station) + " mm";
    final length = op.length, diameter = op.diameter, step = op.step;
    if (diameter != null) return station + " · Ø " + tenths(diameter) + " mm";
    if (length == null) return station;
    return station + " · " + tenths(length) + (step == null ? " mm long" : " × " + tenths(step) + " mm");
  }

  public static function appendProperties(state:ArchitectureSession, selected:String,
      result:Array<PropertyDescriptor>):Void {
    final parent = host(state, selected);
    if (parent != null || floorHost(state, selected) != null || roofHost(state, selected) != null) {
      final audit = FramingInspector.audit(state);
      // The value is the short answer; the description wraps, so it holds the whole sentence.
      function note(key:String, label:String, value:String, description:String):Void {
        final options = new PropertyDescriptorOptions {
          category = "Connection audit",
          description,
          readOnly = true,
          recordHistory = false
        };
        result.push(new PropertyDescriptor("steel." + key, label, PropertyType.Text, () -> PropertyValue.Text(value),
          (_, _) -> {}, options));
      }
      note("audit", "Building connections", audit.errors + " errors · " + audit.reviews + " reviews", audit.summary());
      final hostId = ArchitectureGeometry.sourceId(selected);
      final parts = selected.split(":derived:");
      final key = parts.length > 1 ? hostId + "/" + parts[1] : "";
      final finding = audit.findings.find(row -> key == ""
        ? (row.host == hostId || row.host.startsWith(hostId + "/cassette/")) && row.severity != "info"
        : row.host + "/" + row.member == key || row.connection == key);
      if (finding != null) note("connection", "First finding", words(finding.code), finding.detail);
    }
    if (!selected.contains(":derived:")) {
      if (parent == null) return;
      final wall = parent.wall;
      final block = state.plan.wallBlock(wall.id);
      final field = block?.field("steelPreset");
      final options = new PropertyDescriptorOptions {category = "Steel framing", recordHistory = false,
        readOnly = block == null || state.draft != state.accepted || (field != null && switch field.expression {
          case Text(_): false;
          default: true;
        })};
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
      final rail = new PropertyDescriptorOptions {category = "Steel framing", recordHistory = false};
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
        final fit = new PropertyDescriptorOptions {category = "Steel framing", recordHistory = false};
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
    function append(key:String, label:String, value:String, ?description:String):Void {
      final options = new PropertyDescriptorOptions {
        category = "Steel machining",
        description,
        readOnly = true,
        recordHistory = false
      };
      result.push(new PropertyDescriptor("steel." + key, label, PropertyType.Text, () -> PropertyValue.Text(value),
        (_, _) -> {}, options));
    }
    // A shortened path is given in full below its field.
    function appendPath(key:String, label:String, path:String):Void {
      final shown = pathEnd(path);
      append(key, label, shown, shown == path ? null : path);
    }
    if (entry == null) {
      if (parent == null) return;
      final key = selected.removePrefix("hxon:").replace(":derived:", "/");
      final row = resolved(state).walls.find(r -> r.wall.id == parent.wall.id);
      if (row == null) return;
      final pin = row.rivets.find(p -> p.id == key);
      if (pin == null) return;
      appendPath("fastener", "Fastener ID", pin.id);
      append("diameter", "Diameter", pin.spec().diameter + " mm");
      append("grip", "Grip", Math.round(pin.grip() * 1000) / 1000 + " mm");
      appendPath("first", "First member", parent.wall.id + "/" + pin.first);
      appendPath("second", "Second member",
        (pin.secondHost == "" ? parent.wall.id : pin.secondHost) + "/" + pin.second);
      return;
    }
    append("member", "Member ID", entry.member.component.id);
    append("mark", "Member mark", entry.member.mark());
    if (entry.member.bayEnd != "" && entry.member.panel != "eave") append("bay-end", "Bay end", entry.member.bayEnd);
    append("profile", "Profile", entry.member.profile);
    append("length", "Cut length", Math.round(entry.member.length * 1000) / 1000 + " mm");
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
    final numbers:Map<String, Int> = [];
    for (i => op in entry.operations) {
      final kind:String = op.kind;
      final number = (numbers.get(kind) ?? 0) + 1;
      numbers.set(kind, number);
      final repeated = entry.operations.count(other -> other.kind == op.kind) > 1;
      final notes:Array<String> = [];
      if (op.lead != null) notes.push("Lead " + tenths(op.lead) + " mm");
      if (op.reversed) notes.push("Reversed");
      append("operation." + i, words(kind) + (repeated ? " " + number : ""), operationText(op),
        notes.length == 0 ? null : notes.join(" · "));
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
    final dialogs = files;
    final exports = state.sheets;
    if (exports.exporting) actions.push(new Keyed("framing-exporting", new Label(exports.exportLabel)));
    // The short text fits a narrow Inspector; the full name is read out, and titles the file dialog. A worker calls
    // `csv`, so it uses only its argument.
    function export(key:String, text:String, label:String, filename:String, csv:Building->String):Void {
      actions.push(new Keyed(key, new Button(text, null, () -> {
        if (exports.exporting) return;
        if (state.draft != state.accepted) {
          state.reportFramingStatus("Apply the HXON draft before exporting.");
          return;
        }
        final plan = state.plan;
        dialogs.chooseExport(label, filename, (path, error) -> {
          if (exports.exporting) return;
          if (error != null) state.reportFramingStatus(error);
          else if (path != null) {
            if (state.plan != plan || state.draft != state.accepted) {
              state.reportFramingStatus("The building changed. Start the export again.");
              return;
            }
            state.reportFramingStatus("");
            final source = state.accepted;
            exports.export(dialogs, "Exporting framing…", () -> saveCsv(source, path, csv), result -> switch result {
              case Ok():
                state.reportFramingStatus("Saved " + path
                  + (state.plan == plan ? "" : ". It does not have your later changes."));
              case Err(reason): state.reportFramingStatus("Export failed: " + reason);
            });
          }
        });
      }, enabled: !exports.exporting, accessibilityLabel: label)));
    }
    export("framing-audit", "Export audit", "Export connection audit", "connection-audit.csv",
      building -> new framingkit.ConnectionAudit(new framingkit.ResolvedFraming(building)).csv());
    export("framing-cuts", "Export cut list", "Export cut list", "framing-cuts.csv",
      building -> SteelFraming.cutList(building));
    export("framing-export", "Export machining", "Export machining CSV", "framing-machining.csv",
      building -> SteelFraming.machiningSchedule(building));
    if (parent == null || hasCore) export("framing-takeoff", "Export takeoff", "Export material takeoff",
      "framing-materials.csv", building -> framingkit.WallSheathing.takeoff(building));
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function saveCsv(source:String, path:String, csv:Building->String):Result<Void, String> {
    try {
      final plan = archkit.Plan.load(source, framingkit.authoring.FramingAuthoring.extension())?;
      return switch Files.writeAtomicText(path, csv(plan.building)) {
        case Ok(): Ok();
        case Err(error): Err(error.describe());
      }
    } catch (error:Exception) {
      return Err(error.message);
    }
  }
}
