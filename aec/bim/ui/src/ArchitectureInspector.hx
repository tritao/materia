package materia.bim.ui;

import haxeon.ui.hxon.HxonSchemaInspector;
import haxeon.ui.hxon.HxonSchemaInspector.HxonSchemaFieldPolicy;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import materia.arch.Plan;
import materia.framing.authoring.BimEnumSchema;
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
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import std.Exception;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Value;
import std.schema.Schema;
import std.schema.Schema.FieldRule;

typedef InspectContext = {
  final state:ArchitectureSession;
  final plan:Plan;
  final schema:Schema;
  final revision:Int;
  final result:Array<PropertyDescriptor>;
}

class ArchitectureInspector {
  /** The authored blocks whose first label is a name. Other labels, such as a layer's material, mean something else. */
  static final NAMED:ReadonlyArray<String> = [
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

  /** Resolve the HXON source block backing the currently selected element, or null when viewing the overview. */
  public static function sourceLinkTarget(state:ArchitectureSession, selected:String):Null<HxonSourceLocation> {
    if (selected == "scene") {
      final treeKey = state.currentScene().treeSelectionKey();
      if (treeKey != "scene") {
        final fromTree = state.sourceLocation(treeKey);
        if (fromTree != null) return fromTree;
      }
      return state.localRoom == "" ? null : state.sourceLocation(state.localRoom);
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

  internal static function write(state:ArchitectureSession, id:String, name:String, value:PropertyValue):Void {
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
      state.create(materia.arch.Authoring.deckOption(state.plan, id, name, scalar));
    else if (block != null && block.kind == "ceiling")
      state.create(materia.arch.Authoring.ceilingOption(state.plan, id, name, scalar));
    else if (block != null && materia.arch.OpeningTypes.shared(block.kind, name))
      state.create(materia.arch.OpeningTypes.setProperty(state.plan, id, name, scalar));
    else if (state.plan.building.stairs.exists(s -> s.spec.id == id))
      state.create(materia.arch.Authoring.stairOption(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "penetration"
      && (name.endsWith("Material") || name == "depth")) {
      state.create(materia.arch.Authoring.penetrationOption(state.plan, id, name, scalar));
    }
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && (name == "junction" || name == "overhang"))
      state.create(materia.arch.Authoring.dormerJoin(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "dormer" && name.endsWith("Material"))
      state.create(materia.arch.Authoring.dormerMaterial(state.plan, id, name, scalar));
    else if (state.plan.binding.document.byId(id)?.kind == "skylight"
      && (name.endsWith("Material") || name == "frameWidth")) {
      state.create(materia.arch.Authoring.skylightOption(state.plan, id, name, scalar));
    }
    else if (block != null && block.kind == "roof" && name == "form") {
      if (value is Enum(form)) state.create(materia.arch.RoofEdit.setForm(state.plan, id, form));
    } else if (block != null && block.kind == "door" && (name == "hinge" || name == "swing")) {
      final door = state.plan.door(id);
      if (door != null) {
        if (value is Enum(side)) {
          if (side != (name == "hinge" ? door.hinge : door.swing))
            state.create(materia.arch.Authoring.flipDoor(state.plan, id, name == "hinge"));
        }
      }
    } else if (materia.arch.Authoring.isRoofTrim(name))
      state.create(materia.arch.Authoring.roofTrim(state.plan, id, name, scalar));
    else if (name == "cassettePattern" || name == "cassetteSpacing" || name == "ventGap")
      state.create(materia.arch.Authoring.cassetteOption(state.plan, id, name, scalar));
    else if (materia.arch.Authoring.fasteningFields.contains(name)
      || materia.arch.Authoring.bracingFields.contains(name)) {
      state.create(materia.arch.Authoring.fastening(state.plan, id, name, scalar));
    }
    else if (materia.arch.Authoring.isEarthworkOption(name) || materia.arch.Authoring.isRaftOption(name)
      || materia.arch.Authoring
      .isPadOption(name) || name == "padFootings" || name == "bearing" || materia.arch.Authoring.isStripOption(name)) {
      state.create(materia.arch.Authoring.foundationOption(state.plan, id, name, scalar));
    }
    else if (name == "steelBase") state.create(materia.arch.Authoring.steelBase(state.plan, id, scalar));
    else if (materia.arch.Authoring.isFloorOption(name))
      state.create(materia.arch.Authoring.floorOption(state.plan, id, name, scalar));
    else if (name == "mark" || materia.arch.Authoring.isDoorTrim(name) || materia.arch.Authoring.isOpeningDetail(name)
      || name == "frameFinish" || name == "handle" || name == "openingMode"
      || (name == "hinge" && state.plan.door(id) == null) || name == "operation" || name == "openPercent"
      || name == "frameWidth" || name == "mullions" || name == "transoms") {
      state.create(materia.arch.Authoring.openingOption(state.plan, id, name, scalar));
    }
    else if (block != null && block.field(name) == null)
      state.create(materia.arch.Authoring.setProperty(state.plan, id, name, scalar));
    else state.write(id, name, scalar);
  }

  /** Shared block-key mapping for `materia.arch.Plan` documents. */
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

  internal static function resetField(state:ArchitectureSession, plan:Plan, id:String, name:String):Void {
    final block = plan.binding.document.byId(id);
    if (block != null) resetBlockField(state, plan, block, name);
  }

  static function rename(plan:Plan, id:String, name:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err("Select the object again");
    if (name.trim() == "") return Err("Enter a name");
    return Plan.resolve(try plan.binding.restructure([std.document.StructureEdit.Rename(block, 0, name.trim())]));
  }

  static function nameField(state:ArchitectureSession, selected:String):Null<PropertyDescriptor> {
    if (state.drainEdit != null || state.tool == "Terrain" || state.tool == "Place") return null;
    final plan = state.plan;
    var id = ArchitectureGeometry.sourceId(selected);
    var label = "Name";
    if (!selected.startsWith("hxon:")) {
      final room = state.localRoom;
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

  internal static function renameField(state:ArchitectureSession, id:String, label:String,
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
      if (category == ArchitectureFieldPolicy.FOUNDATIONS) return column;
      return !overview || category == shown || !state.plan.levels.exists(l -> l.label == category);
    }
    return [for (category in categories) PropertyInspectorSection("category:" + category, category,
      groups.get(category) ?? [], startsOpen(category))];
  }

  internal static function reading(result:Array<PropertyDescriptor>, key:String, label:String, text:String,
      ?category:String, ?description:String):Void
    result.push(HxonSchemaInspector.readOnlyRow("measure." + key, label, text, category ?? "Floor measurements",
      description));

  internal static function areaText(value:Float):String return value.roundTo(3) + " m²";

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
    function inspect(id:String):Void ArchitectureFieldPolicy.inspectBlock(ctx, id);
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
              final host = switch materia.bim.core.RoofOpening.plane(r.surface, d.x, d.y) {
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
        ArchitectureElementInspector.appendRoof(ctx, id, r);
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
              ArchitectureElementInspector.appendDoorFloor(result, o);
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
          ArchitectureElementInspector.appendPolygonRoom(ctx, l, polygon, id);
          return result;
        }
      }
      for (space in l.spaces) {
        if (id == space.id && !l.slabs.exists(p -> p.space.id == id)) {
          ArchitectureElementInspector.appendFinishPickers(state, plan, result, id, l);
          inspect(id);
          return result;
        }
      }
      for (panel in l.slabs) {
        if (id == panel.id || id == panel.space.id) {
          ArchitectureElementInspector.appendFinishPickers(state, plan, result, panel.space.id, l);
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
          if (!materia.arch.PlanDrawing.hasEntrance(l, room))
            reading(result, room.id + ".access", "Entrance", "No door");
          reading(result, room.id + ".usable", "Usable area", areaText(measure.areaM2));
          reading(result, room.id + ".baseline", "Centreline area", areaText(room.areaM2()));
          reading(result, room.id + ".spans", "Clear spans", clear == null ? "No clear floor"
            : clear.width() + " × " + clear.depth() + " mm");
          ConstraintInspector.append(state, room.id, result);
          final widthLock = materia.arch.DimensionLock.has(plan, room.id, true);
          final depthLock = materia.arch.DimensionLock.has(plan, room.id, false);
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
              ArchitectureElementInspector.appendLayerQuantity(ctx, id, part.layer, "Panel volume", part.volume);
          }
          return result;
        }
      }
      for (w in l.walls) {
        if (w.id == id) {
          ArchitectureElementInspector.appendWall(ctx, selected, l, w, id);
          return result;
        }
        for (o in w.openings) {
          if (o.id == id) {
            ConstraintInspector.append(state, o.id, result);
            ConstraintInspector.openingDriver(state, w, o, result);
            final type = OpeningTypeInspector.append(state, o, result);
            OpeningAlignmentInspector.append(state, l.id, w.vertical, o.id, result);
            if (type != "") inspect(type);
            ArchitectureElementInspector.appendDoorFloor(result, o);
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
