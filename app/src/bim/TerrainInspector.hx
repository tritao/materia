package app.bim;

import app.ArchitectureGeometry;
import app.ArchitectureInspector;
import app.ArchitectureSession;
import app.DraftInput;
import app.editor.HxonSchemaInspector;
import archkit.Plan;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.document.Block;

/**
 * The Inspector's view of the site: terrain, grading platforms, earthworks, survey points and drainage. The static
 * functions say how the fields of a `terrain` or `platform` block are shown, and `append` adds the site's measurements.
 */
class TerrainInspector {
  static final SITE_DRAINAGE = [
    "showRunoff",
    "cutChannels",
    "channelWidth",
    "channelDepth",
    "channelBatter"
  ];

  /**
   * Fields that are drawn on the plan or set by an import, so the Inspector does not list them. Outlets and channels are
   * stored as survey point IDs; `drainagePoints` lists them by name instead.
   */
  static final UNLISTED = [
    "drainOutlets",
    "drainChannels",
    "platformRings",
    "parcel",
    "siteBoundary",
    "surveyExclusions",
    "breaklines",
    "faces",
    "crs",
    "gridAngle",
    "buildingX",
    "buildingY",
    "buildingAngle"
  ];

  /** Slopes and batters, which are stored without a unit. */
  static final RATIOS = ["slopeX", "slopeY", "pitBatter", "platformBatter", "channelBatter"];

  final state:ArchitectureSession;
  final plan:Plan;
  final result:Array<PropertyDescriptor>;
  final inspect:(String) -> Void;

  function new(state:ArchitectureSession, result:Array<PropertyDescriptor>, inspect:(String) -> Void) {
    this.state = state;
    this.plan = state.plan;
    this.result = result;
    this.inspect = inspect;
  }

  /** What a drainage warning is about, short enough for a value field in a narrow Inspector. */
  public static function drainageSummary(kind:String):String return switch kind {
    case "disconnected": "Not connected";
    case "trappedPipe": "Pipe to low point";
    case "trapped": "Trapped runoff";
    case "crossing": "Crosses building";
    case "foundation": "Enters foundation";
    case "channelFoundation": "Cuts foundation";
    case "channelBuilding": "Enters building";
    default: "Check drainage";
  }

  public static function isRatio(name:String):Bool return RATIOS.contains(name);

  /** Whether `kind` is a block whose fields this class labels and filters. */
  public static function owns(kind:String):Bool return kind == "terrain" || kind == "platform";

  public static function isEarthwork(kind:String, name:String):Bool
    return owns(kind) && archkit.Authoring.isEarthworkOption(name);

  static function isPlatformField(name:String):Bool
    return name.startsWith("platform") || name.startsWith("wall") || (switch name {
      case "slopeX" | "slopeY": true;
      default: false;
    });

  /** Whether the site's current settings leave the field `name` of `block` out of the Inspector. */
  public static function hides(state:ArchitectureSession, block:Block, name:String):Bool {
    if (block.kind == "surveyPoint") return name == "code";
    if (!owns(block.kind)) return false;
    if (UNLISTED.contains(name)) return true;
    if (!isEarthwork(block.kind, name)) return false;
    final plan = state.plan;
    final platform = isPlatformField(name);
    final settings = plan.binding.value.terrain[0];
    if (name.startsWith("channel") && !settings.cutChannels) return true;
    // The platform can be set up first: grading the whole site may cross a channel that a platform avoids.
    if (name == "gradeLevel" && !settings.gradeSite && !settings.boundedGrade) return true;
    if (name == "earthworkStage" && plan.building.earthworks?.stages == null) return true;
    if ((name == "clearance" || name == "pitBatter") && !settings.excavate) return true;
    if (platform && !settings.boundedGrade) return true;
    if (settings.platformRings != ""
      && (switch name {
        case "platformX" | "platformY" | "platformWidth" | "platformDepth": true;
        default: false;
      })) {
      return true;
    }
    final padSpec = block.kind == "platform" ? state.activePlatform() : null;
    final footprint:Null<terrainkit.GradeFootprint> = padSpec == null
      ? plan.building.earthworks?.footprint : padSpec.shape;
    final mode = padSpec == null ? settings.platformEdge : padSpec.spec.edge;
    if ((switch name {
      case "wallBaseThickness" | "wallToe" | "wallHeel": true;
      default: false;
    })
      && !(padSpec == null ? settings.wallBase : padSpec.spec.base != null)) {
      return true;
    }
    if (name.startsWith("wall") && !(footprint?.uses("retained", mode) ?? (mode == "retained"))) return true;
    if (name == "platformBatter" && !(footprint?.uses("batter", mode) ?? (mode == "batter"))) return true;
    return false;
  }

  /** The heading for a site field, or null when the field belongs to something else. */
  public static function category(block:Block, name:String):Null<String> {
    if (SITE_DRAINAGE.contains(name)) return "Site drainage";
    if (block.kind == "platform") return block.labels[0];
    if (!isEarthwork(block.kind, name)) return null;
    return isPlatformField(name) ? "Grading platform" : "Earthworks";
  }

  public static function ratioUnit(name:String):String return name.startsWith("slope") ? "%" : "H:1V";

  /** The label of a `terrain` or `platform` field. */
  public static function label(plan:Plan, name:String):String return switch name {
    case "showRunoff": "Show runoff";
    case "cutChannels": "Cut channels";
    case "channelWidth": "Bed width";
    case "channelDepth": "Channel depth";
    case "channelBatter": "Side slope";
    case "earthworkStage": "Terrain stage";
    case "excavate": "Excavate foundations";
    case "clearance": "Working clearance";
    case "gradeSite": "Grade site";
    case "boundedGrade": "Limit to platform";
    case "platformX": "West X";
    case "platformY": "South Y";
    case "platformWidth": "Width";
    case "platformDepth": "Depth";
    case "slopeX": "Slope along X";
    case "slopeY": "Slope along Y";
    case "platformEdge": "Edge treatment";
    case "platformBatter": "Edge batter";
    case "pitBatter": "Pit batter";
    case "wallThickness": "Stem thickness";
    case "wallBase": "Wall base";
    case "wallBaseThickness": "Base thickness";
    case "wallToe": "Toe, low side";
    case "wallHeel": "Heel, high side";
    case "gradeLevel": plan.binding.value.terrain[0].boundedGrade ? "Southwest Z" : "Local grade Z";
    case "originE": "Origin east";
    case "originN": "Origin north";
    case "datum": "Building datum";
    default: "Contour interval";
  };

  /**
   * Adds the rows for the site when it is what the Inspector shows: a drainage edit in progress, the building's
   * placement, or the terrain itself. `inspect` adds the authored fields of a block. False means nothing was added.
   */
  public static function append(state:ArchitectureSession, selected:String, result:Array<PropertyDescriptor>,
      inspect:(String) -> Void):Bool {
    final inspector = new TerrainInspector(state, result, inspect);
    if (state.drainEdit != null) {
      inspector.drainagePreview();
      return true;
    }
    final site = state.plan.building.terrain;
    if (site == null) return false;
    if (state.tool == "Place") {
      inspector.placement();
      return true;
    }
    if (state.tool != "Terrain" && ArchitectureGeometry.sourceId(selected) != site.id) return false;
    inspector.terrain();
    return true;
  }

  function reading(key:String, label:String, text:String, category:String, ?description:String):Void
    result.push(HxonSchemaInspector.readOnlyRow("measure." + key, label, text, category, description));

  static function area(value:Float):String return value.roundTo(3) + " m²";

  static function volume(m3:Float):String return m3.roundTo(3) + " m³";

  function drainagePreview():Void {
    final drain = state.drainEdit;
    if (drain == null) return;
    final building = drain.preview.building;
    final flow = building.drainage;
    if (flow == null) return;
    final group = "Drainage preview";
    reading("preview.outlets", "Outlets", '${flow.outlets.length}', group);
    reading("preview.trapped", "Trapped catchment", area(flow.trappedM2), group);
    reading("preview.length", "Channel length", flow.channelM.roundTo(2) + " m", group);
    if (drain.preview.binding.value.terrain[0].cutChannels) {
      reading("preview.cut", "Channel cut",
        (building.earthworks?.channelM3 ?? 0).roundTo(3) + " m³", group);
    }
    reading("preview.count", "Warnings", '${building.drainageIssues.length}', group);
    // The value is the short answer; the description wraps, so it holds the whole sentence.
    for (i in 0...building.drainageIssues.length) {
      final issue = building.drainageIssues[i];
      reading("preview.issue." + i, "Warning " + (i + 1), drainageSummary(issue.kind), group, issue.message);
    }
  }

  /** The building's position on the site, while it is being placed. */
  function placement():Void {
    final site = plan.building.terrain;
    if (site == null) return;
    final pose = site.placement;
    function coordinate(name:String, label:String, current:Float):Void {
      final options = new PropertyDescriptorOptions {category = "Place building", unit = name == "angle" ? "°" : "mm",
        step = name == "angle" ? 1 : 100, recordHistory = false, readOnly = state.draft != state.accepted,
        commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the building again");
          return switch value {
            case Float(n):
              final change = switch name {
                case "x": archkit.Survey.place(plan, x: n);
                case "y": archkit.Survey.place(plan, y: n);
                case "angle": archkit.Survey.place(plan, angle: n);
                default: archkit.Survey.place(plan, floor: n);
              };
              state.create(change) ? Applied : Rejected(state.message);
            default: Rejected("Enter a number");
          };
        }
      };
      result.push(new PropertyDescriptor("placement." + name, label, PropertyType.Float,
        () -> PropertyValue.Float(current), (_, _) -> {}, options));
    }
    coordinate("x", "Site X", pose.easting);
    coordinate("y", "Site Y", pose.northing);
    coordinate("angle", "Rotation", pose.degrees);
    coordinate("floor", "Ground floor elevation", site.frame.datum + plan.levels[0].elevation);
    final work = plan.building.earthworks;
    if (work != null) {
      final stages = work.stages;
      if (stages != null) {
        reading("site.cut", "Total excavation",
          stages.excavationM3.roundTo(3) + " m³", "Earthworks");
      }
      if (work.outsideM2 > 0) {
        reading("site.outside", "Outside survey", area(work.outsideM2) + " excluded",
          "Earthworks");
      }
    }
  }

  function terrain():Void {
    final site = plan.building.terrain;
    if (site == null) return;
    if (state.tool == "Terrain" && site.points.exists(p -> p.id == state.surveyPoint)) inspect(state.surveyPoint);
    final selectedPad = state.tool == "Terrain" ? state.activePlatform() : null;
    inspect(selectedPad == null ? site.id : selectedPad.id);
    final source = plan.binding.value.terrain[0];
    property();
    reading("survey.rotation", "Local X from east", source.gridAngle.roundTo(3) + "°",
      "Existing terrain");
    reading("survey.crs", "Coordinate system", source.crs == "" ? "Local" : source.crs, "Existing terrain");
    final marker = source.surveyPoint.find(p -> p.header.id == state.surveyPoint);
    if (marker != null) {
      final name = marker.header.labels[0];
      final point = state.surveyPoint;
      final pinned = source.benchmark.exists(b -> b.header.labels[0] == name);
      final options = new PropertyDescriptorOptions {category = "Existing terrain", recordHistory = false,
        commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the point again");
          return switch value {
            case Bool(on): state.create(archkit.Survey.benchmark(plan, point, on))
              ? Applied : Rejected(state.message);
            default: Rejected("Choose a benchmark");
          };
        }
      };
      result.push(new PropertyDescriptor("survey.benchmark", "Check on import", PropertyType.Bool,
        () -> PropertyValue.Bool(pinned), (_, _) -> {}, options));
    }
    imports();
    if (marker != null && marker.code != "") reading("survey.code", "Point code", marker.code, "Existing terrain");
    drainage(marker != null);
    final work = plan.building.earthworks;
    if (source.cutChannels) {
      reading("site.channelCut", "Channel cut", (work?.channelM3 ?? 0).roundTo(3) + " m³",
        "Site drainage");
    }
    if (work != null) earthworks(selectedPad);
    else if (source.excavate) reading("site.empty", "Excavation", "No foundations", "Earthworks");
    reading("survey.area", "Survey area", area(site.areaM2), "Existing terrain");
    if (site.exclusions.length > 0) {
      reading("survey.holes", "Survey holes", '${site.exclusions.length}',
        "Existing terrain");
    }
    reading("survey.lines", "Breaklines", '${site.breaklines.length}', "Existing terrain");
    reading("survey.count", "Survey points", '${site.points.length}', "Existing terrain");
    reading("survey.faces", "Triangles", '${site.faces.length}', "Existing terrain");
  }

  /** The parcel's areas and the setback of each of its edges. */
  function property():Void {
    final parcel = plan.building.terrain?.parcel;
    if (parcel == null) return;
    final plot:terrainkit.Parcel = parcel;
    reading("parcel.area", "Property area", area(plot.boundary.areaM2), "Property");
    reading("parcel.buildable", "Buildable area", area(plot.buildable.areaM2), "Property");
    for (i in 0...plot.boundary.edges.length) {
      final edge = plot.boundary.edges[i];
      final dx = edge.b.x - edge.a.x, dy = edge.b.y - edge.a.y;
      final options = new PropertyDescriptorOptions {category = "Setbacks", unit = "mm", step = 100,
        recordHistory = false, readOnly = state.draft != state.accepted, commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the property again");
          return switch value {
            case Float(n): state.create(archkit.Survey.setParcel(plan, plot.boundary.rings[0], i, n))
              ? Applied : Rejected(state.message);
            default: Rejected("Enter a setback in millimetres");
          };
        }
      };
      result.push(new PropertyDescriptor("parcel.edge." + i,
        "Edge " + (i + 1) + " · " + Math.fround(Math.sqrt(dx * dx + dy * dy)) / 1000 + " m",
        PropertyType.Float, () -> PropertyValue.Float(plot.setbacks[i]), (_, _) -> {}, options));
    }
  }

  /** The survey files the terrain was read from. */
  function imports():Void {
    final source = plan.binding.value.terrain[0];
    for (recipe in source.importLandXML) {
      reading("survey.land", "Source", recipe.header.labels[0] + " (" + recipe.units + ")", "LandXML reimport");
      reading("survey.surface", "Surface", recipe.surface == "" ? "Unnamed surface" : recipe.surface,
        "LandXML reimport");
    }
    for (recipe in source.importDXF) {
      final surveyId = recipe.header.id ?? "";
      reading("survey.dxf", "DXF source", recipe.header.labels[0] + " (" + recipe.units + ")", "DXF reimport");
      final surveyBlock = plan.binding.document.byId(surveyId);
      final layerBlocks = surveyBlock == null ? [] : surveyBlock.children.filter(c -> c.kind == "dxfLayer");
      for (i in 0...recipe.dxfLayer.length) {
        final entry = recipe.dxfLayer[i];
        final name = entry.header.labels[0];
        final layerBlock = layerBlocks.find(c -> c.labels.length > 0 && c.labels[0] == name);
        if (layerBlock != null) {
          final policy = ArchitectureInspector.schemaPolicy(state, plan, (_, _, _, value) -> {
            if (state.plan != plan || state.draft != state.accepted)
              return PropertyEditResult.Rejected("Select the survey again");
            return switch value {
              case Enum(role): state.create(archkit.DxfSurvey.setRole(plan, surveyId, name, role))
                ? PropertyEditResult.Applied : PropertyEditResult.Rejected(state.message);
              default: PropertyEditResult.Rejected("Choose a layer role");
            };
          });
          policy.descriptorIdFor = (_, _, _) -> "survey.dxf." + i;
          policy.categoryFor = (_, _, _) -> "DXF reimport";
          policy.labelFor = (_, _, _, _, isFormula) -> name + (isFormula ? " (fx)" : "");
          final descriptor = HxonSchemaInspector.singleField(layerBlock, "role", policy);
          if (descriptor != null) result.push(descriptor);
        }
      }
    }
  }

  function drainage(pointSelected:Bool):Void {
    final flow = plan.building.drainage;
    if (flow == null) return;
    final issues = plan.building.drainageIssues;
    if (issues.length > 0 && state.tool == "Terrain" && state.lineIndex == -2 && state.ringIndex < 0
      && !state.editingEdges) {
      final options = new PropertyDescriptorOptions {category = "Site drainage", recordHistory = false};
      options.options.push(new PropertyOption("-1",
        "All warnings (" + issues.length + ")"));
      for (i in 0...issues.length) {
        options.options.push(new PropertyOption("" + i,
          (i + 1) + ". " + issues[i].message));
      }
      options.commit = (_, value, _) -> {
        if (state.plan != plan) return Rejected("Select the warning again");
        return switch value {
          case Enum(key): state.locateDrainage(DraftInput.integer(key).unwrapOr(-1));
            Applied;
          default: Rejected("Choose a drainage warning");
        };
      };
      result.push(new PropertyDescriptor("site.drainageIssue", "Locate warning", PropertyType.Enum,
        () -> PropertyValue.Enum("" + state.drainageIssue), (_, _) -> {}, options));
    }
    if (plan.binding.value.terrain[0].showRunoff) drainagePoints(flow);
    reading("site.outlets", "Outlets", '${flow.outlets.length}', "Site drainage");
    reading("site.lows", "Low points", '${flow.lows.length}', "Site drainage");
    reading("site.trapped", "Trapped catchment", area(flow.trappedM2), "Site drainage");
    reading("site.channels", "Channel length", flow.channelM.roundTo(2) + " m", "Site drainage");
    if (pointSelected) reading("site.drainId", "Point ID", state.surveyPoint, "Site drainage");
  }

  /**
   * The assigned outlets and the channels, each a numbered list that names its survey points and offers to remove it,
   * and a list of the points that can become an outlet. Channels are drawn on the plan.
   */
  function drainagePoints(flow:terrainkit.Drainage):Void {
    final site = plan.building.terrain;
    if (site == null) return;
    // Survey points may share a name, so a repeated one is numbered.
    final names:Map<String, String> = [];
    final uses:Map<String, Int> = [];
    for (point in site.points) {
      final name = point.name(), count = (uses.get(name) ?? 0) + 1;
      uses.set(name, count);
      names.set(point.id, count == 1 ? name : '$name ($count)');
    }
    function nameOf(id:String):String return names.get(id) ?? "Unknown point";

    // A list keeps showing the last choice made in it, so each row's key holds what it lists: once that has changed,
    // the row is a new one.
    final outlets:Array<String> = [];
    for (id in plan.binding.value.terrain[0].drainOutlets.split(" ")) {
      if (id != "" && !outlets.contains(id)) outlets.push(id);
    }
    for (i in 0...outlets.length) {
      final id = outlets[i];
      drainagePicker("site.outlet." + id, "Outlet " + (i + 1), [
        new PropertyOption("keep", nameOf(id)),
        new PropertyOption("remove", "Remove outlet")
      ], _ -> toggleOutlet(id));
    }
    // An outlet ends the flow, so it cannot be where a channel continues.
    final free = [for (node in flow.nodes) if (node.surveyId != "" && !node.assigned && !node.channel)
      node.surveyId => true];
    final choices = [new PropertyOption("none", "Choose point")];
    for (point in site.points) {
      if (free.exists(point.id))
        choices.push(new PropertyOption("point:" + point.id, nameOf(point.id)));
    }
    if (choices.length > 1) {
      drainagePicker("site.addOutlet." + outlets.join(" "), "Add outlet", choices,
        choice -> toggleOutlet(choice.removePrefix("point:")));
    }

    final channels = archkit.DrainageEdit.channels(plan);
    for (i in 0...channels.length) {
      final ids = channels[i].split(" ").filter(id -> id != "");
      drainagePicker("site.channel." + channels[i], "Channel " + (i + 1), [
        new PropertyOption("keep", nameOf(ids[0]) + " → " + nameOf(ids[ids.length - 1])),
        new PropertyOption("remove", "Remove channel")
      ], _ -> removeChannel(i));
    }
  }

  /** A list of `choices` that shows the first one; choosing another edits the plan. */
  function drainagePicker(key:String, label:String, choices:Array<PropertyOption>,
      escaping edit:(String) -> Result<Plan, String>):Void {
    final options = new PropertyDescriptorOptions {category = "Site drainage", recordHistory = false,
      readOnly = state.draft != state.accepted, options = choices, commit = (_, value, _) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the site again");
        return switch value {
          case Enum(choice): state.create(edit(choice)) ? Applied : Rejected(state.message);
          default: Rejected("Choose from the list");
        };
      }
    };
    final shown = choices[0].key;
    result.push(new PropertyDescriptor(key, label, PropertyType.Enum, () -> PropertyValue.Enum(shown), (_, _) -> {},
      options));
  }

  /** The plan with the survey point `id` added to the assigned outlets, or taken from them. */
  function toggleOutlet(id:String):Result<Plan, String> {
    final outlets = try archkit.DrainageEdit.begin(plan, -1);
    return Ok((try outlets.pick(id)).preview);
  }

  function removeChannel(index:Int):Result<Plan, String> {
    final channel = try archkit.DrainageEdit.begin(plan, index);
    return Ok((try channel.clear()).preview);
  }

  function earthworks(selectedPad:Null<terrainkit.Grading.Platform>):Void {
    final site = plan.building.terrain, work = plan.building.earthworks;
    if (site == null || work == null) return;
    final source = plan.binding.value.terrain[0];
    if (source.gradeSite && source.boundedGrade) {
      if (work.platforms.length > 0) {
        reading("site.selectedArea", "Selected footprint",
          area(work.areas.get(selectedPad == null ? site.id : selectedPad.id) ?? 0.0), "Grading platform");
      }
      reading("site.pad", "Total graded footprint", area(work.platformM2), "Grading platform");
    }
    final stages = work.stages;
    if (stages == null) {
      reading("site.cut", "Cut", volume(work.cutM3), "Earthworks");
      reading("site.fill", "Fill", volume(work.fillM3), "Earthworks");
    } else {
      reading("site.digArea", "Excavation footprint", area(work.excavationAreaM2), "Earthworks");
      reading("site.cut", "Total excavation", volume(stages.excavationM3), "Earthworks");
      reading("site.grading", "Grading cut", volume(stages.gradingCutM3), "Earthworks");
      reading("site.extra", "Additional dig", volume(stages.extraCutM3()), "Earthworks");
      reading("site.foundation", "Buried concrete", volume(stages.foundationM3), "Earthworks");
      reading("site.fill", "Formation fill", volume(stages.formationFillM3), "Earthworks");
      reading("site.backfill", "Backfill", volume(stages.backfillM3), "Earthworks");
      reading("site.placed", "Total placed soil", volume(stages.placedM3()), "Earthworks");
    }
    final balance = work.balanceM3();
    reading("site.balance", balance >= 0 ? "Surplus" : "Deficit", volume(Math.abs(balance)), "Earthworks");
    if (work.platformOutsideM2 > 0) {
      reading("site.ungraded", "Platform excluded", area(work.platformOutsideM2),
        "Earthworks");
    }
    if (work.wallLength > 0) {
      reading("site.run", "Length", work.wallLength.roundTo(3) + " m", "Retaining walls");
      reading("site.face", "Exposed area", area(work.wallM2), "Retaining walls");
      if (work.wallBaseM3 > 0) {
        final base = selectedPad?.spec?.base;
        if (base != null || (selectedPad == null && source.wallBase)) {
          final width = base == null ? source.wallThickness.amount + source.wallToe.amount + source.wallHeel.amount
            : (selectedPad?.spec?.thickness ?? source.wallThickness.amount) + base.toe + base.heel;
          reading("site.baseWidth", "Base width", Math.round(width) + " mm", "Retaining walls");
        }
        reading("site.wallBase", "Base volume", volume(work.wallBaseM3), "Retaining walls");
        reading("site.baseDig", "Base excavation", volume(work.wallBaseCutM3), "Retaining walls");
      }
      reading("site.stem", "Stem volume", volume(work.wallM3), "Retaining walls");
    }
    if (work.outsideM2 > 0) {
      reading("site.outside", "Outside survey", area(work.outsideM2) + " excluded",
        "Earthworks");
    }
  }
}
