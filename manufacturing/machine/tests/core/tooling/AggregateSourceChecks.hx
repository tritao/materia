import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingRecordCodec as C;
import materia.casting.InsertAnchorage.InsertAnchorageCodec;
import materia.machine.catalog.RepositoryRoot;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.CastingWallReview;
import materia.tooling.ToolingCodec;

/** Approved aggregate corrections preserve the existing service interfaces. */
class AggregateSourceChecks {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-7,
    message + ": " + a + " versus " + b);
  static function vector(actual:{x:Float, y:Float, z:Float}, expected:Array<Float>, message:String):Void {
    near(actual.x, expected[0], message + " X");
    near(actual.y, expected[1], message + " Y");
    near(actual.z, expected[2], message + " Z");
  }
  /** The numbers in the field `name`, or null when there is no such list. */
  static function numbers(record:std.json.JsonValue, name:String):Null<Array<Float>> {
    final items = record.asObject()?.array(name);
    return items == null
      ? null : [for (item in items) item.asNumber() ?? throw "Reference holds a non-number in " + name];
  }
  public static function main():Void {
    final reference = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files
      .readText(RepositoryRoot.path("manufacturing/machine/tests/tooling/fixtures/foundation-design/aggregate-interface-reference.json"))
      .unwrap());
    check(reference.int("version") == 1, "Functional reference version");
    final frame = MillProject.smallFrame();
    final poses = frame.solvedPoses();
    final basePose = poses.get("base/casting");
    final columnPose = poses.get("column/casting");
    if (basePose == null || columnPose == null) throw "Missing casting poses";
    vector(F.transformPoint(basePose, 0, 0, 0), [0, frame.layout.baseCentreY, 0], "Base source frame");
    vector(F.transformPoint(columnPose, 0, 0, 0),
      [0, frame.layout.columnCentreY, frame.layout.columnMountPlane],
      "Column source frame");
    for (id in ["base/casting", "column/casting"]) {
      for (axis in [[1.0, 0, 0], [0.0, 1, 0], [0.0, 0, 1]]) {
        final pose = poses.get(id);
        if (pose == null) throw 'Missing pose for $id';
        vector(F.transformVector(pose, axis[0], axis[1], axis[2]),
          axis,
          id + " orientation");
      }
    }
    final castings = reference.array("castings");
    if (castings == null) throw "Reference missing castings";
    for (casting in castings) {
      final foundation = C.string(casting, "id") == "base" ? frame.base : frame.column;
      final rows = foundation.insertLocations();
      final expectedRows = casting.asObject()?.array("inserts");
      if (expectedRows == null) throw "Reference casting missing inserts";
      for (expected in expectedRows) {
        final expectedId = C.string(expected, "id");
        final found = rows.filter(row -> row.id == expectedId);
        check(found.length == 1, "Service insert retained: " + expectedId);
        final row = found[0];
        final spec = row.part.insertSpec();
        final occupied = InsertAnchorageCodec.occupiedHoleIds(spec.anchorage);
        final service = spec.holes.filter(hole -> !occupied.contains(hole.id));
        final expectedHoles = expected.asObject()?.array("holes");
        if (expectedHoles == null) throw "Reference insert missing holes: " + row.id;
        check(service.length == expectedHoles.length, "Service-hole set retained: " + row.id);
        for (expectedHole in expectedHoles) {
          final holeId = C.string(expectedHole, "id");
          final holes = service.filter(hole -> hole.id == holeId);
          check(holes.length == 1, "Source service hole retained: " + row.id + "/" + holeId);
          final hole = holes[0];
          final world = F.compose(row.pose, hole.frame);
          final entry = numbers(expectedHole, "entry");
          final axis = numbers(expectedHole, "axis");
          if (entry == null || axis == null) throw "Reference hole missing entry or axis: " + row.id + "/" + hole.id;
          vector(F.transformPoint(world, 0, 0, 0), entry, row.id + "/" + hole.id + " entry");
          vector(F.transformVector(world, 0, 0, 1), axis, row.id + "/" + hole.id + " axis");
          near(hole.depth, C.number(expectedHole, "depth"), row.id + "/" + hole.id + " depth");
          near(hole.diameter, C.number(expectedHole, "diameter"), row.id + "/" + hole.id + " diameter");
          check(ToolingCodec.canonical(hole.thread) == ToolingCodec.canonical(C.rawField(expectedHole, "thread")),
            row.id + "/" + hole.id + " thread unchanged");
        }
        final expectedInterfaces = expected.asObject()?.array("interfaces");
        if (expectedInterfaces == null) throw "Reference insert missing interfaces: " + row.id;
        check(spec.interfaces.length == expectedInterfaces.length, "Precision interface set retained: " + row.id);
        for (expectedInterface in expectedInterfaces) {
          final interfaceId = C.string(expectedInterface, "id");
          final interfaces = spec.interfaces.filter(iface -> iface.id == interfaceId);
          check(interfaces.length == 1, "Precision interface retained: " + row.id + "/" + interfaceId);
          final iface = interfaces[0];
          final local = switch iface.geometry {
            case Plane(at):
              at;
            case Line(_):
              throw "The frozen mill interface reference contains planes";
          };
          final world = F.compose(row.pose, local);
          final normal = F.transformVector(world, 0, 0, 1);
          final expectedNormal = numbers(expectedInterface, "normal");
          if (expectedNormal == null) throw "Reference interface missing normal: " + row.id + "/" + iface.id;
          vector(normal, expectedNormal, row.id + "/" + iface.id + " normal");
          final expectedOrigin = numbers(expectedInterface, "origin");
          final expectedTangent = numbers(expectedInterface, "tangent");
          if (expectedOrigin == null || expectedTangent == null)
            throw "Reference interface missing origin or tangent: " + row.id + "/" + iface.id;
          vector(F.transformPoint(world, 0, 0, 0), expectedOrigin, row.id + "/" + iface.id + " datum origin");
          vector(F.transformVector(world, 1, 0, 0), expectedTangent, row.id + "/" + iface.id + " datum tangent");
          near(normal.x * world.x + normal.y * world.y + normal.z * world.z,
            C.number(expectedInterface, "planeOffsetMm"),
            row.id + "/" + iface.id + " plane");
          near(iface.allowanceMm, C.number(expectedInterface, "allowanceMm"),
            row.id + "/" + iface.id + " finishing stock");
          near(iface.positionToleranceMm,
            C.number(expectedInterface, "positionToleranceMm"), row.id + "/" + iface.id + " tolerance");
          check(iface.route == C.string(expectedInterface, "route"), row.id + "/" + iface.id + " finishing route");
        }
      }
    }
    println("Aggregate service interfaces: " + assertions + " assertions passed");
    if (std.process.Environment.arguments().contains("--interfaces-only")) return;
    for (kind in [MillMoldSetup.MillMoldCasting.Base, MillMoldSetup.MillMoldCasting.Column]) {
      final document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, kind);
      final plan = CastingMoldCad.plan(document, MillMoldSetup.options(frame, kind));
      final limits = CastingShopRecipe.process(document.recipe, "source-aggregate-check").castability;
      final report = CastingWallReview.fromPlan(plan, limits);
      final dir = RepositoryRoot.path("manufacturing/machine/tests/tooling/build/aggregate-source-checks/"
        + document.input.id);
      materia.machine.tooling.ToolingFiles.directory(dir);
      materia.machine.tooling.ToolingProcessExport.writeAggregate(plan, report, dir);
      for (group in report.groups) {
        if (group.status
          == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) {
          println("AGGREGATE FAIL "
            + group.kind + " " + group.featurePair.join(" / ") + ": " + group.minimumMeasuredMm + " < "
            + group.requiredMm);
        }
      }
      check(report.failures.length == 0, "Aggregate source gate: " + document.input.id + "; see " + dir);
    }
    println("AggregateSourceChecks: " + assertions + " assertions passed");
  }
}
