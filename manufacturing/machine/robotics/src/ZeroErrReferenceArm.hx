package materia.machine.robotics;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.project.FileAccess;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

typedef ZeroErrAsset = {
  var id:String;
  var sha256:String;
  var solidCount:Int;
  var partitionOutputSpigot:Bool;
  var partitionSolid:Int;
  var shortenMm:Float;
}
typedef ZeroErrOccurrence = {
  var id:String;
  var asset:String;
  var matrix:Array<Float>;
  var ?parent:String;
  var ?statorSolid:Int;
  var ?rotorSolid:Int;
  var ?rotorDetails:Array<Int>;
}
typedef ZeroErrJoint = {
  var id:String;
  var parent:String;
  var child:String;
  var module:String;
}
typedef ZeroErrLayout = {
  var schema:Int;
  var assets:Array<ZeroErrAsset>;
  var occurrences:Array<ZeroErrOccurrence>;
  var joints:Array<ZeroErrJoint>;
  var fixedModuleMounts:Array<{parent:String, child:String}>;
}

/** Mechanically articulated supplier reference, not a commissioned robot.
 * CAD, placements and exterior rotor groups are pinned by the example's layout.
 * No motor ratings, vendor command signs or hardware limits are invented.
 * The owner must call close() after producing a scene or finishing CAD checks.
 */
class ZeroErrReferenceArm extends MachineAssembly implements std.Disposable {
  public final layout:ZeroErrLayout;
  public final referencePoses:Map<String, AssemblyFrame> = [];
  public final modulePoses:Map<String, AssemblyFrame> = [];
  public final jointFrames:Map<String, AssemblyFrame> = [];
  final shapes:Map<String, Shape> = [];
  final sourceShapes:Map<String, Shape> = [];
  final assetCounts:Map<String, Int> = [];
  final solidComponents:Map<String, ZeroErrCadSolid> = [];
  var closed = false;

  public function new(layoutPath:String, vendorDirectory:String) {
    super();
    layout = decode(FileAccess.readText(layoutPath));
    if (layout.schema != 1) throw "Unsupported ZeroErr reference layout";
    try {
      for (asset in layout.assets) {
        final path = vendorDirectory + "/" + asset.id + ".STEP";
        if (!std.fs.Files.metadata(path).isOk()) throw "Missing ZeroErr CAD; run zeroerr-arm/prepare-reference.py";
        if (fileDigest(path) != asset.sha256) throw 'ZeroErr CAD changed: ${asset.id}';
        final shape = materia.machine.cache.Parallel.serialized(() -> Shape.importStep(path));
        sourceShapes.set(asset.id, shape);
        if (shape.subshapeCount(CadKit.ShapeKind.Solid)
          != asset.solidCount) {
          throw 'Supplier solid count changed: ${asset.id}';
        }
        assetCounts.set(asset.id, asset.solidCount);
      }
      final preparedPath = vendorDirectory + "/repairs.json";
      if (!std.fs.Files.metadata(preparedPath)
        .isOk()) {
        throw "Prepare native CAD first: run prepare-reference.py --repair after building";
      }
      {
        final records =
          requireArray(JsonText.parse(FileAccess.readText(preparedPath), preparedPath),
          "Expected repairs array");
        for (raw in records) {
          final r = requireObject(raw, "Expected repair record object");
          final asset = requireString(r, "asset", "Expected repair asset");
          final index = requireInt(r, "solid", "Expected repair solid index");
          final key = asset + '-solid$index';
          final original = [for (a in layout.assets) if (a.id == asset) a];
          if (original.length != 1 || original[0].sha256 != r.string("sourceSha256")
            || index < 0 || index >= original[0].solidCount || shapes.exists(key)
            || requireNumber(r, "boundsDeltaMm", "Expected boundsDeltaMm") > 0.02
            || requireNumber(r, "volumeChangeFraction", "Expected volumeChangeFraction") > 0.001) {
            throw "Unreviewed supplier CAD repair";
          }
          final path = vendorDirectory + "/" + key + ".STEP";
          if (fileDigest(path) != r.string("sha256")) throw "Derived supplier CAD changed";
          var shape:Shape;
          if (original[0].partitionOutputSpigot) {
            if (index != original[0].partitionSolid || r.number("partitionZ") != 0
              || r.number("partitionDifferenceSolids") != 0) {
              throw "Missing or changed output-spigot datum partition";
            }
            final statorPath = vendorDirectory + "/" + key + "-stator.STEP";
            final rotorPath = vendorDirectory + "/" + key + "-rotor.STEP";
            if (fileDigest(statorPath) != r.string("statorSha256")
              || fileDigest(rotorPath) != r.string("rotorSha256")) {
              throw "Derived output-spigot partition changed";
            }
            shape = materia.machine.cache.Parallel.serialized(() -> Shape.importStep(statorPath));
            shapes.set(asset + "-spigot", materia.machine.cache.Parallel.serialized(() -> Shape.importStep(rotorPath)));
          } else {
            shape = materia.machine.cache.Parallel.serialized(() -> Shape.importStep(path));
          }
          shapes.set(key, shape);
          if (shape.subshapeCount(CadKit.ShapeKind.Solid) != 1) throw "Prepared CAD must contain one solid";
        }
      }
      final derivedPath = vendorDirectory + "/derived-links.json";
      if (std.fs.Files.metadata(derivedPath).isOk()) {
        final records =
          requireArray(JsonText.parse(FileAccess.readText(derivedPath), derivedPath),
          "Expected derived links array");
        for (raw in records) {
          final record = requireObject(raw, "Expected derived link object");
          final asset = requireString(record, "asset", "Expected derived link asset");
          final originals = [for (a in layout.assets) if (a.id == asset) a];
          if (originals.length != 1 || originals[0].shortenMm != 189
            || originals[0].sha256 != record.string("sourceSha256") || record.number("removedMm") != 189
            || record.number("nearCutY") != -130
            || record.number("farCutY") != -359 || record.bool("validConnectedSolid") != true
            || record.number("transitionLengthMm") != 40
            || record.string("method") != "preserve-ends-and-hollow-loft") {
            throw "Unreviewed derived link";
          }
          final path = vendorDirectory + "/" + asset + "-shortened.STEP";
          if (fileDigest(path) != record.string("sha256")) throw "Derived link changed";
          shapes.set(asset + "-solid0", materia.machine.cache.Parallel.serialized(() -> Shape.importStep(path)));
        }
      }
      for (asset in layout.assets) {
        if (asset.shortenMm > 0
          && !shapes.exists(asset.id + "-solid0")) {
          throw "Missing derived hollow link; run prepare-revised.py";
        }
      }
      // Restrict source topology once per unique solid, then share it across
      // joint instances and scene/check passes. Re-exporting otherwise valid
      // STEP solids can introduce fresh round-trip tolerance problems.
      for (asset in layout.assets) {
        for (index in 0...asset.solidCount) {
          final key = asset.id + '-solid$index';
          if (!shapes.exists(key)) {
            final source = sourceShapes.get(asset.id);
            if (source == null) throw 'Missing source shape for "${asset.id}"';
            shapes.set(key, source.subshape(CadKit.ShapeKind.Solid, index));
          }
        }
      }
      for (asset in layout.assets) {
        if (asset.partitionOutputSpigot
          && !shapes.exists(asset.id + "-spigot")) {
          throw "Missing output spigot; rerun the corresponding CAD preparation";
        }
      }
      for (occurrence in layout.occurrences) {
        final pose = matrixFrame(occurrence.matrix);
        final count = assetCounts.get(occurrence.asset);
        if (count == null) throw "Missing asset count for " + occurrence.asset;
        if (occurrence.statorSolid != null) {
          modulePoses.set(occurrence.id, pose);
          final statorIndex = occurrence.statorSolid;
          final rotorIndex = occurrence.rotorSolid;
          if (statorIndex == null || rotorIndex == null) throw "Missing solid index for " + occurrence.id;
          addSolid(occurrence.id + "-stator", occurrence.asset, statorIndex, pose);
          addSolid(occurrence.id + "-rotor", occurrence.asset, rotorIndex, pose);
          if (shapes.exists(occurrence.asset + "-spigot")) {
            addSourceSolid(occurrence.id + "-outputSpigot",
              occurrence.asset + "-spigot",
              pose);
          }
          for (index in 0...count) {
            if (index != occurrence.statorSolid && index != occurrence.rotorSolid) {
              final id = occurrence.id + '-detail$index';
              addSolid(id, occurrence.asset, index, pose);
            }
          }
        } else {
          for (index in 0...count) {
            addSolid(index == 0 ? occurrence.id : occurrence.id + '-detail$index',
              occurrence.asset,
              index,
              pose);
          }
        }
      }
      // Hardware attached to each module is assigned to its physical side.
      for (occurrence in layout.occurrences) {
        final count = assetCounts.get(occurrence.asset);
        if (count == null) throw "Missing asset count for " + occurrence.asset;
        if (occurrence.statorSolid != null) {
          if (shapes.exists(occurrence.asset + "-spigot")) {
            fixed(occurrence.id + "-rotor",
              occurrence.id + "-outputSpigot");
          }
          final rotorDetails = occurrence.rotorDetails;
          for (index in 0...count) {
            if (index != occurrence.statorSolid && index != occurrence.rotorSolid) {
              fixed(occurrence.id + (rotorDetails != null && rotorDetails.contains(index) ? "-rotor" : "-stator"),
                occurrence.id + '-detail$index');
            }
          }
        } else {
          final occParent = occurrence.parent;
          if (occParent != null && occParent != "") fixed(occParent, occurrence.id);
          for (index in 1...count) fixed(occurrence.id, occurrence.id + '-detail$index');
        }
      }
      for (mount in layout.fixedModuleMounts) fixed(mount.parent, mount.child);
      for (joint in layout.joints) {
        final pose = modulePoses.get(joint.module);
        if (pose == null) throw 'Missing module pose for "${joint.module}"';
        final direction = AssemblyFrames.transformVector(pose, 0, 0, 1);
        final world = AssemblyFrames.alongY(pose.x, pose.y, pose.z, direction.x, direction.y, direction.z);
        jointFrames.set(joint.id, world);
        connectAt(joint.id, "revolute", joint.parent, joint.child, world);
        setPassive(joint.id);
      }
      addMemberConnector("base", "floor", AssemblyFrames.identity());
      // Supplier terminal face is local y=0; its normal points along -Y.
      addMemberConnector("toolFlange", "toolFace", AssemblyFrames.alongY(0, 0, 0, 0, -1, 0));
      exposeConnector("floor", "base", "floor");
      exposeConnector("toolFace", "toolFlange", "toolFace");
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  static function fileDigest(path:String):String {
    final digest = std.crypto.Sha256.digest(FileAccess.read(path));
    final hex = StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    return hex.toString();
  }

  static function requireArray(raw:JsonValue, message:String):Array<JsonValue> {
    final items = raw.asList();
    if (items == null) throw message;
    return items;
  }

  static function requireObject(raw:JsonValue, message:String):JsonObject {
    final obj = raw.asObject();
    if (obj == null) throw message;
    return obj;
  }

  static function requireString(obj:JsonObject, key:String, message:String):String {
    final value = obj.string(key);
    if (value == null) throw message;
    return value;
  }

  static function requireNumber(obj:JsonObject, key:String, message:String):Float {
    final value = obj.number(key);
    if (value == null) throw message;
    return value;
  }

  static function requireInt(obj:JsonObject, key:String, message:String):Int {
    final value = obj.int(key);
    if (value == null) throw message;
    return value;
  }

  static function decode(text:String):ZeroErrLayout {
    final value = requireObject(JsonText.parse(text, "ZeroErr layout"), "Expected ZeroErr layout object");
    final assets:Array<ZeroErrAsset> = [];
    final rawAssets = value.array("assets");
    if (rawAssets == null) throw "Expected ZeroErr assets array";
    for (rawA in rawAssets) {
      final a = requireObject(rawA, "Expected ZeroErr asset object");
      assets.push({
        id: requireString(a, "id", "Expected asset id"),
        sha256: requireString(a, "sha256", "Expected asset sha256"),
        solidCount: requireInt(a, "solidCount", "Expected asset solidCount"),
        shortenMm: a.number("shortenMm") ?? 0,
        partitionSolid: a.int("partitionSolid") ?? 0,
        partitionOutputSpigot: a.bool("partitionOutputSpigot") == true
      });
    }
    final occurrences:Array<ZeroErrOccurrence> = [];
    final rawOccurrences = value.array("occurrences");
    if (rawOccurrences == null) throw "Expected ZeroErr occurrences array";
    for (rawO in rawOccurrences) {
      final o = requireObject(rawO, "Expected ZeroErr occurrence object");
      final matrix:Array<Float> = [];
      final rawMatrix = o.array("matrix");
      if (rawMatrix == null) throw "Expected occurrence matrix array";
      for (v in rawMatrix) {
        final n = v.asNumber();
        if (n == null) throw "Expected numeric occurrence matrix entry";
        matrix.push(n);
      }
      final id = requireString(o, "id", "Expected occurrence id");
      final asset = requireString(o, "asset", "Expected occurrence asset");
      final statorSolid = o.int("statorSolid");
      var row:ZeroErrOccurrence;
      if (statorSolid != null) {
        final rotorSolid = requireInt(o, "rotorSolid", "Expected occurrence rotorSolid");
        final details:Array<Int> = [];
        final rawDetails = o.array("rotorDetails");
        if (rawDetails == null) throw "Expected rotor details array";
        for (v in rawDetails) {
          final n = switch v {
            case Integer(i) if (i >= -2147483648 && i <= 2147483647): i.toInt();
            case Number(f) if (f >= -2147483648.0 && f <= 2147483647.0 && f.truncate() == f): f.toInt();
            case _: null;
          };
          if (n == null) throw "Expected integer rotor detail entry";
          details.push(n);
        }
        row = {
          id: id,
          asset: asset,
          matrix: matrix,
          statorSolid: statorSolid,
          rotorSolid: rotorSolid,
          rotorDetails: details
        };
      } else {
        row = {
          id: id,
          asset: asset,
          matrix: matrix,
          parent: requireString(o, "parent", "Expected occurrence parent")
        };
      }
      occurrences.push(row);
    }
    final joints:Array<ZeroErrJoint> = [];
    final rawJoints = value.array("joints");
    if (rawJoints == null) throw "Expected ZeroErr joints array";
    for (rawJ in rawJoints) {
      final j = requireObject(rawJ, "Expected ZeroErr joint object");
      joints.push({
        id: requireString(j, "id", "Expected joint id"),
        parent: requireString(j, "parent", "Expected joint parent"),
        child: requireString(j, "child", "Expected joint child"),
        module: requireString(j, "module", "Expected joint module")
      });
    }
    final mounts:Array<{parent:String, child:String}> = [];
    final rawMounts = value.array("fixedModuleMounts");
    if (rawMounts == null) throw "Expected fixed module mounts array";
    for (rawM in rawMounts) {
      final m = requireObject(rawM, "Expected fixed module mount object");
      mounts.push({
        parent: requireString(m, "parent", "Expected mount parent"),
        child: requireString(m, "child", "Expected mount child")
      });
    }
    return {
      schema: requireInt(value, "schema", "Expected ZeroErr schema"),
      assets: assets,
      occurrences: occurrences,
      joints: joints,
      fixedModuleMounts: mounts
    };
  }

  function addSolid(id:String, asset:String, index:Int, pose:AssemblyFrame):Void {
    final key = asset + '-solid$index';
    addSourceSolid(id, key, pose);
  }

  function addSourceSolid(id:String, key:String, pose:AssemblyFrame):Void {
    var component = solidComponents.get(key);
    if (component == null) {
      final shape = shapes.get(key);
      if (shape == null) throw 'Missing prepared shape "$key"';
      component = ZeroErrCadSolid(key, shape);
      solidComponents.set(key, component);
    }
    addComponent(id, component, pose);
    referencePoses.set(id, pose);
  }

  function requirePose(id:String):AssemblyFrame {
    final pose = referencePoses.get(id);
    if (pose == null) throw 'Missing reference pose for "$id"';
    return pose;
  }

  function fixed(parent:String, child:String):Void connectAt("mount-" + child,
    "fixed",
    parent,
    child,
    requirePose(child));

  function connectAt(id:String,
      kind:materia.assembly.AssemblyDefinition.AssemblyJointType,
      parent:String,
      child:String,
      world:AssemblyFrame):Void {
    addMemberConnector(parent,
      id + "-parent",
      AssemblyFrames.compose(AssemblyFrames.inverse(requirePose(parent)), world));
    addMemberConnector(child,
      id + "-child",
      AssemblyFrames.compose(AssemblyFrames.inverse(requirePose(child)), world));
    // No hardware joint limits are known from these exterior reference files.
    addMateOnAxis(id, kind, parent, id + "-parent", child, id + "-child", {axis: AssemblyVector(0, 1, 0), value: 0});
  }

  public static function matrixFrame(m:Array<Float>):AssemblyFrame {
    if (m.length != 12) throw "Reference placement needs a 3x4 matrix";
    return AssemblyFrames.fromRotationMatrix(m[3],
      m[7], m[11], [m[0], m[1], m[2], m[4], m[5], m[6], m[8], m[9], m[10]]);
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    for (shape in shapes) shape.close();
    for (shape in sourceShapes) shape.close();
  }

  public function dispose():Void {
    close();
  }
}

/** One unchanged supplier solid. Material-based mass is a visualization estimate
 * from exterior CAD; it does not account for the purchased module's internals.
 */
private class ZeroErrCadSolid extends MachineComponent {
  public function new(id:String, final source:Shape) {
    super("ZEROERR-REFERENCE-" + id, "Supplier reference CAD; exterior-only mass estimate", "aluminium 6061", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy("ZeroErr", null, null)));
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part return Part(source.cloneShape());
}
