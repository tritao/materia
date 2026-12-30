package materia.bim.ui;

import haxeon.ui.hxon.HxonSchemaInspector;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.bim.ui.CabinetRunView.CabinetRunOptions;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import std.text.Numbers;

/** Internal section builders for finishes, roofs, polygon rooms, walls, and cabinetry inside `ArchitectureInspector`. */
class ArchitectureElementInspector {
  public static function appendDoorFloor(result:Array<PropertyDescriptor>, o:materia.bim.core.Opening):Void {
    if (o.kind != "door") return;
    ArchitectureInspector.reading(result, o.id + ".base", "Door base", o.sill + " mm above slab", "Finished floor");
    if (o.floorStep > 0) {
      ArchitectureInspector.reading(result, o.id + ".step", "Floor step", o.floorStep + " mm · check transition",
        "Finished floor");
    }
  }

  public static function appendSurfacePicker(state:ArchitectureSession, plan:Plan, result:Array<PropertyDescriptor>,
      room:String, level:materia.bim.core.Storey, field:String):Void {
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
      final policy = ArchitectureInspector.schemaPolicy(state, plan, (_, _, _, value) -> {
        if (state.plan != plan || state.draft != state.accepted)
          return PropertyEditResult.Rejected("Select the room again");
        return switch value {
          case Enum(choice): state.create(materia.arch.AssemblyEdit.roomAssembly(plan, room,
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
      policy.onReset = (b, name, _) -> ArchitectureInspector.resetBlockField(state, plan, b, name);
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
              case Float(n): state.create(materia.arch.AssemblyEdit.roomHeight(plan, room, n, skirting))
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
          ArchitectureInspector.reading(result, key + ".length", "Installed length",
            Math.fround(length) / 1000 + " m", category);
          ArchitectureInspector.reading(result, key + ".depth", "Thickness", parts[0].depth + " mm", category);
          ArchitectureInspector.reading(result, key + ".material", "Material", assigned.layers[0].material, category);
          return;
        }
        ArchitectureInspector.reading(result, key + ".gap", "Cavity",
          (level.elevation + level.clearHeight - parts[0].bottom - assigned.thickness) + " mm", category);
      }
      ArchitectureInspector.reading(result, key + ".area", "Coverage",
        ArchitectureInspector.areaText(volume / assigned.thickness / 1e6), category);
      ArchitectureInspector.reading(result, key + ".thickness", ceiling ? "Thickness" : "Above slab",
        assigned.thickness + " mm", category);
      for (layer in assigned.layers) {
        ArchitectureInspector.reading(result, key + ".course." + layer.id, layer.material, layer.thickness + " mm",
          category);
      }
    }
  }

  public static function appendFinishPickers(state:ArchitectureSession, plan:Plan, result:Array<PropertyDescriptor>,
      room:String, level:materia.bim.core.Storey):Void {
    for (field in ["floorFinish", "skirtingAssembly", "ceilingAssembly"])
      appendSurfacePicker(state, plan, result, room, level, field);
  }

  public static function appendLayerQuantity(ctx:ArchitectureInspector.InspectContext, ownerId:String,
      layer:materia.bim.core.Layer, label:String, volume:Float):Void {
    final plan = ctx.plan;
    final result = ctx.result;
    ArchitectureFieldPolicy.inspectBlock(ctx, layer.id);
    final block = plan.binding.document.byId(layer.id);
    final group = (block == null ? layer.material : block.labels[0]) + "  #" + layer.id;
    final material = layer.definition;
    if (material != null) {
      ArchitectureInspector.reading(result, ownerId + ".material." + layer.id, "Material",
        material.name + "  · " + material.id, group);
      ArchitectureInspector.reading(result, ownerId + ".density." + layer.id, "Density",
        material.physical.density + " kg/m³", group);
      ArchitectureInspector.reading(result, ownerId + ".mass." + layer.id, "Mass",
        materia.material.MaterialProperties.massKg(material, volume).roundTo(2) + " kg", group);
    }
    ArchitectureInspector.reading(result, ownerId + ".volume." + layer.id, label,
      Math.fround(volume / 1e6) / 1000 + " m³", group);
  }

  public static function appendRoof(ctx:ArchitectureInspector.InspectContext, id:String, r:materia.bim.core.Roof):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final result = ctx.result;
    ArchitectureFieldPolicy.inspectBlock(ctx, id, r.spec.form == "hip");
    if (r.layers.length > 0) {
      ArchitectureInspector.reading(result, id + ".total", "Total thickness", r.spec.thickness + " mm",
        "Roof measurements");
    }
    final parapet = r.spec.trim?.parapet;
    ArchitectureInspector.reading(result, id + ".peak", "Highest point",
      (r.peak() + (parapet?.height ?? 0)) + " mm", "Roof measurements");
    if (parapet != null) {
      for (run in materia.bim.core.Parapet.edges(r.surface)) {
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
          return state.create(materia.arch.Authoring.roofTrim(plan, id, "parapetOpen", Text(open.join(" "))))
            ? Applied : Rejected(state.message);
        };
        final length = Math.abs(run.b.x - run.a.x) + Math.abs(run.b.y - run.a.y);
        result.push(PropertyDescriptor("roof." + id + ".parapet." + name, name + " · " + length / 1000 + " m",
          PropertyType.Bool, () -> PropertyValue.Bool(enabled), (_, _) -> {}, options));
      }
    }
    for (part in r.layers) appendLayerQuantity(ctx, id, part.layer, "Volume", part.volume);
    for (part in r.trim) {
      final group = if (r.owner(part) != id) "Roof openings" else if (part.runs.length > 0
        || part.label == "Downpipe") "Roof drainage" else "Roof edges";
      ArchitectureInspector.reading(result, part.id + ".volume", part.label + " volume",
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
            ArchitectureInspector.reading(result, part.id + ".foot" + count, name + " discharge",
              Math.round(drop.foot.z) + " mm" + info, group);
          }
        }
        if (part.label == "Collector") {
          ArchitectureInspector.reading(result, part.id + ".outlets", "Scuppers",
            [for (run in part.runs) run.edge].join(", "), group);
        } else {
          ArchitectureInspector.reading(result, part.id + ".length", "Gutter length", length / 1000 + " m", group);
        }
        ArchitectureInspector.reading(result, part.id + ".pipes", "Downpipes", '${count}', group);
      }
      if (part.label == "Fascia") {
        ArchitectureInspector.reading(result, part.id + ".height", "Fascia height", part.height + " mm", "Roof edges");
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
          final computed = length ? !materia.arch.RoofEdit.overhangEditable(plan, id, end)
            : !materia.arch.RoofEdit.pitchEditable(plan, id, end);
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
            return state.create(length ? materia.arch.RoofEdit.setOverhang(state.plan, id, end, n)
              : materia.arch.RoofEdit.setPitch(state.plan, id, end, n)) ? Applied : Rejected(state.message);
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

  public static function appendPolygonRoom(ctx:ArchitectureInspector.InspectContext, l:materia.bim.core.Storey,
      polygon:materia.bim.core.PolygonRoom, id:String):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final result = ctx.result;
    if (polygon.id == id) appendFinishPickers(state, plan, result, id, l);
    ArchitectureInspector.reading(result, polygon.id + ".usable", "Usable area",
      ArchitectureInspector.areaText(polygon.usableM2));
    ArchitectureInspector.reading(result, polygon.id + ".axis", "Centreline area",
      ArchitectureInspector.areaText(polygon.areaM2));
    ArchitectureInspector.reading(result, polygon.id + ".length", "Perimeter", polygon.perimeterM.roundTo(3) + " m");
    ArchitectureFieldPolicy.inspectBlock(ctx, polygon.id);
    if (polygon.id == id) {
      final floor = polygon.parts[0];
      ArchitectureInspector.reading(result, id + ".total", "Slab thickness", floor.height + " mm");
      for (course in floor.layers())
        appendLayerQuantity(ctx, id, course.layer, "Panel volume", course.volume);
    }
    for (part in polygon.parts) {
      if (part.id == id && !part.floor) {
        final angle = materia.arch.PolygonAngle(polygon, part);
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
        ArchitectureFieldPolicy.inspectBlock(ctx, part.start.id, false, true);
        ArchitectureFieldPolicy.inspectBlock(ctx, part.end.id);
      }
    }
    ArchitectureFieldPolicy.inspectBlock(ctx, l.id);
  }

  public static function appendWall(ctx:ArchitectureInspector.InspectContext, selected:String,
      l:materia.bim.core.Storey,
      w:materia.bim.core.Wall, id:String):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final revision = ctx.revision;
    final result = ctx.result;
    final runs = w.allCabinetRuns();
    final runViews = [
      for (r in runs) {
        run: r,
        view: CabinetRunView(l, w, r, state.generation(), revision,
          CabinetRunOptions(plan, state.cabinetTool.cuttingMode))
      }
    ];
    if (selected != "hxon:" + id) {
      for (entry in runViews) {
        final panel = entry.view.selected(selected);
        if (panel == null) continue;
        final part = panel.part;
        final at = panel.world;
        ArchitectureInspector.reading(result, "cabinet.panel", "Panel",
          part.component.label.split(" / ").pop() ?? "", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.number", "Cabinet",
          part.cabinet + " of " + entry.run.slotCount(), "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.blank", "Blank",
          part.length + " × " + part.width + " × " + part.thickness + " mm", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.material", "Material", part.material, "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.identical", "Identical blanks",
          entry.view.identical(part) + " in this run", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.centre", "Centre",
          [for (v in [at.x, at.y, at.z]) v.roundTo(1)].join(", ") + " mm", "Cabinet panel");
        break;
      }
    }
    for (i in 0...runViews.length) {
      final entry = runViews[i];
      appendCabinetRunSummary(result, state, plan, entry.run, entry.view, i == 0);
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
    ArchitectureFieldPolicy.inspectBlock(ctx, plan.wallBlock(id)?.id ?? id);
    ArchitectureFieldPolicy.inspectBlock(ctx, w.owner);
    ArchitectureFieldPolicy.inspectBlock(ctx, l.id);
    ArchitectureFieldPolicy.inspectBlock(ctx, w.assembly.id);
    for (run in runs) {
      // Its cabinets select the wall they stand on, so each run is named among its own properties.
      final runLabel = run.isWallRun() ? "Wall cabinet run name" : "Cabinet run name";
      final runName = ArchitectureInspector.renameField(state, run.id, runLabel);
      if (runName != null) result.push(runName);
      ArchitectureFieldPolicy.inspectBlock(ctx, run.id);
    }
    for (stud in w.backingStuds) ArchitectureFieldPolicy.inspectBlock(ctx, stud.id);
    for (change in w.studOverrides) ArchitectureFieldPolicy.inspectBlock(ctx, change.id);
    final machining = w.machining;
    if (machining != null) {
      for (studRun in machining.studRuns) ArchitectureFieldPolicy.inspectBlock(ctx, studRun.id);
      for (trackRun in machining.trackRuns) ArchitectureFieldPolicy.inspectBlock(ctx, trackRun.id);
      for (chamfer in machining.chamfers) ArchitectureFieldPolicy.inspectBlock(ctx, chamfer.id);
    }
    final head = materia.bim.core.Roof.headFor(plan.building, w);
    final parts = materia.bim.core.WallLayer.ordered(w);
    if (parts.length > 0 && parts[0].layer.id != w.assembly.layers[0].id) parts.reverse();
    for (part in parts) {
      appendLayerQuantity(ctx, id, part.layer, "Net volume", part.volume(w, l.clearHeight, head));
    }
  }

  static function appendCabinetRunSummary(result:Array<PropertyDescriptor>, state:ArchitectureSession,
      plan:Plan, run:materia.bim.core.CabinetRun, view:CabinetRunView, primary:Bool):Void {
    final group = if (primary && !run.isWallRun()) "Millwork & MEP"
      else if (run.isWallRun()) 'Wall run · ${run.label != "" ? run.label : run.id}'
      else 'Millwork · ${run.label != "" ? run.label : run.id}';
    final prefix = primary ? "cabinet" : 'cabinet.${run.id}';
    final hw = view.hardware;
    final ctCount = view.units.count(u -> u.kind == materia.cabinetry.CabinetUnits.MillworkKind.Countertop);
    final cabCount = view.units.length - ctCount;
    final unitSummary = if (run.isWallRun()) {
      '${view.units.length} ($cabCount wall @ ${run.elevationMm} mm)';
    } else if (run.slots.length > 0) {
      final ctText = if (ctCount == 0) "no worktop" else if (ctCount == 1) "worktop" else '$ctCount worktops';
      '${view.units.length} ($cabCount units + $ctText)';
    } else {
      '${view.units.length} (${run.count} base + worktop)';
    };
    ArchitectureInspector.reading(result, '$prefix.units', "Units", unitSummary, group);
    if (run.slots.length > 0) {
      final mix = [for (s in run.slots) '${s.kind.rawValue} ${s.widthMm}mm'].join(", ");
      ArchitectureInspector.reading(result, '$prefix.mix', "Unit mix", mix, group);
    }
    ArchitectureInspector.reading(result, '$prefix.panels', "Cut panels", '${view.panelCount}', group);
    if (primary) {
      final modeOpts = PropertyDescriptorOptions {
        category = group,
        recordHistory = false,
        options = [
          PropertyOption("cnc", "CNC router (8 mm)"),
          PropertyOption("saw", "Panel saw (4 mm)")
        ]
      };
      result.push(PropertyDescriptor("cabinet.cuttingMode", "Cutting mode", PropertyType.Enum,
        () -> PropertyValue.Enum(CabinetToolState.cuttingModeKey(state.cabinetTool.cuttingMode)),
        (_, value) -> switch value {
          case PropertyValue.Enum(key): state.cabinetTool.cuttingMode = CabinetToolState.parseCuttingMode(key);
          default:
        }, modeOpts));
    }
    final sheetLabel = view.cuttingMode == SheetCuttingMode.PanelSaw ? "Panel-saw sheets" : "CNC sheets";
    final nest = view.nesting;
    if (nest != null) {
      ArchitectureInspector.reading(result, '$prefix.sheets', sheetLabel,
        '${nest.sheetCount} (${Numbers.fixed(nest.utilizationPercent, 1)}% util.)', group);
    } else if (view.nestingError != null) {
      ArchitectureInspector.reading(result, '$prefix.sheets', sheetLabel, view.nestingError ?? "", group);
    }
    ArchitectureInspector.reading(result, '$prefix.hardware', "Hardware", '${view.hardwareCount} pcs', group);
    ArchitectureInspector.reading(result, '$prefix.fittings', "Hinges / handles",
      '${hw.hingeCount} / ${hw.handleCount}', group);
    if (hw.drawerSlidePairs > 0) {
      ArchitectureInspector.reading(result, '$prefix.slides', "Drawer slides", '${hw.drawerSlidePairs} pairs', group);
    }
    if (run.isWallRun() || hw.wallBracketSets > 0) {
      ArchitectureInspector.reading(result, '$prefix.supports', "Pins / wall brackets",
        '${hw.shelfPinCount} / ${hw.wallBracketSets} sets', group);
    } else {
      ArchitectureInspector.reading(result, '$prefix.supports', "Pins / legs",
        '${hw.shelfPinCount} / ${hw.plinthLegCount}', group);
    }
    ArchitectureInspector.reading(result, '$prefix.banding', "Edge banding",
      '${Numbers.fixed(hw.totalEdgeBandingM, 2)} m', group);
    final errs = view.mepIssues.count(i -> i.severity == MepIssueSeverity.Error);
    final warns = view.mepIssues.count(i -> i.severity != MepIssueSeverity.Error);
    final status = if (errs > 0) '$errs error(s), $warns warning(s)'
      else if (warns > 0) '$warns warning(s)'
      else "Clear";
    ArchitectureInspector.reading(result, '$prefix.mep', "MEP clearance", status, group);
    final shown = view.mepIssues.length > 4 ? 4 : view.mepIssues.length;
    for (i in 0...shown) {
      final issue = view.mepIssues[i];
      ArchitectureInspector.reading(result, '$prefix.mep.$i', issue.code, issue.message, group);
    }
    for (slot in run.slots) {
      final slotGroup = (slot.label != "" ? slot.label : slot.id) + "  #" + slot.id;
      if (!run.isWallRun()) {
        final kindOpts = PropertyDescriptorOptions {category = slotGroup,
          recordHistory = false,
          readOnly = state.draft != state.accepted,
          options = [
            PropertyOption(CabinetSlotKind.Base.rawValue, "Base"),
            PropertyOption(CabinetSlotKind.Drawer.rawValue, "Drawer"),
            PropertyOption(CabinetSlotKind.Sink.rawValue, "Sink"),
            PropertyOption(CabinetSlotKind.Hob.rawValue, "Hob"),
            PropertyOption(CabinetSlotKind.Tall.rawValue, "Tall")
          ],
          commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
            return switch value {
              case Enum(k):
                final parsed = CabinetSlotKind.fromRaw(k);
                if (parsed == null) Rejected('Unknown cabinet unit kind "$k"');
                else state.create(CabinetEdit.setUnitKind(plan, slot.id, parsed)) ? Applied : Rejected(state.message);
              default: Rejected("Choose a cabinet unit kind");
            };
          }
        };
        result.push(PropertyDescriptor('cabinet.unit.${slot.id}.kind', "Unit kind", PropertyType.Enum,
          () -> PropertyValue.Enum(slot.kind.rawValue), (_, _) -> {}, kindOpts));
      } else {
        ArchitectureInspector.reading(result, 'cabinet.unit.${slot.id}.kind', "Unit kind", slot.kind.rawValue,
          slotGroup);
      }
      final widthOpts = PropertyDescriptorOptions {category = slotGroup,
        unit = "mm",
        step = 50,
        recordHistory = false,
        readOnly = state.draft != state.accepted,
        commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
          return switch value {
            case Float(n): state.create(CabinetEdit.setUnitWidth(plan, slot.id, Math.round(n)))
              ? Applied : Rejected(state.message);
            default: Rejected("Enter a width in millimetres");
          };
        }
      };
      result.push(PropertyDescriptor('cabinet.unit.${slot.id}.width', "Width", PropertyType.Float,
        () -> PropertyValue.Float(slot.widthMm), (_, _) -> {}, widthOpts));
    }
  }
}
