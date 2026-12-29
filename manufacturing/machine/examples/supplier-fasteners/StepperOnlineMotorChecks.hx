import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentValues;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.StepperOnline23Geometry;
import materia.machine.standard.FlatWasher;
import std.text.StringBuilder;

private typedef StepSolid = {index:Int, volume:Float, min:Array<Float>, max:Array<Float>};
private typedef StepPlane = {
  area:Float,
  center:Array<Float>,
  normal:Array<Float>,
  min:Array<Float>,
  max:Array<Float>
};
private typedef StepCylinder = {r:Float, o:Array<Float>, d:Array<Float>, min:Array<Float>, max:Array<Float>};

/** Audits the exact public supplier reference before using it in a machine. */
class StepperOnlineMotorChecks {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function overlap(a:Part, b:Part):Float {
    final common = a.shape.common(b.shape);
    final v = common.subshapeCount(CadKit.ShapeKind.Solid) == 0 ? 0.0 : common.volume();
    common.close();
    return v;
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT";
    final path = root + "/build/suppliers/stepperonline/cad/23HS22-2804S.step";
    final bytes = std.fs.Files.read(path).unwrap();
    final sha = std.crypto.Sha256.digest(bytes);
    final hex = StringBuilder();
    for (i in 0...sha.length) hex.append(std.text.Format.hex(sha.get(i), 2));
    check(hex.toString() == StepperOnline23Geometry.REFERENCE_SHA256, "Only the pinned reference can qualify geometry");
    final s = Shape.importStep(root + "/build/suppliers/stepperonline/cad/23HS22-2804S.step");
    final b = s.bounds();
    final lo = b.get_min();
    final hi = b.get_max();
    final circles:Array<StepCylinder> = [];
    final planes:Array<StepPlane> = [];
    final solids:Array<StepSolid> = [];
    for (i in 0...s.subshapeCount(CadKit.ShapeKind.Solid)) {
      final solid = s.subshape(CadKit.ShapeKind.Solid, i);
      final bb = solid.bounds();
      final mn = bb.get_min();
      final mx = bb.get_max();
      solids.push({
        index: i,
        volume: solid.volume(),
        min: [mn.get_x(), mn.get_y(), mn.get_z()],
        max: [mx.get_x(), mx.get_y(), mx.get_z()]
      });
      solid.close();
    }
    for (i in 0...s.subshapeCount(CadKit.ShapeKind.Face)) {
      final f = s.subshape(CadKit.ShapeKind.Face, i);
      final bb = f.bounds();
      final mn = bb.get_min();
      final mx = bb.get_max();
      if (f.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
        final a = f.faceAxis();
        final o = a.get_origin();
        final d = a.get_direction();
        circles.push({
          r: a.get_radius(),
          o: [o.get_x(), o.get_y(), o.get_z()],
          d: [d.get_x(), d.get_y(), d.get_z()],
          min: [mn.get_x(), mn.get_y(), mn.get_z()],
          max: [mx.get_x(), mx.get_y(), mx.get_z()]
        });
      }
      if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceArea() > 15) {
        final c = f.center();
        final n = f.faceNormal();
        planes.push({
          area: f.faceArea(),
          center: [c.get_x(), c.get_y(), c.get_z()],
          normal: [n.get_x(), n.get_y(), n.get_z()],
          min: [mn.get_x(), mn.get_y(), mn.get_z()],
          max: [mx.get_x(), mx.get_y(), mx.get_z()]
        });
      }
      f.close();
    }
    std.fs.Files.writeText(root + "/build/suppliers/stepperonline/raw-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        solids: solids,
        planes: planes,
        cylinders: circles,
        volume: s.volume(),
        min: [lo.get_x(), lo.get_y(), lo.get_z()],
        max: [hi.get_x(), hi.get_y(), hi.get_z()]
      }),
      "  ")).unwrap();
    final raw = Part(s);
    final reference = raw.translated(Vector(0, 0, -56));
    raw.close();
    final motor = NemaStepper.model("23HS22-2804S");
    final generated = motor.geometry();
    check(generated.valid() && generated.solidCount() == 1, "Native motor is one valid solid");
    final bounds = generated.shape.bounds();
    final mn = bounds.get_min();
    final mx = bounds.get_max();
    check(Math.abs(mn.get_z() + 56) < 1e-5 && Math.abs(mx.get_z() - 21) < 1e-5,
      "Face-normalized body and shaft length");
    check(Math.abs(mx.get_x() - 28.5) < 1e-5 && Math.abs(mn.get_y() + 28.5) < 1e-5, "Measured 57 mm body envelope");
    check(motor.variant.housingProfile == StepperOnline23Geometry.PROFILE,
      "Named motor retains its own supplier profile");
    final restored = NemaStepper.namedRecipeType().create(ComponentValues().setToken("model", "23HS22-2804S"));
    check(restored.geometryKey() == motor.geometryKey(), "Supplier profile survives recipe reconstruction");
    final points = motor.boltPattern();
    var headClashes = 0.0;
    var washerClashes = 0.0;
    var generatedHeadClashes = 0.0;
    var generatedWasherClashes = 0.0;
    for (p in points) {
      var bore = false;
      var relief = false;
      for (c in circles) {
        final origin = c.o;
        if (Math.abs(origin[0] - p.x) < 1e-6 && Math.abs(origin[1] - p.y) < 1e-6) {
          if (Math.abs(c.r - 2.55) < 1e-6) bore = true;
          if (Math.abs(c.r - 4) < 1e-6) relief = true;
        }
      }
      check(bore && relief, "CAD independently confirms bore and corner relief at each mount");
      final head = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderZ(3.5, -9, -5, p.x, p.y));
      final hole = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderZ(2.55, -5, 0, p.x, p.y));
      headClashes += overlap(reference, head);
      generatedHeadClashes += overlap(generated, head);
      check(overlap(reference, hole) < 0.001 && overlap(generated, hole) < 0.001,
        "Through flange bore clears in source and native motor");
      final washer = FlatWasher.metric("M4").geometry();
      final placed = washer.translated(Vector(p.x, p.y, -5.8));
      washer.close();
      washerClashes += overlap(reference, placed);
      generatedWasherClashes += overlap(generated, placed);
      head.close();
      hole.close();
      placed.close();
    }
    check(headClashes < 0.001 && generatedHeadClashes < 0.001,
      "M4 socket heads clear the actual and generated corner relief");
    check(washerClashes > 0.001 && generatedWasherClashes > 0.001,
      "ISO7089 M4 washers really exceed the R4 corner clearance");
    // Independent broad agreement: the generator simplifies only documented small details.
    final common = overlap(reference, generated);
    final nativeVolume = generated.volume();
    final sourceVolume = reference.volume();
    final difference = (nativeVolume + sourceVolume - 2 * common) / sourceVolume;
    check(difference < 0.005,
      "Native mechanical exterior agrees with pinned CAD within 0.5% symmetric-difference volume including omitted leads/details");
    generated.shape.exportStep(root + "/build/suppliers/stepperonline/23HS22-2804S-generated.step");
    std.fs.Files.writeText(root + "/build/suppliers/stepperonline/geometry-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        checks: checks,
        sourceSha256: hex.toString(),
        sourceVolumeMm3: sourceVolume,
        nativeVolumeMm3: nativeVolume,
        symmetricDifferenceFraction: difference,
        sourceHeadClashesMm3: headClashes,
        nativeHeadClashesMm3: generatedHeadClashes,
        sourceWasherClashesMm3: washerClashes,
        nativeWasherClashesMm3: generatedWasherClashes
      }),
      "  ")).unwrap();
    generated.close();
    reference.close();
    println("StepperOnline motor checks passed: " + checks);
  }
}
