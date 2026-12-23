import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingInterfaceContext;
import materia.casting.CastingSolid;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRequirement;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.casting.CastingToolingInput;
import materia.tooling.casting.ReplicationJig;
import materia.tooling.casting.ReplicationJig.ReplicationJigCodec as Codec;
import materia.tooling.casting.ReplicationJigs;

class ReplicationJigTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var message = "";
    try fn() catch (e:Exception) message = '$e';
    check(message.indexOf(expected) >= 0, 'Expected "$expected", got "$message"');
  }
  static function requirement(id:String, x:Float):InterfaceRequirement return {
    id: id,
    geometry: Plane(F.translation(x, 0, 20)),
    route: InterfaceRoute.Replicated,
    allowanceMm: 1,
    finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
    permittedFinishes: [InterfaceFinish.JigMaster],
    positionToleranceMm: 0.01,
    datumReference: "primary",
    relationshipIds: ["rail-planes"]
  };
  static function input():CastingToolingInput {
    var a = requirement("a", -10), b = requirement("b", 10);
    var relationship:InterfaceRelationship = {
      id: "rail-planes",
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
      relationships: [{id: "rail-planes", relationship: relationship}],
      sources: [Precision("casting", a, F.identity()), Precision("casting", b, F.identity())]
    };
    return {
      id: "jig-fixture",
      revision: 1,
      lengthUnit: materia.tooling.ToolingEnums.ToolingLengthUnit.Millimetres,
      datumScheme: null,
      interfaceContext: CastingInterfaceContexts.copy(context),
      interfaces: [a, b],
      postCureInserts: [],
      liftingPoints: [],
      envelope: materia.casting.CastingEnvelope.build(100, 80, 40),
      features: [],
      inserts: []
    };
  }
  static function jig():ReplicationJig return {
    id: "common-frame",
    datumSchemeId: "foundation-datums",
    frameReference: "synthetic-frame",
    pose: F.identity(),
    masters: [{
      id: "ground-bar",
      kind: ReplicationMasterKind.GroundBar,
      body: Box(60, 20, 10),
      pose: F.translation(0, 0, 20),
      reference: F.identity(),
      members: [ComponentInterface("casting", "a"), ComponentInterface("casting", "b")],
      finish: InterfaceFinish.JigMaster,
      jacks: [
        {id: "jack-a", position: {x: -20, y: -5, z: 0}, lockReference: "lock-a"},
        {id: "jack-b", position: {x: 20, y: -5, z: 0}, lockReference: "lock-b"},
        {id: "jack-c", position: {x: 0, y: 5, z: 0}, lockReference: "lock-c"}
      ],
      releaseSpec: null,
      flatnessMm: null,
      inspectionReference: null
    }]
  };
  static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?y:Float,
      ?z:Float):materia.assembly.AssemblyRecord.AssemblyFrame return new AssemblyFrame(x != null ? x : f.x,
    y != null ? y : f.y, z != null ? z : f.z, f.qx, f.qy, f.qz, f.qw);
  static function withJig(j:ReplicationJig, ?id:String, ?pose:materia.assembly.AssemblyRecord.AssemblyFrame,
      ?masters:Array<ReplicationMaster>):ReplicationJig return {
        id: id != null ? id : j.id,
        datumSchemeId: j.datumSchemeId,
        frameReference: j.frameReference,
        pose: pose != null ? pose : j.pose,
        masters: masters != null ? masters : j.masters
      };
  static function withMaster(m:ReplicationMaster, ?id:String, ?kind:ReplicationMasterKind, ?body:CastingSolid,
      ?pose:materia.assembly.AssemblyRecord.AssemblyFrame, ?reference:materia.assembly.AssemblyRecord.AssemblyFrame,
      ?members:Array<InterfaceMember>, ?finish:InterfaceFinish,
      ?jacks:Array<ReplicationJack>):ReplicationMaster return {
        id: id != null ? id : m.id,
        kind: kind != null ? kind : m.kind,
        body: body != null ? body : m.body,
        pose: pose != null ? pose : m.pose,
        reference: reference != null ? reference : m.reference,
        members: members != null ? members : m.members,
        finish: finish != null ? finish : m.finish,
        jacks: jacks != null ? jacks : m.jacks,
        releaseSpec: m.releaseSpec,
        flatnessMm: m.flatnessMm,
        inspectionReference: m.inspectionReference
      };
  static function withJack(k:ReplicationJack, ?position:{x:Float, y:Float, z:Float},
      ?lockReference:Null<String>, ?setLock:Bool):ReplicationJack return {
        id: k.id,
        position: position != null ? position : k.position,
        lockReference: setLock == true ? lockReference : k.lockReference
      };
  static function withReq(r:InterfaceRequirement, ?geometry:PrecisionGeometry, ?route:InterfaceRoute,
      ?allowanceMm:Float, ?permittedFinishes:Array<InterfaceFinish>):InterfaceRequirement return {
        id: r.id,
        geometry: geometry != null ? geometry : r.geometry,
        route: route != null ? route : r.route,
        allowanceMm: allowanceMm != null ? allowanceMm : r.allowanceMm,
        finishingProcessErrorMm: r.finishingProcessErrorMm,
        permittedFinishes: permittedFinishes != null ? permittedFinishes : r.permittedFinishes,
        positionToleranceMm: r.positionToleranceMm,
        datumReference: r.datumReference,
        relationshipIds: r.relationshipIds
      };
  static function withRel(r:InterfaceRelationship, ?kind:InterfaceRelationshipKind,
      ?members:Array<InterfaceMember>, ?tolerance:RelationshipTolerance):InterfaceRelationship return {
        id: r.id,
        kind: kind != null ? kind : r.kind,
        members: members != null ? members : r.members,
        tolerance: tolerance != null ? tolerance : r.tolerance,
        metrology: r.metrology
      };
  static function withContext(c:CastingInterfaceContext,
      ?relationships:Array<{id:String, relationship:InterfaceRelationship}>,
      ?sources:Array<InterfaceContextSource>):CastingInterfaceContext return {
        bodyMember: c.bodyMember,
        inserts: c.inserts,
        relationships: relationships != null ? relationships : c.relationships,
        sources: sources != null ? sources : c.sources,
        foundationJoints: c.foundationJoints,
        jointSources: c.jointSources
      };
  static function withInput(i:CastingToolingInput,
      ?interfaceContext:Null<CastingInterfaceContext>, ?setContext:Bool,
      ?interfaces:Array<InterfaceRequirement>,
      ?inserts:Array<materia.tooling.casting.CastingToolingInput.CastingToolingInsert>):CastingToolingInput return {
        id: i.id,
        revision: i.revision,
        lengthUnit: i.lengthUnit,
        datumScheme: i.datumScheme,
        interfaceContext: setContext == true ? interfaceContext : i.interfaceContext,
        interfaces: interfaces != null ? interfaces : i.interfaces,
        envelope: i.envelope,
        features: i.features,
        postCureInserts: i.postCureInserts,
        inserts: inserts != null ? inserts : i.inserts,
        liftingPoints: i.liftingPoints
      };
  static function withPrecision(p:materia.tooling.casting.CastingMoldPlan.PrecisionInterface,
      jigReference:Null<String>):materia.tooling.casting.CastingMoldPlan.PrecisionInterface return {
        insertId: p.insertId,
        jigReference: jigReference,
        masterReference: p.masterReference,
        masterFlatnessMm: p.masterFlatnessMm,
        releaseSpec: p.releaseSpec,
        holeProtectionReference: p.holeProtectionReference,
        evidence: p.evidence
      };
  static function status(checks:Array<materia.tooling.ToolingValidation>,
      suffix:String, value:ToolingCheckStatus):Bool return checks.filter(check -> check.rule.endsWith(suffix)
    && check.status == value).length == 1;
  static function placement():Void {
    var source = input(), j = jig(), rawContext = source.interfaceContext;
    if (rawContext == null) throw "Expected source context";
    var context = rawContext;
    var target = context.sources[0];
    function measure():materia.tooling.ToolingValidation return materia.tooling.casting.ReplicationPlacement.check(j,
      j.masters[0],
      target,
      context);
    check(measure().status == ToolingCheckStatus.Pass, "nominal master plane matches the source plane");
    j = withJig(j, null, withFrame(j.pose, null, null, 0.02));
    check(measure().status == ToolingCheckStatus.Fail, "normal translation exceeds the source position tolerance");
    j = withJig(j, null, withFrame(j.pose, 100, null, 0));
    check(measure().status == ToolingCheckStatus.Pass,
      "tangential plane placement is separate from finite contact coverage");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.compose(F.translation(0, 0, 20), F.turnY(0.001)));
    check(measure().status == ToolingCheckStatus.Fail, "angular error is bounded over the finite master stock");
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.compose(F.translation(0, 0, 20), F.turnY(0.00001)));
    check(measure().status == ToolingCheckStatus.Pass, "source tolerance accepts a smaller nominal angular bound");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.translation(0, 0, 10), F.translation(0, 0, 10));
    check(measure().status == ToolingCheckStatus.Pass,
      "contact-reference placement is composed with the blank placement");
    j = jig();
    var common = F.compose(F.translation(100, -200, 300), F.turnY(0.4));
    j = withJig(j, null, common);
    target = Precision("external", requirement("a", -10), common);
    check(measure().status == ToolingCheckStatus.Pass,
      "nominal plane checks are invariant under a common rigid transform");
    j = jig();
    var edge = withReq(requirement("edge", 0),
      Line(F.translation(0, 0, 20)),
      InterfaceRoute.AdjustedAtAssembly,
      0,
      [InterfaceFinish.PushScrews]);
    target = Precision("external", edge, F.identity());
    check(measure().status == ToolingCheckStatus.Pass, "line references use their declared positive-X direction");
    j = withJig(j, null, withFrame(j.pose, 100));
    check(measure().status == ToolingCheckStatus.Pass,
      "nominal line placement permits translation along the reference edge");
    j = withJig(j, null, withFrame(j.pose, 0, 0.02));
    check(measure().status == ToolingCheckStatus.Fail,
      "line lateral placement is checked against its source tolerance");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.fromRotationMatrix(0,
      0,
      20,
      [Math.cos(0.001), -Math.sin(0.001), 0, Math.sin(0.001), Math.cos(0.001), 0, 0, 0, 1]));
    check(measure().status == ToolingCheckStatus.Fail,
      "reference-edge angular error is not mistaken for its plane normal");
    var r = materia.tooling.casting.ReplicationPlacement.stockRadius(Cylinder(10, 80), F.translation(3, 4, 0));
    check(Math.abs(r - Math.sqrt(6500)) < 1e-10, "cylinder stock radius uses exact radial support and cap height");
    context.relationships[0] = {
      id: context.relationships[0].id,
      relationship: withRel(context.relationships[0].relationship,
        Parallel,
        [ComponentInterface("casting", "a"), MachineAxis("Z")],
        PerLength(0.01, 100))
    };
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, ReplicationMasterKind.AxisMaster, Cylinder(10, 80),
      F.translation(0, 0, 50));
    target = Axis("Z", F.identity(), new AssemblyVector(0, 0, 1));
    check(measure().status == ToolingCheckStatus.Pass, "axis placement permits translation along the same line");
    j.masters[0] = withMaster(j.masters[0], null, null, null, withFrame(j.masters[0].pose, 0.02));
    check(measure().status == ToolingCheckStatus.Fail, "axis lateral displacement violates nominal coaxiality");
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.turnY(0.001));
    check(measure().status == ToolingCheckStatus.Fail, "axis angular error uses the declared relationship span");
    context.relationships[0] = {
      id: context.relationships[0].id,
      relationship: withRel(context.relationships[0].relationship, null, null, PerLength(1, 100))
    };
    check(measure().status == ToolingCheckStatus.Pass, "axis acceptance changes with the declared source tolerance");
    j.masters[0] = withMaster(j.masters[0], null, null, Cylinder(10, 1000),
      F.compose(F.translation(0, 0, 50), F.turnY(0.00005)));
    context.relationships[0] = {
      id: context.relationships[0].id,
      relationship: withRel(context.relationships[0].relationship, null, null, PerLength(0.01, 100))
    };
    check(measure().status == ToolingCheckStatus.Pass,
      "axis angular budget retains its declared span for longer stock");
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.turnY(Math.PI / 4));
    context.relationships[0] = {
      id: context.relationships[0].id,
      relationship: withRel(context.relationships[0].relationship, null, null, PerLength(80, 100))
    };
    check(measure().status == ToolingCheckStatus.Fail,
      "axis angular rise uses the source reference span rather than the tilted length");
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.identity());
    context.relationships[0] = {
      id: context.relationships[0].id,
      relationship: withRel(context.relationships[0].relationship, Distance(0), null, Linear(0.01))
    };
    check(measure().status == ToolingCheckStatus.Unsupported,
      "a linear distance tolerance supplies no angular manufacturing budget");
    context = withContext(context, []);
    check(measure().status == ToolingCheckStatus.Unsupported, "axis placement invents no missing design limit");
  }

  static function contactBoundary():Void {
    var source = input(), j = jig();
    function contact(value:ToolingCheckStatus):Bool return status(ReplicationJigs.analyze(source, [j], []),
      ".support-contact",
      value);
    check(contact(ToolingCheckStatus.Pass), "box underside contacts lie on the actual master boundary");
    var p0 = j.masters[0].jacks[0].position;
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: 31, y: p0.y, z: p0.z});
    check(contact(ToolingCheckStatus.Fail), "a coplanar point outside box stock is not a support contact");
    j = jig();
    p0 = j.masters[0].jacks[0].position;
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: p0.x, y: p0.y, z: 1});
    check(contact(ToolingCheckStatus.Fail), "a jack point buried in solid stock fails");
    j = jig();
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: 30, y: 0, z: 5});
    check(contact(ToolingCheckStatus.Pass),
      "a declared side contact may locate the master without claiming a support force direction");
    j = withJig(j, null, F.compose(F.translation(120, -40, 200), F.turnY(0.7)));
    j.masters[0] = withMaster(j.masters[0], null, null, null, F.turnY(-0.2));
    check(contact(ToolingCheckStatus.Pass), "contact membership is unchanged by arbitrary jig and master placement");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, Cylinder(10, 20));
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: 3, y: 4, z: 10});
    j.masters[0].jacks[1] = withJack(j.masters[0].jacks[1], {x: 0, y: 0, z: 0});
    j.masters[0].jacks[2] = withJack(j.masters[0].jacks[2], {x: 0, y: 0, z: 20});
    check(contact(ToolingCheckStatus.Pass), "round master caps and curved boundary are exact contact candidates");
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: 4, y: 4, z: 0});
    check(contact(ToolingCheckStatus.Fail), "a point inside the cylinder bounding box but outside the circle fails");
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], {x: 0, y: 0, z: 10});
    check(contact(ToolingCheckStatus.Fail), "an internal cylinder point is not a boundary contact");
    j.masters[0] = withMaster(j.masters[0], null, null, null, null, null, null, null, []);
    check(contact(ToolingCheckStatus.Pending), "no contacts cannot vacuously pass stock contact qualification");
  }

  static function selectedFrame():Void {
    var source = input(),
      material = materia.casting.InsertMaterial.InsertMaterials.specification(materia.casting.InsertMaterial.C45Bright);
    var a = source.interfaces[0], b = source.interfaces[1];
    var relation:InterfaceRelationship = {
      id: "rail-planes",
      kind: Coplanar,
      members: [ComponentInterface("left", "a"), ComponentInterface("right", "b")],
      tolerance: Linear(0.01),
      metrology: {
        method: MetrologyMethod.IndicatorReversal,
        instrumentReference: materia.casting.CastingInput.CastingTextInput.Unresolved("Metrology instrument"),
        uncertaintyMm: materia.casting.CastingInput.Unresolved("Measurement uncertainty")
      }
    };
    source = withInput(source,
      CastingInterfaceContexts.copy({
        foundationJoints: new Array<materia.casting.FoundationJointSources.FoundationJointOccurrence>(),
        jointSources: materia.casting.FoundationJointSources.FoundationJointSourceCodec.empty(),
        bodyMember: "casting",
        inserts: [{id: "a", member: "left"}, {id: "b", member: "right"}],
        relationships: [{id: "rail-planes", relationship: relation}],
        sources: [Precision("left", a, F.identity()), Precision("right", b, F.identity())]
      }), true, [], [for (r in [
        a,
        b
      ]) {
        id: r.id, body: materia.casting.InsertSpec.InsertBody.Primitive(Box(40,
          30, 20)), holes: new Array<materia.casting.InsertHole>(),
        interfaces: [r], anchorage: materia.casting.InsertAnchorage.Undeclared, origin: materia.casting.InsertOrigin
          .Fabricated(materia.casting.InsertManufacturing.InsertManufacturingCodec.draft(material)), material: material,
        pose: F.identity(), role: materia.casting.InsertSpec.InsertRole.GuideSeat, label: "synthetic jig selection",
        positionTolerance: 0.01, finish: materia.casting.InsertSpec.InsertFinish.ReplicatedAfterCasting
      }]);
    var common = jig();
    common.masters[0] = withMaster(common.masters[0], null, null, null, null, null, relation.members.copy());
    var independent = withJig(Codec.copy([common])[0], "other-frame");
    var process:Array<materia.tooling.casting.CastingMoldPlan.PrecisionInterface> = [for (r in [a, b]) {
      insertId: r.id, masterReference: null,
      jigReference: "common-frame", masterFlatnessMm: null, releaseSpec: null, holeProtectionReference: null,
      evidence: []
    }];
    check(ReplicationJigs.analyze(source, [common, independent], process).filter(c -> c.rule
      .startsWith("tooling.replication.relationship-frame.") && c.status == ToolingCheckStatus.Pass).length == 1,
      "both inserts select their common jig frame");
    process[1] = withPrecision(process[1], "other-frame");
    check(ReplicationJigs.analyze(source, [common, independent], process).filter(c -> c.rule
      .startsWith("tooling.replication.relationship-frame.") && c.status == ToolingCheckStatus.Pending).length == 1,
      "unused complete inventory cannot hide inserts selecting different frames");
    process[1] = withPrecision(process[1], null);
    check(ReplicationJigs.analyze(source, [common, independent], process).filter(c -> c.rule
      .startsWith("tooling.replication.relationship-frame.") && c.status == ToolingCheckStatus.Pending).length == 1,
      "unselected jig does not establish the relationship frame");
  }

  public static function run():Void {
    var source = input(), j = jig(), encoded = ToolingCodec.canonical(Codec.records([j]));
    check(ToolingCodec.canonical(Codec.records(Codec.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(encoded))))
      == encoded,
      "strict jig records round trip");
    j.masters[0].members.reverse();
    j.masters[0].jacks.reverse();
    check(ToolingCodec.canonical(Codec.records([j])) == encoded, "member and jack order does not change jig encoding");
    var copy = Codec.copy([j]);
    copy[0].masters[0] = withMaster(copy[0].masters[0], null, null, null,
      withFrame(copy[0].masters[0].pose, null, null, 999));
    check(j.masters[0].pose.z == 20, "jig poses are defensive copies");
    rejects(() -> Codec.copy([j, j]), "Duplicate replication jig");
    var rawList = materia.casting.CastingRecordCodec.asList(materia.casting.CastingRecordCodec.parseJsonValue(encoded));
    if (rawList == null) throw "Expected jig list";
    var masters = materia.casting.CastingRecordCodec.array(rawList[0], "masters");
    var updatedMasters:Array<Dynamic> = [
      for (i in 0...masters.length) i == 0 ? materia.casting.CastingRecordCodec.withField(masters[i], "kind",
        "invented-master") : masters[i]
    ];
    var badJig = materia.casting.CastingRecordCodec.withField(rawList[0], "masters", updatedMasters);
    rejects(() -> Codec.snapshot(std.json.JsonValue.List([badJig])), "Unknown replication master kind");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, null, null, null, InterfaceFinish.SelfLevelled);
    rejects(() -> Codec.copy([j]), "physical master finish");
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, ReplicationMasterKind.Rail);
    rejects(() -> Codec.copy([j]), "kind conflicts with its finish");
    j = jig();
    var checks = ReplicationJigs.analyze(source, [j], []);
    check(status(checks, ".supports", ToolingCheckStatus.Pass),
      "three non-collinear jack contacts and lock references satisfy only layout prerequisites");
    check(status(checks, ".datum", ToolingCheckStatus.Pending), "missing source datum scheme stays pending");
    check(status(checks, ".contact-geometry", ToolingCheckStatus.Unsupported),
      "stock records cannot claim native contact geometry qualification");
    check(status(checks, ".rigidity", ToolingCheckStatus.Pending) && status(checks,
      ".inspection",
      ToolingCheckStatus.Pending),
      "master geometry never proves rigidity or inspection evidence");
    check(checks.filter(c -> c.rule.startsWith("tooling.replication.relationship-frame.")
      && c.status == ToolingCheckStatus.Pass).length == 1,
      "both source faces are assigned to one declared frame");
    check(!materia.tooling.ToolingValidation.ToolingReadiness.evaluate(checks).ready,
      "jig prerequisite checks have valid severity/status pairs and cannot fabricate readiness");
    ReplicationJigs.validate(source, [j], [], checks);
    checks = checks.filter(c -> !c.rule.endsWith(".contact-geometry"));
    rejects(() -> ReplicationJigs.validate(source, [j], [], checks), "Replication jig validation differs");
    j.masters[0].jacks[2] = withJack(j.masters[0].jacks[2], {x: 0, y: -5, z: 0});
    check(status(ReplicationJigs.analyze(source, [j], []), ".supports", ToolingCheckStatus.Fail),
      "collinear jack contacts fail");
    j = jig();
    j.masters[0].jacks[0] = withJack(j.masters[0].jacks[0], null, null, true);
    check(status(ReplicationJigs.analyze(source, [j], []), ".supports", ToolingCheckStatus.Pending),
      "missing lock identification stays pending");
    j = jig();
    j.masters[0].jacks.pop();
    check(status(ReplicationJigs.analyze(source, [j], []), ".supports", ToolingCheckStatus.Fail),
      "two contacts fail the three-point support contract");
    j = jig();
    source.interfaces[0] = withReq(source.interfaces[0], null, null, null, [InterfaceFinish.RailMaster]);
    var permittedContext = source.interfaceContext;
    if (permittedContext == null) throw "Expected fixture context";
    permittedContext.sources[0] = Precision("casting", source.interfaces[0], F.identity());
    check(status(ReplicationJigs.analyze(source, [j], []), ".source-members", ToolingCheckStatus.Fail),
      "master finishing method must be permitted by the source interface");
    source = input();
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, null, null, [ComponentInterface("casting", "a")]);
    var other = withJig(jig(), "independent-frame");
    other.masters[0] = withMaster(other.masters[0], null, null, null, null, null, [ComponentInterface("casting", "b")]);
    check(ReplicationJigs.analyze(source, [j, other], []).filter(c -> c.rule
      .startsWith("tooling.replication.relationship-frame.") && c.status == ToolingCheckStatus.Pending).length == 1,
      "two unrelated frames do not establish a shared relationship");
    j = jig();
    j.masters[0].members.push(ComponentInterface("casting", "unknown"));
    check(status(ReplicationJigs.analyze(source, [j], []), ".source-members", ToolingCheckStatus.Fail),
      "unknown source interfaces fail explicitly");
    j = jig();
    source = withInput(source, null, true);
    check(status(ReplicationJigs.analyze(source, [j], []), ".source-members", ToolingCheckStatus.Pending),
      "missing assembly context never infers master source members");
    source = input();
    var context = source.interfaceContext;
    if (context == null) throw "Expected fixture context";
    context = withContext(context,
      [{
        id: context.relationships[0].id,
        relationship: withRel(context.relationships[0].relationship,
          Parallel,
          [ComponentInterface("casting", "a"), MachineAxis("Z")],
          PerLength(0.01, 100))
      }],
      [
        Precision("casting", source.interfaces[0], F.identity()),
        Axis("Z", F.identity(), new AssemblyVector(0, 0, 1))
      ]);
    source = withInput(source, CastingInterfaceContexts.copy(context), true, [source.interfaces[0]]);
    j = jig();
    j.masters[0] = withMaster(j.masters[0], null, null, null, null, null, [ComponentInterface("casting", "a")]);
    var axis = withMaster(jig().masters[0], "axis-master", ReplicationMasterKind.AxisMaster, Cylinder(10, 80),
      null, null, [MachineAxis("Z")]);
    j.masters.push(axis);
    check(ReplicationJigs.analyze(source, [j], []).filter(c -> c.rule
      .startsWith("tooling.replication.relationship-frame.") && c.status == ToolingCheckStatus.Pass).length == 1,
      "axis master and replicated plane share the declared frame");
    j.masters[1] = withMaster(axis, null, ReplicationMasterKind.GroundBar);
    check(status(ReplicationJigs.analyze(source, [j], []), ".source-members", ToolingCheckStatus.Fail),
      "machine axis cannot silently use a plane master");
    placement();
    selectedFrame();
    contactBoundary();
    println('ReplicationJigTests: $assertions assertions passed');
  }
}
