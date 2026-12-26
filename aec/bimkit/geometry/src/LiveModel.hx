package bimkit.geometry;

import bimkit.BimDocument;
import bimkit.core.Building;
import cadkit.parametric.DocumentChange;
import cadkit.parametric.Element;
import cadkit.parametric.ElementReference;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.LevelElement;
import cadkit.parametric.features.BlockFeature;

private class SnapshotChange implements DocumentChange {
  final install:Building->Void;
  final before:Building;
  final after:Building;
  public function new(install:Building->Void, before:Building, after:Building) {
    this.install = install;
    this.before = before;
    this.after = after;
  }
  public function undo():Void install(before);
  public function redo():Void install(after);
}

/** A session owns its BIM document and retains the building snapshot on its undo stack. */
class LiveModel {
  public final model:BimDocument;
  public private(set) var building:Building;

  // Invalidate on history replay. CadKit restores individual elements in reverse order.
  var solids = new SolidChecks();
  var index:Null<Map<String, Element>>;

  function restore(snapshot:Building):Void {
    solids = new SolidChecks();
    building = snapshot;
    index = null;
  }

  public function new(initial:Building) {
    building = initial;
    model = Materialize.buildChecked(building, solids);
    model.cad.clearHistory();
  }

  function elements():Map<String, Element> {
    if (index != null) return index;
    final result = new Map<String, Element>();
    for (e in model.cad.allElements()) {
      final tag = e.property(Materialize.SourceProperty);
      if (tag == null) continue;
      final key = tag.value.asString();
      if (result.exists(key)) throw new Exception("Duplicate source ID " + key);
      result.set(key, e);
    }
    index = result;
    return result;
  }

  function lookup(id:String):Null<Element> return elements().get(id);

  public function element(id:String):Element {
    final e = lookup(id);
    if (e == null) throw new Exception("No live element for " + id);
    return e;
  }

  // Retain a live element only while its role and parent still match.
  static function parents(p:Building):Map<String, String> {
    final keys = new Map<String, String>();
    for (pad in p.pads) keys.set(pad.id, pad.key());
    final raft = p.raft;
    if (raft != null) keys.set(raft.id, raft.key());
    final strip = p.foundation;
    if (strip != null) keys.set(strip.id, strip.key());
    for (s in p.stairs) for (group in s.groups) keys.set(s.spec.id + group,
      "stair:" + s.spec.base + ":" + s.shapeKey());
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
        for (o in w.openings) keys.set(o.id,
          o.kind + ":" + l.id + ":" + w.id + ":" + o.layoutKey(w.assembly.thickness));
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
    if (output == null) throw new Exception("Missing solid output for " + id);
    model.cad.setFeatureActive(output, false);
  }

  function retire(next:Building):Void {
    final old = parents(building);
    final fresh = parents(next);
    function removed(id:String):Bool return old.get(id) != fresh.get(id);
    // Stair and roof sweeps own their profiles exclusively.
    function retirePanel(feature:cadkit.parametric.Feature):Void {
      model.cad.setFeatureActive(feature, false);
      for (child in feature.dependencyFeatures()) retirePanel(child);
    }
    function removeConcrete(id:String):Void {
      final output = element(id).output ?? throw new Exception("Missing foundation");
      retirePanel(output);
      model.stageRemoveSlab(element(id).id);
      elements().remove(id);
    }
    for (pad in building.pads) if (removed(pad.id)) removeConcrete(pad.id);
    final oldRaft = building.raft;
    if (oldRaft != null && removed(oldRaft.id)) removeConcrete(oldRaft.id);
    final oldStrip = building.foundation;
    if (oldStrip != null && removed(oldStrip.id)) removeConcrete(oldStrip.id);
    for (s in building.stairs) for (group in s.groups) if (removed(s.spec.id + group)) {
      final member = element(s.spec.id + group);
      final output = member.output;
      if (output == null) throw new Exception("Missing stair solid");
      retirePanel(output);
      model.stageRemoveStair(member.id);
      elements().remove(s.spec.id + group);
    }
    function removeRoof(id:String):Void {
      final member = element(id);
      final output = member.output;
      if (output == null) throw new Exception("Missing roof output");
      retirePanel(output);
      model.stageRemoveRoof(member.id);
      elements().remove(id);
    }
    for (r in building.roofs) {
      for (part in r.trim) if (removed(part.id)) removeRoof(part.id);
      if (removed(r.spec.id)) removeRoof(r.spec.id);
    }
    for (b in building.beams) if (removed(b.spec.id)) {
      deactivate(b.spec.id);
      model.stageRemoveBeam(element(b.spec.id).id);
      elements().remove(b.spec.id);
    }
    for (c in building.columns) if (removed(c.id)) {
      deactivate(c.id);
      model.stageRemoveColumn(element(c.id).id);
      elements().remove(c.id);
    }
    for (l in building.storeys) {
      for (part in building.polygonParts(l)) if (removed(part.id)) {
        final member = element(part.id);
        for (o in part.openings) {
          final instance = element(o.id) as? InstanceElement
            ?? throw new Exception("Expected opening instance for " + o.id);
          final type = model.cad.definition(instance.definitionId);
          model.removeOpening(instance.id);
          _ = model.cad.removeUnusedDefinition(type);
          elements().remove(o.id);
        }
        retirePanel(member.output ?? throw new Exception("Missing polygon body"));
        if (part.floor) model.stageRemoveSlab(member.id);
        else model.stageRemoveWall(member.id);
        elements().remove(part.id);
      }
      for (w in l.walls) {
        for (o in w.openings) if (removed(o.id)) {
          final instance = element(o.id) as? InstanceElement
            ?? throw new Exception("Expected opening instance for " + o.id);
          final type = model.cad.definition(instance.definitionId);
          model.removeOpening(instance.id);
          _ = model.cad.removeUnusedDefinition(type);
          elements().remove(o.id);
        }
        if (removed(w.id)) {
          bimkit.WallLayers.clear(model, element(w.id));
          WallHeadSolid.replace(model, element(w.id), w, l.elevation, null);
          deactivate(w.id);
          model.stageRemoveWall(element(w.id).id);
          elements().remove(w.id);
        }
      }
      for (p in l.slabs) if (removed(p.id)) {
        final output = element(p.id).output;
        if (output == null) throw new Exception("Missing slab output");
        retirePanel(output);
        model.stageRemoveSlab(element(p.id).id);
        elements().remove(p.id);
      }
      for (s in l.spaces) if (removed(s.id)) {
        model.removeSpace(element(s.id).id);
        elements().remove(s.id);
      }
      if (removed(l.id)) {
        model.removeSpatialContainer(element(l.id).id);
        elements().remove(l.id);
        for (key in [":base:" + l.id, ":top:" + l.id]) {
          model.cad.removeElement(element(key).id);
          elements().remove(key);
        }
      }
    }
  }

  function datum(key:String, label:String, z:Int):Void {
    final level = element(key) as? LevelElement ?? throw new Exception("Expected level element for " + key);
    level.rename(label);
    level.setElevation(z);
  }

  static function updateMember(member:Element, label:String, x:Float, y:Float, z:Float,
      sizeX:Float, sizeY:Float, sizeZ:Float):Void {
    member.rename(label);
    final output = member.output;
    if (output == null) throw new Exception("Missing member output for " + label);
    final box = output as? BlockFeature ?? throw new Exception("Expected block output for " + label);
    box.x.set(sizeX);
    box.y.set(sizeY);
    box.z.set(sizeZ);
    Materialize.place(member, x, y, z, false);
  }

  function stage(next:Building):Void {
    retire(next);
    final types = new Map<String, cadkit.parametric.Definition>();
    for (type in model.cad.allDefinitions()) types.set(type.name, type);
    element(":project").rename(next.label);
    element(":site").rename(next.label + " site");
    element(next.id).rename(next.label);
    for (l in next.storeys) {
      if (lookup(l.id) == null) {
        final base = model.cad.createLevel(l.label, l.elevation);
        final top = model.cad.createLevel(l.label + " top", l.elevation + l.height);
        register(":base:" + l.id, base);
        register(":top:" + l.id, top);
        register(l.id, model.createStorey(l.label, element(next.id).id,
          new ElementReference(model.cad.id, base.id), new ElementReference(model.cad.id, top.id)));
      }
      datum(":base:" + l.id, l.label, l.elevation);
      datum(":top:" + l.id, l.label + " top", l.elevation + l.height);
      element(l.id).rename(l.label);
      for (s in l.spaces) {
        if (lookup(s.id) == null) register(s.id, model.createSpace(s.label, element(l.id).id));
        else element(s.id).rename(s.label);
      }
      for (s in next.stairs) if (s.spec.base == l.id) for (group in s.groups) {
        final member = lookup(s.spec.id + group);
        if (member == null) register(s.spec.id + group, Materialize.stair(model, element(l.id), s, group));
        else {
          member.rename(s.spec.label);
          Materialize.placeStair(member, s);
        }
      }
      for (r in next.roofs) if (r.spec.level == l.id) {
        final member = lookup(r.spec.id);
        if (member == null) register(r.spec.id, Materialize.roof(model, element(l.id), r));
        else {
          member.rename(r.spec.label);
          Materialize.placeRoof(member, r);
          Materialize.describeRoof(member, r);
        }
        for (part in r.trim) {
          final boards = lookup(part.id);
          if (boards == null) register(part.id, Materialize.edgeBoards(model, element(l.id), r, part));
          else boards.rename(r.spec.label + " / " + part.label);
        }
      }
      for (b in next.beams) if (b.spec.level == l.id) {
        final member = lookup(b.spec.id);
        if (member == null) register(b.spec.id, Materialize.beam(model, element(l.id), b));
        else updateMember(member, b.spec.label, b.left, b.south, b.bottom, b.sizeX(), b.sizeY(), b.spec.depth);
      }
      for (c in next.columns) if (c.base == l.id) {
        final member = lookup(c.id);
        if (member == null) register(c.id, Materialize.column(model, element(l.id), c));
        else updateMember(member, c.label, c.left(), c.south(), c.bottom, c.width, c.depth, c.height);
      }
      for (pad in next.pads) if (pad.column.base == l.id && lookup(pad.id) == null)
        register(pad.id, SlabSolid.concrete(model, element(l.id), "Pad footing", pad.bottom, pad.parts));
      final raft = next.raft;
      if (raft != null && raft.spec.level == l.id && lookup(raft.id) == null)
        register(raft.id, SlabSolid.concrete(model, element(l.id), "Raft foundation", raft.bottom, raft.parts));
      final strip = next.foundation;
      if (strip != null && strip.spec.level == l.id && lookup(strip.id) == null)
        register(strip.id, SlabSolid.foundation(model, element(l.id), strip));
      for (part in next.polygonParts(l)) if (lookup(part.id) == null) {
        final member = Materialize.polygonPart(model, element(l.id), part);
        register(part.id, member);
        for (o in part.openings) elements().set(o.id,
          Materialize.hosted(model, next.id, element(l.id), member, part.depth, o.along, o, types));
      }
      for (panel in l.slabs) {
        final member = lookup(panel.id);
        if (member == null) register(panel.id, SlabSolid.create(model, element(l.id), panel, l.elevation));
        else SlabSolid.update(member, panel, l.elevation);
      }
      for (w in l.walls) {
        final existing = lookup(w.id);
        final wall = if (existing != null) existing else {
          final created = model.stageLevelWall(w.assembly.label + " " + w.id, w.span(), w.assembly.thickness,
            new ElementReference(model.cad.id, element(":base:" + l.id).id),
            new ElementReference(model.cad.id, element(":top:" + l.id).id), 0, l.clearHeight - l.height);
          register(w.id, created);
          _ = model.stageAddToStorey(element(l.id).id, created.id);
          created;
        };
        final body = model.wallRole(wall.id).levelBody;
        if (body == null) throw new Exception("Expected a level wall " + w.id);
        wall.rename(w.assembly.label + " " + w.id);
        body.width.set(w.span());
        body.depth.set(w.assembly.thickness);
        body.topOffset.set(l.clearHeight - l.height);
        final head = bimkit.core.Roof.headFor(next, w);
        if (existing == null || head?.key != bimkit.core.Roof.headFor(building, w)?.key)
          WallHeadSolid.replace(model, wall, w, l.elevation, head);
        Materialize.position(wall, w, l.elevation);
        Materialize.describe(wall, w);
        for (o in w.openings) {
          if (lookup(o.id) == null) continue;
          final instance = element(o.id) as? InstanceElement
            ?? throw new Exception("Expected opening instance for " + o.id);
          instance.rename(o.label);
          final frame = o.frame();
          if (frame < instance.resolved("frameThickness"))
            model.stageOpeningDimension(instance, "frameThickness", frame);
          model.stageOpeningDimension(instance, "width", o.width);
          model.stageOpeningDimension(instance, "height", o.height);
          model.stageOpeningDimension(instance, "depth", w.assembly.thickness);
          model.stageOpeningDimension(instance, "frameThickness", frame);
          model.stageOpeningPosition(instance.id, o.along - w.startTrim, o.sill);
        }
        for (o in w.openings) if (lookup(o.id) == null)
          elements().set(o.id, Materialize.opening(model, next.id, element(l.id), wall, w, o, types));
        Materialize.layers(model, wall, w, l.clearHeight, head);
      }
    }
  }

  function verify(next:Building, checks:SolidChecks):Void {
    for (s in next.stairs) for (group in s.groups) checks.check(element(s.spec.id + group), s.volume(group), solids);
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
      final origin = model.cad.worldPlacement(member).location.plane.origin;
      if (origin.x != b.left || origin.y != b.south || origin.z != b.bottom)
        throw new Exception("Beam placement mismatch " + b.spec.id);
      checks.check(member, b.volume(), solids);
    }
    for (c in next.columns) {
      final member = element(c.id);
      final origin = model.cad.worldPlacement(member).location.plane.origin;
      if (origin.x != c.left() || origin.y != c.south() || origin.z != c.bottom)
        throw new Exception("Column placement mismatch " + c.id);
      checks.check(member, c.volume(), solids);
    }
    for (l in next.storeys) {
      for (part in next.polygonParts(l)) checks.check(element(part.id), part.volume(), solids);
      for (panel in l.slabs)
        checks.check(element(panel.id), panel.volume(), solids);
      for (w in l.walls) {
        final wall = element(w.id);
        final origin = model.cad.worldPlacement(wall).location.plane.origin;
        if (origin.z != l.elevation || origin.y != w.bottom() || origin.x != (w.vertical ? w.right() : w.left()))
          throw new Exception("Wall placement mismatch " + w.id);
        var area = w.span() * l.clearHeight;
        for (o in w.openings) area -= o.cutArea();
        checks.check(wall, area * w.assembly.thickness + (bimkit.core.Roof.headFor(next, w)?.volume ?? 0.0), solids);
      }
    }
  }

  /** Project a verified candidate before committing. A rejected projection cancels the CAD transaction. */
  public function apply(next:Building, ?project:Building->Void):Void {
    if (next == building) return;
    if (building.id != next.id) throw new Exception("Open a new document to replace the building ID");
    final checks = new SolidChecks();
    final tx = model.cad.beginTransaction();
    try {
      model.cad.batchInvalidations(() -> stage(next));
      model.cad.recompute();
      verify(next, checks);
      model.cad.recordDocumentChange(new SnapshotChange(restore, building, next));
      if (project != null) project(next);
    } catch (error:Exception) {
      tx.cancel();
      index = null;
      model.recomputeAfterReplay();
      throw error;
    }
    tx.commit();
    solids = checks;
    building = next;
  }

  public function close():Void model.close();
}
