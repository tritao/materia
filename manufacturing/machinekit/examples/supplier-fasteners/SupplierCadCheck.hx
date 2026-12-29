import CadKit;
import materia.cad.Shape;

private typedef SolidPlane = {centre:Array<Float>, normal:Array<Float>, area:Float};
private typedef SolidCylinder = {
  radius:Float,
  origin:Array<Float>,
  direction:Array<Float>,
  low:Array<Float>,
  high:Array<Float>
};
private typedef SolidGeometry = {
  index:Int,
  low:Array<Float>,
  high:Array<Float>,
  volumeMm3:Float,
  planes:Array<SolidPlane>,
  cylinders:Array<SolidCylinder>
};
private typedef FacePlane = {face:Int, centre:Array<Float>, normal:Array<Float>, area:Float};
private typedef FaceCylinder = {face:Int, radius:Float, origin:Array<Float>, direction:Array<Float>};

/** One pinned STEP per process, so malformed or very large models can be timed out by the caller. */
class SupplierCadCheck {
  static function vector(v:CadKit.Vec3):Array<Float> return [v.get_x(), v.get_y(), v.get_z()];
  public static function main() {
    final path = std.process.Environment.variable("MATERIA_CAD_FILE");
    final resultPath = std.process.Environment.variable("MATERIA_CAD_RESULT");
    if (path == null || resultPath == null) {
      println("CAD validation worker ready");
      return;
    }
    final shape = Shape.importStep(path);
    defer shape.close();
    final bounds = shape.bounds();
    final low = vector(bounds.get_min());
    final high = vector(bounds.get_max());
    final solidCount = shape.subshapeCount(CadKit.ShapeKind.Solid);
    final faceCount = shape.subshapeCount(CadKit.ShapeKind.Face);
    final valid = CadKit.shapeValidChecked(shape.borrowHandle()) != 0;
    var invalidSolids = 0;
    final solidGeometry:Array<SolidGeometry> = [];
    for (i in 0...solidCount) {
      final solid = shape.subshape(CadKit.ShapeKind.Solid, i);
      if (CadKit.shapeValidChecked(solid.borrowHandle()) == 0) invalidSolids++;
      final box = solid.bounds();
      final solidPlanes:Array<SolidPlane> = [];
      final solidCylinders:Array<SolidCylinder> = [];
      if (solid.volume() > 10000 && solid.subshapeCount(CadKit.ShapeKind.Face)
        < 8000) {
        for (j in 0...solid.subshapeCount(CadKit.ShapeKind.Face)) {
          final face = solid.subshape(CadKit.ShapeKind.Face, j);
          if (face.surfaceKind() == CadKit.SurfaceKind.Plane && face.faceArea() > 10) {
            solidPlanes.push({
              centre: vector(face.center()),
              normal: vector(face.faceNormal()),
              area: face.faceArea()
            });
          }
          if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
            final a = face.faceAxis();
            final b = face.bounds();
            solidCylinders.push({
              radius: a.get_radius(),
              origin: vector(a.get_origin()),
              direction: vector(a.get_direction()),
              low: vector(b.get_min()),
              high: vector(b.get_max())
            });
          }
          face.close();
        }
      }
      solidGeometry.push({
        index: i,
        low: vector(box.get_min()),
        high: vector(box.get_max()),
        volumeMm3: solid.volume(),
        planes: solidPlanes,
        cylinders: solidCylinders
      });
      solid.close();
    }
    final cylinders:Array<FaceCylinder> = [];
    final planes:Array<FacePlane> = [];
    // Small models get full analytic-surface evidence. Large assemblies retain bounds/topology.
    if (faceCount <= 2000) {
      for (i in 0...faceCount) {
        final face = shape.subshape(CadKit.ShapeKind.Face, i);
        if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
          final axis = face.faceAxis();
          cylinders.push({
            face: i,
            radius: axis.get_radius(),
            origin: vector(axis.get_origin()),
            direction: vector(axis.get_direction())
          });
        } else if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
          planes.push({face: i,
            centre: vector(face.center()), normal: vector(face.faceNormal()), area: face.faceArea()});
        }
        face.close();
      }
    }
    final volume = shape.volume();
    var usable = valid && solidCount > 0 && invalidSolids == 0 && volume > 0 && Math.isFinite(volume);
    for (i in 0...3) {
      if (!Math.isFinite(low[i]) || !Math.isFinite(high[i]) || high[i] <= low[i]) usable = false;
    }
    final result = {
      status: usable ? "valid_solid_geometry" : "geometry_review_required",
      lengthUnit: "mm",
      low: low,
      high: high,
      dimensions: [for (i in 0...3) high[i] - low[i]],
      solidGeometry: solidGeometry,
      solids: solidCount,
      invalidSolids: invalidSolids,
      faces: faceCount,
      shells: shape.subshapeCount(CadKit.ShapeKind.Shell),
      valid: valid,
      volumeMm3: volume,
      cylinders: cylinders,
      planes: planes,
      analyticSurfacesComplete: faceCount <= 2000,
      mountingFrameStatus: "unverified",
      massPropertiesStatus: "material_and_density_unverified"
    };
    std.fs.Files.writeText(resultPath,
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
  }
}
