import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.PartRecordings;
import materia.machine.tooling.ReplicationContactCad;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;

/** Exact boundary contacts: coincident bounding boxes and sampled corners are insufficient. */
class ReplicationContactTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-5,
    message + ": " + actual + " vs " + expected);
  static function areas(report:materia.machine.structural.PlanarContactCad.PlanarCoverage):{
    target:Float,
    uncovered:Float
  } return switch report.areas {
    case Evaluated(target, uncovered):
      {target: target, uncovered: uncovered};
    case NotEvaluated:
      throw "Expected evaluated contact areas";
  };
  static function source(insert:materia.machine.structural.CastInsert):materia.tooling.casting.CastingToolingInput {
    final foundation = materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues()
      .setNumber("width", 100).setNumber("depth", 80).setNumber("height", 40),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.GuideSeat,
        part: insert,
        pose: F.translation(0, 0, 20),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]);
    final assembly = materia.machine.assembly.MachineAssembly();
    assembly.include("base", foundation, F.identity());
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(assembly,
      "base/casting",
      [{id: "seat", member: "base/seat"}]);
    return materia.machine.tooling.FoundationToolingAdapter.snapshot(foundation, "replication-contact", 1, context);
  }
  static function replicatedLayer():Void {
    final requirement:materia.casting.InterfaceRequirement = {
      id: "finished-plane",
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 21)),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.Replicated,
      allowanceMm: 1,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.JigMaster],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: []
    };
    final values = materia.machine.structural.CastInsert.boxValues(40, 30, 20).setToken("role",
      materia.casting.InsertSpec.InsertRole.GuideSeat).setToken("finish",
      materia.casting.InsertSpec.InsertFinish.ReplicatedAfterCasting).setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([requirement])));
    final insert = materia.machine.structural.CastInsert(values);
    var input = source(insert);
    var jigs:Array<materia.tooling.casting.ReplicationJig> = [{
      id: "layer-jig",
      datumSchemeId: "pending-datums",
      frameReference: "synthetic-frame",
      pose: F.identity(),
      masters: [{
        id: "master",
        kind: materia.tooling.casting.ReplicationJig.ReplicationMasterKind.GroundPlate,
        body: materia.casting.CastingSolid.Box(50, 40, 2),
        pose: F.translation(0, 0, 41),
        reference: F.identity(),
        members: [materia.casting.InterfaceRelationship.InterfaceMember.ComponentInterface("base/seat",
          "finished-plane")],
        finish: materia.casting.InterfaceRequirement.InterfaceFinish.JigMaster,
        jacks: [],
        releaseSpec: null,
        flatnessMm: null,
        inspectionReference: null
      }]
    }];
    final checks = ReplicationContactCad.review(input, jigs);
    check(checks.length == 1 && checks[0].status == ToolingCheckStatus.Pass,
      "source-derived replication layer has exact finite CAD contact coverage");
    final steel = insert.geometry();
    {
      defer steel.close();
      near(steel.volume(),
        40 * 30 * 20, "replication layer is not silently added to the steel");
    }
    function withMasterBody(body:materia.casting.CastingSolid):Array<materia.tooling.casting.ReplicationJig> {
      final j0 = jigs[0];
      final m0 = j0.masters[0];
      return [{
        id: j0.id,
        datumSchemeId: j0.datumSchemeId,
        frameReference: j0.frameReference,
        pose: j0.pose,
        masters: [{
          id: m0.id,
          kind: m0.kind,
          body: body,
          pose: m0.pose,
          reference: m0.reference,
          members: m0.members,
          finish: m0.finish,
          jacks: m0.jacks,
          releaseSpec: m0.releaseSpec,
          flatnessMm: m0.flatnessMm,
          inspectionReference: m0.inspectionReference
        }].concat(j0.masters.slice(1))
      }].concat(jigs.slice(1));
    }
    function withInsert0(holes:Array<materia.casting.InsertHole>,
        origin:materia.casting.InsertOrigin):materia.tooling.casting.CastingToolingInput {
      final i0 = input.inserts[0];
      return {
        id: input.id,
        revision: input.revision,
        lengthUnit: input.lengthUnit,
        datumScheme: input.datumScheme,
        interfaceContext: input.interfaceContext,
        interfaces: input.interfaces,
        envelope: input.envelope,
        features: input.features,
        postCureInserts: input.postCureInserts,
        inserts: [{
          id: i0.id,
          body: i0.body,
          holes: holes,
          origin: origin,
          anchorage: i0.anchorage,
          interfaces: i0.interfaces,
          material: i0.material,
          pose: i0.pose,
          role: i0.role,
          label: i0.label,
          positionTolerance: i0.positionTolerance,
          finish: i0.finish
        }].concat(input.inserts.slice(1)),
        liftingPoints: input.liftingPoints
      };
    }
    jigs = withMasterBody(materia.casting.CastingSolid.Box(25, 40, 2));
    check(ReplicationContactCad.review(input, jigs)[0].status == ToolingCheckStatus.Fail,
      "undersized master fails coverage of the actual layer region");
    input =
      withInsert0(materia.machine.structural.InsertHoles.records(materia.machine.structural.InsertHoles.through(6, 20)),
      input.inserts[0].origin);
    check(ReplicationContactCad.review(input, jigs)[0].status == ToolingCheckStatus.Unsupported,
      "an undecided hole route cannot become a qualified layer footprint");
    jigs = withMasterBody(materia.casting.CastingSolid.Box(50, 40, 2));
    final b0 =
      materia.machine.structural.InsertHoles
      .records(materia.machine.structural.InsertHoles.tappedBlind(materia.machine.structural.InsertHoles
      .metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating()),
      20))[0];
    final back:materia.casting.InsertHole = {
      id: b0.id,
      frame: F.identity(),
      diameter: b0.diameter,
      depth: b0.depth,
      extent: b0.extent,
      thread: b0.thread,
      tapDrill: b0.tapDrill,
      threadDepth: b0.threadDepth,
      clearanceDiameter: b0.clearanceDiameter,
      counterbore: b0.counterbore,
      relief: b0.relief,
      limits: b0.limits
    };
    final beforeOrigin = switch input.inserts[0].origin {
      case Fabricated(mfg):
        materia.casting.InsertOrigin.Fabricated({
          material: mfg.material,
          blank: mfg.blank,
          holeRoutes: [{
            holeId: back.id,
            route: materia.casting.InsertManufacturing.InsertHoleRoute.BeforeCasting
          }],
          mountingRequirements: mfg.mountingRequirements,
          inspections: mfg.inspections,
          processReference: mfg.processReference
        });
      case Catalogue(_):
        throw "Expected manufactured source";
    };
    input = withInsert0([back], beforeOrigin);
    check(ReplicationContactCad.review(input, jigs)[0].status == ToolingCheckStatus.Pass,
      "blind back-face anchorage does not need front-layer bore protection");
    final frontBack:materia.casting.InsertHole = {
      id: back.id,
      frame: F.fromRotationMatrix(0, 0, 20, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
      diameter: back.diameter,
      depth: back.depth,
      extent: back.extent,
      thread: back.thread,
      tapDrill: back.tapDrill,
      threadDepth: back.threadDepth,
      clearanceDiameter: back.clearanceDiameter,
      counterbore: back.counterbore,
      relief: back.relief,
      limits: back.limits
    };
    input = withInsert0([frontBack], beforeOrigin);
    check(ReplicationContactCad.review(input, jigs)[0].status == ToolingCheckStatus.Unsupported,
      "a pre-cast front hole requires its actual layer-protection geometry");
    final afterOrigin = switch input.inserts[0].origin {
      case Fabricated(mfg):
        materia.casting.InsertOrigin.Fabricated({
          material: mfg.material,
          blank: mfg.blank,
          holeRoutes: [{
            holeId: mfg.holeRoutes[0].holeId,
            route: materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting
          }],
          mountingRequirements: mfg.mountingRequirements,
          inspections: mfg.inspections,
          processReference: mfg.processReference
        });
      case Catalogue(_):
        throw "Expected manufactured source";
    };
    input = withInsert0([frontBack], afterOrigin);
    check(ReplicationContactCad.review(input, jigs)[0].status == ToolingCheckStatus.Pass,
      "a hole drilled after replication does not remove the as-replicated contact footprint");
    final g0 = materia.casting.InterfaceRequirement.InterfaceRequirements.copy([requirement])[0];
    final ground:materia.casting.InterfaceRequirement = {
      id: g0.id,
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, 19)),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
      allowanceMm: g0.allowanceMm,
      finishingProcessErrorMm: g0.finishingProcessErrorMm,
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
      positionToleranceMm: g0.positionToleranceMm,
      datumReference: g0.datumReference,
      relationshipIds: g0.relationshipIds
    };
    final roundValues = values.copy().setToken("body",
      materia.casting.InsertSpec.InsertBodyCodec
      .encode(materia.casting.InsertSpec.InsertBody.Primitive(materia.casting.CastingSolid.Cylinder(40,
      20)))).setToken("interfaces",
      materia.project.CanonicalJson.write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([ground])))
      .setToken("finish",
      materia.casting.InsertSpec.InsertFinish.GroundAfterCasting);
    check(ReplicationContactCad.review(source(materia.machine.structural.CastInsert(roundValues)),
      jigs)[0].status == ToolingCheckStatus.Unsupported,
      "unsupported source finishing does not become a failed contact against an unfinished preview");
  }

  public static function main():Void run();

  public static function run():Void {
    final parts:Array<Part> = [];
    function own(part:Part):Part {
      parts.push(part);
      return part;
    }
    {
      defer {
        for (part in parts) part.close();
      }
      final master = own(PartRecordings.evaluate(b -> b.block(10, 10, 2)));
      final target = own(PartRecordings.evaluate(b -> b.translate(b.block(8, 8, 2), 0, 0, -2)));
      var report = materia.machine.structural.PlanarContactCad.coverage(master, F.identity(), target, F.identity());
      check(report.status == ToolingCheckStatus.Pass, "larger master covers the actual target boundary");
      near(areas(report).target, 64, "exact rectangular contact area");
      near(areas(report).uncovered, 0, "no missing contact area");
      final narrow = own(PartRecordings.evaluate(b -> b.block(7, 12, 2)));
      report = materia.machine.structural.PlanarContactCad.coverage(narrow, F.identity(), target, F.identity());
      check(report.status == ToolingCheckStatus.Fail, "narrow master fails finite face coverage");
      near(areas(report).uncovered, 8, "missing edge strips have exact area");
      final disk = own(PartRecordings.evaluate(b -> b.cylinder(5, 2)));
      final square = own(master.translated(Vector(0, 0, -2)));
      report = materia.machine.structural.PlanarContactCad.coverage(disk, F.identity(), square, F.identity());
      check(report.status == ToolingCheckStatus.Fail,
        "identical bounding boxes do not make a circular master cover square corners");
      near(areas(report).uncovered, 100 - 25 * Math.PI, "circular boundary subtraction retains exact arcs");
      final roundTarget = own(disk.translated(Vector(0, 0, -2)));
      report = materia.machine.structural.PlanarContactCad.coverage(master, F.identity(), roundTarget, F.identity());
      check(report.status == ToolingCheckStatus.Pass, "square master covers an exact circular target");
      near(areas(report).target, 25 * Math.PI, "circular target area");
      final ring = own(PartRecordings.evaluate(b -> b.subtract(b.cylinder(5, 2), b.cylinder(2, 2))));
      final solidTarget = own(PartRecordings.evaluate(b -> b.cylinderZ(4, -2, 0)));
      report = materia.machine.structural.PlanarContactCad.coverage(ring, F.identity(), solidTarget, F.identity());
      check(report.status == ToolingCheckStatus.Fail,
        "a master hole leaves uncovered target despite enclosing its perimeter");
      near(areas(report).uncovered, 4 * Math.PI, "missing central region is the exact bore area");
      final ringTarget = own(PartRecordings.evaluate(b -> b.subtract(b.cylinderZ(4, -2, 0), b.cylinderZ(2, -2, 0))));
      report = materia.machine.structural.PlanarContactCad.coverage(ring, F.identity(), ringTarget, F.identity());
      check(report.status == ToolingCheckStatus.Pass,
        "actual target holes are retained rather than filled by a bounding outline");
      near(areas(report).target, 12 * Math.PI, "annular contact area excludes its hole");
      final common = F.compose(F.translation(30, 20, -10), F.turnY(0.45));
      final rotatedMaster = own(PartRecordings.evaluate(b -> b.placeFrame(b.block(10, 10, 2), common)));
      final rotatedTarget = own(PartRecordings.evaluate(b -> b.placeFrame(b.translate(b.block(8, 8, 2), 0, 0, -2),
        common)));
      report = materia.machine.structural.PlanarContactCad.coverage(rotatedMaster, common, rotatedTarget, common);
      check(report.status == ToolingCheckStatus.Pass,
        "exact contact coverage is invariant under a common oblique rigid transform");
      near(areas(report).target, 64, "oblique planar boolean area");
      report = materia.machine.structural.PlanarContactCad.coverage(master, F.translation(0, 0, 1), target,
        F.identity());
      check(report.status == ToolingCheckStatus.Fail && report.message.contains("actual planar stock boundary"),
        "interior volume section is rejected as a master boundary");
      check(switch report.areas {
        case NotEvaluated:
          true;
        default:
          false;
      }, "unevaluated coverage areas are not reported as zero");
      final penetrating = own(master.translated(Vector(0, 0, -2)));
      report = materia.machine.structural.PlanarContactCad.coverage(penetrating, F.identity(), target, F.identity());
      check(report.status == ToolingCheckStatus.Fail && report.message.contains("overlaps"),
        "coplanar faces with solid interpenetration are rejected");
      final separated = own(target.translated(Vector(0, 0, -0.005)));
      report = materia.machine.structural.PlanarContactCad.coverage(master,
        F.identity(),
        separated,
        F.translation(0, 0, -0.005));
      check(report.status == ToolingCheckStatus.Unsupported,
        "noncoincident planes do not become an invented tolerance-aware layer projection");
      final bi = F.identity();
      var error = "";
      final invalid:AssemblyFrame = AssemblyFrame(bi.x, bi.y, bi.z, bi.qx, bi.qy,
        bi.qz, 0);
      try materia.machine.structural.PlanarContactCad.coverage(master,
        F.identity(), target, invalid) catch (failure:Exception) error = '$failure';
      check(error.contains("finite position and unit rotation"),
        "invalid reference frames are rejected before native contact operations");
      check(master.valid() && target.valid(), "coverage borrows and preserves its source solids");
      near(master.volume(), 200, "borrowed master remains usable after repeated checks");
    }
    replicatedLayer();
    println('ReplicationContactTests: $assertions assertions passed');
  }
}
