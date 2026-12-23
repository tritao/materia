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

/** Synthetic dimensions exercise contracts; none chooses a production replication layer. */
class FoundationRequirementTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:Void->Void, expected:String):Void {
    var error = "";
    try fn() catch (e:Exception) error = '$e';
    check(error.indexOf(expected) >= 0, 'Expected "$expected", got "$error"');
  }
  static function withFrameZ(frame:AssemblyFrame, z:Float):AssemblyFrame return {
    x: frame.x,
    y: frame.y,
    z: z,
    qx: frame.qx,
    qy: frame.qy,
    qz: frame.qz,
    qw: frame.qw
  };
  static function withRequirement(r:InterfaceRequirement,
      ?geometry:PrecisionGeometry,
      ?route:InterfaceRoute,
      ?allowanceMm:Float,
      ?finishingProcessErrorMm:CastingInput,
      ?permittedFinishes:Array<InterfaceFinish>,
      ?positionToleranceMm:Float,
      ?relationshipIds:Array<String>):InterfaceRequirement return {
        id: r.id,
        geometry: geometry == null ? r.geometry : geometry,
        route: route == null ? r.route : route,
        allowanceMm: allowanceMm == null ? r.allowanceMm : allowanceMm,
        finishingProcessErrorMm: finishingProcessErrorMm == null ? r.finishingProcessErrorMm : finishingProcessErrorMm,
        permittedFinishes: permittedFinishes == null ? r.permittedFinishes : permittedFinishes,
        positionToleranceMm: positionToleranceMm == null ? r.positionToleranceMm : positionToleranceMm,
        datumReference: r.datumReference,
        relationshipIds: relationshipIds == null ? r.relationshipIds : relationshipIds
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
        kind: kind == null ? rel.kind : kind,
        members: members == null ? rel.members : members,
        tolerance: tolerance == null ? rel.tolerance : tolerance,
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
    r = withRequirement(r, null, null, null, CastingInput.Known(0.003));
    var firstBudget = InterfaceRequirements.fixtureBudgetMm(r);
    check(firstBudget != null && Math.abs(firstBudget - 0.007) < 1e-12, "error share subtracts from tolerance");
    var frameBefore = InterfaceRequirements.geometryFrame(r.geometry);
    r = withRequirement(r, null, null, null, CastingInput.Known(0.004));
    check(InterfaceRequirements.geometryFrame(r.geometry).z == frameBefore.z && r.allowanceMm == 1,
      "error share changes neither source geometry nor finishing stock");
    r = withRequirement(r, null, null, 2);
    var secondBudget = InterfaceRequirements.fixtureBudgetMm(r);
    check(secondBudget != null && Math.abs(secondBudget - 0.006) < 1e-12,
      "geometric layer never consumes error budget");
    r = withRequirement(r, null, null, null, CastingInput.Known(0.01));
    r = withRequirement(r, null, null, null, CastingInput.Known(-1));
    rejects(() -> InterfaceRequirements.copy([r]), "Invalid finishing process error allocation");
    r = requirement();
    var record = InterfaceRequirements.records([r]);
    var encoded = materia.project.CanonicalJson.write(record);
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
        withRequirement(copy, Plane(withFrameZ(frame, 99)));
      default:
        throw "plane expected";
    };
    check(InterfaceRequirements.geometryFrame(r.geometry).z == 20, "source frame is a defensive copy");
    r = withRequirement(r, null, null, 0);
    check(InterfaceRequirements.lacksDeclaredAllowance(InterfaceRequirements.copy([r])[0]),
      "absent layer remains an unsatisfied design input");
    r = withRequirement(r, null, null, 1);
    check(!InterfaceRequirements.lacksDeclaredAllowance(r), "declared layer is represented numerically");
    rejects(() -> InterfaceRequirements.copy([r, r]), "Duplicate interface requirement");
    r = withRequirement(r, null, null, null, null, []);
    rejects(() -> InterfaceRequirements.copy([r]), "requires permitted finishes");
    r = withRequirement(r, null, null, null, null, [InterfaceFinish.Ground]);
    rejects(() -> InterfaceRequirements.copy([r]), "conflicts with its route");
    r = withRequirement(requirement(), null, null, null, null, null, 0);
    rejects(() -> InterfaceRequirements.copy([r]), "allowance or tolerance");
    r = withRequirement(requirement(), Line(F.identity()));
    rejects(() -> InterfaceRequirements.copy([r]), "assembly adjustment route");
    r = withRequirement(r, null, AdjustedAtAssembly, 0, null, [PushScrews, TaperedGib, ReplicatedEdge]);
    check(InterfaceRequirements.copy([r]).length == 1, "in-plane adjustment has an explicit permitted finish list");
    var badList = materia.casting.CastingRecordCodec.asList(materia.casting.CastingRecordCodec.parseJsonValue(encoded));
    if (badList == null) throw "Expected requirement list";
    var bad = std.json.JsonValue.List([materia.casting.CastingRecordCodec.withField(badList[0], "compat", true)]);
    rejects(() -> InterfaceRequirements.snapshot(bad), "Unexpected casting record fields");

    var rel = relationship(), first = materia.project.CanonicalJson.write(InterfaceRelationships.records([rel]));
    rel.members.reverse();
    check(materia.project.CanonicalJson.write(InterfaceRelationships.records([rel])) == first,
      "member order is canonical");
    check(materia.project.CanonicalJson
      .write(InterfaceRelationships.records(InterfaceRelationships.snapshot(materia.casting.CastingRecordCodec
      .parseJsonValue(first))))
      == first,
      "relationship round trip");
    var margin = InterfaceRelationships.uncertaintyMargin(rel);
    if (margin == null) throw "Expected a declared uncertainty margin";
    var numericMargin:Float = margin;
    check(Math.abs(numericMargin - 0.003) < 1e-12, "measurement budget margin");
    rel = withRelationship(rel, null, null, null, CastingInput.Known(0.006));
    var excessMargin = InterfaceRelationships.uncertaintyMargin(rel);
    check(excessMargin != null && excessMargin < 0, "excess measurement uncertainty has negative budget margin");
    rel = withRelationship(rel, null, null, null, CastingInput.Unresolved("Measurement uncertainty"));
    check(InterfaceRelationships.uncertaintyMargin(rel) == null, "missing evidence has no invented margin");
    rel = withRelationship(relationship(), null, null, null, CastingInput.Known(0));
    rejects(() -> InterfaceRelationships.copy([rel]), "uncertainty must be positive");
    rel = withRelationship(relationship(),
      Parallel,
      [MachineAxis("C"), ComponentInterface("column/railLeft", "rail-plane")],
      PerLength(0.005, 300));
    var axisRecords = InterfaceRelationships.records([rel]);
    check(InterfaceRelationships.snapshot(std.json.JsonValue.List(axisRecords)).length == 1,
      "machine axis participates without a fabricated insert reference");
    var scoped = InterfaceRelationships.remapMembers(rel, id -> "frame/" + id);
    check(scoped.id == rel.id && scoped.members.filter(member -> switch member {
      case MachineAxis(id):
        id == "frame/C";
      default:
        false;
    }).length == 1, "nesting remaps physical axis paths while preserving the source relationship definition");
    var badPath = relationship();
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
    var sources:Array<ScopedInterfaceRequirement> = [
      {member: rel.members[0], requirement: requirement()},
      {member: rel.members[1], requirement: requirement()}
    ];
    InterfaceRelationships.validateReferences([rel], sources, []);
    check(true, "same local interface ID resolves independently on two inserts");
    rejects(() -> InterfaceRelationships.validateReferences([rel], [sources[0]], []), "Unknown relationship interface");
    sources[0] = {
      member: sources[0].member,
      requirement: withRequirement(sources[0].requirement, null, null, null, null, null, null, [])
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
