import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingInput;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRelationship.InterfaceMetrology;
import materia.casting.InterfaceRelationship.InterfaceRelationshipKind;
import materia.casting.InterfaceRelationship.InterfaceRelationships;
import materia.casting.InterfaceRelationship.RelationshipTolerance;
import materia.casting.InterfaceRelationship.ScopedInterfaceRequirement;
import materia.casting.InterfaceRequirement;
import materia.casting.InterfaceRequirement.InterfaceFinish;
import materia.casting.InterfaceRequirement.InterfaceRequirements;
import materia.casting.InterfaceRequirement.InterfaceRoute;
import materia.casting.InterfaceRequirement.PrecisionGeometry;

private typedef RequirementPatch = {
  var ?geometry:PrecisionGeometry;
  var ?route:InterfaceRoute;
  var ?allowanceMm:Float;
  var ?finishingProcessErrorMm:CastingInput;
  var ?permittedFinishes:Array<InterfaceFinish>;
  var ?positionToleranceMm:Float;
  var ?relationshipIds:Array<String>;
}

/** Synthetic dimensions exercise contracts; none chooses a production replication layer. */
class FoundationRequirementTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }
  static function withFrameZ(frame:AssemblyFrame, z:Float):AssemblyFrame return AssemblyFrame(frame.x, frame.y, z,
    frame.qx, frame.qy, frame.qz, frame.qw);
  static function withRequirement(r:InterfaceRequirement,
      patch:RequirementPatch):InterfaceRequirement return {
        id: r.id,
        geometry: patch.geometry ?? r.geometry,
        route: patch.route ?? r.route,
        allowanceMm: patch.allowanceMm ?? r.allowanceMm,
        finishingProcessErrorMm: patch.finishingProcessErrorMm ?? r.finishingProcessErrorMm,
        permittedFinishes: patch.permittedFinishes ?? r.permittedFinishes,
        positionToleranceMm: patch.positionToleranceMm ?? r.positionToleranceMm,
        datumReference: r.datumReference,
        relationshipIds: patch.relationshipIds ?? r.relationshipIds
      };
  static function withMetrology(m:InterfaceMetrology, uncertaintyMm:CastingInput):InterfaceMetrology return {
    method: m.method,
    instrumentReference: m.instrumentReference,
    uncertaintyMm: uncertaintyMm
  };
  static function withRelationship(rel:InterfaceRelationship,
      ?kind:InterfaceRelationshipKind,
      ?members:Array<InterfaceMember>,
      ?tolerance:RelationshipTolerance,
      ?uncertaintyMm:CastingInput):InterfaceRelationship return {
        id: rel.id,
        kind: kind ?? rel.kind,
        members: members ?? rel.members,
        tolerance: tolerance ?? rel.tolerance,
        metrology: uncertaintyMm == null ? rel.metrology : withMetrology(rel.metrology, uncertaintyMm)
      };
  static function requirement():InterfaceRequirement return {
    id: "rail-plane",
    geometry: Plane(F.translation(0, 0, 20)),
    route: Replicated,
    allowanceMm: 1,
    finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
    permittedFinishes: [JigMaster, SurfacePlateMaster],
    positionToleranceMm: 0.01,
    datumReference: "primary",
    relationshipIds: ["rail-coplanarity"]
  };
  static function relationship():InterfaceRelationship return {
    id: "rail-coplanarity",
    kind: Coplanar,
    members: [ComponentInterface("base/railLeft", "rail-plane"), ComponentInterface("base/railRight", "rail-plane")],
    tolerance: Linear(0.005),
    metrology: {
      method: IndicatorReversal,
      instrumentReference: materia.casting.CastingInput.CastingTextInput.Known("synthetic-instrument"),
      uncertaintyMm: materia.casting.CastingInput.Known(0.002)
    }
  };
  public static function main():Void {
    var r = requirement();
    check(InterfaceRequirements.fixtureBudgetMm(r) == null, "undeclared finishing allocation has no invented budget");
    r = withRequirement(r, {finishingProcessErrorMm: CastingInput.Known(0.003)});
    final firstBudget = InterfaceRequirements.fixtureBudgetMm(r);
    check(firstBudget != null && Math.abs(firstBudget - 0.007) < 1e-12, "error share subtracts from tolerance");
    final frameBefore = InterfaceRequirements.geometryFrame(r.geometry);
    r = withRequirement(r, {finishingProcessErrorMm: CastingInput.Known(0.004)});
    check(InterfaceRequirements.geometryFrame(r.geometry).z == frameBefore.z && r.allowanceMm == 1,
      "error share changes neither source geometry nor finishing stock");
    r = withRequirement(r, {allowanceMm: 2});
    final secondBudget = InterfaceRequirements.fixtureBudgetMm(r);
    check(secondBudget != null && Math.abs(secondBudget - 0.006) < 1e-12,
      "geometric layer never consumes error budget");
    r = withRequirement(r, {finishingProcessErrorMm: CastingInput.Known(0.01)});
    r = withRequirement(r, {finishingProcessErrorMm: CastingInput.Known(-1)});
    rejects(() -> InterfaceRequirements.copy([r]), "Invalid finishing process error allocation");
    r = requirement();
    final record = InterfaceRequirements.records([r]);
    final encoded = materia.project.CanonicalJson.write(record);
    check(materia.project.CanonicalJson
      .write(InterfaceRequirements.records(InterfaceRequirements.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(encoded))))
      == encoded,
      "requirement round trip");
    var copy = InterfaceRequirements.copy([r])[0];
    copy.permittedFinishes.pop();
    copy.relationshipIds.push("other");
    check(r.permittedFinishes.length == 2 && r.relationshipIds.length == 1, "source lists are defensive copies");
    copy = switch copy.geometry {
      case Plane(frame):
        withRequirement(copy, {geometry: Plane(withFrameZ(frame, 99))});
      default:
        throw "plane expected";
    };
    check(InterfaceRequirements.geometryFrame(r.geometry).z == 20, "source frame is a defensive copy");
    r = withRequirement(r, {allowanceMm: 0});
    check(InterfaceRequirements.lacksDeclaredAllowance(InterfaceRequirements.copy([r])[0]),
      "absent layer remains an unsatisfied design input");
    r = withRequirement(r, {allowanceMm: 1});
    check(!InterfaceRequirements.lacksDeclaredAllowance(r), "declared layer is represented numerically");
    rejects(() -> InterfaceRequirements.copy([r, r]), "Duplicate interface requirement");
    r = withRequirement(r, {permittedFinishes: []});
    rejects(() -> InterfaceRequirements.copy([r]), "requires permitted finishes");
    r = withRequirement(r, {permittedFinishes: [InterfaceFinish.Ground]});
    rejects(() -> InterfaceRequirements.copy([r]), "conflicts with its route");
    r = withRequirement(requirement(), {positionToleranceMm: 0});
    rejects(() -> InterfaceRequirements.copy([r]), "allowance or tolerance");
    r = withRequirement(requirement(), {geometry: Line(F.identity())});
    rejects(() -> InterfaceRequirements.copy([r]), "assembly adjustment route");
    r = withRequirement(r, {
      route: AdjustedAtAssembly,
      allowanceMm: 0,
      permittedFinishes: [PushScrews, TaperedGib, ReplicatedEdge]
    });
    check(InterfaceRequirements.copy([r]).length == 1, "in-plane adjustment has an explicit permitted finish list");
    final badList =
      materia.casting.CastingRecordCodec.asList(materia.casting.CastingRecordCodec.parseJsonValue(encoded));
    if (badList == null) throw "Expected requirement list";
    final bad = std.json.JsonValue.List([materia.casting.CastingRecordCodec.withField(badList[0], "compat", true)]);
    rejects(() -> InterfaceRequirements.snapshot(bad), "Unexpected casting record fields");

    var rel = relationship();
    final first = materia.project.CanonicalJson.write(InterfaceRelationships.records([rel]));
    rel.members.reverse();
    check(materia.project.CanonicalJson.write(InterfaceRelationships.records([rel])) == first,
      "member order is canonical");
    check(materia.project.CanonicalJson
      .write(InterfaceRelationships.records(InterfaceRelationships.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(first))))
      == first,
      "relationship round trip");
    final margin = InterfaceRelationships.uncertaintyMargin(rel);
    if (margin == null) throw "Expected a declared uncertainty margin";
    final numericMargin:Float = margin;
    check(Math.abs(numericMargin - 0.003) < 1e-12, "measurement budget margin");
    rel = withRelationship(rel, null, null, null, CastingInput.Known(0.006));
    final excessMargin = InterfaceRelationships.uncertaintyMargin(rel);
    check(excessMargin != null && excessMargin < 0, "excess measurement uncertainty has negative budget margin");
    rel = withRelationship(rel, null, null, null, CastingInput.Unresolved("Measurement uncertainty"));
    check(InterfaceRelationships.uncertaintyMargin(rel) == null, "missing evidence has no invented margin");
    rel = withRelationship(relationship(), null, null, null, CastingInput.Known(0));
    rejects(() -> InterfaceRelationships.copy([rel]), "uncertainty must be positive");
    rel = withRelationship(relationship(),
      Parallel,
      [MachineAxis("C"), ComponentInterface("column/railLeft", "rail-plane")],
      PerLength(0.005, 300));
    final axisRecords = InterfaceRelationships.records([rel]);
    check(InterfaceRelationships.snapshot(std.json.JsonValue.List(axisRecords)).length == 1,
      "machine axis participates without a fabricated insert reference");
    final scoped = InterfaceRelationships.remapMembers(rel, id -> "frame/" + id);
    check(scoped.id == rel.id && scoped.members.count(member -> switch member {
      case MachineAxis(id):
        id == "frame/C";
      default:
        false;
    }) == 1, "nesting remaps physical axis paths while preserving the source relationship definition");
    final badPath = relationship();
    badPath.members[0] = ComponentInterface("../left", "rail-plane");
    rejects(() -> InterfaceRelationships.copy([badPath]), "Invalid casting reference path");
    rel = withRelationship(rel, null, null, Linear(0.005));
    rejects(() -> InterfaceRelationships.copy([rel]), "linear/angular basis");
    rel = withRelationship(rel, null, null, PerLength(0.005, 0));
    rejects(() -> InterfaceRelationships.copy([rel]), "span must be positive");
    rel = relationship();
    rel = withRelationship(rel, null, [rel.members[0], rel.members[0]]);
    rejects(() -> InterfaceRelationships.copy([rel]), "Duplicate relationship member");
    rel = withRelationship(relationship(), Straightness);
    rejects(() -> InterfaceRelationships.copy([rel]), "member count");
    rel = withRelationship(rel, null, [ComponentInterface("base/casting", "master-edge")]);
    check(InterfaceRelationships.copy([rel]).length == 1, "single reference straightness declaration");
    rel = withRelationship(relationship(), Distance(-1));
    rejects(() -> InterfaceRelationships.copy([rel]), "separation cannot be negative");
    rel = withRelationship(relationship(), Distance(5));
    check(InterfaceRelationships.copy([rel]).length == 1, "distance carries an explicit target");
    rel = relationship();
    final sources:Array<ScopedInterfaceRequirement> = [
      {member: rel.members[0], requirement: requirement()},
      {member: rel.members[1], requirement: requirement()}
    ];
    InterfaceRelationships.validateReferences([rel], sources, []);
    check(true, "same local interface ID resolves independently on two inserts");
    rejects(() -> InterfaceRelationships.validateReferences([rel], [sources[0]], []), "Unknown relationship interface");
    sources[0] = {
      member: sources[0].member,
      requirement: withRequirement(sources[0].requirement, {relationshipIds: []})
    };
    rejects(() -> InterfaceRelationships.validateReferences([rel], sources, []), "omits participating relationship");
    sources[0] = {member: sources[0].member, requirement: requirement()};
    sources[0].requirement.relationshipIds.push("missing");
    rejects(() -> InterfaceRelationships.validateReferences([rel], sources, []), "Unknown interface relationship");
    sources[0] = {member: sources[0].member, requirement: requirement()};
    rejects(() -> InterfaceRelationships.validateReferences([rel], [sources[0], sources[0]], []),
      "Duplicate scoped interface");
    rel = withRelationship(rel, null, [sources[0].member, MachineAxis("Y")]);
    rejects(() -> InterfaceRelationships.validateReferences([rel], [sources[0]], []),
      "Unknown relationship machine axis");
    InterfaceRelationships.validateReferences([rel], [sources[0]], ["Y"]);
    check(true, "axis members resolve against the assembly's declared axes");
    rejects(() -> InterfaceRelationships.validateReferences([rel],
      sources, ["Y"]), "references unrelated relationship");
    FixtureConstraintTests.run();
    FoundationDatumTests.run();
    println('FoundationRequirementTests: $assertions assertions passed');
  }
}
