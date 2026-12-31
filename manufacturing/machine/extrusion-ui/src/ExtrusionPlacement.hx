package materia.machine.extrusion.ui;

import app.core.ui.SceneRenderContributor.SceneObjectPoseUpdate;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.modeling.AssemblyModel;
import materia.cad.scene.CadSessionModel;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionMember;
import materia.machine.extrusion.ExtrusionMount;
import materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.spatial.Metres;
import materia.spatial.Millimetres;

typedef ExtrusionTarget = {
  var member:ExtrusionMember;
  var pose:AssemblyFrame;
}

typedef ExtrusionPoseUpdate = SceneObjectPoseUpdate;

/** Minimal extrusion scene capability implemented directly by `app.ui.EditorScene`. */
interface ExtrusionSceneSurface extends SceneSurface {
  public function extrusionPlacementRef():ExtrusionPlacement;
  public function cadModelFor(id:String):Null<CadSessionModel>;
  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget>;
  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void;
  public function canCreate():Bool;
  public function importSupplierHardware(path:String, productId:String):Bool;
  public function importStep(path:String, ?supplierId:String):Bool;
  public function detachExtrusion(id:String):Bool;
  public function setExtrusionLength(id:String, value:Float):Void;
  public function setExtrusionSlotDistance(id:String, distance:Float):Void;
}

/** Fixed slot mates are saved on accessory recipes; their poses are solved through AssemblyModel. */
class ExtrusionPlacement {
  /** Typed scene extension key storing per-scene extrusion placement state on `SceneSurface.extensions`. */
  public static final SCENE_KEY = ExtensionKey<ExtrusionPlacement>("materia.machine.extrusion-placement",
    raw -> raw as? ExtrusionPlacement);

  final scene:ExtrusionSceneSurface;
  public private(set) var diagnostics:Array<String> = [];

  public function new(scene:ExtrusionSceneSurface) this.scene = scene;

  public function model(id:String):Null<CadExtrusionModel> {
    final found = scene.cadModelFor(id);
    if (found == null || !(found is CadExtrusionModel)) return null;
    return found;
  }

  public function target(id:String):ExtrusionTarget {
    final authored = model(id);
    if (authored != null) {
      final part = authored.component();
      if (part is ExtrusionMember) return {member: part, pose: objectPose(id)};
    }
    final external = scene.externalExtrusionTarget(id);
    if (external != null) return external;
    throw "Choose an extrusion profile as the mounting target";
  }

  public function mate(id:String):Null<ExtrusionSlotMate> {
    final authored = model(id);
    return authored?.slotMate();
  }

  public function isMounted(id:String):Bool return mate(id) != null;

  public function dependents(parent:String):Array<String>
    return [for (item in scene.sceneItems()) if (mateParent(item.id) == parent) item.id];

  function mateParent(id:String):Null<String> {
    final value = mate(id);
    return value?.parent;
  }

  public function objectPose(id:String):AssemblyFrame {
    final item = scene.sceneObject(id);
    if (item == null) throw "Mounting parent is missing";
    final q = item.rotation ?? [0.0, 0.0, 0.0, 1.0];
    return AssemblyFrame(Metres.of(item.x).toMillimetres().value, Metres.of(item.y).toMillimetres().value,
      Metres.of(item.z).toMillimetres().value, q[0], q[1], q[2], q[3]);
  }

  public function frame(accessory:ExtrusionAccessory, spec:ExtrusionSlotMate):AssemblyFrame {
    final parent = target(spec.parent);
    return AssemblyFrames.compose(parent.pose, ExtrusionMount.placement(parent.member, accessory, spec));
  }

  public function validateLength(parentId:String, length:Float):Void {
    final parent = target(parentId);
    final proposed = ExtrusionMember(parent.member.section.spec.designation, length, parent.member.station);
    for (id in dependents(parentId)) {
      final spec = mate(id);
      final child = model(id);
      if (spec == null || child == null) continue;
      final accessory = child.component() as? ExtrusionAccessory
        ?? throw Exception('Expected ExtrusionAccessory for "$id"');
      ExtrusionMount.placement(proposed, accessory, spec);
    }
  }

  /** Pick the nearest outside face and slot from an actual surface hit in viewport metres. */
  public function pick(parentId:String, point:Array<Float>, accessory:ExtrusionAccessory):ExtrusionSlotMate {
    if (point == null || point.length != 3) throw "Pick a point on the profile";
    final parent = target(parentId);
    final profile = parent.member.section;
    final p = AssemblyFrames.transformPoint(AssemblyFrames.inverse(parent.pose),
      Metres.of(point[0]).toMillimetres().value,
      Metres.of(point[1]).toMillimetres().value,
      Metres.of(point[2]).toMillimetres().value);
    if (accessory.kind == "cap") {
      final end = p.z < parent.member.length / 2 ? 0 : 1;
      if (Math.abs(p.z - (end == 0 ? 0 : parent.member.length)) > 0.5) throw "Pick a cut end of the profile";
      final spec:ExtrusionSlotMate = {parent: parentId, face: 0, slot: 0, distance: 0, end: end};
      frame(accessory, spec);
      return spec;
    }
    final distances = [
      Math.abs(p.x - profile.width / 2),
      Math.abs(p.y - profile.height / 2),
      Math.abs(p.x + profile.width / 2),
      Math.abs(p.y + profile.height / 2)
    ];
    var face = 0;
    for (i in 1...4) {
      if (distances[i] < distances[face]) face = i;
    }
    // End-face hits do not define a side slot.
    if (Math.min(Math.abs(p.z), Math.abs(p.z - parent.member.length)) < distances[face] - 1e-5)
      throw "Pick a side face or slot, rather than the cut end";
    final across = switch face {
      case 0: -p.y;
      case 1: p.x;
      case 2: p.y;
      default: -p.x;
    };
    final count = profile.slotCount(face);
    final units = accessory.kind == "bracket" ? accessory.units : 1;
    if (count < units) throw "The accessory needs more adjacent slots on this face";
    final slot = Math.max(0,
      Math.min(count - units, Math.round(across / profile.series.grid + (count - units) / 2))).toInt();
    final result:ExtrusionSlotMate = {parent: parentId, face: face, slot: slot, distance: p.z};
    frame(accessory, result);
    return result;
  }

  /** An ordinary fixed-joint assembly for all authored slot attachments. */
  public function assembly():AssemblyModel {
    final result = AssemblyModel("mm");
    final parents:Map<String, Bool> = [];
    final items = scene.sceneItems();
    for (item in items) {
      final spec = mate(item.id);
      if (spec == null) continue;
      final parent = target(spec.parent);
      if (!parents.exists(spec.parent)) {
        parent.member.addTo(result, spec.parent, parent.pose);
        parents.set(spec.parent, true);
      }
    }
    for (item in items) {
      final spec = mate(item.id);
      final child = model(item.id);
      if (spec == null || child == null) continue;
      final part = child.component();
      final accessory = part as? ExtrusionAccessory ?? throw "Only accessories can own a slot mate";
      accessory.addTo(result, item.id, objectPose(item.id));
      ExtrusionMount.addMate(result, target(spec.parent).member, accessory, item.id, spec);
    }
    return result;
  }

  static function sameRotation(left:Null<Array<Float>>, right:Array<Float>):Bool {
    if (left == null || left.length != 4 || right.length != 4) return false;
    for (index in 0...4) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  /** Called inside scene publication, so edits, FK updates and undo all update the followers. */
  public function refresh():Bool {
    diagnostics = [];
    final mounted = [for (item in scene.sceneItems()) if (isMounted(item.id)) item];
    if (mounted.length == 0) return false;
    var solved:AssemblyModel;
    try solved = assembly() catch (failure:Exception) {
      diagnostics.push('$failure');
      return false;
    }
    final updates:Array<ExtrusionPoseUpdate> = [];
    for (item in mounted) {
      final pose = solved.pose(item.id);
      final q = [pose.qx, pose.qy, pose.qz, pose.qw];
      final poseX = Millimetres.of(pose.x).toMetres().value;
      final poseY = Millimetres.of(pose.y).toMetres().value;
      final poseZ = Millimetres.of(pose.z).toMetres().value;
      if (Math.abs(item.x - poseX) > 1e-10 || Math.abs(item.y - poseY) > 1e-10
        || Math.abs(item.z - poseZ) > 1e-10 || !sameRotation(item.rotation, q)) {
        updates.push({id: item.id, x: poseX, y: poseY, z: poseZ, rotation: q});
      }
    }
    if (updates.length == 0) return false;
    scene.applyExtrusionPoses(updates);
    return true;
  }
}

/** The extrusion surface of a scene. */
class ExtrusionSceneSurfaces {
  public static final KEY = ExtensionKey<ExtrusionSceneSurface>("machine.extrusion-scene",
    raw -> raw as? ExtrusionSceneSurface);

  /** The capability attached to `owner`, or `owner` itself when it implements the interface; null otherwise. */
  @:borrowed public static function of(owner:Null<SceneSurface>):Null<ExtrusionSceneSurface> {
    return owner == null ? null : owner.extensions.get(KEY) ?? (owner as? ExtrusionSceneSurface);
  }
}
