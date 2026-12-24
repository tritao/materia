package app;

import archkit.Plan;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyInspectorSection;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.expression.Value;

class ArchitectureInspector {
  static inline var FOUNDATIONS = "Foundations";

  /** What a drainage warning is about, short enough for a value field in a narrow Inspector. */
  static function drainageSummary(kind:String):String return switch kind {
    case "disconnected": "Not connected";
    case "trappedPipe": "Pipe to low point";
    case "trapped": "Trapped runoff";
    case "crossing": "Crosses building";
    case "foundation": "Enters foundation";
    case "channelFoundation": "Cuts foundation";
    case "channelBuilding": "Enters building";
    default: "Check drainage";
  }

  static function write(state:ArchitectureSession, id:String, name:String, value:PropertyValue):Void {
    final scalar:std.expression.Value = switch value {
      case Float(n): Number(n,
        ["slopeX", "slopeY", "pitBatter", "platformBatter", "channelBatter"].contains(name) ? "" : "length");
      case Int(n): Number(n, "");
      case Text(s): Text(s);
      case Enum(s): Text(s == "none" && name != "lining" && name != "handle" && name != "soffit" && name != "gutter"
        && name != "downpipe" && name != "railSides" && name != "infill" && name != "steelBase" && name != "steelBrace"
        && !archkit.Authoring.isDoorTrim(name) ? "" : s);
      case Bool(b): Boolean(b);
      default: return;
    };
    final block = state.plan.binding.document.byId(id);
    if (block != null && block.kind == "deck")
      state.create(archkit.Authoring.deckOption(state.plan, id, name, scalar));
    else if (block != null && block.kind == "ceiling")
      state.create(archkit.Authoring.ceilingOption(state.plan, id, name, scalar));
    else if (block != null && archkit.OpeningTypes.shared(block.kind, name))
      state.create(archkit.OpeningTypes.setProperty(state.plan, id, name, scalar));
    else if (state.plan.building.stairs.exists(s -> s.spec.id == id))
      state.create(archkit.Authoring.stairOption(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "penetration"
      && (name.endsWith("Material") || name == "depth"))
      state.create(archkit.Authoring.penetrationOption(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && (name == "junction" || name == "overhang"))
      state.create(archkit.Authoring.dormerJoin(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && name.endsWith("Material"))
      state.create(archkit.Authoring.dormerMaterial(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "skylight"
      && (name.endsWith("Material") || name == "frameWidth"))
      state.create(archkit.Authoring.skylightOption(state.plan, id, name, scalar));
    else if (block != null && block.kind == "roof" && name == "form") {
      if (value is Enum(form)) state.create(archkit.RoofEdit.setForm(state.plan, id, form));
    } else if (block != null && block.kind == "door" && (name == "hinge" || name == "swing")) {
      // A door with the default side has no field to edit. Turning it over adds one.
      final door = state.plan.door(id);
      if (door != null) if (value is Enum(side)) if (side != (name == "hinge" ? door.hinge : door.swing))
        state.create(archkit.Authoring.flipDoor(state.plan, id, name == "hinge"));
    } else if (archkit.Authoring.isRoofTrim(name))
      state.create(archkit.Authoring.roofTrim(state.plan, id, name, scalar));
    else if (name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap")
      state.create(archkit.Authoring.cassetteOption(state.plan, id, name, scalar));
    else if (archkit.Authoring.fasteningFields.contains(name) || archkit.Authoring.bracingFields.contains(name))
      state.create(archkit.Authoring.fastening(state.plan, id, name, scalar));
    else if (archkit.Authoring.isEarthworkOption(name) || archkit.Authoring.isRaftOption(name) || archkit.Authoring
      .isPadOption(name) || name == "padFootings" || name == "bearing" || archkit.Authoring.isStripOption(name))
      state.create(archkit.Authoring.foundationOption(state.plan, id, name, scalar));
    else if (name == "steelBase") state.create(archkit.Authoring.steelBase(state.plan, id, scalar));
    else if (archkit.Authoring.isFloorOption(name))
      state.create(archkit.Authoring.floorOption(state.plan, id, name, scalar));
    else if (name == "mark" || archkit.Authoring.isDoorTrim(name) || archkit.Authoring.isOpeningDetail(name)
      || name == "frameFinish" || name == "handle" || name == "openingMode"
      || (name == "hinge" && state.plan.door(id) == null) || name == "operation" || name == "openPercent"
      || name == "frameWidth" || name == "mullions" || name == "transoms")
      state.create(archkit.Authoring.openingOption(state.plan, id, name, scalar));
    else state.write(id, name, scalar);
  }

  /** The authored blocks whose first label is a name. Other labels, such as a layer's material, mean something else. */
  static final NAMED = [
    "level",
    "room",
    "space",
    "polygonRoom",
    "wall",
    "partition",
    "baseRun",
    "door",
    "window",
    "deck",
    "column",
    "beam",
    "stair",
    "roof"
  ];

  static function rename(plan:Plan, id:String, name:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err("Select the object again");
    if (name.trim() == "") return Err("Enter a name");
    return Plan.resolve(try plan.binding.restructure([std.document.StructureEdit.Rename(block, 0, name.trim())]));
  }

  /** The name of the selected element, or of the room or level shown when no element is selected. */
  static function nameField(state:ArchitectureSession, selected:String):Null<PropertyDescriptor> {
    if (state.drainEdit != null || state.tool == "Terrain" || state.tool == "Place") return null;
    final plan = state.plan;
    var id = ArchitectureGeometry.sourceId(selected), label = "Name";
    if (!selected.startsWith("hxd:")) {
      final room = state.code.localRoom;
      id = room == "" ? plan.levels[state.floorIndex].id : room;
      label = room == "" ? "Level name" : "Room name";
    } else for (level in plan.levels) {
      final panel = level.slabs.find(p -> p.id == id);
      if (panel != null) id = panel.space.id;
    }
    return renameField(state, id, label, "Identity");
  }

  /** The first label of the authored block `id` as a field, or null when that label is not a name. */
  static function renameField(state:ArchitectureSession, id:String, label:String,
      ?category:String):Null<PropertyDescriptor> {
    final plan = state.plan;
    final block = plan.binding.document.byId(id);
    if (block == null || block.labels.length == 0 || !NAMED.contains(block.kind)) return null;
    final name = block.labels[0];
    final options = new PropertyDescriptorOptions {category = category ?? name, recordHistory = false,
      readOnly = state.draft != state.accepted, commit = (_, value, _) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the object again");
        return switch value {
          case Text(next): state.create(rename(plan, id, next)) ? Applied : Rejected(state.message);
          default: Rejected("Enter a name");
        };
      }
    };
    return new PropertyDescriptor("name." + id, label, PropertyType.Text, () -> PropertyValue.Text(name), (_, _) -> {},
      options);
  }

  /**
   * The properties under one heading per category, in the order they first appear. Foundations start closed, except on
   * a column, whose own footing is there. With nothing selected every level is listed, and only the one on the plan
   * starts open: they all have the same fields.
   */
  public static function sections(state:ArchitectureSession, selected:String):Array<PropertyInspectorSection> {
    final categories:Array<String> = [];
    final groups = new Map<String, Array<PropertyDescriptor>>();
    for (property in properties(state, selected)) {
      final category = property.category == "" ? "General" : property.category;
      final group = groups.get(category);
      if (group == null) {
        categories.push(category);
        groups.set(category, [property]);
      } else group.push(property);
    }
    final column = state.plan.binding.document.byId(ArchitectureGeometry.sourceId(selected))?.kind == "column";
    final overview = state.currentScene().object(selected) == null;
    final shown = state.plan.levels[state.floorIndex].label;
    function startsOpen(category:String):Bool {
      if (category == FOUNDATIONS) return column;
      return !overview || category == shown || !state.plan.levels.exists(l -> l.label == category);
    }
    return [for (category in categories) new PropertyInspectorSection("category:" + category, category,
      groups.get(category) ?? [], startsOpen(category))];
  }

  public static function properties(state:ArchitectureSession, selected:String):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor>= [];
    final plan = state.plan;
    final revision = state.revision();
    final schema = switch Plan.schema() {
      case Ok(found): found;
      case Err(reason): throw new Exception('The building schema is invalid: $reason');
    };
    final named = nameField(state, selected);
    if (named != null) result.push(named);
    function resolved(key:String):Value return switch plan.binding.model.resolve(key) {
      case Ok(found): found;
      case Err(reason): throw new Exception('Could not resolve $key: $reason');
    };
    function inspect(id:String, automaticRidge:Bool = false, outgoing:Bool = false):Void {
      final block = plan.binding.document.byId(id);
      if (block == null) return;
      final rule = schema.rule(block.kind);
      if (rule == null) return;
      final names = [for (name in rule.fields.keys()) name];
      names.sort((a, b) -> std.Comparison.compare(a, b));
      final framedDeck = block.kind == "deck" && plan.levels.exists(l -> l.decks.exists(d -> d.id == id && d.framed()));
      final penetration = block.kind == "penetration";
      final circular = penetration
        && plan.building.roofs.exists(r -> r.spec.penetrations.exists(p -> p.id == id && p.round()));
      final opening = block.kind == "door" || block.kind == "window";
      final definition = block.kind == "doorType" || block.kind == "windowType";
      final contract = opening || definition ? archkit.OpeningTypes.parameters(block.kind) : null;
      for (name in names) {
        if (name == "floorFinish" || name == "ceilingAssembly" || name == "ceilingHeight" || name == "skirtingAssembly"
          || name == "skirtingHeight") continue;
        if (block.kind == "corner" && (name == "bearingSpans" || name == "angleLock" || name == "lengthLock"
          || (name == "bearing" && !outgoing))) continue;
        if ((block.kind == "terrain" || block.kind == "platform")
          && (name == "platformRings" || name == "parcel" || name == "siteBoundary" || name == "surveyExclusions"
          || name == "breaklines" || name == "faces" || name == "crs" || name == "gridAngle" || name == "buildingX"
          || name == "buildingY" || name == "buildingAngle")) continue;
        if (block.kind == "surveyPoint" && name == "code") continue;
        final strip = archkit.Authoring.isStripOption(name);
        if (strip && name != "stripWidth" && name != "stripDepth") {
          final support = plan.building.foundation;
          if (support == null || (support.spec.axis == "off" && name != "stripStepAxis")) continue;
        }
        final pad = archkit.Authoring.isPadOption(name);
        final earth = (block.kind == "terrain" || block.kind == "platform")
          && archkit.Authoring.isEarthworkOption(name);
        final platform = earth
          && (name.startsWith("platform") || name.startsWith("wall") || ["slopeX", "slopeY"].contains(name));
        if (earth) {
          final settings = plan.binding.value.terrain[0];
          if (name.startsWith("channel") && !settings.cutChannels) continue;
          if ((name == "drainOutlets" || name == "drainChannels") && !settings.showRunoff) continue;
          // The platform can be set up first: grading the whole site may cross a channel that a platform avoids.
          if (name == "gradeLevel" && !settings.gradeSite && !settings.boundedGrade) continue;
          if (name == "earthworkStage" && plan.building.earthworks?.stages == null) continue;
          if ((name == "clearance" || name == "pitBatter") && !settings.excavate) continue;
          if (platform && !settings.boundedGrade) continue;
          if (settings.platformRings != ""
            && ["platformX", "platformY", "platformWidth", "platformDepth"].contains(name)) continue;
          final padSpec = block.kind == "platform" ? state.activePlatform() : null;
          final footprint:Null<terrainkit.GradeFootprint> = padSpec == null
            ? plan.building.earthworks?.footprint : padSpec.shape;
          final mode = padSpec == null ? settings.platformEdge : padSpec.spec.edge;
          if (["wallBaseThickness", "wallToe", "wallHeel"].contains(name)
            && !(padSpec == null ? settings.wallBase : padSpec.spec.base != null)) continue;
          if (name.startsWith("wall") && !(footprint?.uses("retained", mode) ?? (mode == "retained"))) continue;
          if (name == "platformBatter" && !(footprint?.uses("batter", mode) ?? (mode == "batter"))) continue;
        }
        final raftOption = archkit.Authoring.isRaftOption(name);
        if (raftOption && name != "raftThickness" && plan.building.raft == null) continue;
        // Set without a raft it is a mistake, so only the unset field is left out.
        final raftEdging = name == "raftEdgeAssembly";
        if (raftEdging && block.field(name) == null && plan.building.raft?.spec?.level != id) continue;
        if ((raftOption || strip || name == "padFootings") && id != plan.building.storeys[0].id) continue;
        if (pad && !plan.building.columns.exists(c -> c.id == id && c.base == plan.building.storeys[0].id
          && (name == "pad" || c.pad != null))) continue;
        if (circular && name == "depth") continue;
        if (opening && ["type", "tagNumber", "tagX", "tagY"].contains(name)) continue;
        if (block.kind == "door" && archkit.Authoring.isDoorTrim(name)) {
          final door = plan.door(id);
          if (door != null) {
            if (name.startsWith("casing") && door.interiorCasing == "none" && door.exteriorCasing == "none") continue;
            if (name == "thresholdRecess" && door.threshold != "recessed") continue;
            if (name.startsWith("threshold") && name != "threshold" && door.threshold == "none") continue;
          }
        }
        if (name == "steelReinforced" && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.assembly
          .wallContribution == framingkit.SteelFraming.ID && w.openings.exists(o -> o.id == id)))) continue;
        final fastening = archkit.Authoring.fasteningFields.contains(name)
          || archkit.Authoring.bracingFields.contains(name);
        if ((name == "steelBase" || fastening) && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.id == id
          && w.assembly.wallContribution == framingkit.SteelFraming.ID))) continue;
        if (name == "studSpacing" || name == "steelPreset" || name == "steelTrack" || name == "steelRoofHead") continue;
        if (block.kind == "layer" && (name == "material" || name == "face")) continue;
        if (name == "steelAssembly" && block.children.length > 0) continue;
        if (automaticRidge && name == "ridge") continue;
        if (block.kind == "door" && (name == "hinge" || name == "swing")) {
          final mode = plan.door(id)?.operation;
          if (mode == "sliding" || (mode == "double" && name == "hinge")) continue;
        }
        final shared = archkit.OpeningTypes.shared(block.kind, name);
        if (name == "setback") switch resolved(block.kind + ".id_" + id + ".framePosition") {
          case Text("custom"):
          default: continue;
        }
        final windowHinge = block.kind == "window" && name == "hinge";
        final doorSide = block.kind == "door" && (name == "hinge" || name == "swing");
        if (name == "openPercent" || windowHinge || name == "openingMode") {
          final mode = switch resolved(block.kind + ".id_" + id + ".operation") {
            case Text(s): s;
            default: "";
          };
          if (name == "openingMode" && mode != "tilt-and-turn") continue;
          if (windowHinge && mode != "casement" && mode != "tilt-and-turn") continue;
          if (name == "openPercent" && mode != "sliding" && mode != "casement" && mode != "tilt-and-turn") continue;
        }
        if (block.kind == "dormer" && name == "pitch"
          && plan.building.roofs.exists(r -> r.spec.dormers.exists(d -> d.id == id && d.form == "flat"))) continue;
        if (block.kind == "dormer" && name == "overhang"
          && plan.building.roofs.exists(r -> r.spec.dormers.exists(d -> d.id == id && d.junction == "box"))) continue;
        if (block.kind == "deck"
          && (name == "guardThickness" && framedDeck || name == "postSpacing" && !framedDeck)) continue;
        final roof = block.kind == "roof" ? plan.building.roofs.find(r -> r.spec.id == id) : null;
        final upstand = roof?.spec?.trim?.parapet;
        final scuppers = (roof?.spec?.trim?.drainage?.scupperEdge ?? "") != "";
        if (name == "scupperEdge" && !scuppers) continue;
        final deckSurface = block.kind == "deck" && name == "surface";
        final choices = if (block.kind == "deck" && name == "kind")["balcony", "terrace"]
          else if (block.kind == "deck" && name == "guard")["auto", "solid", "glass", "metal", "open"]
          else if (penetration && name == "kind")["chimney", "vent", "pipe"]
          else if (penetration && name == "profile")["rectangular", "circular"]
          else if (block.kind == "dormer" && name == "junction")["auto", "intersect", "box"]
          else if (block.kind == "dormer" && name == "form")["gable", "shed", "flat"]
          else if (shared) OpeningFields.choices(block.kind, name)
          else if (windowHinge || (doorSide && name == "hinge"))["start", "end"]
          else if (doorSide)["in", "out"]
          else switch name {
            case "form" if (block.kind == "roof"): ["flat", "mono", "gable", "hip"];
            case "ridge" if (block.kind == "roof"): ["x", "y"];
            case "direction" if (block.kind == "stair"): ["north", "east", "south", "west"];
            case "layout" if (block.kind == "stair"): ["straight", "l-left", "l-right", "u-left", "u-right"];
            case "railSides" if (block.kind == "stair"): ["both", "left", "right", "none"];
            case "infill" if (block.kind == "stair"): ["balusters", "horizontal", "glass", "none"];
            case "railMaterial" if (block.kind == "stair"): ["steel", "timber", "aluminium", "match"];
            case "stripStepAxis": ["off", "x", "y"];
            case "earthworkStage": ["excavation", "finished"];
            case "platformEdge": ["vertical", "batter", "retained"];
            case "bearing", "pad": ["auto", "yes", "no"];
            case "steelBase": ["none", "floor", "foundation", "strip", "raft"];
            case "steelRivet": ["R48", "R40"];
            case "steelFlangeSide": ["negative", "positive"];
            case "side" if (block.kind == "baseRun"): ["negative", "positive"];
            case "steelBrace": ["none", "rising", "falling", "cross"];
            case "steelAssembly" if (block.field(name) != null): framingkit.SteelAssembly.names();
            case "lining" if (block.kind == "ceiling"): ["gypsum", "mgo", "none"];
            case "joistAxis": ["y", "x"];
            case "direction" if (block.kind == "ceiling"): ["x", "y"];
            case "profile" if (block.kind == "ceiling"): [for (p in framingkit.SteelPreset.floors()) p.profile];
            case "steelRowSide": ["owner", "mate"];
            case "gutter": upstand == null ? ["none", "rectangular", "half-round"] : [
              "none",
              "rectangular",
              "half-round",
              "scupper"
            ];
            case "scupperEdge" if (roof != null && upstand != null): ["auto", "all"]
              .concat([for (e in bimkit.core.Parapet.edges(roof.surface)) if (!upstand.open.contains(e.name)) e.name]);
            case "downpipe": scuppers ? ["auto", "start", "end"] : ["auto", "start", "end", "none"];
            case "soffit": ["none", "horizontal", "sloped"];
            case "framePosition": ["centre", "exterior", "interior", "custom"];
            case "interiorCasing", "exteriorCasing": ["none", "flat", "stepped"];
            case "threshold": ["none", "flush", "raised", "recessed"];
            case "frameFinish", "casingFinish", "thresholdFinish": ["aluminium", "white", "black", "timber"];
            case "openingMode": ["tilt", "turn"];
            case "handle": ["auto", "lever", "pull", "none"];
            default: [];
          };
        final boardMaterial = name.endsWith("Material") && (shared || penetration || block.kind == "skylight"
          || block.kind == "dormer" || (block.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
        final dropdown = choices.length > 0 || boardMaterial || deckSurface;
        final profile = name == "floorProfile";
        final edge = block.kind == "roof" && archkit.Authoring.isRoofTrim(name);
        final drainage = name == "scupperEdge" || name.startsWith("gutter") || name.startsWith("downpipe");
        if (edge) {
          final spec = plan.binding.value.roof.find(r -> r.header.id == id);
          if (name.startsWith("parapet") && (spec == null || spec.form != "flat" || name == "parapetOpen"
            || (name != "parapet" && !spec.parapet))) continue;
          if (spec != null && ((name.startsWith("fascia") && name != "fascia" && !spec.fascia)
            || (drainage && name != "gutter" && spec.gutter == "none")
            || (name == "gutterDepth" && spec.gutter != "rectangular" && !scuppers)
            || (name.startsWith("downpipe") && name != "downpipe" && spec.downpipe == "none")
            || (name.startsWith("soffit") && name != "soffit" && spec.soffit == "none"))) continue;
        }
        final cassette = name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap";
        if (cassette && block.field("assembly") != null) continue;
        if (name == "cassetteCover" || (name == "ventGap" && block.field("cassetteCover") == null)) continue;
        final pattern = name == "latticePattern" || name == "cassettePattern";
        final floorOption = block.kind == "level" && archkit.Authoring.isFloorOption(name);
        if (floorOption && (block.field("slabAssembly") != null || block.field("slab") != null)
          && block.field("floorProfile") == null) continue;
        if (block.kind == "ceiling" && block.field("source") != null
          && ["x", "y", "width", "depth"].contains(name)) continue;
        final spec = rule.fields.get(name);
        if (spec == null) continue;
        final field = block.field(name);
        if (block.kind == "level" && field == null && (name == "slabAssembly" || name == "slab")) continue;
        if (block.kind == "roof" && field == null && (name == "assembly" || name == "thickness")) continue;
        final key = block.kind + ".id_" + id + "." + name;
        final options = new PropertyDescriptorOptions();
        options.category = [
          "showRunoff",
          "drainOutlets",
          "drainChannels",
          "cutChannels",
          "channelWidth",
          "channelDepth",
          "channelBatter"
        ].contains(name) ? "Site drainage" : block.kind == "platform" ? block.labels[0] : platform
          ? "Grading platform" : earth ? "Earthworks" : (raftOption || raftEdging || pad || name == "padFootings"
          || strip) ? FOUNDATIONS : name == "steelReinforced"
          ? "Steel framing" : archkit.Authoring.bracingFields.contains(name)
          ? "Steel bracing" : fastening ? "Steel fastening" : edge
          ? (drainage ? "Roof drainage" : "Roof edges") : (definition ? "Shared type · " : "") + block.labels[0];
        final inherited = opening && archkit.OpeningTypes.typeId(block) != "" && shared;
        if (contract != null && shared && !boardMaterial) {
          final parameter = switch contract.inspect(plan.binding.document, plan.binding.model, id, name) {
            case Ok(found): found;
            case Err(reason): throw new Exception('Could not read $name of #$id: $reason');
          };
          final suffix = inherited ? (field == null ? " (type)" : " (override)") : "";
          result.push(ComponentInspector.scalar(contract, parameter, key, OpeningFields.label(name) + suffix,
            options.category, state.draft != state.accepted || (inherited && field == null), value -> {
              if (state.plan != plan || state.revision() != revision || state.draft != state.accepted)
                return Rejected("Select the opening again");
              return state.create(archkit.OpeningTypes.setProperty(plan, id, name, value))
                ? Applied : Rejected(state.message);
            }, 10));
          continue;
        }
        options.recordHistory = false;
        options.commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the object again");
          write(state, id, name, value);
          return state.message == "" ? Applied : Rejected(state.message);
        };
        options.readOnly = state.draft != state.accepted
          || (field == null ? block.kind != "deck" && !(block.kind == "ceiling" && name != "source") && !earth
          && !raftOption && !pad && name != "padFootings" && !strip && !penetration && block.kind != "dormer"
          && block.kind != "stair" && !fastening && !floorOption && !cassette && !edge
          && name != "mark" && !dropdown && !archkit.Authoring.isDoorTrim(name)
          && !archkit.Authoring.isOpeningDetail(name) && name != "openPercent" && name != "frameWidth"
          && name != "mullions" && name != "transoms" : switch field.expression {
            case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Boolean(_): false;
            default: true;
          });
        if (profile) {
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("none", "No framing"));
          for (p in framingkit.SteelPreset.floors())
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(p.profile, p.profile));
        }
        if (pattern) {
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("none",
            cassette ? "No cassettes" : "Solid web"));
          for (p in framingkit.LatticeJoist.patterns())
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(p, p));
        }
        if (boardMaterial) {
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("none", "Unlinked"));
          for (m in plan.binding.value.material)
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("project:" + m.header.id,
              m.header.labels[0]));
          for (m in materialkit.MaterialLibrary.all())
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("catalog:" + m.id,
              m.name + " · Catalog"));
        }
        if (deckSurface) {
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("none", "Bare slab"));
          for (a in plan.binding.value.assembly) if (a.layer.length > 0 && a.wallContribution == "")
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(a.header.id ?? "",
            a.header.labels[0]));
        }
        for (choice in choices)
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(choice, choice));
        if (name == "openPercent") options.unit = "%";
        final type = dropdown || profile || pattern ? PropertyType.Enum : switch spec.type {
          case "quantity:length": options.unit = "mm";
            options.step = name == "steelBraceGauge" ? 0.1 : name == "steelBraceWidth" ? 1 : 10;
            PropertyType.Float;
          case "Float" if (earth):
            options.step = 0.1;
            options.unit = name.startsWith("slope") ? "%" : "H:1V";
            PropertyType.Float;
          case "Bool": PropertyType.Bool;
          case "Int": PropertyType.Int;
          default: PropertyType.Text;
        };
        if ((block.kind == "roof" || block.kind == "dormer") && name == "pitch") options.unit = "%";
        var readKey = key;
        if (fastening && field == null) {
          for (level in plan.levels) for (wall in level.walls) if (wall.id == id) {
            final system = plan.binding.document.byId(wall.assembly.id);
            if (system != null && system.field("steelPreset") != null)
              readKey = "assembly.id_" + wall.assembly.id + "." + name;
          }
        }
        final current:PropertyValue = switch resolved(readKey) {
          case Number(n, _) if (spec.type == "Int"): Int(n.toInt());
          case Number(n, _): Float(n);
          case Text(s) if (boardMaterial): Enum(s == "" ? "none" : archkit.MaterialLibrary.reference(plan, s).key());
          case Text(s): dropdown || profile || pattern ? Enum(s == "" ? "none" : s) : Text(s);
          case Boolean(b): Bool(b);
          default: continue;
        };
        if (inherited && field == null) options.readOnly = true;
        final prettyName = OpeningFields.label(name);
        final label = scuppers && drainage ? (switch name {
          case "gutter": "Drainage";
          case "scupperEdge": "Scupper edge";
          case "gutterWidth": "Opening width";
          case "gutterDepth": "Opening height";
          case "gutterMaterial": "Collector material";
          case "downpipeSize": "Downpipe size";
          case "downpipeInset": "Downpipe inset";
          case "downpipeGap": "Downpipe wall gap";
          case "rimInset": "Roof rim inset";
          case "downpipeMaterial": "Downpipe material";
          default: prettyName;
        }) : name.startsWith("parapet") ? (switch name {
          case "parapetThickness": "Parapet thickness";
          case "parapetHeight": "Parapet height";
          case "parapetMaterial": "Parapet material";
          default: "Parapet";
        }) : block.kind == "deck" ? (switch name {
          case "along": "Along wall";
          case "drop": "Step down";
          case "postSpacing": "Max post spacing";
          case "guardThickness": "Guard thickness";
          case "guardHeight": "Guard height";
          case "thickness": "Slab thickness";
          default: prettyName;
        }) : (block.kind == "terrain" || block.kind == "platform") ? (switch name {
          case "showRunoff": "Show runoff";
          case "drainOutlets": "Outlet IDs";
          case "drainChannels": "Channel paths";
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
        }) : raftOption ? (switch name {
          case "raftThickness": "Raft thickness";
          case "raftProjection": "Raft projection";
          case "raftEdgeWidth": "Raft edge width";
          case "raftExposure": "Raft above ground";
          default: "Raft edge drop";
        }) : name == "padFootings" ? "Automatic pads" : pad ? (switch name {
          case "pad": "Footing";
          case "padWidth": "Pad width";
          case "padDepth": "Pad depth";
          case "padThickness": "Pad thickness";
          default: "Pedestal height";
        }) : strip ? (switch name {
          case "stripWidth": "Strip width";
          case "stripDepth": "Strip depth";
          case "stripStepAxis": "Step axis";
          case "stripStepRise": "Step rise";
          case "stripStepRun": "Minimum run";
          default: "Embedment";
        })
          : name == "bearing" ? "Load-bearing" : penetration ? (switch name {
          case "width" if (circular): "Diameter";
          case "bodyMaterial": "Body";
          case "flashingMaterial": "Flashing";
          case "thickness": "Wall";
          default: prettyName;
        }) : shared ? OpeningFields.label(name) + (inherited ? (field == null ? " (type)" : " (override)") : "")
          : opening && name == "mark" ? "Mark (" + plan.openingTag(id) + ")" : field == null
          ? prettyName + (inherited ? " (type)" : " (default)") : options.readOnly
          && state.draft == state.accepted ? prettyName + " (fx)" : prettyName;
        result.push(new PropertyDescriptor(key, label, type, () -> current, (_, value) -> write(state, id, name, value),
          options));
      }
    }
    function reading(key:String, label:String, text:String, ?category:String, ?description:String):Void {
      final options = new PropertyDescriptorOptions {
        category = category ?? "Floor measurements",
        description = description,
        readOnly = true,
        recordHistory = false
      };
      result.push(new PropertyDescriptor("measure." + key, label, PropertyType.Text,
        () -> PropertyValue.Text(text), (_, _) -> {}, options));
    }
    function area(value:Float):String return Math.round(value * 1000) / 1000 + " m²";
    function doorFloor(o:bimkit.core.Opening):Void {
      if (o.kind != "door") return;
      reading(o.id + ".base", "Door base", o.sill + " mm above slab", "Finished floor");
      if (o.floorStep > 0) reading(o.id + ".step", "Floor step", o.floorStep + " mm · check transition",
        "Finished floor");
    }
    function surfacePicker(room:String, level:bimkit.core.Storey, field:String):Void {
      final ceiling = field == "ceilingAssembly", skirting = field == "skirtingAssembly";
      final category = skirting ? "Skirting" : ceiling ? "Suspended ceiling" : "Floor finish";
      final key = (skirting ? "skirting." : ceiling ? "ceiling." : "finish.") + room;
      final parts = (skirting ? plan.building.skirtings : ceiling
        ? plan.building.roomCeilings : plan.building.floorFinishes).get(room);
      final assigned = parts == null ? null : parts[0].assembly;
      final options = new PropertyDescriptorOptions {
        category,
        recordHistory = false,
        readOnly = state.draft != state.accepted
      };
      options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("none",
        skirting ? "No skirting" : ceiling ? "No ceiling" : "No finish"));
      for (a in plan.binding.value.assembly) if (a.layer.length > 0 && (!skirting || a.layer.length == 1)
        && a.wallContribution == "") {
        var thickness = 0.0;
        for (layer in a.layer) thickness += layer.thickness.amount;
        options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(a.header.id ?? "",
          a.header.labels[0] + " · " + thickness + " mm"));
      }
      options.commit = (_, value, _) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the room again");
        return switch value {
          case Enum(choice): state.create(archkit.AssemblyEdit.roomAssembly(plan, room, choice == "none" ? "" : choice,
            field))
            ? Applied : Rejected(state.message);
          default: Rejected("Choose an assembly");
        };
      };
      final current = assigned?.id ?? "none";
      // A room shows all three pickers at once, so each says which surface it sets.
      final label = skirting ? "Skirting assembly" : ceiling ? "Ceiling assembly" : "Floor assembly";
      result.push(new PropertyDescriptor(key, label, PropertyType.Enum,
        () -> PropertyValue.Enum(current), (_, _) -> {}, options));
      if (assigned != null && parts != null) {
        var volume = 0.0;
        for (p in parts) volume += p.volume();
        if (ceiling || skirting) {
          final floor = plan.building.floorFinishes.get(room);
          final clear = skirting
            ? parts[0].height : parts[0].bottom - level.elevation - (floor == null ? 0 : floor[0].height);
          final height = new PropertyDescriptorOptions {category, unit = "mm", step = 10,
            recordHistory = false, readOnly = options.readOnly, commit = (_, value, _) -> {
              if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the room again");
              return switch value {
                case Float(n): state.create(archkit.AssemblyEdit.roomHeight(plan, room, n, skirting))
                  ? Applied : Rejected(state.message);
                default: Rejected("Enter the height above the finished floor");
              };
            }
          };
          result.push(new PropertyDescriptor(key + ".clear", skirting ? "Height" : "Clear height", PropertyType.Float,
            () -> PropertyValue.Float(clear), (_, _) -> {}, height));
          if (skirting) {
            var length = 0.0;
            for (p in parts) length += p.length();
            reading(key + ".length", "Installed length", Math.round(length) / 1000 + " m", category);
            reading(key + ".depth", "Thickness", parts[0].depth + " mm", category);
            reading(key + ".material", "Material", assigned.layers[0].material, category);
            return;
          }
          reading(key + ".gap", "Cavity",
            (level.elevation + level.clearHeight - parts[0].bottom - assigned.thickness) + " mm", category);
        }
        reading(key + ".area", "Coverage", area(volume / assigned.thickness / 1e6), category);
        reading(key + ".thickness", ceiling ? "Thickness" : "Above slab", assigned.thickness + " mm", category);
        for (layer in assigned.layers)
          reading(key + ".course." + layer.id, layer.material, layer.thickness + " mm", category);
      }
    }
    function finishPicker(room:String, level:bimkit.core.Storey):Void {
      for (field in ["floorFinish", "skirtingAssembly", "ceilingAssembly"]) surfacePicker(room, level, field);
    }
    state.workbenches.collectInspectorProperties(state.workbenchContext(), selected, result);
    final id = ArchitectureGeometry.sourceId(selected);
    for (level in plan.levels) for (d in level.decks) if (d.id == id) {
      inspect(id);
      reading(id + ".area", "Deck area", area(d.areaM2()), "Exterior deck");
      reading(id + ".elevation", "Surface elevation", d.top + " mm", "Exterior deck");
      reading(id + ".length", "Guard length", d.guardLength / 1000 + " m", "Exterior deck");
      if (d.framed()) {
        final panes = d.parts.filter(p -> p.id.contains(":derived:guard-glass-"));
        reading(id + ".posts", "Posts", "" + d.parts.filter(p -> p.id.contains(":derived:guard-post-")).length,
          "Exterior deck");
        if (panes.length > 0) reading(id + ".panes", "Glass panels", "" + panes.length, "Exterior deck");
        else reading(id + ".bars", "Vertical bars",
          "" + d.parts.filter(p -> p.id.contains(":derived:guard-bar-")).length, "Exterior deck");
      }
      return result;
    }
    for (level in plan.building.storeys) for (panel in level.ceilings) if (panel.id == id) {
      final spec = panel.ceiling ?? throw new Exception("Missing ceiling");
      inspect(spec.source);
      for (input in plan.binding.value.level) for (c in input.ceiling) if (c.header.id == spec.source) {
        for (hole in c.ceilingVoid) if (hole.header.id != null) inspect(hole.header.id);
        for (line in c.ceilingSupport) if (line.header.id != null) inspect(line.header.id);
      }
      reading(id + ".bay", "Ceiling bay", panel.part.width + " × " + panel.part.depth + " mm");
      return result;
    }
    final drain = state.drainEdit;
    if (drain != null) {
      final building = drain.preview.building;
      final flow = building.drainage;
      if (flow != null) {
        final group = "Drainage preview";
        reading("preview.outlets", "Outlets", '${flow.outlets.length}', group);
        reading("preview.trapped", "Trapped catchment", area(flow.trappedM2), group);
        reading("preview.length", "Channel length", Math.round(flow.channelM * 100) / 100 + " m", group);
        if (drain.preview.binding.value.terrain[0].cutChannels)
          reading("preview.cut", "Channel cut",
            Math.fround((building.earthworks?.channelM3 ?? 0) * 1000) / 1000 + " m³", group);
        reading("preview.count", "Warnings", '${building.drainageIssues.length}', group);
        // The value is the short answer; the description wraps, so it holds the whole sentence.
        for (i in 0...building.drainageIssues.length) {
          final issue = building.drainageIssues[i];
          reading("preview.issue." + i, "Warning " + (i + 1), drainageSummary(issue.kind), group, issue.message);
        }
      }
      return result;
    }
    final site = plan.building.terrain;
    if (site != null && state.tool == "Place") {
      final pose = site.placement;
      function placement(name:String, label:String, current:Float):Void {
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
      placement("x", "Site X", pose.easting);
      placement("y", "Site Y", pose.northing);
      placement("angle", "Rotation", pose.degrees);
      placement("floor", "Ground floor elevation", site.frame.datum + plan.levels[0].elevation);
      final work = plan.building.earthworks;
      if (work != null) {
        final stages = work.stages;
        if (stages != null) reading("site.cut", "Total excavation",
          Math.fround(stages.excavationM3 * 1000) / 1000 + " m³", "Earthworks");
        if (work.outsideM2 > 0) reading("site.outside", "Outside survey", area(work.outsideM2) + " excluded",
          "Earthworks");
      }
      return result;
    }
    if (site != null && (state.tool == "Terrain" || id == site.id)) {
      if (state.tool == "Terrain" && site.points.exists(p -> p.id == state.surveyPoint)) inspect(state.surveyPoint);
      final selectedPad = state.tool == "Terrain" ? state.activePlatform() : null;
      inspect(selectedPad == null ? site.id : selectedPad.id);
      final source = plan.binding.value.terrain[0];
      final parcel = site.parcel;
      if (parcel != null) {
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
      reading("survey.rotation", "Local X from east", Math.round(source.gridAngle * 1000) / 1000 + "°",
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
      for (recipe in source.importLandXML) {
        reading("survey.land", "Source", recipe.header.labels[0] + " (" + recipe.units + ")", "LandXML reimport");
        reading("survey.surface", "Surface", recipe.surface == "" ? "Unnamed surface" : recipe.surface,
          "LandXML reimport");
      }
      for (recipe in source.importDXF) {
        final surveyId = recipe.header.id ?? "";
        reading("survey.dxf", "DXF source", recipe.header.labels[0] + " (" + recipe.units + ")", "DXF reimport");
        for (i in 0...recipe.dxfLayer.length) {
          final entry = recipe.dxfLayer[i];
          final name = entry.header.labels[0];
          final options = new PropertyDescriptorOptions {category = "DXF reimport", recordHistory = false};
          for (role in archkit.DxfSurvey.roles)
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption(role, role));
          options.commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the survey again");
            return switch value {
              case Enum(role): state.create(archkit.DxfSurvey.setRole(plan, surveyId, name, role))
                ? Applied : Rejected(state.message);
              default: Rejected("Choose a layer role");
            };
          };
          result.push(new PropertyDescriptor("survey.dxf." + i, name, PropertyType.Enum,
            () -> PropertyValue.Enum(entry.role), (_, _) -> {}, options));
        }
      }
      if (marker != null && marker.code != "") reading("survey.code", "Point code", marker.code, "Existing terrain");
      final flow = plan.building.drainage;
      if (flow != null) {
        final issues = plan.building.drainageIssues;
        if (issues.length > 0 && state.tool == "Terrain" && state.lineIndex == -2 && state.ringIndex < 0
          && !state.editingEdges) {
          final options = new PropertyDescriptorOptions {category = "Site drainage", recordHistory = false};
          options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("-1",
            "All warnings (" + issues.length + ")"));
          for (i in 0...issues.length)
            options.options.push(new haxeon.ui.properties.PropertyValue.PropertyOption("" + i,
              (i + 1) + ". " + issues[i].message));
          options.commit = (_, value, _) -> {
            if (state.plan != plan) return Rejected("Select the warning again");
            return switch value {
              case Enum(key): state.locateDrainage(app.DraftInput.integer(key).unwrapOr(-1));
                Applied;
              default: Rejected("Choose a drainage warning");
            };
          };
          result.push(new PropertyDescriptor("site.drainageIssue", "Locate warning", PropertyType.Enum,
            () -> PropertyValue.Enum("" + state.drainageIssue), (_, _) -> {}, options));
        }
        reading("site.outlets", "Outlets", '${flow.outlets.length}', "Site drainage");
        reading("site.lows", "Low points", '${flow.lows.length}', "Site drainage");
        reading("site.trapped", "Trapped catchment", area(flow.trappedM2), "Site drainage");
        reading("site.channels", "Channel length", Math.round(flow.channelM * 100) / 100 + " m", "Site drainage");
        if (marker != null) reading("site.drainId", "Point ID", state.surveyPoint, "Site drainage");
      }
      final work = plan.building.earthworks;
      if (source.cutChannels)
        reading("site.channelCut", "Channel cut", Math.fround((work?.channelM3 ?? 0) * 1000) / 1000 + " m³",
          "Site drainage");
      if (work != null) {
        function volume(m3:Float):String return Math.fround(m3 * 1000) / 1000 + " m³";
        if (source.gradeSite && source.boundedGrade) {
          if (work.platforms.length > 0) reading("site.selectedArea", "Selected footprint",
            area(work.areas.get(selectedPad == null ? site.id : selectedPad.id) ?? 0.0), "Grading platform");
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
        if (work.platformOutsideM2 > 0) reading("site.ungraded", "Platform excluded", area(work.platformOutsideM2),
          "Earthworks");
        if (work.wallLength > 0) {
          reading("site.run", "Length", Math.fround(work.wallLength * 1000) / 1000 + " m", "Retaining walls");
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
        if (work.outsideM2 > 0) reading("site.outside", "Outside survey", area(work.outsideM2) + " excluded",
          "Earthworks");
      } else if (source.excavate) reading("site.empty", "Excavation", "No foundations", "Earthworks");
      reading("survey.area", "Survey area", area(site.areaM2), "Existing terrain");
      if (site.exclusions.length > 0) reading("survey.holes", "Survey holes", '${site.exclusions.length}',
        "Existing terrain");
      reading("survey.lines", "Breaklines", '${site.breaklines.length}', "Existing terrain");
      reading("survey.count", "Survey points", '${site.points.length}', "Existing terrain");
      reading("survey.faces", "Triangles", '${site.faces.length}', "Existing terrain");
      return result;
    }
    final raft = plan.building.raft;
    if (raft != null && (id == raft.spec.level || !selected.startsWith("hxd:"))) {
      reading("raft.area", "Footprint", area(raft.area / 1e6), "Raft foundation");
      reading("raft.volume", "Concrete", Math.round(raft.volume() / 1e6) / 1000 + " m³", "Raft foundation");
      if (id == raft.spec.level) {
        inspect(id);
        return result;
      }
    }
    final foundation = plan.building.foundation;
    if (foundation != null && (id == foundation.spec.level || !selected.startsWith("hxd:"))) {
      if (foundation.spec.axis != "off") {
        reading("strip.base", "Lowest base", foundation.bottom + " mm", "Strip foundation");
        reading("strip.risers", "Step faces", '${foundation.risers.length}', "Strip foundation");
      }
      reading("strip.area", "Footprint", area(foundation.area / 1e6), "Strip foundation");
      reading("strip.volume", "Concrete", Math.round(foundation.volume() / 1e6) / 1000 + " m³", "Strip foundation");
      if (id == foundation.spec.level) {
        inspect(id);
        return result;
      }
    }
    function quantity(layer:bimkit.core.Layer, label:String, volume:Float):Void {
      inspect(layer.id);
      final block = plan.binding.document.byId(layer.id);
      final group = (block == null ? layer.material : block.labels[0]) + "  #" + layer.id;
      final material = layer.definition;
      if (material != null) {
        reading(id + ".material." + layer.id, "Material", material.name + "  · " + material.id, group);
        reading(id + ".density." + layer.id, "Density", material.physical.density + " kg/m³", group);
        reading(id + ".mass." + layer.id, "Mass",
          Math.fround(materialkit.MaterialProperties.massKg(material, volume) * 100) / 100 + " kg", group);
      }
      reading(id + ".volume." + layer.id, label, Math.round(volume / 1e6) / 1000 + " m³", group);
    }
    if (plan.binding.document.byId(id)?.kind == "penetration") {
      inspect(id);
      for (roof in plan.building.roofs) for (part in roof.trim) if (part.id == id) {
        final body = part.sleeves[0];
        reading(id + ".top", "Top of shaft", Math.round(body.base + body.height) + " mm", "Roof penetration");
        reading(id + ".bore", "Clear opening", body.innerWidth + (body.round ? "" : " × " + body.innerDepth) + " mm",
          "Roof penetration");
      }
      return result;
    }
    if (plan.binding.document.byId(id)?.kind == "skylight" || plan.binding.document.byId(id)?.kind == "dormer") {
      inspect(id);
      for (r in plan.building.roofs) for (d in r.spec.dormers) if (d.id == id) {
        final cut = r.openings.find(o -> o.id == id);
        if (cut != null) {
          final joined = cut.outline.length > 0;
          reading(id + ".join", "Roof connection", joined
            ? (d.form == "gable" ? "Two valleys" : "Straight intersection") : "Box · rear wall", "Dormer measurements");
          final host = switch bimkit.core.RoofOpening.plane(r.surface, d.x, d.y) {
            case Ok(found): found;
            case Err(reason): throw new Exception('Dormer ${d.id} has no host plane: $reason');
          };
          final acrossX = Math.abs(host.dy) > Math.abs(host.dx);
          final span = acrossX ? cut.north() - cut.south() : cut.right() - cut.left();
          reading(id + ".run", "Actual depth", Math.round(span) + " mm", "Dormer measurements");
        }
      }
      return result;
    }
    for (r in plan.building.roofs) if (r.spec.id == id) {
      inspect(id, r.spec.form == "hip");
      if (r.layers.length > 0) reading(id + ".total", "Total thickness", r.spec.thickness + " mm", "Roof measurements");
      final parapet = r.spec.trim?.parapet;
      reading(id + ".peak", "Highest point", (r.peak() + (parapet?.height ?? 0)) + " mm", "Roof measurements");
      if (parapet != null) for (run in bimkit.core.Parapet.edges(r.surface)) {
        final options = new PropertyDescriptorOptions {
          category = "Parapet edges",
          recordHistory = false,
          readOnly = state.draft != state.accepted
        };
        final name = run.name, gaps = parapet.open, enabled = !gaps.contains(name);
        options.commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the roof again");
          final open = gaps.filter(side -> side != name);
          switch value {
            case Bool(on): if (!on) open.push(name);
            default: return Rejected("Choose whether to include this edge");
          }
          return state.create(archkit.Authoring.roofTrim(plan, id, "parapetOpen", Text(open.join(" "))))
            ? Applied : Rejected(state.message);
        };
        final length = Math.abs(run.b.x - run.a.x) + Math.abs(run.b.y - run.a.y);
        result.push(new PropertyDescriptor("roof." + id + ".parapet." + name, name + " · " + length / 1000 + " m",
          PropertyType.Bool, () -> PropertyValue.Bool(enabled), (_, _) -> {}, options));
      }
      for (part in r.layers) quantity(part.layer, "Volume", part.volume);
      for (part in r.trim) {
        final group = r.owner(part) != id ? "Roof openings" : part.runs.length > 0
          || part.label == "Downpipe" ? "Roof drainage" : "Roof edges";
        reading(part.id + ".volume", part.label + " volume", Math.round(part.volume() / 1000) / 1000000 + " m³", group);
        if (part.runs.length > 0) {
          var length = 0.0, count = 0;
          for (run in part.runs) {
            length += run.end - run.start;
            if (run.outlet != null) count++;
            final drop = run.discharge;
            if (drop != null && plan.building.terrain != null) {
              final name = run.edge == "" ? "Pipe " + count : run.edge;
              final info = plan.building.drainage != null || !drop.surveyed ? " · " + drop.destination() : "";
              reading(part.id + ".foot" + count, name + " discharge", Math.round(drop.foot.z) + " mm" + info, group);
            }
          }
          if (part.label == "Collector")
            reading(part.id + ".outlets", "Scuppers", [for (run in part.runs) run.edge].join(", "), group);
          else reading(part.id + ".length", "Gutter length", length / 1000 + " m", group);
          reading(part.id + ".pipes", "Downpipes", '${count}', group);
        }
        if (part.label == "Fascia") reading(part.id + ".height", "Fascia height", part.height + " mm", "Roof edges");
      }
      for (length in [false, true]) for (end in r.ends) if (length || (r.spec.form == "hip" && end.gableId == null)) {
        final options = new PropertyDescriptorOptions {
          category = (length ? "Edge overhangs" : "Edge pitches") + " · auto to inherit",
          recordHistory = false,
          unit = length ? "mm" : "%"
        };
        final custom = length ? end.eave?.overhang : end.slope?.pitch;
        final computed = length ? !archkit.RoofEdit.overhangEditable(plan, id,
          end) : !archkit.RoofEdit.pitchEditable(plan, id, end);
        options.readOnly = computed || state.draft != state.accepted;
        options.commit = (_, value, _) -> {
          final text = switch value {
            case Text(s): s;
            default: "";
          };
          final n = (switch app.DraftInput.integer(text) {
            case Ok(n): n;
            case Err(_): null;
          });
          if (text != "auto" && (n == null || '${n}' != text || n < (length ? 0 : 1)))
            return Rejected(length
              ? "Enter non-negative whole millimetres or auto" : "Enter a positive whole percent or auto");
          return state.create(length ? archkit.RoofEdit.setOverhang(state.plan, id, end, n)
            : archkit.RoofEdit.setPitch(state.plan, id, end, n)) ? Applied : Rejected(state.message);
        };
        final key = "roof." + id + "." + end.owner + "." + end.face + (length ? ".overhang" : ".pitch");
        final label = end.face + " #" + end.owner + (computed ? " (fx)" : custom == null ? " (auto)" : "");
        final amount = custom ?? (length ? r.spec.overhang : r.spec.pitch);
        result.push(new PropertyDescriptor(key, label, PropertyType.Text,
          () -> PropertyValue.Text('${amount}'), (_, _) -> {}, options));
      }
      return result;
    }
    for (s in plan.building.stairs) if (s.spec.id == id) {
      inspect(id);
      reading(id + ".count", "Risers", s.count + " × " + Math.round(s.riser * 10) / 10 + " mm");
      for (i in 0...s.strips.length) {
        final f = s.strips[i];
        if (i == 1 && s.spec.winders > 0) reading(id + ".turn", "Winder treads", '${f.steps}');
        else if (i == 1) reading(id + ".landing", "Landing", f.width + " × " + f.run + " mm");
        else reading(id + ".going" + i, i == 0 ? "Treads" : "Upper treads",
          f.steps + " × " + Math.round(f.going * 10) / 10 + " mm");
      }
      if (s.spec.balanced && s.spec.winders > 0)
        reading(id + ".walk", "Going on walking line", Math.round(s.turnGoing() * 10) / 10 + " mm");
      var openingArea = 0.0;
      for (p in s.openings) openingArea += p.width * 1.0 * p.depth;
      reading(id + ".opening", "Slab opening", Math.round(openingArea / 10000) / 100 + " m²");
      return result;
    }
    for (b in plan.building.beams) if (b.spec.id == id) {
      inspect(id);
      reading(id + ".span", "Clear span", b.span + " mm");
      reading(id + ".bottom", "Underside elevation", b.bottom + " mm");
      return result;
    }
    for (c in plan.building.columns) if (c.id == id) {
      inspect(id);
      final footing = plan.building.pads.find(p -> p.column.id == id);
      if (footing != null) {
        final r = footing.footprint;
        reading(id + ".padSize", "Footprint", (r.east - r.west) + " × " + (r.north - r.south) + " mm", "Pad footings");
        reading(id + ".padVolume", "Net concrete", Math.round(footing.volume() / 1e6) / 1000 + " m³", "Pad footings");
      }
      reading(id + ".height", "Column height", c.height + " mm");
      return result;
    }
    for (l in plan.building.storeys) {
      for (polygon in l.polygons) for (part in polygon.parts) for (o in part.openings) if (o.id == id) {
        final type = OpeningTypeInspector.append(state, o, result);
        if (type != "") inspect(type);
        doorFloor(o);
        inspect(o.id);
        reading(id + ".host", "Wall", part.label);
        reading(id + ".remaining", "End clearance", Math.round(part.length() - o.along - o.width) + " mm");
        return result;
      }
      for (polygon in l.polygons) if (polygon.parts.exists(part -> part.id == id)) {
        if (polygon.id == id) finishPicker(id, l);
        reading(polygon.id + ".usable", "Usable area", area(polygon.usableM2));
        reading(polygon.id + ".axis", "Centreline area", area(polygon.areaM2));
        reading(polygon.id + ".length", "Perimeter", Math.round(polygon.perimeterM * 1000) / 1000 + " m");
        inspect(polygon.id);
        if (polygon.id == id) {
          final floor = polygon.parts[0];
          reading(id + ".total", "Slab thickness", floor.height + " mm");
          for (course in floor.layers()) quantity(course.layer, "Panel volume", course.volume);
        }
        for (part in polygon.parts) if (part.id == id && !part.floor) {
          final angle = new archkit.PolygonAngle(polygon, part);
          function toggle(isLength:Bool, on:Bool):Void {
            final lock = new PropertyDescriptorOptions {category = part.start.label, recordHistory = false,
              readOnly = state.draft != state.accepted, commit = (_, value, _) -> {
                if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
                return switch value {
                  case Bool(enabled): state.create(isLength ? plan.lockWallLength(part.id, enabled)
                    : plan.lockWallAngle(part.id, enabled)) ? Applied : Rejected(state.message);
                  default: Rejected("Choose whether to lock this dimension");
                };
              }
            };
            result.push(new PropertyDescriptor((isLength ? "polygon.lengthLock." : "polygon.lock.") + id,
              isLength ? "Lock length" : "Lock angle", PropertyType.Bool, () -> PropertyValue.Bool(on), (_, _) -> {},
              lock));
          }
          final fixedLength = plan.lengthLock(part.start.id) != 0;
          toggle(true, fixedLength);
          final length = new PropertyDescriptorOptions {category = part.start.label, unit = "mm", step = 10,
            recordHistory = false, readOnly = fixedLength || state.draft != state.accepted, commit = (_, value, _) -> {
              if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
              return switch value {
                case Float(n): state.create(plan.setWallLength(part.id, n)) ? Applied : Rejected(state.message);
                default: Rejected("Enter a length in millimetres");
              };
            }
          };
          result.push(new PropertyDescriptor("polygon.length." + id, "Length", PropertyType.Float,
            () -> PropertyValue.Float(Math.round(part.length())), (_, _) -> {}, length));
          final locked = plan.angleLock(part.start.id) != 0;
          toggle(false, locked);
          final options = new PropertyDescriptorOptions {category = part.start.label, unit = "°", step = 1,
            recordHistory = false, readOnly = locked || state.draft != state.accepted, commit = (_, value, _) -> {
              if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
              return switch value {
                case Float(n): state.create(plan.setWallAngle(part.id, n)) ? Applied : Rejected(state.message);
                default: Rejected("Enter an angle in degrees");
              };
            }
          };
          result.push(new PropertyDescriptor("polygon.angle." + id, "Start angle", PropertyType.Float,
            () -> PropertyValue.Float(angle.shown()), (_, _) -> {}, options));
          inspect(part.start.id, false, true);
          inspect(part.end.id);
        }
        inspect(l.id);
        return result;
      }
      for (space in l.spaces) if (id == space.id && !l.slabs.exists(p -> p.space.id == id)) {
        finishPicker(id, l);
        inspect(id);
        return result;
      }
      for (panel in l.slabs) if (id == panel.id || id == panel.space.id) {
        finishPicker(panel.space.id, l);
        for (input in plan.binding.value.level) if (input.header.id == l.id) {
          for (hole in input.floorVoid) if (hole.header.id != null) if (hole.header.id != null) inspect(hole.header.id);
          for (line in input.floorSupport) if (line.header.id != null) if (line.header.id != null)
            inspect(line.header.id);
        }
        final room = panel.space;
        final measure = plan.roomMeasure(l, room);
        final clear = measure.clear;
        if (!archkit.PlanDrawing.hasEntrance(l, room)) reading(room.id + ".access", "Entrance", "No door");
        reading(room.id + ".usable", "Usable area", area(measure.areaM2));
        reading(room.id + ".baseline", "Centreline area", area(room.areaM2()));
        reading(room.id + ".spans", "Clear spans", clear == null ? "No clear floor"
          : clear.width() + " × " + clear.depth() + " mm");
        ConstraintInspector.append(state, room.id, result);
        final widthLock = archkit.DimensionLock.has(plan, room.id, true);
        final depthLock = archkit.DimensionLock.has(plan, room.id, false);
        if (widthLock || depthLock) reading(room.id + ".locks", "Locked",
          widthLock && depthLock ? "Width and depth" : widthLock ? "Width" : "Depth");
        reading(room.id + ".perimeter", "Inside perimeter", measure.perimeterM + " m");
        inspect(room.id);
        for (part in panel.space.parts) if (part.id != panel.space.id) inspect(part.id);
        inspect(l.id);
        if (panel.assembly != null) {
          reading(panel.id + ".total", "Slab thickness", panel.thickness + " mm");
          for (part in panel.layers) quantity(part.layer, "Panel volume", part.volume);
        }
        return result;
      }
      for (w in l.walls) {
        if (w.id == id) {
          ConstraintInspector.append(state, id, result);
          ConstraintInspector.wallDriver(state, l, w, result);
          final network = l.wallNetwork();
          final nodes = network.along(id);
          function detail(key:String, label:String, text:String):Void {
            final options = new PropertyDescriptorOptions {
              category = "Wall connections",
              readOnly = true,
              recordHistory = false
            };
            result.push(new PropertyDescriptor("connections." + id + "." + key, label, PropertyType.Text,
              () -> PropertyValue.Text(text), (_, _) -> {}, options));
          }
          detail("id", "Wall ID", id);
          for (i in 0...nodes.length) {
            final node = nodes[i];
            final kind = switch node.kind {
              case FreeEnd: "Free end";
              case Straight: "Straight";
              case Corner: "Corner";
              case Tee: "T-join";
              case Cross: "Cross";
            };
            final label = i == 0 ? "Start" : i == nodes.length - 1 ? "End" : "Join " + i;
            detail("node" + i, label, kind + " " + node.x + "," + node.y + " mm");
          }
          final neighbors = network.neighbors(id);
          if (neighbors.length == 1) detail("neighbor." + neighbors[0], "Connected", neighbors[0]);
          else for (i in 0...neighbors.length)
            detail("neighbor." + neighbors[i], "Connected " + (i + 1), neighbors[i]);
          inspect(plan.wallBlock(id)?.id ?? id);
          inspect(w.owner);
          inspect(l.id);
          inspect(w.assembly.id);
          final run = w.cabinetRun;
          if (run != null) {
            // Its cabinets select the wall they stand on, so the run is named among its own properties.
            final runName = renameField(state, run.id, "Cabinet run name");
            if (runName != null) result.push(runName);
            inspect(run.id);
          }
          for (stud in w.backingStuds) inspect(stud.id);
          for (change in w.studOverrides) inspect(change.id);
          final machining = w.machining;
          if (machining != null) {
            for (studRun in machining.studRuns) inspect(studRun.id);
            for (trackRun in machining.trackRuns) inspect(trackRun.id);
            for (chamfer in machining.chamfers) inspect(chamfer.id);
          }
          final head = bimkit.core.Roof.headFor(plan.building, w);
          final parts = bimkit.core.WallLayer.ordered(w);
          if (parts.length > 0 && parts[0].layer.id != w.assembly.layers[0].id) parts.reverse();
          for (part in parts) quantity(part.layer, "Net volume", part.volume(w, l.clearHeight, head));
          return result;
        }
        for (o in w.openings) if (o.id == id) {
          ConstraintInspector.append(state, o.id, result);
          ConstraintInspector.openingDriver(state, w, o, result);
          final type = OpeningTypeInspector.append(state, o, result);
          OpeningAlignmentInspector.append(state, l.id, w.vertical, o.id, result);
          if (type != "") inspect(type);
          doorFloor(o);
          inspect(o.id);
          inspect(w.owner);
          return result;
        }
      }
    }
    final level = plan.levels[state.floorIndex];
    final faces = plan.enclosures(state.floorIndex);
    for (i in 0...faces.length) {
      final face = faces[i];
      final measure = plan.enclosureMeasure(level, face);
      final options = new PropertyDescriptorOptions {
        category = "Detected enclosures",
        description = area(face.areaM2) + " axis",
        readOnly = true,
        recordHistory = false
      };
      final text = area(measure.areaM2) + " usable";
      result.push(new PropertyDescriptor("enclosure." + state.floorIndex + "." + i, "Enclosure " + (i + 1),
        PropertyType.Text, () -> PropertyValue.Text(text), (_, _) -> {}, options));
    }
    for (l in plan.building.storeys) inspect(l.id);
    return result;
  }
}
