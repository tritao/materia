import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineKitComponents;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.MotorMount;
import materia.machine.motion.MotorMount.MotorMountSpec;
import materia.machine.motion.NemaStepper;
import materia.assembly.AssemblyFrames;
import materia.project.CanonicalJson;
import std.json.JsonValue;

private typedef EdgeCircle = {x:Float, y:Float, z:Float, radius:Float};

class RbkMountChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function overlap(shape:Part, probe:Part):Float {
    final common = shape.shape.common(probe.shape);
    final volume = common.subshapeCount(CadKit.ShapeKind.Solid) == 0 ? 0.0 : common.volume();
    common.close();
    probe.close();
    return volume;
  }
  static function vertical(radius:Float, x:Float, z:Float, height:Float):Part {
    return materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(x, 0, z), Vector.Y(), radius,
      -0.1, height));
  }
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    final dir = root + "/build/suppliers/vallder/";
    materia.machine.catalog.SupplierLibraries.setVallderDirectory(dir);
    final registry = MachineKitComponents.defaultRegistry();
    final persistenceOnly = std.process.Environment.arguments().contains("--persistence-only");
    check(registry.has(MotorMount.recipeType().id), "Motor-mount recipe is registered");
    final report:Array<JsonValue> = [];
    final assembly = MachineAssembly();
    var failures = 0;
    var index = 0;
    for (model in MotorMount.rbkModels()) {
      final mount = MotorMount.of(model, null, "vallder");
      final meta = mount.spec;
      if (persistenceOnly) {
        final normalized = mount.geometry();
        check(shaftAxisMatches(normalized, meta), "Shaft datum matches the CAD bearing bore axis");
        normalized.close();
        assembly.addComponent("mount-" + model, mount, AssemblyFrames.translation(index * 180, 0, 0));
        assembly.addComponent("motor-" + model, NemaStepper.frame(model.endsWith("57") ? 23 : 34));
        assembly.addMate("motor-mate-" + model, "fixed", "mount-" + model, "motor", "motor-" + model, "mountFace");
        index++;
        continue;
      }
      final shape = mount.geometry();
      check(shaftAxisMatches(shape, meta), "Shaft datum matches the CAD bearing bore axis");
      final bounds = shape.shape.bounds();
      check(shape.valid(), "Normalized RBK topology is valid");
      var motorFace = false;
      var baseFace = false;
      final verticalCircles:Array<EdgeCircle> = [];
      for (i in 0...shape.shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = shape.shape.subshape(CadKit.ShapeKind.Edge, i);
        if (edge.curveKind() == CadKit.CurveKind.Circle) {
          final axis = edge.edgeAxis();
          final origin = axis.get_origin();
          if (Math.abs(axis.get_direction().get_y()) > 0.999) {
            verticalCircles.push({
              x: origin.get_x(),
              y: origin.get_y(),
              z: origin.get_z(),
              radius: axis.get_radius()
            });
          }
        }
        edge.close();
      }
      for (i in 0...shape.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = shape.shape.subshape(CadKit.ShapeKind.Face, i);
        if (face.surfaceKind() == CadKit.SurfaceKind.Plane && face.faceArea() > 500) {
          final centre = face.center();
          final normal = face.faceNormal();
          if (Math.abs(centre.get_z()) < 0.001 && normal.get_z() < -0.999) motorFace = true;
          if (Math.abs(centre.get_y()) < 0.001 && normal.get_y() < -0.999) baseFace = true;
        }
        face.close();
      }
      check(motorFace && baseFace, "Connector datum planes match CAD faces");
      check(Math.abs(bounds.get_min().get_y() + mount.underhang) < 0.001, "Flange underhang is explicit");
      final holes = meta.baseHoles;
      for (i in 0...holes.length) {
        final hole = holes[i];
        final volume = overlap(shape,
          vertical(hole.diameter / 2 - 0.15, hole.x, hole.z, bounds.get_max().get_y() + 1));
        check(circleAt(verticalCircles, hole.x, hole.z, hole.diameter / 2),
          "Base datum matches an actual CAD bore edge");
        if (hole.counterboreDiameter != null) {
          check(circleAt(verticalCircles, hole.x, hole.z,
            hole.counterboreDiameter / 2),
            "Counterbore diameter matches CAD");
        }
        report.push(CanonicalJson.toJsonValue({
          model: model,
          feature: "baseBolt" + (i + 1),
          intersection_mm3: volume,
          x: hole.x,
          z: hole.z
        }));
        if (volume > 0.0001) failures++;
      }
      final extra = meta.auxiliaryHoles;
      for (i in 0...extra.length) {
        final h = extra[i];
        final volume = overlap(shape,
          vertical(h.diameter / 2 - 0.15, h.x, h.z, bounds.get_max().get_y() + 1));
        check(circleAt(verticalCircles, h.x, h.z, h.diameter / 2), "Auxiliary datum matches an actual CAD bore edge");
        report.push(CanonicalJson.toJsonValue({
          model: model,
          feature: "baseAux" + (i + 1),
          intersection_mm3: volume,
          x: h.x,
          z: h.z
        }));
        if (volume > 0.0001) failures++;
      }
      final positions = meta.motorBolts;
      for (i in 0...positions.length) {
        final p = positions[i];
        final bore =
          materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ((meta.threadRootRadius ?? 0) - 0.1,
          0.1, Math.min(8, meta.flange - 0.1), p.x, meta.shaftHeight + p.y));
        final volume = overlap(shape, bore);
        report.push(CanonicalJson.toJsonValue({model: model, feature: "motorBolt" + (i + 1),
          intersection_mm3: volume}));
        if (volume > 0.0001) failures++;
      }
      final pilot = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(mount.pilotDiameter / 2 - 0.1,
        0.1,
        1.5, 0, mount.shaftHeight));
      final pilotVolume = overlap(shape, pilot);
      report.push(CanonicalJson.toJsonValue({model: model, feature: "pilot", intersection_mm3: pilotVolume}));
      if (pilotVolume > 0.0001) failures++;
      final motor = NemaStepper.frame(model.endsWith("57") ? 23 : 34);
      final rawMotor = motor.geometry();
      final placedMotor = rawMotor.translated(Vector(0, mount.shaftHeight, 0));
      rawMotor.close();
      final motorVolume = overlap(shape, placedMotor);
      report.push(CanonicalJson.toJsonValue({model: model, feature: "motor-envelope", intersection_mm3: motorVolume}));
      if (motorVolume > 0.001) failures++;
      final base = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-60, 60, -6, 0, meta.flange + 1,
        meta.flange + 131));
      final baseVolume = overlap(shape, base);
      report.push(CanonicalJson.toJsonValue({model: model, feature: "relieved-base", intersection_mm3: baseVolume}));
      if (baseVolume > 0.001) failures++;
      assembly.addComponent("mount-" + model, mount, AssemblyFrames.translation(index * 180, 0, 0));
      assembly.addComponent("motor-" + model, motor);
      assembly.addMate("motor-mate-" + model, "fixed", "mount-" + model, "motor", "motor-" + model, "mountFace");
      final geometry = shape.volume();
      final roundtrip = registry.byId(MotorMount.recipeType().id).create(mount.values()).geometry();
      check(roundtrip.valid() && Math.abs(roundtrip.volume() - geometry) < 0.001,
        "Pinned recipe recreates normalized geometry");
      roundtrip.close();
      shape.close();
      index++;
      std.fs.Files.writeText(dir + "rbk-interface-checks.json",
        std.json.Json.print(DocumentCodec.toJsonValue({schema_version: 1, checks: report, failures: failures}),
        "  ")).unwrap();
      trace('Measured interfaces checked: $model; accumulated failures: $failures');
    }
    if (!persistenceOnly) {
      std.fs.Files.writeText(dir + "rbk-interface-checks.json",
        std.json.Json.print(DocumentCodec.toJsonValue({schema_version: 1, checks: report, failures: failures}),
        "  ")).unwrap();
    }
    check(failures == 0, "RBK hole/pilot/motor/base checks need review; see rbk-interface-checks.json");
    final saved = assembly.encode();
    final loaded = MachineAssembly.decode(saved);
    final poses = loaded.solvedPoses();
    for (model in MotorMount.rbkModels()) {
      final mountPose = poses.get("mount-" + model);
      final motorPose = poses.get("motor-" + model);
      check(mountPose != null && motorPose != null && Math.abs(motorPose.z - mountPose.z) < 0.000001
        && Math.abs(motorPose.y - mountPose.y - MotorMount.of(model).shaftHeight) < 0.000001,
        "Named motor connector solves at the face plane and correct shaft height");
    }
    for (entry in loaded.components()) {
      if (entry.id.startsWith("mount-")) {
        check(entry.component.connectors().length == 13,
          "All mounting datums survive assembly reload");
      }
    }
    check(!saved.contains(dir), "Saved RBK recipe has no absolute cache path");
    final document = Document();
    final original = MotorMount.of("RBK12-57", null, "vallder");
    final instance = document.createInstance("RBK",
      MachineKitDocuments.define(document, MotorMount.recipeType(), original.values()));
    final volume = instance.shape().volume();
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final editable = cast(reloaded.element(instance.id), materia.cad.parametric.InstanceElement);
    check(Math.abs(editable.shape().volume() - volume) < 0.001, "RBK document reload preserves geometry");
    editable.setTypedOverride("model", "RBK15-57");
    check(Math.abs(editable.connector("motor").location.plane.origin.y - 28) < 0.000001
      && Math.abs(editable.shape().volume() - volume) > 1,
      "Changing model refreshes CAD and connector datums together");
    MachineKitRecipes.forget(document);
    MachineKitRecipes.forget(reloaded);
    document.close();
    reloaded.close();
    std.fs.Files.writeText(dir + "rbk-mounted-motors.assembly.json", saved).unwrap();
    trace(persistenceOnly ? "RBK named mating, assembly and editable document persistence checks passed"
      : "RBK interface geometry, named mating and assembly persistence checks passed");
  }
  static function circleAt(edges:Array<EdgeCircle>, x:Float, z:Float, radius:Float):Bool {
    for (edge in edges) {
      if (Math.abs(edge.x - x) < 0.001
        && Math.abs(edge.z - z) < 0.001 && Math.abs(edge.radius - radius) < 0.001) {
        return true;
      }
    }
    return false;
  }
  static function shaftAxisMatches(part:Part, meta:MotorMountSpec):Bool {
    var matched = false;
    for (i in 0...part.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = part.shape.subshape(CadKit.ShapeKind.Face, i);
      if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
        final axis = face.faceAxis();
        final origin = axis.get_origin();
        if (Math.abs(axis.get_radius() - meta.shaftBore / 2) < 0.001 && Math.abs(axis.get_direction().get_z()) > 0.999
          && Math.abs(origin.get_x()) < 0.001 && Math.abs(origin.get_y() - meta.shaftHeight) < 0.001) {
          matched = true;
        }
      }
      face.close();
    }
    return matched;
  }
}
