package app;

import app.bim.BimEnumSchema;
import app.bim.TerrainInspector;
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
  static function drainageSummary(kind:String):String return TerrainInspector.drainageSummary(kind);

  static function write(state:ArchitectureSession, id:String, name:String, value:PropertyValue):Void {
    final block = state.plan.binding.document.byId(id);
    final scalar:std.expression.Value = switch value {
      case Float(n): Number(n, TerrainInspector.isRatio(name) ? "" : "length");
      case Int(n): Number(n, "");
      case Text(s): Text(s);
      case Enum(s): Text(s == "none" && !BimEnumSchema.storesNone(block?.kind ?? "", name) ? "" : s);
      case Bool(b): Boolean(b);
      default: return;
    };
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
    else if (block != null && block.field(name) == null)
      // An omitted default has no field for the session to edit, so it is added to the block.
      state.create(archkit.Authoring.setProperty(state.plan, id, name, scalar));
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
    if (!selected.startsWith("hxon:")) {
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
    function resolved(key:String):Value {
      if (!plan.binding.model.hasBinding(key)) return Nil;
      return switch plan.binding.model.resolve(key) {
        case Ok(found): found;
        case Err(reason): throw new Exception('Could not resolve $key: $reason');
      };
    }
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
        if (TerrainInspector.hides(state, block, name)) continue;
        final strip = archkit.Authoring.isStripOption(name);
        if (strip && name != "stripWidth" && name != "stripDepth") {
          final support = plan.building.foundation;
          if (support == null || (support.spec.axis == "off" && name != "stripStepAxis")) continue;
        }
        final pad = archkit.Authoring.isPadOption(name);
        final earth = TerrainInspector.isEarthwork(block.kind, name);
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
        final choices = switch name {
          case "scupperEdge": roof == null || upstand == null ? [] : BimEnumSchema.scupperEdges([
            for (e in bimkit.core.Parapet.edges(roof.surface)) if (!upstand.open.contains(e.name)) e.name
          ]);
          case "steelAssembly" if (block.field(name) == null): [];
          default: BimEnumSchema.choices(block.kind, name, upstand != null, scuppers);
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
        options.category = TerrainInspector.category(block, name) ?? ((raftOption || raftEdging || pad
          || name == "padFootings" || strip) ? FOUNDATIONS : name == "steelReinforced"
          ? "Steel framing" : archkit.Authoring.bracingFields.contains(name)
          ? "Steel bracing" : fastening ? "Steel fastening" : edge
          ? (drainage ? "Roof drainage" : "Roof edges") : (definition ? "Shared type · " : "") + block.labels[0]);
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
        // An omitted number or switch is added on edit. Omitted text stays read-only, as most of it refers to other
        // blocks, and polygon rooms share one thickness that is changed together.
        final addable = spec.type != "String" && std.schema.Schema.referenceKind(spec.type) == null
          && block.kind != "polygonRoom";
        options.readOnly = state.draft != state.accepted
          || (field == null ? !addable && block.kind != "deck" && !(block.kind == "ceiling" && name != "source")
          && !earth
          && !raftOption && !pad && name != "padFootings" && !strip && !penetration && block.kind != "dormer"
          && block.kind != "stair" && !fastening && !floorOption && !cassette && !edge
          && name != "mark" && !dropdown && !archkit.Authoring.isDoorTrim(name)
          && !archkit.Authoring.isOpeningDetail(name) && name != "openPercent" && name != "frameWidth"
          && name != "mullions" && name != "transoms" : switch field.expression {
            case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Nil, Boolean(_): false;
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
            options.unit = TerrainInspector.ratioUnit(name);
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
        final resolvedValue = switch plan.binding.model.resolve(readKey) {
          case Ok(found): found;
          case Err(_) if (field == null && !spec.required && std.schema.Schema.referenceKind(spec.type) != null):
            std.expression.Value.Nil;
          case Err(reason): throw new Exception('Could not resolve $readKey: $reason');
        };
        final current:PropertyValue = switch resolvedValue {
          case Number(n, _) if (spec.type == "Int"): Int(n.toInt());
          case Number(n, _): Float(n);
          case Text(s) if (boardMaterial): Enum(s == "" ? "none" : archkit.MaterialLibrary.reference(plan, s).key());
          case Text(s): dropdown || profile || pattern ? Enum(s == "" ? "none" : s) : Text(s);
          case Boolean(b): Bool(b);
          case Nil if (deckSurface): Enum("none");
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
        }) : TerrainInspector.owns(block.kind) ? TerrainInspector.label(plan, name) : raftOption ? (switch name {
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
        description,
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
    if (TerrainInspector.append(state, selected, result, child -> inspect(child))) return result;
    final services = state.shownServices();
    final serviceRun = services == null ? [] : services.segments.filter(s -> s.id == id);
    if (serviceRun.length > 0) {
      reading(id + ".system", "System", serviceRun[0].system, serviceRun[0].label);
      reading(id + ".diameter", "Diameter", serviceRun[0].diameter + " mm", serviceRun[0].label);
      reading(id + ".length", "Length", Math.round(serviceRun.fold(0.0, (sum, s) -> sum + s.length())) + " mm",
        serviceRun[0].label);
      return result;
    }
    final point = services?.points?.find(p -> p.id == id);
    if (point != null) {
      final system = services?.at(point)?.system;
      if (system != null) reading(id + ".system", "System", system, point.label);
      if (point.device != "") reading(id + ".device", "Device", point.device, point.label);
      for (axis => value in ["x" => point.x, "y" => point.y, "z" => point.z])
        reading(id + "." + axis, axis.toUpperCase(), Math.round(value) + " mm", point.label);
      return result;
    }
    final raft = plan.building.raft;
    if (raft != null && (id == raft.spec.level || !selected.startsWith("hxon:"))) {
      reading("raft.area", "Footprint", area(raft.area / 1e6), "Raft foundation");
      reading("raft.volume", "Concrete", Math.round(raft.volume() / 1e6) / 1000 + " m³", "Raft foundation");
      if (id == raft.spec.level) {
        inspect(id);
        return result;
      }
    }
    final foundation = plan.building.foundation;
    if (foundation != null && (id == foundation.spec.level || !selected.startsWith("hxon:"))) {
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
          final run = w.cabinetRun;
          final cabinets = run == null || selected == "hxon:" + id ? null
            : new CabinetRunView(l, w, run, state.generation(), revision);
          final panel = cabinets?.selected(selected);
          if (run != null && cabinets != null && panel != null) {
            final part = panel.part, at = panel.world;
            function detail(key:String, label:String, text:String):Void
              reading("cabinet." + key, label, text, "Cabinet panel");
            detail("panel", "Panel", part.component.label.split(" / ").pop() ?? "");
            detail("number", "Cabinet", part.cabinet + " of " + run.count);
            detail("blank", "Blank", part.length + " × " + part.width + " × " + part.thickness + " mm");
            detail("material", "Material", part.material);
            detail("identical", "Identical blanks", cabinets.identical(part) + " in this run");
            detail("centre", "Centre", [for (v in [at.x, at.y, at.z]) Math.round(v * 10) / 10].join(", ") + " mm");
          }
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
