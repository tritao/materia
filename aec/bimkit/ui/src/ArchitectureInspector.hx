package bimkit.ui;

import app.core.hxon.ComponentInspector;
import app.core.hxon.HxonSchemaInspector;
import app.core.hxon.HxonSchemaInspector.HxonSchemaFieldPolicy;
import app.core.hxon.HxonSourceLinks.HxonSourceLocation;
import archkit.OpeningFields;
import archkit.Plan;
import framingkit.authoring.BimEnumSchema;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyDescriptor.PropertyInspectorSection;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import std.Exception;
import std.document.Block;
import std.document.Field;
import std.expression.Value;
import std.schema.FieldProvenance;
import std.schema.Schema;
import std.schema.Schema.FieldRule;

private typedef InspectContext = {
  final state:ArchitectureSession;
  final plan:Plan;
  final schema:Schema;
  final revision:Int;
  final result:Array<PropertyDescriptor>;
}

private typedef FieldVisibilityFlags = {
  final id:String;
  final automaticRidge:Bool;
  final outgoing:Bool;
  final framedDeck:Bool;
  final circular:Bool;
  final opening:Bool;
  final scuppers:Bool;
}

private typedef FieldChoiceContext = {
  final roof:Null<bimkit.core.Roof>;
  final upstand:Null<bimkit.core.Parapet>;
  final scuppers:Bool;
  final boardMaterial:Bool;
  final deckSurface:Bool;
}

private typedef FieldLabelFlags = {
  final id:String;
  final field:Null<Field>;
  final readOnly:Bool;
  final scuppers:Bool;
  final circular:Bool;
  final opening:Bool;
  final shared:Bool;
  final inherited:Bool;
}

class ArchitectureInspector {
  static inline final FOUNDATIONS = "Foundations";

  /** Resolve the HXON source block backing the currently selected element, or null when viewing the overview. */
  public static function sourceLinkTarget(state:ArchitectureSession, selected:String):Null<HxonSourceLocation> {
    if (selected == "scene") {
      final treeKey = state.currentScene().treeSelectionKey();
      if (treeKey != "scene") {
        final fromTree = state.sourceLocation(treeKey);
        if (fromTree != null) return fromTree;
      }
      return state.code.localRoom == "" ? null : state.sourceLocation(state.code.localRoom);
    }
    return state.sourceLocation(selected);
  }

  /** Compact "Show in HXON" action bar for the currently selected wall, opening, room, furniture, or component. */
  public static function sourceLinkView(state:ArchitectureSession, selected:String, tokens:ThemeTokens,
      ?openCode:() -> Void):Null<View> {
    final loc = sourceLinkTarget(state, selected);
    if (loc == null) return null;
    final caption = loc.imported ? '${loc.describe()} · imported' : loc.describe();
    final rowStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      padding = Insets(8.0, 5.0, 8.0, 5.0),
      childGap = 8.0,
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
    final buttonStyle = LayoutStyle {height = LayoutAxis.fixed(24.0), padding = Insets(8.0, 0.0, 8.0, 0.0)};
    return Row([Keyed("source-label", SizedBox(MiddleEllipsisText(caption, false,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0)),
      TextStyleOverride.foreground(tokens.textSecondary))),
      LayoutAxis.grow(48.0, 0.0, 1.0, 0.0), LayoutAxis.fit())),
      Keyed("show-in-hxon", Button("Show in HXON", buttonStyle, () -> {
        final open = openCode;
        final jumped = state.focusBlock(loc.blockId, open == null);
        if (jumped && open != null) open();
      }, true, ButtonVariant.Secondary))], rowStyle);
  }

  static function write(state:ArchitectureSession, id:String, name:String, value:PropertyValue):Void {
    final block = state.plan.binding.document.byId(id);
    final scalar:Value = switch value {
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
      && (name.endsWith("Material") || name == "depth")) {
      state.create(archkit.Authoring.penetrationOption(state.plan, id, name, scalar));
    }
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && (name == "junction" || name == "overhang"))
      state.create(archkit.Authoring.dormerJoin(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && name.endsWith("Material"))
      state.create(archkit.Authoring.dormerMaterial(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "skylight"
      && (name.endsWith("Material") || name == "frameWidth")) {
      state.create(archkit.Authoring.skylightOption(state.plan, id, name, scalar));
    }
    else if (block != null && block.kind == "roof" && name == "form") {
      if (value is Enum(form)) state.create(archkit.RoofEdit.setForm(state.plan, id, form));
    } else if (block != null && block.kind == "door" && (name == "hinge" || name == "swing")) {
      // A door with the default side has no field to edit. Turning it over adds one.
      final door = state.plan.door(id);
      if (door != null) {
        if (value is Enum(side)) {
          if (side != (name == "hinge" ? door.hinge : door.swing))
            state.create(archkit.Authoring.flipDoor(state.plan, id, name == "hinge"));
        }
      }
    } else if (archkit.Authoring.isRoofTrim(name))
      state.create(archkit.Authoring.roofTrim(state.plan, id, name, scalar));
    else if (name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap")
      state.create(archkit.Authoring.cassetteOption(state.plan, id, name, scalar));
    else if (archkit.Authoring.fasteningFields.contains(name) || archkit.Authoring.bracingFields.contains(name))
      state.create(archkit.Authoring.fastening(state.plan, id, name, scalar));
    else if (archkit.Authoring.isEarthworkOption(name) || archkit.Authoring.isRaftOption(name) || archkit.Authoring
      .isPadOption(name) || name == "padFootings" || name == "bearing" || archkit.Authoring.isStripOption(name)) {
      state.create(archkit.Authoring.foundationOption(state.plan, id, name, scalar));
    }
    else if (name == "steelBase") state.create(archkit.Authoring.steelBase(state.plan, id, scalar));
    else if (archkit.Authoring.isFloorOption(name))
      state.create(archkit.Authoring.floorOption(state.plan, id, name, scalar));
    else if (name == "mark" || archkit.Authoring.isDoorTrim(name) || archkit.Authoring.isOpeningDetail(name)
      || name == "frameFinish" || name == "handle" || name == "openingMode"
      || (name == "hinge" && state.plan.door(id) == null) || name == "operation" || name == "openPercent"
      || name == "frameWidth" || name == "mullions" || name == "transoms") {
      state.create(archkit.Authoring.openingOption(state.plan, id, name, scalar));
    }
    else if (block != null && block.field(name) == null)
      // An omitted default has no field for the session to edit, so it is added to the block.
      state.create(archkit.Authoring.setProperty(state.plan, id, name, scalar));
    else state.write(id, name, scalar);
  }

  /** Shared block-key mapping for `archkit.Plan` documents. */
  public static function blockKey(plan:Plan, block:Block):String
    return plan.binding.key(block) ?? plan.binding.path(block);

  /** Create a `HxonSchemaFieldPolicy` pre-wired to `plan`'s bound schema, document, evaluator, and draft lock. */
  public static function schemaPolicy(state:ArchitectureSession, plan:Plan,
      escaping onCommit:(Block, String, FieldRule, PropertyValue) -> PropertyEditResult):HxonSchemaFieldPolicy {
    final policy = HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model,
      plan.binding.context, b -> blockKey(plan, b), onCommit);
    policy.readOnlyAll = state.draft != state.accepted;
    return policy;
  }

  /** Reset an explicit optional field on `block` back to its inherited `defaults` or schema default by removing it. */
  public static function resetBlockField(state:ArchitectureSession, plan:Plan, block:Block, name:String):Void {
    if (state.plan != plan || state.draft != state.accepted) return;
    final field = block.field(name);
    if (field == null) return;
    final updated = switch plan.binding.document.removeField(field) {
      case Ok(doc): switch plan.binding.rebind(doc) {
          case Ok(binding): plan.edited(binding);
          case Err(reason): Err(reason);
        };
      case Err(problem): Err(problem.describe(plan.binding.document.source));
    };
    _ = state.create(updated);
  }

  static function resetField(state:ArchitectureSession, plan:Plan, id:String, name:String):Void {
    final block = plan.binding.document.byId(id);
    if (block != null) resetBlockField(state, plan, block, name);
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
    var id = ArchitectureGeometry.sourceId(selected);
    var label = "Name";
    if (!selected.startsWith("hxon:")) {
      final room = state.code.localRoom;
      id = room == "" ? plan.levels[state.floorIndex].id : room;
      label = room == "" ? "Level name" : "Room name";
    } else {
      for (level in plan.levels) {
        final panel = level.slabs.find(p -> p.id == id);
        if (panel != null) id = panel.space.id;
      }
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
    final options = PropertyDescriptorOptions {category = category ?? name,
      recordHistory = false,
      readOnly = state.draft != state.accepted,
      commit = (_, value, _) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the object again");
        return switch value {
          case Text(next): state.create(rename(plan, id, next)) ? Applied : Rejected(state.message);
          default: Rejected("Enter a name");
        };
      }
    };
    return PropertyDescriptor("name." + id, label, PropertyType.Text, () -> PropertyValue.Text(name), (_, _) -> {},
      options);
  }

  /**
   * The properties under one heading per category, in the order they first appear. Foundations start closed, except on
   * a column, whose own footing is there. With nothing selected every level is listed, and only the one on the plan
   * starts open: they all have the same fields.
   */
  public static function sections(state:ArchitectureSession, selected:String):Array<PropertyInspectorSection> {
    final categories:Array<String> = [];
    final groups = Map<String, Array<PropertyDescriptor>>();
    for (property in properties(state, selected)) {
      final category = property.category == "" ? "General" : property.category;
      final group = groups.get(category);
      if (group == null) {
        categories.push(category);
        groups.set(category, [property]);
      } else {
        group.push(property);
      }
    }
    final column = state.plan.binding.document.byId(ArchitectureGeometry.sourceId(selected))?.kind == "column";
    final overview = state.currentScene().sceneObject(selected) == null;
    final shown = state.plan.levels[state.floorIndex].label;
    function startsOpen(category:String):Bool {
      if (category == FOUNDATIONS) return column;
      return !overview || category == shown || !state.plan.levels.exists(l -> l.label == category);
    }
    return [for (category in categories) PropertyInspectorSection("category:" + category, category,
      groups.get(category) ?? [], startsOpen(category))];
  }

  static function reading(result:Array<PropertyDescriptor>, key:String, label:String, text:String,
      ?category:String, ?description:String):Void
    result.push(HxonSchemaInspector.readOnlyRow("measure." + key, label, text, category ?? "Floor measurements",
      description));

  static function areaText(value:Float):String return value.roundTo(3) + " m²";

  static function resolvedValue(plan:Plan, key:String):Value {
    if (!plan.binding.model.hasBinding(key)) return Nil;
    return switch plan.binding.model.resolve(key) {
      case Ok(found): found;
      case Err(reason): throw Exception('Could not resolve $key: $reason');
    };
  }

  static function fieldVisible(state:ArchitectureSession, plan:Plan, block:Block, name:String,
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
    final strip = archkit.Authoring.isStripOption(name);
    if (strip && name != "stripWidth" && name != "stripDepth") {
      final support = plan.building.foundation;
      if (support == null || (support.spec.axis == "off" && name != "stripStepAxis")) return false;
    }
    final pad = archkit.Authoring.isPadOption(name);
    final raftOption = archkit.Authoring.isRaftOption(name);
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
    if (block.kind == "door" && archkit.Authoring.isDoorTrim(name)) {
      final door = plan.door(id);
      if (door != null) {
        if (name.startsWith("casing") && door.interiorCasing == "none" && door.exteriorCasing == "none") return false;
        if (name == "thresholdRecess" && door.threshold != "recessed") return false;
        if (name.startsWith("threshold") && name != "threshold" && door.threshold == "none") return false;
      }
    }
    if (name == "steelReinforced" && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.assembly
      .wallContribution == framingkit.SteelFraming.ID && w.openings.exists(o -> o.id == id)))) {
      return false;
    }
    final fastening = archkit.Authoring.fasteningFields.contains(name)
      || archkit.Authoring.bracingFields.contains(name);
    if ((name == "steelBase" || fastening) && !plan.building.storeys.exists(l -> l.walls.exists(w -> w.id == id
      && w.assembly.wallContribution == framingkit.SteelFraming.ID))) {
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
    if (block.kind == "roof" && archkit.Authoring.isRoofTrim(name)) {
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
    final floorOption = block.kind == "level" && archkit.Authoring.isFloorOption(name);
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

  static function fieldChoices(plan:Plan, block:Block, name:String,
      choiceCtx:FieldChoiceContext):Null<Array<PropertyOption>> {
    final roof = choiceCtx.roof;
    final upstand = choiceCtx.upstand;
    final scuppers = choiceCtx.scuppers;
    final boardMaterial = choiceCtx.boardMaterial;
    final deckSurface = choiceCtx.deckSurface;
    final opts:Array<PropertyOption> = [];
    if (name == "floorProfile") {
      opts.push(PropertyOption("none", "No framing"));
      for (p in framingkit.SteelPreset.floors()) opts.push(PropertyOption(p.profile, p.profile));
      return opts;
    }
    if (name == "latticePattern" || name == "cassettePattern") {
      opts.push(PropertyOption("none", name == "cassettePattern" ? "No cassettes" : "Solid web"));
      for (p in framingkit.LatticeJoist.patterns()) opts.push(PropertyOption(p, p));
      return opts;
    }
    if (boardMaterial) {
      opts.push(PropertyOption("none", "Unlinked"));
      for (m in plan.binding.value.material)
        opts.push(PropertyOption("project:" + m.header.id, m.header.labels[0]));
      for (m in materialkit.MaterialLibrary.all())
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
        for (e in bimkit.core.Parapet.edges(roof.surface)) if (!upstand.open.contains(e.name)) e.name
      ]);
      case "steelAssembly" if (block.field(name) == null): [];
      default: BimEnumSchema.choices(block.kind, name, upstand != null, scuppers);
    };
    if (choices.length == 0) return [];
    for (choice in choices) opts.push(PropertyOption(choice, choice));
    return opts;
  }

  static function fieldCategory(block:Block, name:String, definition:Bool):String {
    final terrainCat = TerrainInspector.category(block, name);
    if (terrainCat != null) return terrainCat;
    if (archkit.Authoring.isRaftOption(name) || name == "raftEdgeAssembly" || archkit.Authoring.isPadOption(name)
      || name == "padFootings" || archkit.Authoring.isStripOption(name)) {
      return FOUNDATIONS;
    }
    if (name == "steelReinforced") return "Steel framing";
    if (archkit.Authoring.bracingFields.contains(name)) return "Steel bracing";
    if (archkit.Authoring.fasteningFields.contains(name)) return "Steel fastening";
    if (block.kind == "roof" && archkit.Authoring.isRoofTrim(name)) {
      final drainage = name == "scupperEdge" || name.startsWith("gutter") || name.startsWith("downpipe");
      return drainage ? "Roof drainage" : "Roof edges";
    }
    return (definition ? "Shared type · " : "") + block.labels[0];
  }

  static function fieldLabel(state:ArchitectureSession, plan:Plan, block:Block, name:String,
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
    if (archkit.Authoring.isRaftOption(name)) {
      return switch name {
        case "raftThickness": "Raft thickness";
        case "raftProjection": "Raft projection";
        case "raftEdgeWidth": "Raft edge width";
        case "raftExposure": "Raft above ground";
        default: "Raft edge drop";
      };
    }
    if (name == "padFootings") return "Automatic pads";
    if (archkit.Authoring.isPadOption(name)) {
      return switch name {
        case "pad": "Footing";
        case "padWidth": "Pad width";
        case "padDepth": "Pad depth";
        case "padThickness": "Pad thickness";
        default: "Pedestal height";
      };
    }
    if (archkit.Authoring.isStripOption(name)) {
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

  static function fieldReadOnly(state:ArchitectureSession, block:Block, name:String, spec:FieldRule, field:Null<Field>,
      isDropdown:Bool, inherited:Bool):Bool {
    if (state.draft != state.accepted || (inherited && field == null)) return true;
    if (field != null) return !HxonSchemaInspector.isEditableExpression(field.expression);
    final addable = spec.type != "String" && Schema.referenceKind(spec.type) == null && block.kind != "polygonRoom";
    final earth = TerrainInspector.isEarthwork(block.kind, name);
    final raftOption = archkit.Authoring.isRaftOption(name);
    final pad = archkit.Authoring.isPadOption(name);
    final strip = archkit.Authoring.isStripOption(name);
    final fastening = archkit.Authoring.fasteningFields.contains(name)
      || archkit.Authoring.bracingFields.contains(name);
    final floorOption = block.kind == "level" && archkit.Authoring.isFloorOption(name);
    final cassette = name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap";
    final edge = block.kind == "roof" && archkit.Authoring.isRoofTrim(name);
    return !addable && block.kind != "deck" && !(block.kind == "ceiling" && name != "source")
      && !earth && !raftOption && !pad && name != "padFootings" && !strip && block.kind != "penetration"
      && block.kind != "dormer" && block.kind != "stair" && !fastening && !floorOption && !cassette && !edge
      && name != "mark" && !isDropdown && !archkit.Authoring.isDoorTrim(name)
      && !archkit.Authoring.isOpeningDetail(name) && name != "openPercent" && name != "frameWidth"
      && name != "mullions" && name != "transoms";
  }

  /** Project a single HXON block via the reusable `HxonSchemaInspector` with architecture-specific rules. */
  static function inspectBlock(ctx:InspectContext, id:String, automaticRidge:Bool = false,
      outgoing:Bool = false):Void {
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
    final contract = opening || definition ? archkit.OpeningTypes.parameters(block.kind) : null;
    final roof = block.kind == "roof" ? plan.building.roofs.find(r -> r.spec.id == id) : null;
    final upstand = roof?.spec?.trim?.parapet;
    final scuppers = (roof?.spec?.trim?.drainage?.scupperEdge ?? "") != "";
    final hasOpeningType = opening && archkit.OpeningTypes.typeId(block) != "";

    final policy = HxonSchemaFieldPolicy(schema, plan.binding.document, plan.binding.model, plan.binding.context,
      b -> b.kind + ".id_" + (b.id ?? id), (b, name, _, value) -> {
        if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the object again");
        write(state, id, name, value);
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
      final shared = archkit.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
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
        return state.create(archkit.OpeningTypes.setProperty(plan, id, name, value))
          ? Applied : Rejected(state.message);
      });
    },
      choicesFor = (b, name, _) -> {
      final shared = archkit.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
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
      final fastening = archkit.Authoring.fasteningFields.contains(name)
        || archkit.Authoring.bracingFields.contains(name);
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
      final shared = archkit.OpeningTypes.shared(b.kind, name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
      if (boardMaterial) {
        if (resolved is Text(s))
          return PropertyValue.Enum(s == "" ? "none" : archkit.MaterialLibrary.reference(plan, s).key());
      }
      return null;
    },
      readOnlyFor = (b, name, spec, field, _) -> {
      final shared = archkit.OpeningTypes.shared(b.kind, name);
      final inherited = hasOpeningType && shared;
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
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
      final shared = archkit.OpeningTypes.shared(b.kind, name);
      final inherited = hasOpeningType && shared;
      final field = b.field(name);
      final boardMaterial = name.endsWith("Material") && (shared || penetration || b.kind == "skylight"
        || b.kind == "dormer" || (b.kind == "roof" && archkit.Authoring.isRoofTrim(name)));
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
      onReset = (_, name, _) -> resetField(state, plan, id, name),
      canResetFor = (b, name, _, _) -> b.kind != "polygonRoom"
      && !(b.kind == "door" && (name == "hinge" || name == "swing"))
      && !archkit.OpeningTypes.shared(b.kind, name)};

    HxonSchemaInspector.blockDescriptors(block, policy, result);
  }

  static function appendDoorFloor(result:Array<PropertyDescriptor>, o:bimkit.core.Opening):Void {
    if (o.kind != "door") return;
    reading(result, o.id + ".base", "Door base", o.sill + " mm above slab", "Finished floor");
    if (o.floorStep > 0) {
      reading(result, o.id + ".step", "Floor step", o.floorStep + " mm · check transition",
        "Finished floor");
    }
  }

  static function appendSurfacePicker(state:ArchitectureSession, plan:Plan, result:Array<PropertyDescriptor>,
      room:String, level:bimkit.core.Storey, field:String):Void {
    final ceiling = field == "ceilingAssembly";
    final skirting = field == "skirtingAssembly";
    final category = if (skirting) "Skirting" else if (ceiling) "Suspended ceiling" else "Floor finish";
    final key = (if (skirting) "skirting." else if (ceiling) "ceiling." else "finish.") + room;
    final parts = (if (skirting) plan.building.skirtings else if (ceiling) plan.building.roomCeilings
      else plan.building.floorFinishes).get(room);
    final assigned = parts == null ? null : parts[0].assembly;
    final current = assigned?.id ?? "none";
    // A room shows all three pickers at once, so each says which surface it sets.
    final label = if (skirting) "Skirting assembly" else if (ceiling) "Ceiling assembly" else "Floor assembly";
    final block = plan.binding.document.byId(room);
    if (block != null) {
      final thicknesses = Map<String, Float>();
      for (a in plan.binding.value.assembly) {
        if (a.layer.length > 0 && (!skirting || a.layer.length == 1)
          && a.wallContribution == "") {
          var thickness = 0.0;
          for (layer in a.layer) thickness += layer.thickness.amount;
          thicknesses.set(a.header.id ?? "", thickness);
        }
      }
      final policy = schemaPolicy(state, plan, (_, _, _, value) -> {
        if (state.plan != plan || state.draft != state.accepted)
          return PropertyEditResult.Rejected("Select the room again");
        return switch value {
          case Enum(choice): state.create(archkit.AssemblyEdit.roomAssembly(plan, room,
            choice == HxonSchemaInspector.NONE_KEY ? "" : choice, field))
            ? PropertyEditResult.Applied : PropertyEditResult.Rejected(state.message);
          default: PropertyEditResult.Rejected("Choose an assembly");
        };
      });
      policy.descriptorIdFor = (_, _, _) -> key;
      policy.categoryFor = (_, _, _) -> category;
      policy.labelFor = (_, _, _, _, isFormula) -> label + (isFormula ? " (fx)" : "");
      policy.noneLabelFor = (_, _, _) -> if (skirting) "No skirting" else if (ceiling) "No ceiling" else "No finish";
      policy.referenceFilter = (_, _, _, candidate) -> thicknesses.exists(candidate.id ?? "");
      policy.referenceLabelFor = (_, _, _, candidate) -> (candidate.labels.length > 0 ? candidate.labels[0] : "")
        + " · " + (thicknesses.get(candidate.id ?? "") ?? 0.0) + " mm";
      policy.valueFor = (_, _, _, _, _) -> PropertyValue.Enum(current);
      policy.onReset = (b, name, _) -> resetBlockField(state, plan, b, name);
      final descriptor = HxonSchemaInspector.singleField(block, field, policy);
      if (descriptor != null) result.push(descriptor);
    }
    if (assigned != null && parts != null) {
      var volume = 0.0;
      for (p in parts) volume += p.volume();
      if (ceiling || skirting) {
        final floor = plan.building.floorFinishes.get(room);
        final clear = if (skirting) parts[0].height else parts[0].bottom - level.elevation
          - (if (floor == null) 0 else floor[0].height);
        final height = PropertyDescriptorOptions {category,
          unit = "mm",
          step = 10,
          recordHistory = false,
          readOnly = state.draft != state.accepted,
          commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the room again");
            return switch value {
              case Float(n): state.create(archkit.AssemblyEdit.roomHeight(plan, room, n, skirting))
                ? Applied : Rejected(state.message);
              default: Rejected("Enter the height above the finished floor");
            };
          }
        };
        result.push(PropertyDescriptor(key + ".clear", skirting ? "Height" : "Clear height", PropertyType.Float,
          () -> PropertyValue.Float(clear), (_, _) -> {}, height));
        if (skirting) {
          var length = 0.0;
          for (p in parts) length += p.length();
          reading(result, key + ".length", "Installed length", Math.fround(length) / 1000 + " m", category);
          reading(result, key + ".depth", "Thickness", parts[0].depth + " mm", category);
          reading(result, key + ".material", "Material", assigned.layers[0].material, category);
          return;
        }
        reading(result, key + ".gap", "Cavity",
          (level.elevation + level.clearHeight - parts[0].bottom - assigned.thickness) + " mm", category);
      }
      reading(result, key + ".area", "Coverage", areaText(volume / assigned.thickness / 1e6), category);
      reading(result, key + ".thickness", ceiling ? "Thickness" : "Above slab", assigned.thickness + " mm", category);
      for (layer in assigned.layers)
        reading(result, key + ".course." + layer.id, layer.material, layer.thickness + " mm", category);
    }
  }

  static function appendFinishPickers(state:ArchitectureSession, plan:Plan, result:Array<PropertyDescriptor>,
      room:String, level:bimkit.core.Storey):Void {
    for (field in ["floorFinish", "skirtingAssembly", "ceilingAssembly"])
      appendSurfacePicker(state, plan, result, room, level, field);
  }

  static function appendLayerQuantity(ctx:InspectContext, ownerId:String, layer:bimkit.core.Layer, label:String,
      volume:Float):Void {
    final plan = ctx.plan;
    final result = ctx.result;
    inspectBlock(ctx, layer.id);
    final block = plan.binding.document.byId(layer.id);
    final group = (block == null ? layer.material : block.labels[0]) + "  #" + layer.id;
    final material = layer.definition;
    if (material != null) {
      reading(result, ownerId + ".material." + layer.id, "Material", material.name + "  · " + material.id, group);
      reading(result, ownerId + ".density." + layer.id, "Density", material.physical.density + " kg/m³", group);
      reading(result, ownerId + ".mass." + layer.id, "Mass",
        materialkit.MaterialProperties.massKg(material, volume).roundTo(2) + " kg", group);
    }
    reading(result, ownerId + ".volume." + layer.id, label, Math.fround(volume / 1e6) / 1000 + " m³", group);
  }

  static function appendRoof(ctx:InspectContext, id:String, r:bimkit.core.Roof):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final result = ctx.result;
    inspectBlock(ctx, id, r.spec.form == "hip");
    if (r.layers.length > 0) {
      reading(result, id + ".total", "Total thickness", r.spec.thickness + " mm",
        "Roof measurements");
    }
    final parapet = r.spec.trim?.parapet;
    reading(result, id + ".peak", "Highest point", (r.peak() + (parapet?.height ?? 0)) + " mm", "Roof measurements");
    if (parapet != null) {
      for (run in bimkit.core.Parapet.edges(r.surface)) {
        final options = PropertyDescriptorOptions {
          category = "Parapet edges",
          recordHistory = false,
          readOnly = state.draft != state.accepted
        };
        final name = run.name;
        final gaps = parapet.open;
        final enabled = !gaps.contains(name);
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
        result.push(PropertyDescriptor("roof." + id + ".parapet." + name, name + " · " + length / 1000 + " m",
          PropertyType.Bool, () -> PropertyValue.Bool(enabled), (_, _) -> {}, options));
      }
    }
    for (part in r.layers) {
      appendLayerQuantity(ctx, id, part.layer, "Volume", part.volume);
    }
    for (part in r.trim) {
      final group = if (r.owner(part) != id) "Roof openings" else if (part.runs.length > 0
        || part.label == "Downpipe") "Roof drainage" else "Roof edges";
      reading(result, part.id + ".volume", part.label + " volume",
        Math.fround(part.volume() / 1000) / 1000000 + " m³", group);
      if (part.runs.length > 0) {
        var length = 0.0;
        var count = 0;
        for (run in part.runs) {
          length += run.end - run.start;
          if (run.outlet != null) count++;
          final drop = run.discharge;
          if (drop != null && plan.building.terrain != null) {
            final name = run.edge == "" ? "Pipe " + count : run.edge;
            final info = plan.building.drainage != null || !drop.surveyed ? " · " + drop.destination() : "";
            reading(result, part.id + ".foot" + count, name + " discharge", Math.round(drop.foot.z) + " mm" + info,
              group);
          }
        }
        if (part.label == "Collector")
          reading(result, part.id + ".outlets", "Scuppers", [for (run in part.runs) run.edge].join(", "), group);
        else reading(result, part.id + ".length", "Gutter length", length / 1000 + " m", group);
        reading(result, part.id + ".pipes", "Downpipes", '${count}', group);
      }
      if (part.label == "Fascia") {
        reading(result, part.id + ".height", "Fascia height", part.height + " mm",
          "Roof edges");
      }
    }
    for (length in [false, true]) {
      for (end in r.ends) {
        if (length || (r.spec.form == "hip" && end.gableId == null)) {
          final options = PropertyDescriptorOptions {
            category = (length ? "Edge overhangs" : "Edge pitches") + " · auto to inherit",
            recordHistory = false,
            unit = length ? "mm" : "%"
          };
          final custom = length ? end.eave?.overhang : end.slope?.pitch;
          final computed = length ? !archkit.RoofEdit.overhangEditable(plan, id, end)
            : !archkit.RoofEdit.pitchEditable(plan, id, end);
          options.readOnly = computed || state.draft != state.accepted;
          options.commit = (_, value, _) -> {
            final text = switch value {
              case Text(s): s;
              default: "";
            };
            final n = switch app.core.ui.DraftInput.integer(text) {
              case Ok(v): v;
              case Err(_): null;
            };
            if (text != "auto" && (n == null || '${n}' != text || n < (length ? 0 : 1))) {
              return Rejected(length
                ? "Enter non-negative whole millimetres or auto" : "Enter a positive whole percent or auto");
            }
            return state.create(length ? archkit.RoofEdit.setOverhang(state.plan, id, end, n)
              : archkit.RoofEdit.setPitch(state.plan, id, end, n)) ? Applied : Rejected(state.message);
          };
          final key = "roof." + id + "." + end.owner + "." + end.face + (length ? ".overhang" : ".pitch");
          final label = end.face + " #" + end.owner
            + (if (computed) " (fx)" else if (custom == null) " (auto)" else "");
          final amount = custom ?? (if (length) r.spec.overhang else r.spec.pitch);
          result.push(PropertyDescriptor(key, label, PropertyType.Text, () -> PropertyValue.Text('${amount}'),
            (_, _) -> {}, options));
        }
      }
    }
  }

  static function appendPolygonRoom(ctx:InspectContext, l:bimkit.core.Storey, polygon:bimkit.core.PolygonRoom,
      id:String):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final result = ctx.result;
    if (polygon.id == id) appendFinishPickers(state, plan, result, id, l);
    reading(result, polygon.id + ".usable", "Usable area", areaText(polygon.usableM2));
    reading(result, polygon.id + ".axis", "Centreline area", areaText(polygon.areaM2));
    reading(result, polygon.id + ".length", "Perimeter", polygon.perimeterM.roundTo(3) + " m");
    inspectBlock(ctx, polygon.id);
    if (polygon.id == id) {
      final floor = polygon.parts[0];
      reading(result, id + ".total", "Slab thickness", floor.height + " mm");
      for (course in floor.layers())
        appendLayerQuantity(ctx, id, course.layer, "Panel volume", course.volume);
    }
    for (part in polygon.parts) {
      if (part.id == id && !part.floor) {
        final angle = archkit.PolygonAngle(polygon, part);
        function toggle(isLength:Bool, on:Bool):Void {
          final lock = PropertyDescriptorOptions {category = part.start.label,
            recordHistory = false,
            readOnly = state.draft != state.accepted,
            commit = (_, value, _) -> {
              if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
              return switch value {
                case Bool(enabled): state.create(isLength ? plan.lockWallLength(part.id, enabled)
                  : plan.lockWallAngle(part.id, enabled)) ? Applied : Rejected(state.message);
                default: Rejected("Choose whether to lock this dimension");
              };
            }
          };
          result.push(PropertyDescriptor((isLength ? "polygon.lengthLock." : "polygon.lock.") + id,
            isLength ? "Lock length" : "Lock angle", PropertyType.Bool, () -> PropertyValue.Bool(on), (_, _) -> {},
            lock));
        }
        final fixedLength = plan.lengthLock(part.start.id) != 0;
        toggle(true, fixedLength);
        final length = PropertyDescriptorOptions {category = part.start.label,
          unit = "mm",
          step = 10,
          recordHistory = false,
          readOnly = fixedLength || state.draft != state.accepted,
          commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
            return switch value {
              case Float(n): state.create(plan.setWallLength(part.id, n)) ? Applied : Rejected(state.message);
              default: Rejected("Enter a length in millimetres");
            };
          }
        };
        result.push(PropertyDescriptor("polygon.length." + id, "Length", PropertyType.Float,
          () -> PropertyValue.Float(Math.round(part.length())), (_, _) -> {}, length));
        final locked = plan.angleLock(part.start.id) != 0;
        toggle(false, locked);
        final options = PropertyDescriptorOptions {category = part.start.label,
          unit = "°",
          step = 1,
          recordHistory = false,
          readOnly = locked || state.draft != state.accepted,
          commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
            return switch value {
              case Float(n): state.create(plan.setWallAngle(part.id, n)) ? Applied : Rejected(state.message);
              default: Rejected("Enter an angle in degrees");
            };
          }
        };
        result.push(PropertyDescriptor("polygon.angle." + id, "Start angle", PropertyType.Float,
          () -> PropertyValue.Float(angle.shown()), (_, _) -> {}, options));
        inspectBlock(ctx, part.start.id, false, true);
        inspectBlock(ctx, part.end.id);
      }
    }
    inspectBlock(ctx, l.id);
  }

  static function appendWall(ctx:InspectContext, selected:String, l:bimkit.core.Storey, w:bimkit.core.Wall,
      id:String):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final revision = ctx.revision;
    final result = ctx.result;
    final run = w.cabinetRun;
    final cabinets = run == null || selected == "hxon:" + id ? null
      : CabinetRunView(l, w, run, state.generation(), revision);
    final panel = cabinets?.selected(selected);
    if (run != null && cabinets != null && panel != null) {
      final part = panel.part;
      final at = panel.world;
      reading(result, "cabinet.panel", "Panel", part.component.label.split(" / ").pop() ?? "", "Cabinet panel");
      reading(result, "cabinet.number", "Cabinet", part.cabinet + " of " + run.count, "Cabinet panel");
      reading(result, "cabinet.blank", "Blank", part.length + " × " + part.width + " × " + part.thickness + " mm",
        "Cabinet panel");
      reading(result, "cabinet.material", "Material", part.material, "Cabinet panel");
      reading(result, "cabinet.identical", "Identical blanks", cabinets.identical(part) + " in this run",
        "Cabinet panel");
      reading(result, "cabinet.centre", "Centre",
        [for (v in [at.x, at.y, at.z]) v.roundTo(1)].join(", ") + " mm", "Cabinet panel");
    }
    ConstraintInspector.append(state, id, result);
    ConstraintInspector.wallDriver(state, l, w, result);
    final network = l.wallNetwork();
    final nodes = network.along(id);
    function detail(key:String, label:String, text:String):Void
      result.push(HxonSchemaInspector.readOnlyRow("connections." + id + "." + key, label, text, "Wall connections"));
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
      final label = if (i == 0) "Start" else if (i == nodes.length - 1) "End" else "Join " + i;
      detail("node" + i, label, kind + " " + node.x + "," + node.y + " mm");
    }
    final neighbors = network.neighbors(id);
    if (neighbors.length == 1) detail("neighbor." + neighbors[0], "Connected", neighbors[0]);
    else for (i in 0...neighbors.length)
      detail("neighbor." + neighbors[i], "Connected " + (i + 1), neighbors[i]);
    inspectBlock(ctx, plan.wallBlock(id)?.id ?? id);
    inspectBlock(ctx, w.owner);
    inspectBlock(ctx, l.id);
    inspectBlock(ctx, w.assembly.id);
    if (run != null) {
      // Its cabinets select the wall they stand on, so the run is named among its own properties.
      final runName = renameField(state, run.id, "Cabinet run name");
      if (runName != null) result.push(runName);
      inspectBlock(ctx, run.id);
    }
    for (stud in w.backingStuds) inspectBlock(ctx, stud.id);
    for (change in w.studOverrides) inspectBlock(ctx, change.id);
    final machining = w.machining;
    if (machining != null) {
      for (studRun in machining.studRuns) inspectBlock(ctx, studRun.id);
      for (trackRun in machining.trackRuns) inspectBlock(ctx, trackRun.id);
      for (chamfer in machining.chamfers) inspectBlock(ctx, chamfer.id);
    }
    final head = bimkit.core.Roof.headFor(plan.building, w);
    final parts = bimkit.core.WallLayer.ordered(w);
    if (parts.length > 0 && parts[0].layer.id != w.assembly.layers[0].id) parts.reverse();
    for (part in parts) {
      appendLayerQuantity(ctx, id, part.layer, "Net volume", part.volume(w, l.clearHeight, head));
    }
  }

  public static function properties(state:ArchitectureSession, selected:String):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    final plan = state.plan;
    final revision = state.revision();
    final schema = plan.binding.schema;
    final ctx:InspectContext = {state: state, plan: plan, schema: schema, revision: revision, result: result};
    final named = nameField(state, selected);
    if (named != null) result.push(named);
    final sourceLoc = sourceLinkTarget(state, selected);
    if (sourceLoc != null) {
      final compact = sourceLoc.imported ? '#${sourceLoc.blockId} · ${sourceLoc.fileName()}:${sourceLoc.line}'
        : '#${sourceLoc.blockId} · line ${sourceLoc.line}';
      reading(result, "source." + sourceLoc.blockId, "Source location", compact, "Identity", sourceLoc.describe());
    }
    function inspect(id:String):Void inspectBlock(ctx, id);
    state.workbenches.collectInspectorProperties(state.workbenchContext(), selected, result);
    final id = ArchitectureGeometry.sourceId(selected);
    for (level in plan.levels) {
      for (d in level.decks) {
        if (d.id == id) {
          inspect(id);
          reading(result, id + ".area", "Deck area", areaText(d.areaM2()), "Exterior deck");
          reading(result, id + ".elevation", "Surface elevation", d.top + " mm", "Exterior deck");
          reading(result, id + ".length", "Guard length", d.guardLength / 1000 + " m", "Exterior deck");
          if (d.framed()) {
            final panes = d.parts.filter(p -> p.id.contains(":derived:guard-glass-"));
            reading(result, id + ".posts", "Posts", "" + d.parts.count(p -> p.id.contains(":derived:guard-post-")),
              "Exterior deck");
            if (panes.length > 0) reading(result, id + ".panes", "Glass panels", "" + panes.length, "Exterior deck");
            else reading(result, id + ".bars", "Vertical bars",
              "" + d.parts.count(p -> p.id.contains(":derived:guard-bar-")), "Exterior deck");
          }
          return result;
        }
      }
    }
    for (level in plan.building.storeys) {
      for (panel in level.ceilings) {
        if (panel.id == id) {
          final spec = panel.ceiling ?? throw Exception("Missing ceiling");
          inspect(spec.source);
          for (input in plan.binding.value.level) {
            for (c in input.ceiling) {
              if (c.header.id == spec.source) {
                for (hole in c.ceilingVoid) {
                  if (hole.header.id != null) inspect(hole.header.id);
                }
                for (line in c.ceilingSupport) {
                  if (line.header.id != null) inspect(line.header.id);
                }
              }
            }
          }
          reading(result, id + ".bay", "Ceiling bay", panel.part.width + " × " + panel.part.depth + " mm");
          return result;
        }
      }
    }
    if (TerrainInspector.append(state, selected, result, inspect)) return result;
    final services = state.shownServices();
    final serviceRun = services == null ? [] : services.segments.filter(s -> s.id == id);
    if (serviceRun.length > 0) {
      reading(result, id + ".system", "System", serviceRun[0].system, serviceRun[0].label);
      reading(result, id + ".diameter", "Diameter", serviceRun[0].diameter + " mm", serviceRun[0].label);
      reading(result, id + ".length", "Length", Math.round(serviceRun.fold(0.0, (sum, s) -> sum + s.length())) + " mm",
        serviceRun[0].label);
      return result;
    }
    final point = services?.points?.find(p -> p.id == id);
    if (point != null) {
      final system = services?.at(point)?.system;
      if (system != null) reading(result, id + ".system", "System", system, point.label);
      if (point.device != "") reading(result, id + ".device", "Device", point.device, point.label);
      for (axis => value in ["x" => point.x, "y" => point.y, "z" => point.z])
        reading(result, id + "." + axis, axis.toUpperCase(), Math.round(value) + " mm", point.label);
      return result;
    }
    final raft = plan.building.raft;
    if (raft != null && (id == raft.spec.level || !selected.startsWith("hxon:"))) {
      reading(result, "raft.area", "Footprint", areaText(raft.area / 1e6), "Raft foundation");
      reading(result, "raft.volume", "Concrete", Math.fround(raft.volume() / 1e6) / 1000 + " m³", "Raft foundation");
      if (id == raft.spec.level) {
        inspect(id);
        return result;
      }
    }
    final foundation = plan.building.foundation;
    if (foundation != null && (id == foundation.spec.level || !selected.startsWith("hxon:"))) {
      if (foundation.spec.axis != "off") {
        reading(result, "strip.base", "Lowest base", foundation.bottom + " mm", "Strip foundation");
        reading(result, "strip.risers", "Step faces", '${foundation.risers.length}', "Strip foundation");
      }
      reading(result, "strip.area", "Footprint", areaText(foundation.area / 1e6), "Strip foundation");
      reading(result, "strip.volume", "Concrete", Math.fround(foundation.volume() / 1e6) / 1000 + " m³",
        "Strip foundation");
      if (id == foundation.spec.level) {
        inspect(id);
        return result;
      }
    }
    if (plan.binding.document.byId(id)?.kind == "penetration") {
      inspect(id);
      for (roof in plan.building.roofs) {
        for (part in roof.trim) {
          if (part.id == id) {
            final body = part.sleeves[0];
            reading(result, id + ".top", "Top of shaft", Math.round(body.base + body.height) + " mm",
              "Roof penetration");
            reading(result, id + ".bore", "Clear opening",
              body.innerWidth + (body.round ? "" : " × " + body.innerDepth) + " mm", "Roof penetration");
          }
        }
      }
      return result;
    }
    if (plan.binding.document.byId(id)?.kind == "skylight" || plan.binding.document.byId(id)?.kind == "dormer") {
      inspect(id);
      for (r in plan.building.roofs) {
        for (d in r.spec.dormers) {
          if (d.id == id) {
            final cut = r.openings.find(o -> o.id == id);
            if (cut != null) {
              final joined = cut.outline.length > 0;
              reading(result, id + ".join", "Roof connection",
                if (joined)(if (d.form == "gable") "Two valleys" else "Straight intersection") else "Box · rear wall",
                "Dormer measurements");
              final host = switch bimkit.core.RoofOpening.plane(r.surface, d.x, d.y) {
                case Ok(found): found;
                case Err(reason): throw Exception('Dormer ${d.id} has no host plane: $reason');
              };
              final acrossX = Math.abs(host.dy) > Math.abs(host.dx);
              final span = acrossX ? cut.north() - cut.south() : cut.right() - cut.left();
              reading(result, id + ".run", "Actual depth", Math.round(span) + " mm", "Dormer measurements");
            }
          }
        }
      }
      return result;
    }
    for (r in plan.building.roofs) {
      if (r.spec.id == id) {
        appendRoof(ctx, id, r);
        return result;
      }
    }
    for (s in plan.building.stairs) {
      if (s.spec.id == id) {
        inspect(id);
        reading(result, id + ".count", "Risers", s.count + " × " + s.riser.roundTo(1) + " mm");
        for (i in 0...s.strips.length) {
          final f = s.strips[i];
          if (i == 1 && s.spec.winders > 0) reading(result, id + ".turn", "Winder treads", '${f.steps}');
          else if (i == 1) reading(result, id + ".landing", "Landing", f.width + " × " + f.run + " mm");
          else reading(result, id + ".going" + i, i == 0 ? "Treads" : "Upper treads",
            f.steps + " × " + f.going.roundTo(1) + " mm");
        }
        if (s.spec.balanced && s.spec.winders > 0)
          reading(result, id + ".walk", "Going on walking line", s.turnGoing().roundTo(1) + " mm");
        var openingArea = 0.0;
        for (p in s.openings) openingArea += p.width * 1.0 * p.depth;
        reading(result, id + ".opening", "Slab opening", Math.fround(openingArea / 10000) / 100 + " m²");
        return result;
      }
    }
    for (b in plan.building.beams) {
      if (b.spec.id == id) {
        inspect(id);
        reading(result, id + ".span", "Clear span", b.span + " mm");
        reading(result, id + ".bottom", "Underside elevation", b.bottom + " mm");
        return result;
      }
    }
    for (c in plan.building.columns) {
      if (c.id == id) {
        inspect(id);
        final footing = plan.building.pads.find(p -> p.column.id == id);
        if (footing != null) {
          final r = footing.footprint;
          reading(result, id + ".padSize", "Footprint", (r.east - r.west) + " × " + (r.north - r.south) + " mm",
            "Pad footings");
          reading(result, id + ".padVolume", "Net concrete", Math.fround(footing.volume() / 1e6) / 1000 + " m³",
            "Pad footings");
        }
        reading(result, id + ".height", "Column height", c.height + " mm");
        return result;
      }
    }
    for (l in plan.building.storeys) {
      for (polygon in l.polygons) {
        for (part in polygon.parts) {
          for (o in part.openings) {
            if (o.id == id) {
              final type = OpeningTypeInspector.append(state, o, result);
              if (type != "") inspect(type);
              appendDoorFloor(result, o);
              inspect(o.id);
              reading(result, id + ".host", "Wall", part.label);
              reading(result, id + ".remaining", "End clearance",
                Math.round(part.length() - o.along - o.width) + " mm");
              return result;
            }
          }
        }
      }
      for (polygon in l.polygons) {
        if (polygon.parts.exists(part -> part.id == id)) {
          appendPolygonRoom(ctx, l, polygon, id);
          return result;
        }
      }
      for (space in l.spaces) {
        if (id == space.id && !l.slabs.exists(p -> p.space.id == id)) {
          appendFinishPickers(state, plan, result, id, l);
          inspect(id);
          return result;
        }
      }
      for (panel in l.slabs) {
        if (id == panel.id || id == panel.space.id) {
          appendFinishPickers(state, plan, result, panel.space.id, l);
          for (input in plan.binding.value.level) {
            if (input.header.id == l.id) {
              for (hole in input.floorVoid) {
                if (hole.header.id != null) inspect(hole.header.id);
              }
              for (line in input.floorSupport) {
                if (line.header.id != null) inspect(line.header.id);
              }
            }
          }
          final room = panel.space;
          final measure = plan.roomMeasure(l, room);
          final clear = measure.clear;
          if (!archkit.PlanDrawing.hasEntrance(l, room)) reading(result, room.id + ".access", "Entrance", "No door");
          reading(result, room.id + ".usable", "Usable area", areaText(measure.areaM2));
          reading(result, room.id + ".baseline", "Centreline area", areaText(room.areaM2()));
          reading(result, room.id + ".spans", "Clear spans", clear == null ? "No clear floor"
            : clear.width() + " × " + clear.depth() + " mm");
          ConstraintInspector.append(state, room.id, result);
          final widthLock = archkit.DimensionLock.has(plan, room.id, true);
          final depthLock = archkit.DimensionLock.has(plan, room.id, false);
          if (widthLock || depthLock) {
            reading(result, room.id + ".locks", "Locked",
              if (widthLock && depthLock) "Width and depth" else if (widthLock) "Width" else "Depth");
          }
          reading(result, room.id + ".perimeter", "Inside perimeter", measure.perimeterM + " m");
          inspect(room.id);
          for (part in panel.space.parts) {
            if (part.id != panel.space.id) inspect(part.id);
          }
          inspect(l.id);
          if (panel.assembly != null) {
            reading(result, panel.id + ".total", "Slab thickness", panel.thickness + " mm");
            for (part in panel.layers)
              appendLayerQuantity(ctx, id, part.layer, "Panel volume", part.volume);
          }
          return result;
        }
      }
      for (w in l.walls) {
        if (w.id == id) {
          appendWall(ctx, selected, l, w, id);
          return result;
        }
        for (o in w.openings) {
          if (o.id == id) {
            ConstraintInspector.append(state, o.id, result);
            ConstraintInspector.openingDriver(state, w, o, result);
            final type = OpeningTypeInspector.append(state, o, result);
            OpeningAlignmentInspector.append(state, l.id, w.vertical, o.id, result);
            if (type != "") inspect(type);
            appendDoorFloor(result, o);
            inspect(o.id);
            inspect(w.owner);
            return result;
          }
        }
      }
    }
    final level = plan.levels[state.floorIndex];
    final faces = plan.enclosures(state.floorIndex);
    for (i in 0...faces.length) {
      final face = faces[i];
      final measure = plan.enclosureMeasure(level, face);
      final options = PropertyDescriptorOptions {
        category = "Detected enclosures",
        description = areaText(face.areaM2) + " axis",
        readOnly = true,
        recordHistory = false
      };
      final text = areaText(measure.areaM2) + " usable";
      result.push(PropertyDescriptor("enclosure." + state.floorIndex + "." + i, "Enclosure " + (i + 1),
        PropertyType.Text, () -> PropertyValue.Text(text), (_, _) -> {}, options));
    }
    for (l in plan.building.storeys) inspect(l.id);
    return result;
  }
}
