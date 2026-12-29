package materia.bim.geometry;

import materia.bim.BimError;
import materia.bim.BimSchema;
import materia.bim.IfcCeiling;
import materia.bim.IfcExporter;
import materia.bim.IfcExporter.IfcExportOptions;
import materia.bim.IfcExporter.IfcExtraOpening;
import materia.bim.IfcSolidMesh;
import materia.bim.IfcWallPart;
import materia.bim.IfcWallPart.IfcPartGeometry;
import materia.bim.core.Building;
import materia.bim.geometry.CadProjection.CadProjectionHooks;
import materia.bim.geometry.FastPreviewModel.FastPreviewCache;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentChange;
import materia.cad.parametric.Element;
import materia.cad.parametric.ElementId;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.Feature;
import materia.cad.parametric.InstanceElement;
import materia.cad.parametric.LevelElement;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.ToolCollectionFeature;

private class SnapshotChange implements DocumentChange {
  public function new(final install:(Building) -> Void, final before:Building, final after:Building) {}
  public function undo():Void install(before);
  public function redo():Void install(after);
}

/** A session owns a `materia.bim.core.Building` projected into a CadKit `Document` with undo history. */
class LiveModel implements std.Disposable {
  public final cad:Document;
  public final blueprintCache:CompiledBlueprintCache;
  public private(set) var building:Building;

  final hooks:CadProjectionHooks;
  final ownsBlueprintCache:Bool;
  // Invalidate on history replay. CadKit restores individual elements in reverse order.
  var solids = SolidChecks();
  var index:Null<Map<String, Element>>;

  function restore(snapshot:Building):Void {
    solids = SolidChecks();
    building = snapshot;
    index = null;
  }

  public function new(initial:Building, ?blueprintCache:CompiledBlueprintCache) {
    building = initial;
    final owns = blueprintCache == null;
    final cache = blueprintCache ?? CompiledBlueprintCache();
    final built = try Materialize.buildChecked(building, solids, cache) catch (error:Exception) {
      if (owns) cache.close();
      throw error;
    };
    this.ownsBlueprintCache = owns;
    this.blueprintCache = cache;
    cad = built.cad;
    hooks = built.hooks;
    cad.clearHistory();
  }

  /** Content hashes of all opening blueprints currently referenced by live CAD definitions. */
  public function activeBlueprintHashes():Array<String> {
    final seen = Map<String, Bool>();
    final out:Array<String> = [];
    for (def in cad.allDefinitions()) {
      final prop = def.property("ifc.ArchKit.BlueprintHash");
      if (prop == null) continue;
      final hash = prop.value.asString();
      if (hash != "" && !seen.exists(hash)) {
        seen.set(hash, true);
        out.push(hash);
      }
    }
    return out;
  }

  public function exportIfc(?timestamp:String):String
    return IfcExporter.encodeBuilding(building, ifcExportOptions(timestamp));

  public function saveIfc(path:String, ?timestamp:String):Void {
    if (IfcExporter.saveBuilding(building, path, ifcExportOptions(timestamp)) is Err(message)) {
      throw BimError(message);
    }
  }

  /** Build `IfcExportOptions` attaching OCCT B-rep tessellations, layered joinery solids,
      and any ad-hoc CAD-hosted openings to pure-data `IfcExporter.encodeBuilding`. */
  public function ifcExportOptions(?timestamp:String, ?wallParts:Map<String, Array<IfcWallPart>>,
      ?ceilings:Map<String, IfcCeiling>):IfcExportOptions {
    final parts = wallParts ?? [];
    final solidMeshes = Map<String, Array<IfcPartGeometry>>();
    final joineryMeshes = Map<String, Array<IfcPartGeometry>>();

    function hasDecomposedParts(sourceId:String):Bool {
      final list = parts.get(sourceId);
      return list != null && list.length > 0;
    }

    function tessellateElementSolids(sourceId:String):Void {
      if (hasDecomposedParts(sourceId)) return;
      final el = lookup(sourceId);
      if (el == null) return;
      final output = el.output;
      if (output == null) return;
      final items:Array<IfcPartGeometry> = [];
      function append(feature:Feature):Void {
        final collection = feature as? ToolCollectionFeature;
        if (collection != null) {
          for (tool in collection.tools) append(tool);
          return;
        }
        final shape = feature.currentShape();
        if (shape == null) return;
        final mesh = shape.tessellate(0.01, 0.1);
        items.push(IfcSolidMesh.fromBuffers(mesh.vertices, mesh.vertexCount, mesh.indices, mesh.indexCount, el.name));
      }
      append(output);
      if (items.length > 0) solidMeshes.set(sourceId, items);
    }

    function tessellateJoinery(openingId:String):Void {
      final el = lookup(openingId);
      final instance = el as? InstanceElement;
      if (instance == null) return;
      final definition = cad.definition(instance.definitionId);
      final shape = cad.definitionOutput(instance, definition.primaryGeometryOutput().name);
      final items:Array<IfcPartGeometry> = [];
      for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Solid)) {
        final solid = shape.subshape(CadKit.ShapeKind.Solid, i);
        defer solid.close();
        final mesh = solid.tessellate(0.01, 0.1);
        items.push(IfcSolidMesh.fromBuffers(mesh.vertices, mesh.vertexCount, mesh.indices, mesh.indexCount,
          instance.name));
      }
      if (items.length > 0) joineryMeshes.set(openingId, items);
    }

    for (r in building.roofs) {
      tessellateElementSolids(r.spec.id);
      for (trim in r.trim) tessellateElementSolids(trim.id);
    }
    for (s in building.stairs) {
      for (group in s.groups) tessellateElementSolids(s.spec.id + group);
    }
    for (b in building.beams) tessellateElementSolids(b.spec.id);
    for (c in building.columns) tessellateElementSolids(c.id);

    final knownOpenings = Map<String, Bool>();
    for (level in building.storeys) {
      for (w in level.walls) {
        final layered = hasDecomposedParts(w.id);
        for (o in w.openings) {
          knownOpenings.set(o.id, true);
          if (layered) tessellateJoinery(o.id);
        }
      }
      for (part in building.polygonParts(level)) {
        if (!part.floor) {
          final layered = hasDecomposedParts(part.id);
          for (o in part.openings) {
            knownOpenings.set(o.id, true);
            if (layered) tessellateJoinery(o.id);
          }
        }
      }
    }

    // Also include any openings hosted directly onto `cad` outside `building` (e.g. blueprint tests).
    final extraOpenings:Array<IfcExtraOpening> = [];
    for (rel in CadProjection.allRelationships(cad)) {
      final openingEl = cad.element(rel.openingId);
      final openingProp = openingEl.property(Materialize.SourceProperty);
      if (openingProp == null) continue;
      final openingSource = openingProp.value.asString();
      if (knownOpenings.exists(openingSource)) continue;
      final wallEl = cad.element(rel.wallId);
      final wallProp = wallEl.property(Materialize.SourceProperty);
      if (wallProp == null) continue;
      final wallSource = wallProp.value.asString();
      final instance = openingEl as? InstanceElement;
      if (instance == null) continue;
      final clsProp = openingEl.property("bim.class");
      final isDoor = clsProp != null && clsProp.value.asString() == BimSchema.Door;
      final def = cad.definition(instance.definitionId);
      final gapProp = openingEl.property("ifc.ArchKit.InstallationGap");
      final gap = gapProp != null && gapProp.type == QuantityKind.Length ? gapProp.value.asFloat() : 0.0;
      final belowProp = openingEl.property("ifc.ArchKit.CutBelow");
      final cutBelow = belowProp != null && belowProp.type == QuantityKind.Length ? belowProp.value.asFloat() : 0.0;
      if (hasDecomposedParts(wallSource)) tessellateJoinery(openingSource);
      extraOpenings.push(IfcExtraOpening(openingSource, wallSource, instance.name, isDoor, rel.along, rel.sill,
        instance.resolved("width"), instance.resolved("height"), instance.resolved("depth"),
        def.id.value, def.name, gap, cutBelow));
    }

    return IfcExportOptions(timestamp:,
      wallParts:,
      ceilings:,
      solidMeshes:,
      joineryMeshes:,
      extraOpenings: extraOpenings.length == 0 ? null : extraOpenings);
  }

  public function openingsForWall(wallId:ElementId):Array<HostRelationship>
    return CadProjection.openingsForWall(cad, wallId);

  public function relationship(openingId:ElementId):HostRelationship
    return CadProjection.relationship(cad, openingId);

  public function wallRole(wallId:ElementId):WallRole
    return CadProjection.wallRole(cad, wallId);

  public function undo():Bool {
    final result = cad.undo();
    if (result) CadProjection.recomputeAfterReplay(cad);
    return result;
  }

  public function redo():Bool {
    final result = cad.redo();
    if (result) CadProjection.recomputeAfterReplay(cad);
    return result;
  }

  function elements():Map<String, Element> {
    if (index != null) return index;
    final result = Map<String, Element>();
    for (e in cad.allElements()) {
      final tag = e.property(Materialize.SourceProperty);
      if (tag == null) continue;
      final key = tag.value.asString();
      if (result.exists(key)) throw Exception("Duplicate source ID " + key);
      result.set(key, e);
    }
    index = result;
    return result;
  }

  function lookup(id:String):Null<Element> return elements().get(id);

  public function element(id:String):Element {
    final e = lookup(id);
    if (e == null) throw Exception("No live element for " + id);
    return e;
  }

  // Retain a live element only while its role, parent, and blueprint dimensions still match.
  static function parents(p:Building):Map<String, String> {
    final keys = Map<String, String>();
    for (pad in p.pads) keys.set(pad.id, pad.key());
    final raft = p.raft;
    if (raft != null) keys.set(raft.id, raft.key());
    final strip = p.foundation;
    if (strip != null) keys.set(strip.id, strip.key());
    for (s in p.stairs) {
      for (group in s.groups) {
        keys.set(s.spec.id + group,
          "stair:" + s.spec.base + ":" + s.shapeKey());
      }
    }
    for (r in p.roofs) {
      keys.set(r.spec.id, "roof:" + r.spec.level + ":" + r.shapeKey());
      for (part in r.trim) keys.set(part.id, r.spec.level + ":" + part.key());
    }
    for (b in p.beams) keys.set(b.spec.id, "beam:" + b.spec.level);
    for (c in p.columns) keys.set(c.id, "column:" + c.base);
    for (l in p.storeys) {
      keys.set(l.id, "level");
      for (part in p.polygonParts(l)) keys.set(part.id, l.id + ":" + part.label + ":" + part.key());
      for (s in l.spaces) keys.set(s.id, "room:" + l.id);
      for (panel in l.slabs) {
        final labels = [for (part in panel.layers) part.layer.id].join("|");
        final profile = panel.pockets.length == 0 ? "" : [for (layer in panel.layers) layer.layer.thickness].join("/");
        keys.set(panel.id, "slab:" + l.id + ":" + labels + panel.pocketKey() + profile);
      }
      for (w in l.walls) {
        keys.set(w.id, "wall:" + l.id);
        for (o in w.openings) {
          keys.set(o.id,
            '${o.kind}:${l.id}:${w.id}:${o.width}:${o.height}:${o.frame()}:${o.layoutKey(w.assembly.thickness)}');
        }
      }
    }
    return keys;
  }

  function register(id:String, e:Element):Void {
    Materialize.tag(building.id, e, id);
    elements().set(id, e);
  }

  // These outputs belong exclusively to the projected solids and may refer to retired datums.
  function deactivate(id:String):Void {
    final output = element(id).output;
    if (output == null) throw Exception("Missing solid output for " + id);
    cad.setFeatureActive(output, false);
  }

  function retire(next:Building):Void {
    final old = parents(building);
    final fresh = parents(next);
    function removed(id:String):Bool return old.get(id) != fresh.get(id);
    // Stair and roof sweeps own their profiles exclusively.
    function retirePanel(feature:Feature):Void {
      cad.setFeatureActive(feature, false);
      for (child in feature.dependencyFeatures()) retirePanel(child);
    }
    function removeConcrete(id:String):Void {
      final output = element(id).output ?? throw Exception("Missing foundation");
      retirePanel(output);
      CadProjection.stageRemoveSlab(cad, element(id).id);
      elements().remove(id);
    }
    for (pad in building.pads) {
      if (removed(pad.id)) removeConcrete(pad.id);
    }
    final oldRaft = building.raft;
    if (oldRaft != null && removed(oldRaft.id)) removeConcrete(oldRaft.id);
    final oldStrip = building.foundation;
    if (oldStrip != null && removed(oldStrip.id)) removeConcrete(oldStrip.id);
    for (s in building.stairs) {
      for (group in s.groups) {
        if (removed(s.spec.id + group)) {
          final member = element(s.spec.id + group);
          final output = member.output;
          if (output == null) throw Exception("Missing stair solid");
          retirePanel(output);
          CadProjection.stageRemoveStair(cad, member.id);
          elements().remove(s.spec.id + group);
        }
      }
    }
    function removeRoof(id:String):Void {
      final member = element(id);
      final output = member.output;
      if (output == null) throw Exception("Missing roof output");
      retirePanel(output);
      CadProjection.stageRemoveRoof(cad, member.id);
      elements().remove(id);
    }
    for (r in building.roofs) {
      for (part in r.trim) {
        if (removed(part.id)) removeRoof(part.id);
      }
      if (removed(r.spec.id)) removeRoof(r.spec.id);
    }
    for (b in building.beams) {
      if (removed(b.spec.id)) {
        deactivate(b.spec.id);
        CadProjection.stageRemoveBeam(cad, element(b.spec.id).id);
        elements().remove(b.spec.id);
      }
    }
    for (c in building.columns) {
      if (removed(c.id)) {
        deactivate(c.id);
        CadProjection.stageRemoveColumn(cad, element(c.id).id);
        elements().remove(c.id);
      }
    }
    for (l in building.storeys) {
      for (part in building.polygonParts(l)) {
        if (removed(part.id)) {
          final member = element(part.id);
          for (o in part.openings) {
            final instance = element(o.id) as? InstanceElement
              ?? throw Exception("Expected opening instance for " + o.id);
            final type = cad.definition(instance.definitionId);
            CadProjection.removeOpening(cad, instance.id);
            _ = cad.removeUnusedDefinition(type);
            elements().remove(o.id);
          }
          retirePanel(member.output ?? throw Exception("Missing polygon body"));
          if (part.floor) CadProjection.stageRemoveSlab(cad, member.id);
          else CadProjection.stageRemoveWall(cad, member.id);
          elements().remove(part.id);
        }
      }
      for (w in l.walls) {
        for (o in w.openings) {
          if (removed(o.id)) {
            final instance = element(o.id) as? InstanceElement
              ?? throw Exception("Expected opening instance for " + o.id);
            final type = cad.definition(instance.definitionId);
            CadProjection.removeOpening(cad, instance.id);
            _ = cad.removeUnusedDefinition(type);
            elements().remove(o.id);
          }
        }
        if (removed(w.id)) {
          WallLayers.clear(cad, element(w.id));
          WallHeadSolid.replace(cad, element(w.id), w, l.elevation, null);
          deactivate(w.id);
          CadProjection.stageRemoveWall(cad, element(w.id).id);
          elements().remove(w.id);
        }
      }
      for (p in l.slabs) {
        if (removed(p.id)) {
          final output = element(p.id).output;
          if (output == null) throw Exception("Missing slab output");
          retirePanel(output);
          CadProjection.stageRemoveSlab(cad, element(p.id).id);
          elements().remove(p.id);
        }
      }
      for (s in l.spaces) {
        if (removed(s.id)) {
          CadProjection.removeSpace(cad, element(s.id).id);
          elements().remove(s.id);
        }
      }
      if (removed(l.id)) {
        CadProjection.removeSpatialContainer(cad, element(l.id).id);
        elements().remove(l.id);
        for (key in [":base:" + l.id, ":top:" + l.id]) {
          cad.removeElement(element(key).id);
          elements().remove(key);
        }
      }
    }
  }

  function datum(key:String, label:String, z:Int):Void {
    final level = element(key) as? LevelElement ?? throw Exception("Expected level element for " + key);
    level.rename(label);
    level.setElevation(z);
  }

  static function updateMember(member:Element, label:String,
      bounds:{x:Float, y:Float, z:Float, sizeX:Float, sizeY:Float, sizeZ:Float}):Void {
    member.rename(label);
    final output = member.output;
    if (output == null) throw Exception("Missing member output for " + label);
    final box = output as? BlockFeature ?? throw Exception("Expected block output for " + label);
    box.x.set(bounds.sizeX);
    box.y.set(bounds.sizeY);
    box.z.set(bounds.sizeZ);
    Materialize.place(member, bounds.x, bounds.y, bounds.z, false);
  }

  function stage(next:Building):Void {
    retire(next);
    final types = Map<String, materia.cad.parametric.Definition>();
    for (type in cad.allDefinitions()) types.set(type.name, type);
    element(":project").rename(next.label);
    element(":site").rename(next.label + " site");
    element(next.id).rename(next.label);
    for (l in next.storeys) {
      if (lookup(l.id) == null) {
        final base = cad.createLevel(l.label, l.elevation);
        final top = cad.createLevel(l.label + " top", l.elevation + l.height);
        register(":base:" + l.id, base);
        register(":top:" + l.id, top);
        register(l.id, CadProjection.createStorey(cad, l.label, element(next.id).id,
          ElementReference(cad.id, base.id), ElementReference(cad.id, top.id)));
      }
      datum(":base:" + l.id, l.label, l.elevation);
      datum(":top:" + l.id, l.label + " top", l.elevation + l.height);
      element(l.id).rename(l.label);
      for (s in l.spaces) {
        if (lookup(s.id) == null) register(s.id, CadProjection.createSpace(cad, s.label, element(l.id).id));
        else element(s.id).rename(s.label);
      }
      for (s in next.stairs) {
        if (s.spec.base == l.id) {
          for (group in s.groups) {
            final member = lookup(s.spec.id + group);
            if (member == null) {
              register(s.spec.id + group, Materialize.stair(cad, element(l.id), s, group));
            }
            else {
              member.rename(s.spec.label);
              Materialize.placeStair(member, s);
            }
          }
        }
      }
      for (r in next.roofs) {
        if (r.spec.level == l.id) {
          final member = lookup(r.spec.id);
          if (member == null) {
            register(r.spec.id, Materialize.roof(cad, element(l.id), r));
          }
          else {
            member.rename(r.spec.label);
            Materialize.placeRoof(member, r);
            Materialize.describeRoof(member, r);
          }
          for (part in r.trim) {
            final boards = lookup(part.id);
            if (boards == null) register(part.id, Materialize.edgeBoards(cad, element(l.id), r, part));
            else boards.rename(r.spec.label + " / " + part.label);
          }
        }
      }
      for (b in next.beams) {
        if (b.spec.level == l.id) {
          final member = lookup(b.spec.id);
          if (member == null) {
            register(b.spec.id, Materialize.beam(cad, element(l.id), b));
          } else {
            updateMember(member, b.spec.label, {
              x: b.left,
              y: b.south,
              z: b.bottom,
              sizeX: b.sizeX(),
              sizeY: b.sizeY(),
              sizeZ: b.spec.depth
            });
          }
        }
      }
      for (c in next.columns) {
        if (c.base == l.id) {
          final member = lookup(c.id);
          if (member == null) {
            register(c.id, Materialize.column(cad, element(l.id), c));
          } else {
            updateMember(member, c.label, {
              x: c.left(),
              y: c.south(),
              z: c.bottom,
              sizeX: c.width,
              sizeY: c.depth,
              sizeZ: c.height
            });
          }
        }
      }
      for (pad in next.pads) {
        if (pad.column.base == l.id && lookup(pad.id) == null)
          register(pad.id, SlabSolid.concrete(cad, element(l.id), "Pad footing", pad.bottom, pad.parts));
      }
      final raft = next.raft;
      if (raft != null && raft.spec.level == l.id && lookup(raft.id) == null)
        register(raft.id, SlabSolid.concrete(cad, element(l.id), "Raft foundation", raft.bottom, raft.parts));
      final strip = next.foundation;
      if (strip != null && strip.spec.level == l.id && lookup(strip.id) == null)
        register(strip.id, SlabSolid.foundation(cad, element(l.id), strip));
      for (part in next.polygonParts(l)) {
        if (lookup(part.id) == null) {
          final member = Materialize.polygonPart(cad, element(l.id), part);
          register(part.id, member);
          for (o in part.openings) {
            elements().set(o.id, Materialize.hosted({
              cad: cad,
              buildingId: next.id,
              storey: element(l.id),
              wall: member,
              types: types,
              cache: blueprintCache
            }, part.depth, o.along, o));
          }
        }
      }
      for (panel in l.slabs) {
        final member = lookup(panel.id);
        if (member == null) register(panel.id, SlabSolid.create(cad, element(l.id), panel, l.elevation));
        else SlabSolid.update(member, panel, l.elevation);
      }
      for (w in l.walls) {
        final existing = lookup(w.id);
        final wall = if (existing != null) existing else {
          final created = CadProjection.stageLevelWall(cad, w.assembly.label + " " + w.id, w.span(),
            w.assembly.thickness, {
              base: ElementReference(cad.id, element(":base:" + l.id).id),
              top: ElementReference(cad.id, element(":top:" + l.id).id),
              baseOffset: 0,
              topOffset: l.clearHeight - l.height
            });
          register(w.id, created);
          _ = CadProjection.stageAddToStorey(cad, element(l.id).id, created.id);
          created;
        };
        final body = CadProjection.wallRole(cad, wall.id).levelBody;
        if (body == null) throw Exception("Expected a level wall " + w.id);
        wall.rename(w.assembly.label + " " + w.id);
        body.width.set(w.span());
        body.depth.set(w.assembly.thickness);
        body.topOffset.set(l.clearHeight - l.height);
        final head = materia.bim.core.Roof.headFor(next, w);
        if (existing == null || head?.key != materia.bim.core.Roof.headFor(building, w)?.key)
          WallHeadSolid.replace(cad, wall, w, l.elevation, head);
        Materialize.position(wall, w, l.elevation);
        Materialize.describe(wall, w);
        for (o in w.openings) {
          if (lookup(o.id) == null) continue;
          final instance = element(o.id) as? InstanceElement
            ?? throw Exception("Expected opening instance for " + o.id);
          instance.rename(o.label);
          CadProjection.stageOpeningDimension(cad, instance, "depth", w.assembly.thickness);
          CadProjection.stageOpeningPosition(cad, instance.id, o.along - w.startTrim, o.sill);
        }
        for (o in w.openings) {
          if (lookup(o.id) == null) {
            elements().set(o.id, Materialize.opening({
              cad: cad,
              buildingId: next.id,
              storey: element(l.id),
              wall: wall,
              types: types,
              cache: blueprintCache
            }, w, o));
          }
        }
        Materialize.layers(cad, wall, w, l.clearHeight, head);
      }
    }
  }

  function verify(next:Building, checks:SolidChecks):Void {
    for (s in next.stairs) {
      for (group in s.groups) checks.check(element(s.spec.id + group), s.volume(group), solids);
    }
    for (r in next.roofs) {
      checks.check(element(r.spec.id), r.volume(), solids);
      for (part in r.trim) checks.check(element(part.id), part.volume(), solids);
    }
    final strip = next.foundation;
    final raft = next.raft;
    if (raft != null) checks.check(element(raft.id), raft.volume(), solids);
    for (pad in next.pads) checks.check(element(pad.id), pad.volume(), solids);
    if (strip != null) checks.check(element(strip.id), strip.volume(), solids);
    for (b in next.beams) {
      final member = element(b.spec.id);
      final origin = cad.worldPlacement(member).location.plane.origin;
      if (origin.x != b.left || origin.y != b.south || origin.z != b.bottom)
        throw Exception("Beam placement mismatch " + b.spec.id);
      checks.check(member, b.volume(), solids);
    }
    for (c in next.columns) {
      final member = element(c.id);
      final origin = cad.worldPlacement(member).location.plane.origin;
      if (origin.x != c.left() || origin.y != c.south() || origin.z != c.bottom)
        throw Exception("Column placement mismatch " + c.id);
      checks.check(member, c.volume(), solids);
    }
    for (l in next.storeys) {
      for (part in next.polygonParts(l)) checks.check(element(part.id), part.volume(), solids);
      for (panel in l.slabs)
        checks.check(element(panel.id), panel.volume(), solids);
      for (w in l.walls) {
        final wall = element(w.id);
        final origin = cad.worldPlacement(wall).location.plane.origin;
        if (origin.z != l.elevation || origin.y != w.bottom() || origin.x != (w.vertical ? w.right() : w.left()))
          throw Exception("Wall placement mismatch " + w.id);
        var area = w.span() * l.clearHeight;
        for (o in w.openings) area -= o.cutArea();
        checks.check(wall, area * w.assembly.thickness + (materia.bim.core.Roof.headFor(next, w)?.volume ?? 0.0),
          solids);
      }
    }
  }

  /** Project a verified candidate before committing. A rejected projection cancels the CAD transaction. */
  public function apply(next:Building, ?project:(Building) -> Void):Void {
    if (next == building) return;
    if (building.id != next.id) throw Exception("Open a new document to replace the building ID");
    final checks = SolidChecks();
    final tx = cad.beginTransaction();
    try {
      cad.batchInvalidations(() -> stage(next));
      cad.recompute();
      verify(next, checks);
      cad.recordDocumentChange(SnapshotChange(restore, building, next));
      if (project != null) project(next);
    } catch (error:Exception) {
      tx.cancel();
      index = null;
      CadProjection.recomputeAfterReplay(cad);
      if (ownsBlueprintCache) _ = blueprintCache.retainHashList(activeBlueprintHashes());
      throw error;
    }
    tx.commit();
    solids = checks;
    building = next;
    if (ownsBlueprintCache) _ = blueprintCache.retainHashList(activeBlueprintHashes());
  }

  public function close():Void {
    CadProjection.removeHooks(cad, hooks);
    cad.close();
    if (ownsBlueprintCache) blueprintCache.close();
  }

  public function dispose():Void close();

  /**
   * Build an opt-in Manifold fast-preview mesh model for `building` without allocating an OCCT
   * `LiveModel` or mutating any CAD document.
   */
  public static function previewMeshes(building:Building, ?cache:FastPreviewCache,
      circularSegments:Int = 0, includeOpeningParts:Bool = false):FastPreviewModel {
    return FastPreviewModel.build(building, cache, null, circularSegments, includeOpeningParts);
  }

  /**
   * Preview a candidate `Building` snapshot via Manifold without mutating this authoritative OCCT
   * `LiveModel` (nor its undo history or IFC state). Falls back to this model's exact OCCT shapes
   * only for unchanged elements whose geometry Manifold cannot lower directly.
   */
  public function previewCandidate(candidate:Building, ?cache:FastPreviewCache,
      circularSegments:Int = 0, includeOpeningParts:Bool = false):FastPreviewModel {
    return FastPreviewModel.build(candidate, cache, this, circularSegments, includeOpeningParts);
  }
}
