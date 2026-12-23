import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingInterfaceContext;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRequirement;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.casting.ReplicationJig;
import materia.tooling.casting.ReplicationRelationships;

class ReplicationRelationshipTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function withFrameZ(frame:AssemblyFrame, z:Float):AssemblyFrame return new AssemblyFrame(frame.x, frame.y, z,
    frame.qx, frame.qy, frame.qz, frame.qw);
  static function withRequirement(r:InterfaceRequirement, ?geometry:PrecisionGeometry, ?route:InterfaceRoute,
      ?allowanceMm:Float, ?permittedFinishes:Array<InterfaceFinish>):InterfaceRequirement return {
        id: r.id,
        geometry: geometry == null ? r.geometry : geometry,
        route: route == null ? r.route : route,
        allowanceMm: allowanceMm == null ? r.allowanceMm : allowanceMm,
        finishingProcessErrorMm: r.finishingProcessErrorMm,
        permittedFinishes: permittedFinishes == null ? r.permittedFinishes : permittedFinishes,
        positionToleranceMm: r.positionToleranceMm,
        datumReference: r.datumReference,
        relationshipIds: r.relationshipIds
      };
  static function withRelationship(r:InterfaceRelationship, ?kind:InterfaceRelationshipKind,
      ?members:Array<InterfaceMember>, ?tolerance:RelationshipTolerance):InterfaceRelationship return {
        id: r.id,
        kind: kind == null ? r.kind : kind,
        members: members == null ? r.members : members,
        tolerance: tolerance == null ? r.tolerance : tolerance,
        metrology: r.metrology
      };
  static function withContext(c:CastingInterfaceContext,
      sources:Array<InterfaceContextSource>):CastingInterfaceContext return {
        foundationJoints: c.foundationJoints,
        jointSources: c.jointSources,
        bodyMember: c.bodyMember,
        inserts: c.inserts,
        relationships: c.relationships,
        sources: sources
      };
  static function withMaster(m:ReplicationMaster, ?kind:ReplicationMasterKind, ?pose:AssemblyFrame,
      ?members:Array<InterfaceMember>):ReplicationMaster return {
        id: m.id,
        kind: kind == null ? m.kind : kind,
        body: m.body,
        pose: pose == null ? m.pose : pose,
        reference: m.reference,
        members: members == null ? m.members : members,
        finish: m.finish,
        jacks: m.jacks,
        releaseSpec: m.releaseSpec,
        flatnessMm: m.flatnessMm,
        inspectionReference: m.inspectionReference
      };
  static function withJig(j:ReplicationJig, ?pose:AssemblyFrame,
      ?masters:Array<ReplicationMaster>):ReplicationJig return {
        id: j.id,
        datumSchemeId: j.datumSchemeId,
        frameReference: j.frameReference,
        pose: pose == null ? j.pose : pose,
        masters: masters == null ? j.masters : masters
      };
  static function requirement(id:String, x:Float):InterfaceRequirement return {
    id: id,
    geometry: Plane(F.translation(x, 0, 0)),
    route: InterfaceRoute.Replicated,
    allowanceMm: 1,
    finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
    permittedFinishes: [InterfaceFinish.JigMaster],
    positionToleranceMm: 0.01,
    datumReference: "primary",
    relationshipIds: ["pair"]
  };
  static function master(id:String, x:Float):ReplicationMaster return {
    id: id,
    kind: ReplicationMasterKind.GroundPlate,
    body: materia.casting.CastingSolid.Box(40, 20, 4),
    pose: F.translation(x, 0, 0),
    reference: F.identity(),
    members: [ComponentInterface("casting", id)],
    finish: InterfaceFinish.JigMaster,
    jacks: [],
    releaseSpec: null,
    flatnessMm: null,
    inspectionReference: null
  };
  public static function run():Void {
    var a = requirement("a", 0), b = requirement("b", 50);
    var r:InterfaceRelationship = {
      id: "pair",
      kind: Coplanar,
      members: [ComponentInterface("casting", "a"), ComponentInterface("casting", "b")],
      tolerance: Linear(0.01),
      metrology: {
        method: MetrologyMethod.IndicatorReversal,
        instrumentReference: materia.casting.CastingInput.CastingTextInput.Unresolved("Metrology instrument"),
        uncertaintyMm: materia.casting.CastingInput.Unresolved("Measurement uncertainty")
      }
    };
    var context:CastingInterfaceContext = {
      foundationJoints: new Array<materia.casting.FoundationJointSources.FoundationJointOccurrence>(),
      jointSources: materia.casting.FoundationJointSources.FoundationJointSourceCodec.empty(),
      bodyMember: "casting",
      inserts: [],
      relationships: [{id: "instance", relationship: r}],
      sources: [Precision("casting", a, F.identity()), Precision("casting", b, F.identity())]
    };
    var j:ReplicationJig = {
      id: "frame",
      datumSchemeId: "datums",
      frameReference: "synthetic-frame",
      pose: F.identity(),
      masters: [master("a", 0), master("b", 50)]
    };
    function evaluate():materia.tooling.ToolingValidation return ReplicationRelationships.check(j,
      "instance",
      r,
      context);
    check(evaluate().status == ToolingCheckStatus.Pass, "aligned nominal planes are coplanar");
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, withFrameZ(j.masters[1].pose, 0.02))]);
    check(evaluate().status == ToolingCheckStatus.Fail, "common frame cannot hide a plane-height error");
    r = withRelationship(r, Parallel, null, PerLength(0.01, 100));
    check(evaluate().status == ToolingCheckStatus.Pass, "direction-only parallelism does not constrain separation");
    j = withJig(j, null, [
      j.masters[0],
      withMaster(j.masters[1], null, F.compose(F.translation(50, 0, 0), F.turnY(0.001)))
    ]);
    check(evaluate().status == ToolingCheckStatus.Fail, "nominal masters must satisfy the source angular span budget");
    r = withRelationship(r, null, null, PerLength(1, 100));
    check(evaluate().status == ToolingCheckStatus.Pass, "a changed source budget changes angular acceptance");
    r = withRelationship(r, Perpendicular, null, PerLength(0.01, 100));
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, F.turnY(Math.PI / 2))]);
    check(evaluate().status == ToolingCheckStatus.Pass, "orthogonal master planes satisfy perpendicularity");
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, F.turnY(Math.PI / 2 - 0.001))]);
    check(evaluate().status == ToolingCheckStatus.Fail, "squareness error is a rise over the declared span");
    r = withRelationship(r, Distance(10), null, Linear(0.01));
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, F.translation(50, 0, 10))]);
    check(evaluate().status == ToolingCheckStatus.Pass, "separated parallel planes satisfy their nominal distance");
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, withFrameZ(j.masters[1].pose, 10.02))]);
    check(evaluate().status == ToolingCheckStatus.Fail, "wrong plane distance fails with its source relationship ID");
    j = withJig(j, null, [
      j.masters[0],
      withMaster(j.masters[1], null, F.fromRotationMatrix(50, 0, 10, [1, 0, 0, 0, -1, 0, 0, 0, -1]))
    ]);
    check(evaluate().status == ToolingCheckStatus.Pass, "unsigned plane separation permits reversed surface normals");
    var original = ToolingCodec.canonical(evaluate());
    r.members.reverse();
    j.masters.reverse();
    context.sources.reverse();
    check(ToolingCodec.canonical(evaluate()) == original,
      "relationship results and affected IDs are order independent");
    var common = F.compose(F.translation(100, -30, 70), F.turnY(0.4));
    j = withJig(j, common);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "pairwise nominal relation is invariant under a common rigid transform");
    a = withRequirement(a, Line(F.identity()), InterfaceRoute.AdjustedAtAssembly, 0, [InterfaceFinish.PushScrews]);
    b = withRequirement(b, Line(F.translation(0, 10, 0)), InterfaceRoute.AdjustedAtAssembly, 0,
      [InterfaceFinish.PushScrews]);
    context = withContext(context, [Precision("casting", a, F.identity()), Precision("casting", b, F.identity())]);
    j = withJig(j, F.identity(), [master("a", 0), withMaster(master("b", 0), null, F.translation(0, 10, 0))]);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "parallel reference edges have their exact nominal line distance");
    j = withJig(j, null, [
      j.masters[0],
      withMaster(j.masters[1], null, F.fromRotationMatrix(0, 10, 0, [-1, 0, 0, 0, -1, 0, 0, 0, 1]))
    ]);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "antiparallel line distance does not collapse through floating-point cross products");
    j = withJig(j, null, [
      j.masters[0],
      withMaster(j.masters[1], null, F.fromRotationMatrix(0, 10, 0,
        [Math.cos(0.001), -Math.sin(0.001), 0, Math.sin(0.001), Math.cos(0.001), 0, 0, 0, 1]))
    ]);
    check(evaluate().status == ToolingCheckStatus.Unsupported,
      "skew edge distance does not invent a gage plane or use a distant intersection");
    r = withRelationship(r, Coplanar);
    check(evaluate().status == ToolingCheckStatus.Unsupported,
      "reference edges are not substituted for plane interfaces");
    r = withRelationship(r, Straightness, [ComponentInterface("casting", "a")]);
    context = withContext(context, [Precision("casting", a, F.identity())]);
    check(evaluate().status == ToolingCheckStatus.Unsupported,
      "an ideal straight line cannot certify physical straightness");
    r = withRelationship(r, InPlaneParallelism,
      [ComponentInterface("casting", "a"), ComponentInterface("casting", "b")],
      PerLength(0.01, 100));
    context = withContext(context, [Precision("casting", a, F.identity()), Precision("casting", b, F.identity())]);
    check(evaluate().status == ToolingCheckStatus.Unsupported,
      "in-plane alignment does not silently infer a normal from a line frame");
    r = withRelationship(r, Parallel, [ComponentInterface("casting", "a"), MachineAxis("C")]);
    context = withContext(context, [
      Precision("casting", a, F.identity()),
      Axis("C", F.turnY(Math.PI / 2), new AssemblyVector(0, 0, 1))
    ]);
    j = withJig(j, null, [
      j.masters[0],
      withMaster(j.masters[1], ReplicationMasterKind.AxisMaster, F.turnY(Math.PI / 2), [MachineAxis("C")])
    ]);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "reference edge and machine-axis master use their distinct local directions");
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, F.identity())]);
    check(evaluate().status == ToolingCheckStatus.Fail,
      "wrong axis-master direction cannot pass a shared-frame relationship");
    a = withRequirement(a, Plane(F.identity()), InterfaceRoute.Replicated, 1, [InterfaceFinish.JigMaster]);
    context = withContext(context, [
      Precision("casting", a, F.identity()),
      Axis("C", F.identity(), new AssemblyVector(0, 0, 1))
    ]);
    r = withRelationship(r, Perpendicular);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "a table plane is perpendicular to an axis parallel to its normal");
    r = withRelationship(r, Parallel);
    check(evaluate().status == ToolingCheckStatus.Fail,
      "a plane normal parallel to an axis does not make the plane parallel to it");
    j = withJig(j, null, [j.masters[0], withMaster(j.masters[1], null, F.turnY(Math.PI / 2))]);
    check(evaluate().status == ToolingCheckStatus.Pass,
      "a vertical rail plane can be parallel to an axis lying along that plane");
    println('ReplicationRelationshipTests: $assertions assertions passed');
  }
}
