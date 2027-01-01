package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** The context strip of the element tools: roofs, structure, stairs, openings, fittings, services and rooms. */
internal class PlanElementToolbar {
  public static function roofControls(state:ArchitectureSession, session:DocumentSessionSurface,
      level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = PlanToolbars.selectStyle(112.0);
    final current = state.plan.building.roofs.find(r -> r.spec.level == level.id);
    final form = current == null ? "" : current.spec.form;
    final ridge = current == null ? "x" : current.spec.ridge;
    final levelId = level.id;
    final pitch = current == null ? 0 : current.spec.pitch;
    final thickness = current == null ? 200 : current.spec.thickness;
    final overhang = current == null ? 400 : current.spec.overhang;
    function saveRoof(editor:ArchitectureSession, kind:String, axis:String):Void {
      final slope = materia.arch.RoofEdit.pitchFor(kind, pitch);
      if (editor.create(materia.arch.RoofEdit.save(editor.plan, levelId, kind, axis, slope, thickness, overhang))) {
        for (saved in editor.plan.building.roofs) {
          if (saved.spec.level == levelId) {
            _ = session.sceneSurface.select("hxon:" + saved.spec.id);
            break;
          }
        }
      }
    }
    final forms = [
      SelectOption<String>("flat", "Flat", "flat"),
      SelectOption<String>("mono", "Mono", "mono"),
      SelectOption<String>("gable", "Gable", "gable"),
      SelectOption<String>("hip", "Hip", "hip")
    ];
    if (current == null) forms.unshift(SelectOption<String>("add", "Add roof", ""));
    controls.push(Keyed("roofType", Select<String>(forms, form, kind -> {
      if (kind != "") saveRoof(state, kind, ridge);
    }, picker, accessibilityLabel: "Roof form")));
    if (current != null) {
      final roofId = current.spec.id;
      if (form == "mono"
        || form == "gable") {
        controls.push(Keyed("ridge", Button("Ridge " + ridge.toUpperCase(),
          null, () -> saveRoof(state, form, ridge == "x" ? "y" : "x"),
          accessibilityLabel: "Turn roof ridge, now along " + ridge.toUpperCase())));
      }
      controls.push(Keyed("inspectRoof", Button("Edit", null, () -> {
        _ = session.sceneSurface.select("hxon:" + roofId);
      }, accessibilityLabel: "Edit roof")));
      final picked = ArchitectureGeometry.sourceId(session.sceneSurface.selectedId);
      {
        final framed = current.spec.cassettePattern != "";
        final kinds = framed ? ["Skylight", "Chimney"] : ["Skylight", "Chimney", "Vent", "Pipe"];
        if (!framed && form != "flat") kinds.insert(1, "Dormer");
        final choices = [SelectOption<String>("add", state.roofPlacement == "" ? "+ Opening" : "Cancel", "")];
        for (kind in kinds) choices.push(SelectOption<String>(kind, kind, kind));
        controls.push(Keyed("placeOpening", Select<String>(choices, state.roofPlacement,
          kind -> state.roofPlacement = kind, PlanToolbars.selectStyle(128.0),
          accessibilityLabel: "Place roof opening")));
      }
      if (current.spec.penetrations.exists(p -> p.id == picked)) {
        controls.push(Keyed("removePenetration", Button("Remove opening", null, () -> {
          if (state.create(materia.arch.RoofEdit.removePenetration(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.dormers.exists(d -> d.id == picked)) {
        controls.push(Keyed("removeDormer", Button("Remove dormer", null, () -> {
          if (state.create(materia.arch.RoofEdit.removeDormer(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.skylights.exists(s -> s.id == picked)) {
        controls.push(Keyed("removeSkylight", Button("Remove light", null, () -> {
          if (state.create(materia.arch.RoofEdit.removeSkylight(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else {
        controls.push(Keyed("deleteRoof", Button("Delete", null, () -> {
          _ = state.create(materia.arch.RoofEdit.remove(state.plan, roofId));
        }, accessibilityLabel: "Delete roof")));
      }
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function beamControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final field = PlanToolbars.selectStyle(88.0);
    for (item in sizeField("beamWidth", "Beam width in mm or metres", "Width", state.beamWidthInput, field, tokens))
      controls.push(item);
    for (item in sizeField("beamDepth", "Beam depth in mm or metres", "Depth", state.beamDepthInput, field, tokens))
      controls.push(item);
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function stairControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = PlanToolbars.selectStyle(112.0);
    final field = PlanToolbars.selectStyle(60.0);
    final layouts = ["straight", "l-left", "l-right", "u-left", "u-right"];
    final names = ["Straight", "L left", "L right", "U left", "U right"];
    controls.push(Keyed("layout", Select<String>([for (i in 0...layouts.length)
      SelectOption<String>(layouts[i], names[i], layouts[i])], state.stairLayout, value -> {
        state.stairLayout = value;
        if (value == "straight" && state.stairStyle.startsWith("wind")) state.stairStyle = "solid";
      }, picker, accessibilityLabel: "Stair layout")));
    final construction = PlanToolbars.selectStyle(156.0);
    final styles = [
      SelectOption<String>("solid", "Solid", "solid"),
      SelectOption<String>("rails", "Rails", "rails"),
      SelectOption<String>("open", "Open + rails", "open")
    ];
    if (state.stairLayout != "straight") {
      styles.push(SelectOption<String>("wind", "Winders", "wind"));
      styles.push(SelectOption<String>("wind-open", "Winders + rails", "wind-open"));
    }
    controls.push(Keyed("stairStyle", Select<String>(styles, state.stairStyle,
      value -> state.stairStyle = value, construction, accessibilityLabel: "Stair construction")));
    for (item in sizeField("stairWidth", "Stair width in mm or metres", "Width", state.stairWidthInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(Keyed("stairRisers", TextField(state.stairRisers, value -> state.stairRisers = value,
      field, "Riser count (blank for automatic)", placeholder: "Auto")));
    for (item in sizeField("stairHeadroom", "Headroom in mm or metres", "Clear", state.stairHeadroomInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function columnControls(state:ArchitectureSession, level:materia.bim.core.Storey,
      tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final floors = PlanToolbars.selectStyle(128.0);
    final field = PlanToolbars.selectStyle(76.0);
    final tops = [for (l in state.plan.levels) if (l.elevation >= level.elevation)
      SelectOption<String>(l.id, "To " + l.label, l.id)];
    controls.push(Keyed("columnTop", Select<String>(tops, state.topStorey(),
      id -> state.columnTop = id, floors, accessibilityLabel: "Top storey (inclusive)")));
    for (item in sizeField("columnWidth", "Column width in mm or metres", "Width", state.columnWidthInput, field,
      tokens)) {
      controls.push(item);
    }
    for (item in sizeField("columnDepth", "Column depth in mm or metres", "Depth", state.columnDepthInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function openingControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final door = state.tool == "Door";
    final current = door ? state.doorType : state.windowType;
    final options:Array<SelectOption<String>> = [];
    var found = false;
    for (spec in materia.arch.OpeningSpec.choices(state.plan, door)) {
      final id = spec.typeId;
      if (current == id) found = true;
      final name = spec.name + (id == "" ? "" : " #" + id);
      options.push(SelectOption<String>(id == "" ? ":individual" : id,
        name + " · " + spec.width + "×" + spec.height + (door ? "" : " sill " + spec.sill), id));
    }
    if (!found) options.push(SelectOption<String>(":missing", "Missing type #" + current, current));
    controls.push(Keyed("place-" + state.tool, Select<String>(options, current,
      id -> state.chooseOpening(door, id), PlanToolbars.selectStyle(230.0),
      accessibilityLabel: state.tool + " type in mm")));
    controls.push(Keyed("quantityLabel", Text("Qty")));
    controls.push(Keyed("quantity", TextField(state.openingQuantity,
      value -> state.openingQuantity = value, PlanToolbars.selectStyle(46.0),
      "Opening count, 2 or more for equal spacing",
      placeholder: "1")));
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  /** The names differ from those of the Inspector, which shows the selected wall's run beside this strip. */
  public static function cabinetControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final cabinets = BimCapabilities.cabinets(state.workbenches)?.placementSettings(state);
    if (cabinets == null) return [PlanToolbars.finish(state)];
    controls.push(Keyed("cabinetCountLabel", Text("Count")));
    controls.push(Keyed("cabinetCount", TextField(cabinets.countText, value -> cabinets.countText = value,
      PlanToolbars.selectStyle(46.0), "Number of cabinets to place", placeholder: "3")));
    controls.push(Keyed("cabinetSide", Select<String>([
      SelectOption<String>("positive", "Positive side", "positive"),
      SelectOption<String>("negative", "Negative side", "negative")
    ], cabinets.side, value -> cabinets.side = value, PlanToolbars.selectStyle(130.0),
      accessibilityLabel: "Side of the wall for cabinets")));
    controls.push(Keyed("cabinetFlip", Button("Flip side", null, () -> flipCabinets(state))));
    PlanToolbars.pushRemove(controls, state);
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  /** Flips the run on the selected wall, which is the one just placed, and the side of the next one. */
  static function flipCabinets(state:ArchitectureSession):Void {
    final cabinets = BimCapabilities.cabinets(state.workbenches)?.placementSettings(state);
    if (cabinets == null) return;
    final level = state.plan.levels[state.floorIndex];
    final run = PlanHandles.cabinetHost(level, state.currentScene().selectedId)?.cabinetRun;
    if (run == null) {
      cabinets.side = cabinets.side == "positive" ? "negative" : "positive";
    } else if (state.create(materia.arch.CabinetEdit.flipSide(state.plan, run.id))) {
      cabinets.side = run.positiveSide ? "negative" : "positive";
    }
  }

  public static function serviceControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final service = state.serviceTool;
    final points = service.draft(state).length;
    controls.push(Keyed("serviceSystem", Select<String>([
      for (s in ServiceToolState.SYSTEMS) SelectOption<String>(s.id, s.name, s.id)
    ], service.system, value -> service.choose(value), PlanToolbars.selectStyle(130.0),
      accessibilityLabel: "Service system")));
    controls.push(Keyed("serviceDiameterLabel", Text("Ø mm")));
    controls.push(Keyed("serviceDiameter", TextField(service.diameterText, value -> service.diameterText = value,
      PlanToolbars.selectStyle(56.0), "Diameter in mm")));
    controls.push(Keyed("serviceElevationLabel", Text("Height mm")));
    controls.push(Keyed("serviceElevation", TextField(service.elevationText, value -> service.elevationText = value,
      PlanToolbars.selectStyle(64.0), "Height above the floor in mm")));
    controls.push(Keyed("serviceFinish",
      Button("Finish route", null, () -> service.finish(state), points >= 2, ButtonVariant.Primary)));
    controls.push(Keyed("serviceClear", Button("Clear", null, () -> {
      service.clear();
      state.reportPreviewError("");
    }, points > 0)));
    if (points == 0) PlanToolbars.pushRemove(controls, state);
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function promoteControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    controls.push(Keyed("roomName", TextField(state.roomName, value -> state.roomName = value,
      PlanToolbars.selectStyle(180.0), "Room name", placeholder: "Room name")));
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function wallControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = PlanToolbars.selectStyle(112.0);
    for (item in sizeField("length", "Wall length in mm or metres", "Length mm", state.wallLengthInput,
      PlanToolbars.selectStyle(100.0), tokens)) {
      controls.push(item);
    }
    final choices = [for (a in state.plan.binding.value.assembly)
      SelectOption<String>(a.header.id ?? "", a.header.labels[0], a.header.id ?? "")];
    if (choices.length > 0) {
      controls.push(Keyed("assembly", Select<String>(choices, state.wallAssembly,
        id -> state.wallAssembly = id, picker, accessibilityLabel: "Wall assembly")));
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function roomControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (state.tool == "Room") {
      for (preset in RoomPresets.ALL) {
        final about = preset.custom() ? "Custom room: draw or type any size"
          : preset.name + " preset: click for " + preset.width + " × " + preset.depth + " mm, or drag any size";
        controls.push(Keyed("preset-" + preset.use, PlanToolbars.toolbarButton(preset.name, null, about,
          () -> state.chooseRoomPreset(preset), state.roomPreset.use == preset.use)));
      }
    }
    final field = PlanToolbars.selectStyle(90.0);
    for (item in sizeField("width", "Width in mm or metres", "Width mm", state.roomWidthInput, field, tokens))
      controls.push(item);
    for (item in sizeField("depth", "Depth in mm or metres", "Depth mm", state.roomDepthInput, field, tokens))
      controls.push(item);
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function polygonControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    // A level that cannot take a polygon says so above, and has no outline to count or close.
    if (PlanToolbars.missing(state, state.tool) == null) {
      final corners = state.polygonDraft.length;
      controls.push(Keyed("corners", Text(corners + (corners == 1 ? " corner" : " corners"))));
      controls.push(Keyed("closePolygon",
        Button("Close polygon", null, () -> state.closePolygon(), corners >= 3, ButtonVariant.Primary)));
    }
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  public static function removeControls(state:ArchitectureSession, level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (state.plan.levels.length <= 1) return controls;
    controls.push(Keyed("delete", Button("Remove level", null, () -> {
      state.create(materia.arch.Authoring.remove(state.plan, level.id));
    })));
    controls.push(PlanToolbars.finish(state));
    return controls;
  }

  static function sizeField(key:String, label:String, placeholder:String, size:SizeInput, style:LayoutStyle,
      tokens:ThemeTokens):Array<Keyed> {
    final result = [Keyed(key, TextField(size.text, value -> size.text = value, style, label,
      placeholder:))];
    final note = size.note();
    if (note != "") {
      result.push(Keyed(key + "-note", Text(note, null,
        size.mm() < 0 ? tokens.danger : tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    }
    return result;
  }
}
