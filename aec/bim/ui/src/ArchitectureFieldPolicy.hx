package materia.bim.ui;

import app.core.hxon.ComponentInspector;
import haxeon.ui.hxon.HxonSchemaInspector;
import haxeon.ui.hxon.HxonSchemaInspector.HxonSchemaFieldPolicy;
import materia.arch.OpeningFields;
import materia.arch.Plan;
import materia.framing.authoring.BimEnumSchema;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import std.Exception;
import std.document.Block;
import std.document.Field;
import std.expression.Value;
import std.schema.Schema;
import std.schema.Schema.FieldRule;

typedef FieldVisibilityFlags = {
  final id:String;
  final automaticRidge:Bool;
  final outgoing:Bool;
  final framedDeck:Bool;
  final circular:Bool;
  final opening:Bool;
  final scuppers:Bool;
}

typedef FieldChoiceContext = {
  final roof:Null<materia.bim.core.Roof>;
  final upstand:Null<materia.bim.core.Parapet>;
  final scuppers:Bool;
  final boardMaterial:Bool;
  final deckSurface:Bool;
}

typedef FieldLabelFlags = {
  final id:String;
  final field:Null<Field>;
  final readOnly:Bool;
  final scuppers:Bool;
  final circular:Bool;
  final opening:Bool;
  final shared:Bool;
  final inherited:Bool;
}

/** Internal schema-field visibility, choices, labeling, and read-only policy for `ArchitectureInspector`. */
class ArchitectureFieldPolicy {
  public static inline final FOUNDATIONS = "Foundations";

  static function resolvedValue(plan:Plan, key:String):Value {
    if (!plan.binding.model.hasBinding(key)) return Nil;
    return switch plan.binding.model.resolve(key) {
      case Ok(found): found;
      case Err(reason): throw Exception('Could not resolve $key: $reason');
    };
  }

  public static function fieldVisible(state:ArchitectureSession, plan:Plan, block:Block, name:String,
      flags:FieldVisibilityFlags):Bool {
    final id = flags.id;
    final automaticRidge = flags.automaticRidge;
    final outgoing = flags.outgoing;
    final framedDeck = flags.framedDeck;
    final circular = flags.circular;
    final opening = flags.opening;
    final scuppers = flags.scuppers;
    if (name == "floorFinish" || name == "ceilingAssembly" || name == "ceilingHeight" || name == "skirtingAssembly"
      || name == "skirtingHeight") {
      return false;
    }
    if (block.kind == "corner" && (name == "bearingSpans" || name == "angleLock" || name == "lengthLock"
      || (name == "bearing" && !outgoing))) {
      return false;
    }
    if (TerrainInspector.hides(state, block, name)) return false;
    final strip = materia.arch.Authoring.isStripOption(name);
    if (strip && name != "stripWidth" && name != "stripDepth") {
      final support = plan.building.foundation;
      if (support == null || (support.spec.axis == "off" && name != "stripStepAxis")) return false;
    }
    final pad = materia.arch.Authoring.isPadOption(name);
    final raftOption = materia.arch.Authoring.isRaftOption(name);
    if (raftOption && name != "raftThickness" && plan.building.raft == null) return false;
    // Set without a raft it is a mistake, so only the unset field is left out.
    if (name == "raftEdgeAssembly" && block.field(name) == null && plan.building.raft?.spec?.level != id) return false;
    if ((raftOption || strip || name == "padFootings") && id != plan.building.storeys[0].id) return false;
    if (pad && !plan.building.columns.exists(c -> c.id == id && c.base == plan.building.storeys[0].id
      && (name == "pad" || c.pad != null))) {
      return false;
    }
    if (circular && name == "depth") return false;
    if (opening && (switch name {
      case "type" | "tagNumber" | "tagX" | "tagY": true;
      default: false;
    })) {
      return false;
    }
    if (block.kind == "door" && materia.arch.Authoring.isDoorTrim(name)) {
      final door = plan.door(id);
      if (door != null) {
        if (name.startsWith("casing") && door.interiorCasing == "none" && door.exteriorCasing == "none") return false;
        if (name == "thresholdRecess" && door.threshold != "recessed") return false;
        if (name.startsWith("threshold") && name != "threshold" && door.threshold == "none") return false;
      }
    }
    if (name == "steelReinforced" && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.assembly
      .wallContribution == materia.framing.SteelFraming.ID && w.openings.exists(o -> o.id == id)))) {
      return false;
    }
    final fastening = materia.arch.Authoring.fasteningFields.contains(name)
      || materia.arch.Authoring.bracingFields.contains(name);
    if ((name == "steelBase" || fastening) && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.id == id
      && w.assembly.wallContribution == materia.framing.SteelFraming.ID))) {
      return false;
    }
    if (name == "studSpacing" || name == "steelPreset" || name == "steelTrack" || name == "steelRoofHead") return false;
    if (block.kind == "layer" && (name == "material" || name == "face")) return false;
    if (name == "steelAssembly" && block.children.length > 0) return false;
    if (automaticRidge && name == "ridge") return false;
    if (block.kind == "door" && (name == "hinge" || name == "swing")) {
      final mode = plan.door(id)?.operation;
      if (mode == "sliding" || (mode == "double" && name == "hinge")) return false;
    }
    if (name == "setback") {
      switch resolvedValue(plan, block.kind + ".id_" + id + ".framePosition") {
        case Text("custom"):
        default: return false;
      }
    }
    final windowHinge = block.kind == "window" && name == "hinge";
    if (name == "openPercent" || windowHinge || name == "openingMode") {
      final mode = switch resolvedValue(plan, block.kind + ".id_" + id + ".operation") {
        case Text(s): s;
        default: "";
      };
      if (name == "openingMode" && mode != "tilt-and-turn") return false;
      if (windowHinge && mode != "casement" && mode != "tilt-and-turn") return false;
      if (name == "openPercent" && mode != "sliding" && mode != "casement" && mode != "tilt-and-turn") return false;
    }
    if (block.kind == "dormer" && name == "pitch"
      && plan.building.roofs.exists(r -> r.spec.dormers.exists(d -> d.id == id && d.form == "flat"))) {
      return false;
    }
    if (block.kind == "dormer" && name == "overhang"
      && plan.building.roofs.exists(r -> r.spec.dormers.exists(d -> d.id == id && d.junction == "box"))) {
      return false;
    }
    if (block.kind == "deck"
      && ((name == "guardThickness" && framedDeck) || (name == "postSpacing" && !framedDeck))) {
      return false;
    }
    if (name == "scupperEdge" && !scuppers) return false;
    if (block.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)) {
      final spec = plan.binding.value.roof.find(r -> r.header.id == id);
      final drainage = name == "scupperEdge" || name.startsWith("gutter") || name.startsWith("downpipe");
      if (name.startsWith("parapet") && (spec == null || spec.form != "flat" || name == "parapetOpen"
        || (name != "parapet" && !spec.parapet))) {
        return false;
      }
      if (spec != null && ((name.startsWith("fascia") && name != "fascia" && !spec.fascia)
        || (drainage && name != "gutter" && spec.gutter == "none")
        || (name == "gutterDepth" && spec.gutter != "rectangular" && !scuppers)
        || (name.startsWith("downpipe") && name != "downpipe" && spec.downpipe == "none")
        || (name.startsWith("soffit") && name != "soffit" && spec.soffit == "none"))) {
        return false;
      }
    }
    final cassette = name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap";
    if (cassette && block.field("assembly") != null) return false;
    if (name == "cassetteCover" || (name == "ventGap" && block.field("cassetteCover") == null)) return false;
    final floorOption = block.kind == "level" && materia.arch.Authoring.isFloorOption(name);
    if (floorOption && (block.field("slabAssembly") != null || block.field("slab") != null)
      && block.field("floorProfile") == null) {
      return false;
    }
    if (block.kind == "ceiling" && block.field("source") != null
      && (switch name {
        case "x" | "y" | "width" | "depth": true;
        default: false;
      })) {
      return false;
    }
    final field = block.field(name);
    if (block.kind == "level" && field == null && (name == "slabAssembly" || name == "slab")) return false;
    return !(block.kind == "roof" && field == null && (name == "assembly" || name == "thickness"));
  }

  public static function fieldChoices(plan:Plan, block:Block, name:String,
      choiceCtx:FieldChoiceContext):Null<Array<PropertyOption>> {
    final roof = choiceCtx.roof;
    final upstand = choiceCtx.upstand;
    final scuppers = choiceCtx.scuppers;
    final boardMaterial = choiceCtx.boardMaterial;
    final deckSurface = choiceCtx.deckSurface;
    final opts:Array<PropertyOption> = [];
    if (name == "floorProfile") {
      opts.push(PropertyOption("none", "No framing"));
      for (p in materia.framing.SteelPreset.floors()) opts.push(PropertyOption(p.profile, p.profile));
      return opts;
    }
    if (name == "latticePattern" || name == "cassettePattern") {
      opts.push(PropertyOption("none", name == "cassettePattern" ? "No cassettes" : "Solid web"));
      for (p in materia.framing.LatticeJoist.patterns()) opts.push(PropertyOption(p, p));
      return opts;
    }
    if (boardMaterial) {
      opts.push(PropertyOption("none", "Unlinked"));
      for (m in plan.binding.value.material)
        opts.push(PropertyOption("project:" + m.header.id, m.header.labels[0]));
      for (m in materia.material.MaterialLibrary.all())
        opts.push(PropertyOption("catalog:" + m.id, m.name + " · Catalog"));
      return opts;
    }
    if (deckSurface) {
      opts.push(PropertyOption("none", "Bare slab"));
      for (a in plan.binding.value.assembly) {
        if (a.layer.length > 0 && a.wallContribution == "")
          opts.push(PropertyOption(a.header.id ?? "", a.header.labels[0]));
      }
      return opts;
    }
    final choices = switch name {
      case "scupperEdge": roof == null || upstand == null ? [] : BimEnumSchema.scupperEdges([
        for (e in materia.bim.core.Parapet.edges(roof.surface)) if (!upstand.open.contains(e.name)) e.name
      ]);
      case "steelAssembly" if (block.field(name) == null): [];
      default: BimEnumSchema.choices(block.kind, name, upstand != null, scuppers);
    };
    if (choices.length == 0) return [];
    for (choice in choices) opts.push(PropertyOption(choice, choice));
    return opts;
  }

  public static function fieldCategory(block:Block, name:String, definition:Bool):String {
    final terrainCat = TerrainInspector.category(block, name);
    if (terrainCat != null) return terrainCat;
    if (materia.arch.Authoring.isRaftOption(name) || name == "raftEdgeAssembly"
      || materia.arch.Authoring.isPadOption(name)
      || name == "padFootings" || materia.arch.Authoring.isStripOption(name)) {
      return FOUNDATIONS;
    }
    if (name == "steelReinforced") return "Steel framing";
    if (materia.arch.Authoring.bracingFields.contains(name)) return "Steel bracing";
    if (materia.arch.Authoring.fasteningFields.contains(name)) return "Steel fastening";
    if (block.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)) {
      final drainage = name == "scupperEdge" || name.startsWith("gutter") || name.startsWith("downpipe");
      return drainage ? "Roof drainage" : "Roof edges";
    }
    return (definition ? "Shared type · " : "") + block.labels[0];
  }

  public static function fieldLabel(state:ArchitectureSession, plan:Plan, block:Block, name:String,
      flags:FieldLabelFlags):String {
    final id = flags.id;
    final field = flags.field;
    final readOnly = flags.readOnly;
    final scuppers = flags.scuppers;
    final circular = flags.circular;
    final opening = flags.opening;
    final shared = flags.shared;
    final inherited = flags.inherited;
    final prettyName = OpeningFields.label(name);
    final drainage = name == "scupperEdge" || name.startsWith("gutter") || name.startsWith("downpipe");
    if (scuppers && drainage) {
      return switch name {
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
      };
    }
    if (name.startsWith("parapet")) {
      return switch name {
        case "parapetThickness": "Parapet thickness";
        case "parapetHeight": "Parapet height";
        case "parapetMaterial": "Parapet material";
        default: "Parapet";
      };
    }
    if (block.kind == "deck") {
      return switch name {
        case "along": "Along wall";
        case "drop": "Step down";
        case "postSpacing": "Max post spacing";
        case "guardThickness": "Guard thickness";
        case "guardHeight": "Guard height";
        case "thickness": "Slab thickness";
        default: prettyName;
      };
    }
    if (TerrainInspector.owns(block.kind)) return TerrainInspector.label(plan, name);
    if (materia.arch.Authoring.isRaftOption(name)) {
      return switch name {
        case "raftThickness": "Raft thickness";
        case "raftProjection": "Raft projection";
        case "raftEdgeWidth": "Raft edge width";
        case "raftExposure": "Raft above ground";
        default: "Raft edge drop";
      };
    }
    if (name == "padFootings") return "Automatic pads";
    if (materia.arch.Authoring.isPadOption(name)) {
      return switch name {
        case "pad": "Footing";
        case "padWidth": "Pad width";
        case "padDepth": "Pad depth";
        case "padThickness": "Pad thickness";
        default: "Pedestal height";
      };
    }
    if (materia.arch.Authoring.isStripOption(name)) {
      return switch name {
        case "stripWidth": "Strip width";
        case "stripDepth": "Strip depth";
        case "stripStepAxis": "Step axis";
        case "stripStepRise": "Step rise";
        case "stripStepRun": "Minimum run";
        default: "Embedment";
      };
    }
    if (name == "bearing") return "Load-bearing";
    if (block.kind == "penetration") {
      return switch name {
        case "width" if (circular): "Diameter";
        case "bodyMaterial": "Body";
        case "flashingMaterial": "Flashing";
        case "thickness": "Wall";
        default: prettyName;
      };
    }
    if (shared) return prettyName + (if (inherited)(if (field == null) " (type)" else " (override)") else "");
    if (opening && name == "mark") return "Mark (" + plan.openingTag(id) + ")";
    if (field == null) return prettyName + (inherited ? " (type)" : " (default)");
    if (readOnly && state.draft == state.accepted) return prettyName + " (fx)";
    return prettyName;
  }

  public static function fieldReadOnly(state:ArchitectureSession, block:Block, name:String, spec:FieldRule,
      field:Null<Field>, isDropdown:Bool, inherited:Bool):Bool {
    if (state.draft != state.accepted || (inherited && field == null)) return true;
    if (field != null) return !HxonSchemaInspector.isEditableExpression(field.expression);
    final addable = spec.type != "String" && Schema.referenceKind(spec.type) == null && block.kind != "polygonRoom";
    final earth = TerrainInspector.isEarthwork(block.kind, name);
    final raftOption = materia.arch.Authoring.isRaftOption(name);
    final pad = materia.arch.Authoring.isPadOption(name);
    final strip = materia.arch.Authoring.isStripOption(name);
    final fastening = materia.arch.Authoring.fasteningFields.contains(name)
      || materia.arch.Authoring.bracingFields.contains(name);
    final floorOption = block.kind == "level" && materia.arch.Authoring.isFloorOption(name);
    final cassette = name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap";
    final edge = block.kind == "roof" && materia.arch.Authoring.isRoofTrim(name);
    return !addable && block.kind != "deck" && !(block.kind == "ceiling" && name != "source")
      && !earth && !raftOption && !pad && name != "padFootings" && !strip && block.kind != "penetration"
      && block.kind != "dormer" && block.kind != "stair" && !fastening && !floorOption && !cassette && !edge
      && name != "mark" && !isDropdown && !materia.arch.Authoring.isDoorTrim(name)
      && !materia.arch.Authoring.isOpeningDetail(name) && name != "openPercent" && name != "frameWidth"
      && name != "mullions" && name != "transoms";
  }

  /** Project a single HXON block via the reusable `HxonSchemaInspector` with architecture-specific rules. */
  public static function inspectBlock(ctx:ArchitectureInspector.InspectContext, id:String,
      automaticRidge:Bool = false, outgoing:Bool = false):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final schema = ctx.schema;
    final revision = ctx.revision;
    final result = ctx.result;
    final block = plan.binding.document.byId(id);
    if (block == null) return;
    final framedDeck = block.kind == "deck" && plan.levels.exists(l -> l.decks.exists(d -> d.id == id && d.framed()));
    final penetration = block.kind == "penetration";
    final circular = penetration
      && plan.building.roofs.exists(r -> r.spec.penetrations.exists(p -> p.id == id && p.round()));
    final opening = block.kind == "door" || block.kind == "window";
    final definition = block.kind == "doorType" || block.kind == "windowType";
    final contract = opening || definition ? materia.arch.OpeningTypes.parameters(block.kind) : null;
    final roof = block.kind == "roof" ? plan.building.roofs.find(r -> r.spec.id == id) : null;
    final upstand = roof?.spec?.trim?.parapet;
    final scuppers = (roof?.spec?.trim?.drainage?.scupperEdge ?? "") != "";
    final hasOpeningType = opening && materia.arch.OpeningTypes.typeId(block) != "";

    final policy = HxonSchemaFieldPolicy(schema, plan.binding.document, plan.binding.model, plan.binding.context,
      b -> b.kind + ".id_" + (b.id ?? id), (b, name, _, value) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the object again");
        ArchitectureInspector.write(state, id, name, value);
        return state.message == "" ? Applied : Rejected(state.message);
      }) {referencePickers = false,
        readOnlyAll = state.draft != state.accepted,
        includeField = (b, name, _) -> fieldVisible(state, plan, b, name,
        {
          id: id,
          automaticRidge: automaticRidge,
          outgoing: outgoing,
          framedDeck: framedDeck,
          circular: circular,
          opening: opening,
          scuppers: scuppers
        }),
        categoryFor = (b, name, _) -> fieldCategory(b, name, definition),
        customDescriptor = (b, name, _, key) -> {
      final shared = materia.arch.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)));
      if (contract == null || !shared || boardMaterial) return null;
      final inherited = hasOpeningType && shared;
      final field = b.field(name);
      final parameter = switch contract.inspect(plan.binding.document, plan.binding.model, id, name) {
        case Ok(found): found;
        case Err(reason): throw Exception('Could not read $name of #$id: $reason');
      };
      final suffix = if (inherited)(if (field == null) " (type)" else " (override)") else "";
      return ComponentInspector.scalar(contract, parameter, {
        id: key,
        label: OpeningFields.label(name) + suffix,
        category: fieldCategory(b, name, definition),
        locked: state.draft != state.accepted || (inherited && field == null),
        step: 10
      }, value -> {
        if (state.plan != plan || state.revision() != revision || state.draft != state.accepted)
          return Rejected("Select the opening again");
        return state.create(materia.arch.OpeningTypes.setProperty(plan, id, name, value))
          ? Applied : Rejected(state.message);
      });
    },
      choicesFor = (b, name, _) -> {
      final shared = materia.arch.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)));
      return fieldChoices(plan, b, name, {
        roof: roof,
        upstand: upstand,
        scuppers: scuppers,
        boardMaterial: boardMaterial,
        deckSurface: b.kind == "deck" && name == "surface"
      });
    },
      unitFor = (b, name, spec) -> {
      if (name == "openPercent") return "%";
      if ((b.kind == "roof" || b.kind == "dormer") && name == "pitch") return "%";
      if (spec.type == "Float" && TerrainInspector.isEarthwork(b.kind, name)) return TerrainInspector.ratioUnit(name);
      return null;
    },
      stepFor = (b, name, spec) -> {
      if (spec.type == "quantity:length")
        return if (name == "steelBraceGauge") 0.1 else if (name == "steelBraceWidth") 1.0 else 10.0;
      if (spec.type == "Float" && TerrainInspector.isEarthwork(b.kind, name)) return 0.1;
      return null;
    },
      readKey = (_, name, defaultKey) -> {
      final fastening = materia.arch.Authoring.fasteningFields.contains(name)
        || materia.arch.Authoring.bracingFields.contains(name);
      if (fastening && block.field(name) == null) {
        for (level in plan.levels) {
          for (wall in level.walls) {
            if (wall.id == id) {
              final system = plan.binding.document.byId(wall.assembly.id);
              if (system != null && system.field("steelPreset") != null)
                return "assembly.id_" + wall.assembly.id + "." + name;
            }
          }
        }
      }
      return defaultKey;
    },
      valueFor = (b, name, _, resolved, _) -> {
      final shared = materia.arch.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)));
      if (boardMaterial) {
        if (resolved is Text(s))
          return PropertyValue.Enum(s == "" ? "none" : materia.arch.MaterialLibrary.reference(plan, s).key());
      }
      return null;
    },
      readOnlyFor = (b, name, spec, field, _) -> {
      final shared = materia.arch.OpeningTypes.shared(b.kind, name);
      final inherited = hasOpeningType && shared;
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)));
      final opts = fieldChoices(plan, b, name, {
        roof: roof,
        upstand: upstand,
        scuppers: scuppers,
        boardMaterial: boardMaterial,
        deckSurface: b.kind == "deck" && name == "surface"
      });
      return fieldReadOnly(state, b, name, spec, field, opts != null && opts.length > 0, inherited);
    },
      labelFor = (b, name, spec, _, _) -> {
      final shared = materia.arch.OpeningTypes.shared(b.kind, name);
      final inherited = hasOpeningType && shared;
      final field = b.field(name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && materia.arch.Authoring.isRoofTrim(name)));
      final opts = fieldChoices(plan, b, name, {
        roof: roof,
        upstand: upstand,
        scuppers: scuppers,
        boardMaterial: boardMaterial,
        deckSurface: b.kind == "deck" && name == "surface"
      });
      final ro = fieldReadOnly(state, b, name, spec, field, opts != null && opts.length > 0, inherited);
      return fieldLabel(state, plan, b, name,
        {
          id: id,
          field: field,
          readOnly: ro,
          scuppers: scuppers,
          circular: circular,
          opening: opening,
          shared: shared,
          inherited: inherited
        });
    },
      onReset = (_, name, _) -> ArchitectureInspector.resetField(state, plan, id, name),
      canResetFor = (b, name, _, _) -> b.kind != "polygonRoom"
      && !(b.kind == "door" && (name == "hinge" || name == "swing"))
      && !materia.arch.OpeningTypes.shared(b.kind, name)};

    HxonSchemaInspector.blockDescriptors(block, policy, result);
  }
}
