import materia.cad.Shape;
import std.text.StringBuilder;

private typedef StepSolid = {index:Int, volume:Float, min:Array<Float>, max:Array<Float>};
private typedef StepPlane = {area:Float, center:Array<Float>, normal:Array<Float>};
private typedef StepCylinder = {r:Float, o:Array<Float>, d:Array<Float>, min:Array<Float>, max:Array<Float>};
private typedef StepAudit = {
  solids:Array<StepSolid>,
  planes:Array<StepPlane>,
  cylinders:Array<StepCylinder>,
  model:String,
  sha256:String,
  volumeMm3:Float,
  min:Array<Float>,
  max:Array<Float>
};

class HzMotionCadAudit {
  static function machinePlacement(p:materia.cad.modeling.Part,
      x:Float, y:Float, z:Float, r:Array<Float>):materia.cad.modeling.Part {
    return p.placed(materia.cad.modeling.Location(materia.cad.modeling.Plane(materia.cad.modeling.Vector(x, y, z),
      materia.cad.modeling.Vector(r[0], r[3], r[6]),
      materia.cad.modeling.Vector(r[2], r[5], r[8]))));
  }
  public static function main() {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT to repository root";
    final records = SupplierJson.rows(SupplierJson.read(root + "/tools/suppliers/hzmotion-cad.json"), "assets");
    final out:Array<StepAudit> = [];
    for (r in records) {
      final model = SupplierJson.text(r, "model");
      final sha256 = SupplierJson.text(r, "sha256");
      final path = root + "/build/suppliers/hzmotion/cad/assets/" + sha256 + ".step";
      final digest = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
      final hex = StringBuilder();
      for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
      if (hex.toString() != sha256) throw "Pinned STEP hash mismatch";
      final s = Shape.importStep(path);
      final b = s.bounds();
      final lo = b.get_min();
      final hi = b.get_max();
      final circles:Array<StepCylinder> = [];
      final planes:Array<StepPlane> = [];
      final solids:Array<StepSolid> = [];
      for (i in 0...s.subshapeCount(CadKit.ShapeKind.Solid)) {
        final solid = s.subshape(CadKit.ShapeKind.Solid, i);
        final sb = solid.bounds();
        final slo = sb.get_min();
        final shi = sb.get_max();
        solids.push({
          index: i,
          volume: solid.volume(),
          min: [slo.get_x(), slo.get_y(), slo.get_z()],
          max: [shi.get_x(), shi.get_y(), shi.get_z()]
        });
        solid.close();
      }
      for (i in 0...s.subshapeCount(CadKit.ShapeKind.Face)) {
        final f = s.subshape(CadKit.ShapeKind.Face, i);
        if (f.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
          final a = f.faceAxis();
          final o = a.get_origin();
          final d = a.get_direction();
          final bb = f.bounds();
          final mn = bb.get_min();
          final mx = bb.get_max();
          circles.push({
            r: a.get_radius(),
            o: [o.get_x(), o.get_y(), o.get_z()],
            d: [d.get_x(), d.get_y(), d.get_z()],
            min: [mn.get_x(), mn.get_y(), mn.get_z()],
            max: [mx.get_x(), mx.get_y(), mx.get_z()]
          });
        }
        if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceArea() > 20) {
          final c = f.center();
          final n = f.faceNormal();
          planes.push({
            area: f.faceArea(),
            center: [c.get_x(), c.get_y(), c.get_z()],
            normal: [n.get_x(), n.get_y(), n.get_z()]
          });
        }
        f.close();
      }
      out.push({
        solids: solids,
        planes: planes,
        cylinders: circles,
        model: model,
        sha256: sha256,
        volumeMm3: s.volume(),
        min: [lo.get_x(), lo.get_y(), lo.get_z()],
        max: [hi.get_x(), hi.get_y(), hi.get_z()]
      });
      if (model == "M60D-BK12-C") {
        var motor = false;
        var base = false;
        var pilot = false;
        for (p in planes) {
          final n = p.normal;
          final c = p.center;
          if (Math.abs(n[2] - 1) < 0.001 && Math.abs(c[2] - 84.5) < 0.001 && p.area > 1000) motor = true;
          if (Math.abs(n[1] + 1) < 0.001 && Math.abs(c[1] + 25) < 0.001 && p.area > 2000) base = true;
        }
        for (c in circles) {
          final mn = c.min;
          final mx = c.max;
          if (Math.abs(c.r - 25) < 0.001
            && Math.abs(mn[2] - 78.5) < 0.001 && Math.abs(mx[2] - 84) < 0.001) {
            pilot = true;
          }
        }
        if (!motor || !base || !pilot) throw "BK12 planar datums/pilot differ from reviewed source";
        for (hole in [{x: 25.0, z: 60.5, r: 3.3}, {x: 23.0, z: 20.5, r: 3.3}, {x: 23.0, z: 7.5, r: 3.3}]) {
          for (side in [
            -1,
            1
          ]) {
            var found = false;
            for (c in circles) {
              final o = c.o;
              final d = c.d;
              if (Math.abs(c.r - hole.r) < 0.001 && Math.abs(o[0] - side * hole.x) < 0.001
                && Math.abs(o[2] - hole.z) < 0.001 && Math.abs(d[1]) > 0.999) {
                found = true;
              }
            }
            if (!found) throw "BK12 base mounting hole differs from PDF p12 P/P1/E/C1/C2";
          }
        }
      }
      if (model == "M80E-BK15-C") {
        var motor = false;
        var base = false;
        var pilot = false;
        var bearing = false;
        for (p in planes) {
          final n = p.normal;
          final c = p.center;
          if (Math.abs(n[2] - 1) < 0.001 && Math.abs(c[2] - 109) < 0.001 && p.area > 3000) motor = true;
          if (Math.abs(n[1] + 1) < 0.001 && Math.abs(c[1] + 28) < 0.001 && p.area > 2000) base = true;
        }
        for (c in circles) {
          final mn = c.min;
          final mx = c.max;
          if (Math.abs(c.r - 35) < 0.001
            && Math.abs(mn[2] - 103) < 0.001 && Math.abs(mx[2] - 108.5) < 0.001) {
            pilot = true;
          }
          if (Math.abs(c.r - 7.5) < 0.001
            && Math.abs(mn[2] - 7.6) < 0.001 && Math.abs(mx[2] - 24.4) < 0.001) {
            bearing = true;
          }
        }
        if (!motor || !base || !pilot || !bearing) throw "BK15 datums or bearing bore changed";
        // Regression: copying trimmed geometry during two rigid placements used to
        // pass local import validation, then fail at the installed machine datum.
        final source = materia.cad.modeling.Part(s);
        final normalized = machinePlacement(source, 0, 28, 109, [-1, 0, 0, 0, 1, 0, 0, 0, -1]);
        for (height in [1040.0, 1440.0]) {
          final installed = machinePlacement(normalized, 0, 300, height, [-1, 0, 0, 0, 1, 0, 0, 0, -1]);
          if (!installed.valid() || installed.solidCount() != solids.length || Math.abs(installed.volume() - s.volume())
            > 1e-4) {
            throw "Rigid STEP placement changed topology or volume";
          }
          installed.close();
        }
        normalized.close();

        for (x in [-90 / (2 * Math.sqrt(2)), 90 / (2 * Math.sqrt(2))]) {
          for (y in [
            -90 / (2 * Math.sqrt(2)),
            90 / (2 * Math.sqrt(2))
          ]) {
            var found = false;
            for (c in circles) {
              final o = c.o;
              final d = c.d;
              if (Math.abs(c.r - 2.5) < 0.001
                && Math.abs(o[0] - x) < 0.001 && Math.abs(o[1] - y) < 0.001 && Math.abs(d[2]) > 0.999) {
                found = true;
              }
            }
            if (!found) throw "BK15 motor M6 bolt circle changed";
          }
        }
        for (hole in [{x: 29.0, z: 67.0}, {x: 27.0, z: 22.0}, {x: 27.0, z: 7.0}]) {
          for (side in [-1, 1]) {
            var found = false;
            for (c in circles) {
              final o = c.o;
              final d = c.d;
              if (Math.abs(c.r - 3.3) < 0.001 && Math.abs(o[0] - side * hole.x) < 0.001
                && Math.abs(o[2] - hole.z) < 0.001 && Math.abs(d[1]) > 0.999) {
                found = true;
              }
            }
            if (!found) throw "BK15 measured base-hole pattern changed";
          }
        }
      }
      if (model == "BF12" || model == "BF15") {
        final h = model == "BF12" ? 25.0 : 28.0;
        final z = model == "BF12" ? -10.0 : 10.0;
        final x = model == "BF12" ? 23.0 : 27.0;
        final bore = model == "BF12" ? 5.0 : 7.5;
        function has(radius:Float, px:Float, pz:Float, vertical:Bool):Bool {
          for (c in circles) {
            final o = c.o;
            final d = c.d;
            if (Math.abs(c.r - radius) < 0.001 && (vertical ? Math.abs(d[1]) > 0.999
              && Math.abs(o[0] - px) < 0.001 && Math.abs(o[2] - pz) < 0.001 : Math.abs(d[2]) > 0.999
              && Math.abs(o[0]) < 0.001 && Math.abs(o[1]) < 0.001)) {
              return true;
            }
          }
          return false;
        }
        if (!has(bore, 0, 0, false) || !has(3.3, x,
          z, true) || !has(3.3, -x, z, true) || Math.abs(lo.get_y() + h) > 0.001) {
          throw "Support interface discrepancy";
        }
      }
      s.close();
    }
    std.fs.Files.writeText(root + "/build/suppliers/hzmotion/cad/import-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(out), "  ")).unwrap();
    println("Imported " + out.length + " HZMotion STEP files");
  }
}
