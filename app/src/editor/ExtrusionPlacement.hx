package app.editor;

import app.CadExtrusionModel;
import app.EditorScene;
import cadkit.modeling.AssemblyModel;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionMember;
import machinekit.extrusion.ExtrusionMount;
import machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Metres;
import spatialkit.Millimetres;

typedef ExtrusionTarget = {
  var member:ExtrusionMember;
  var pose:AssemblyFrame;
}

/** Fixed slot mates are saved on accessory recipes; their poses are solved through AssemblyModel. */
@:access(app.EditorScene) class ExtrusionPlacement {
  final scene:EditorScene;
  public var diagnostics(default, null):Array<String> = [];

  public function new(scene:EditorScene) this.scene = scene;

  public function model(id:String):Null<CadExtrusionModel> {
    var session = scene.cadSessions.get(id);
    if (session == null || !Std.isOfType(session.model, CadExtrusionModel)) return null;
    return cast session.model;
  }

  public function target(id:String):ExtrusionTarget {
    var authored = model(id);
    if (authored != null) {
      var part = authored.component();
      if (Std.isOfType(part, ExtrusionMember)) return {member: cast part, pose: objectPose(id)};
    }
    var provider = scene.extrusionTargetProvider;
    var external = provider == null ? null : provider(id);
    if (external != null) return external;
    throw "Choose an extrusion profile as the mounting target";
  }

  public function mate(id:String):Null<ExtrusionSlotMate> {
    var authored = model(id);
    return authored == null ? null : authored.slotMate();
  }

  public function isMounted(id:String):Bool return mate(id) != null;

  public function dependents(parent:String):Array<String>
    return [for (item in scene.objects) if (mateParent(item.id) == parent) item.id];

  function mateParent(id:String):Null<String> {
    var value = mate(id);
    return value == null ? null : value.parent;
  }

  public function objectPose(id:String):AssemblyFrame {
    var item = scene.object(id);
    if (item == null) throw "Mounting parent is missing";
    var q = item.rotation == null ? [0.0, 0.0, 0.0, 1.0] : item.rotation;
    return {
      x: Metres.of(item.x).toMillimetres().value,
      y: Metres.of(item.y).toMillimetres().value,
      z: Metres.of(item.z).toMillimetres().value,
      qx: q[0],
      qy: q[1],
      qz: q[2],
      qw: q[3]
    };
  }

  public function frame(accessory:ExtrusionAccessory, spec:ExtrusionSlotMate):AssemblyFrame {
    var parent = target(spec.parent);
    return AssemblyFrames.compose(parent.pose, ExtrusionMount.placement(parent.member, accessory, spec));
  }

  public function validateLength(parentId:String, length:Float):Void {
    var parent = target(parentId);
    var proposed = new ExtrusionMember(parent.member.section.spec.designation, length, parent.member.station);
    for (id in dependents(parentId)) {
      var spec = mate(id), child = model(id);
      if (spec == null || child == null) continue;
      var accessory:ExtrusionAccessory = cast child.component();
      ExtrusionMount.placement(proposed, accessory, spec);
    }
  }

  /** Pick the nearest outside face and slot from an actual surface hit in viewport metres. */
  public function pick(parentId:String, point:Array<Float>, accessory:ExtrusionAccessory):ExtrusionSlotMate {
    if (point == null || point.length != 3) throw "Pick a point on the profile";
    var parent = target(parentId), profile = parent.member.section;
    var p = AssemblyFrames.transformPoint(AssemblyFrames.inverse(parent.pose),
      Metres.of(point[0]).toMillimetres().value,
      Metres.of(point[1]).toMillimetres().value,
      Metres.of(point[2]).toMillimetres().value);
    if (accessory.kind == "cap") {
      var end = p.z < parent.member.length / 2 ? 0 : 1;
      if (Math.abs(p.z - (end == 0 ? 0 : parent.member.length)) > 0.5) throw "Pick a cut end of the profile";
      var spec:ExtrusionSlotMate = {parent: parentId, face: 0, slot: 0, distance: 0, end: end};
      frame(accessory, spec);
      return spec;
    }
    var distances = [
      Math.abs(p.x - profile.width / 2),
      Math.abs(p.y - profile.height / 2),
      Math.abs(p.x + profile.width / 2),
      Math.abs(p.y + profile.height / 2)
    ];
    var face = 0;
    for (i in 1...4) if (distances[i] < distances[face]) face = i;
    // End-face hits do not define a side slot.
    if (Math.min(Math.abs(p.z), Math.abs(p.z - parent.member.length)) < distances[face] - 1e-5)
      throw "Pick a side face or slot, rather than the cut end";
    var across = switch face {
      case 0: -p.y;
      case 1: p.x;
      case 2: p.y;
      default: -p.x;
    };
    var count = profile.slotCount(face), units = accessory.kind == "bracket" ? accessory.units : 1;
    if (count < units) throw "The accessory needs more adjacent slots on this face";
    var slot = Std.int(Math.max(0,
      Math.min(count - units, Math.round(across / profile.series.grid + (count - units) / 2))));
    var result:ExtrusionSlotMate = {parent: parentId, face: face, slot: slot, distance: p.z};
    frame(accessory, result);
    return result;
  }

  /** An ordinary fixed-joint assembly for all authored slot attachments. */
  public function assembly():AssemblyModel {
    var result = new AssemblyModel("mm"), parents:Map<String, Bool> = [];
    for (item in scene.objects) {
      var spec = mate(item.id);
      if (spec == null) continue;
      var parent = target(spec.parent);
      if (!parents.exists(spec.parent)) {
        parent.member.addTo(result, spec.parent, parent.pose);
        parents.set(spec.parent, true);
      }
    }
    for (item in scene.objects) {
      var spec = mate(item.id), child = model(item.id);
      if (spec == null || child == null) continue;
      var part = child.component();
      if (!Std.isOfType(part, ExtrusionAccessory)) throw "Only accessories can own a slot mate";
      var accessory:ExtrusionAccessory = cast part;
      accessory.addTo(result, item.id, objectPose(item.id));
      ExtrusionMount.addMate(result, target(spec.parent).member, accessory, item.id, spec);
    }
    return result;
  }

  /** Called inside scene publication, so edits, FK updates and undo all update the followers. */
  public function refresh():Bool {
    diagnostics = [];
    var mounted = [for (item in scene.objects) if (isMounted(item.id)) item];
    if (mounted.length == 0) return false;
    var solved:AssemblyModel;
    try solved = assembly() catch (failure:Dynamic) {
      diagnostics.push(Std.string(failure));
      return false;
    }
    var updates:Array<{id:String, pose:AssemblyFrame}> = [];
    for (item in mounted) {
      var pose = solved.pose(item.id), q = [pose.qx, pose.qy, pose.qz, pose.qw];
      var poseX = Millimetres.of(pose.x).toMetres().value;
      var poseY = Millimetres.of(pose.y).toMetres().value;
      var poseZ = Millimetres.of(pose.z).toMetres().value;
      if (Math.abs(item.x - poseX) > 1e-10 || Math.abs(item.y - poseY) > 1e-10
        || Math.abs(item.z - poseZ) > 1e-10 || !EditorScene.sameRotation(item.rotation, q))
        updates.push({id: item.id, pose: pose});
    }
    if (updates.length == 0) return false;
    var transaction = scene.scene.beginTransaction();
    try {
      for (update in updates) {
        var p = update.pose;
        transaction.setTransform(scene.runtimeFor(update.id).node,
          EditorScene.objectTransform(Millimetres.of(p.x).toMetres().value,
          Millimetres.of(p.y).toMetres().value,
          Millimetres.of(p.z).toMetres().value,
          [p.qx, p.qy, p.qz, p.qw]));
      }
      scene.queueRenderChanges(transaction.commitWithChanges());
    } catch (failure:Dynamic) {
      transaction.dispose();
      throw failure;
    }
    for (update in updates) {
      var item = scene.requiredObject(update.id), p = update.pose;
      item.x = Millimetres.of(p.x).toMetres().value;
      item.y = Millimetres.of(p.y).toMetres().value;
      item.z = Millimetres.of(p.z).toMetres().value;
      item.rotation = [p.qx, p.qy, p.qz, p.qw];
    }
    return true;
  }
}
