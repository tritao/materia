import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingInterfaceContext.InterfaceContextSource;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRequirement;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;
import materia.machine.tooling.FoundationAssemblyContext;
import materia.machine.tooling.FoundationToolingAdapter;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.InterfaceQualification;

/** Synthetic assembly evidence; production accuracy and compound choices remain undeclared. */
class FoundationContextTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function rejects(fn:() -> Void, expected:String):Void {
    var error = "";
    try fn() catch (value:Exception) error = '$value';
    check(error.contains(expected), 'Expected "$expected", got "$error"');
  }
  public static function main():Void run();

  public static function fabricationSpec():materia.tooling.export.FabricationSpec return {
    revision: 1,
    sheetMaterialId: "tooling-coated-board",
    solvent: materia.tooling.export.FabricationSpec.ResinSolvent.Unknown,
    adhesiveContainsEPS: null,
    resinReference: "synthetic-context-binder",
    compatibilityEvidence: [],
    gravityMps2: 9.80665,
    loadFactor: 1.5,
    mixBearingStressMPa: null,
    mixTensileStrengthMPa: null,
    compactionPressurePa: null,
    compactionEvidence: [],
    plates: [],
    braces: [],
    fasteners: [],
    coreRestraints: [],
    rigidRestraints: [],
    blankMarginMm: 12,
    blankKerfMm: 3.2,
    couponClearancesMm: [0.1, 0.2, 0.3]
  };

  public static function run():Void {
    final requirements:Array<InterfaceRequirement> = [{
      id: "seat-plane",
      geometry: Plane(F.translation(0, 0, 20)),
      route: InterfaceRoute.AsSupplied,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [InterfaceFinish.AsSupplied],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: ["seat-pair"]
    }];
    final values = CastInsert.boxValues(40,
      30, 20).setToken("role", materia.casting.InsertSpec.InsertRole.GuideSeat).setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied).setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records(requirements)));
    final placements:Array<CastInsertPlacement> = [for (side in [-1, 1]) {
      final declared = materia.casting.InterfaceRequirement.InterfaceRequirements.copy(requirements);
      declared[0].relationshipIds.push(side < 0 ? "seat-axis-left" : "seat-axis-right");
      {
        id: side < 0 ? "left" : "right", purpose: materia.casting.InsertSpec.InsertRole.GuideSeat,
        part: CastInsert(values.copy().setToken("interfaces",
          materia.project.CanonicalJson
          .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records(declared)))),
        pose: F.translation(side * 25,
          0,
          40), openings: [materia.casting.CastingPatterns.face("body.z-max")]
      };
    }];
    final foundation = MineralFoundation(ComponentValues().setNumber("width", 100).setNumber("depth",
      80).setNumber("height", 60),
      placements);
    final assembly = MachineAssembly();
    assembly.include("base", foundation, F.fromRotationMatrix(300, -200, 50, [0, 0, 1, 0, 1, 0, -1, 0, 0]));
    final witness = CastInsert(CastInsert.boxValues(10, 10, 10).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount));
    assembly.addComponent("axisWitness", witness);
    assembly.addMateOnAxis("C",
      materia.assembly.AssemblyDefinition.AssemblyJointType.Revolute,
      "base/casting",
      "mount",
      "axisWitness",
      "mount",
      {axis: AssemblyVector(0, 1, 0)});
    final relationship:InterfaceRelationship = {
      id: "seat-pair",
      kind: Parallel,
      members: [ComponentInterface("base/left", "seat-plane"), ComponentInterface("base/right", "seat-plane")],
      tolerance: PerLength(0.005, 300),
      metrology: {
        method: IndicatorReversal,
        instrumentReference: materia.casting.CastingInput.CastingTextInput.Known("synthetic-instrument"),
        uncertaintyMm: materia.casting.CastingInput.Known(0.006)
      }
    };
    assembly.addDesignRequirement(materia.machine.design.DesignRequirement.InterfaceAlignment("seat-alignment",
      relationship));
    for (side in ["left",
      "right"]) {
      assembly.addDesignRequirement(materia.machine.design.DesignRequirement.InterfaceAlignment("seat-axis-" + side
        + "-alignment",
        {
          id: "seat-axis-" + side,
          kind: Perpendicular,
          members: [ComponentInterface("base/" + side, "seat-plane"), MachineAxis("C")],
          tolerance: PerLength(0.005, 300),
          metrology: {
            method: AxisMasterIndicator,
            instrumentReference: materia.casting.CastingInput.CastingTextInput.Known("synthetic-instrument"),
            uncertaintyMm: materia.casting.CastingInput.Known(0.006)
          }
        }));
    }
    final bindings = [{id: "left", member: "base/left"}, {id: "right", member: "base/right"}];
    final context = FoundationAssemblyContext.snapshot(assembly, "base/casting", bindings);
    check(context.relationships.length == 3 && context.sources.length == 3,
      "source assembly supplies seat parallelism and both plane-axis squareness relationships");
    final input = FoundationToolingAdapter.snapshot(foundation, "context-fixture", 1, context);
    final encoded = ToolingCodec.encodeInput(input);
    check(ToolingCodec.encodeInput(ToolingCodec.decodeInput(encoded)) == encoded,
      "adapter and source codec preserve assembly context");
    bindings.reverse();
    check(ToolingCodec.inputFingerprint(FoundationToolingAdapter.snapshot(foundation,
      "context-fixture",
      1,
      FoundationAssemblyContext.snapshot(assembly, "base/casting", bindings))) == ToolingCodec.inputFingerprint(input),
      "binding order does not change the context fingerprint");
    for (source in context.sources) {
      switch source {
        case Precision(member, _, pose):
          check(Math.abs(pose.x - (member == "base/left" ? -25 : 25)) < 1e-8 && Math.abs(pose.z - 40) < 1e-8,
            "insert poses use foundation coordinates despite the service assembly rotation");
        case Axis(_, frame, direction):
          final global = F.transformVector(frame, direction.x, direction.y, direction.z);
          check(Math.abs(frame.x) + Math.abs(frame.y) + Math.abs(frame.z) < 1e-8
            && Math.abs(global.x) + Math.abs(global.y) + Math.abs(global.z - 1) < 1e-8,
            "machine axis composes its connector frame with the local joint direction into foundation coordinates");
      }
    }
    final checks = InterfaceQualification.relationships(input);
    check(checks.length == 6
      && checks.count(row -> row.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) == 6,
      "source metrology uncertainty reaches tooling and remains pending");
    check(checks[0].affectedIds.contains("left") && checks[0].affectedIds.contains("right"),
      "relationship validation identifies the affected source inserts");
    var altered = ToolingCodec.copyInput(input);
    final alteredContext = altered.interfaceContext;
    if (alteredContext == null) throw "Expected a source context";
    final alteredSources = [for (source in alteredContext.sources) switch source {
      case Precision(member, requirement, pose):
        member == "base/left" ? Precision(member, requirement,
          AssemblyFrame(pose.x + 1, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw)) : source;
      case Axis(_, _, _):
        source;
    }];
    altered = {
      id: altered.id,
      revision: altered.revision,
      lengthUnit: altered.lengthUnit,
      datumScheme: altered.datumScheme,
      interfaceContext: {
        bodyMember: alteredContext.bodyMember,
        inserts: alteredContext.inserts,
        relationships: alteredContext.relationships,
        sources: alteredSources,
        foundationJoints: alteredContext.foundationJoints,
        jointSources: alteredContext.jointSources
      },
      interfaces: altered.interfaces,
      envelope: altered.envelope,
      features: altered.features,
      postCureInserts: altered.postCureInserts,
      inserts: altered.inserts,
      liftingPoints: altered.liftingPoints
    };
    rejects(() -> ToolingCodec.copyInput(altered), "Interface context differs from source requirement or pose");
    final parsed = materia.casting.CastingRecordCodec.parseJsonValue(encoded);
    final missing = materia.casting.CastingRecordCodec.withField(parsed, "input",
      materia.casting.CastingRecordCodec.withoutField(materia.casting.CastingRecordCodec.field(parsed, "input"),
      "datumScheme"));
    rejects(() -> ToolingCodec.decodeInput(materia.project.CanonicalJson.write(missing)),
      "Missing input field: datumScheme");
    final baseBudgeted = ToolingCodec.copyInput(input);
    final budgeted:materia.tooling.casting.CastingToolingInput = {
      id: baseBudgeted.id,
      revision: baseBudgeted.revision,
      lengthUnit: baseBudgeted.lengthUnit,
      datumScheme: baseBudgeted.datumScheme,
      interfaceContext: null,
      interfaces: baseBudgeted.interfaces,
      envelope: baseBudgeted.envelope,
      features: baseBudgeted.features,
      postCureInserts: baseBudgeted.postCureInserts,
      inserts: baseBudgeted.inserts,
      liftingPoints: baseBudgeted.liftingPoints
    };
    final budgetFingerprint = ToolingCodec.inputFingerprint(budgeted);
    final bi = budgeted.inserts[0];
    final bif = bi.interfaces[0];
    budgeted.inserts[0] = {
      id: bi.id,
      body: bi.body,
      holes: bi.holes,
      origin: bi.origin,
      anchorage: bi.anchorage,
      interfaces: [{
        id: bif.id,
        geometry: bif.geometry,
        route: bif.route,
        allowanceMm: bif.allowanceMm,
        finishingProcessErrorMm: materia.casting.CastingInput.Known(0.002),
        permittedFinishes: bif.permittedFinishes,
        positionToleranceMm: bif.positionToleranceMm,
        datumReference: bif.datumReference,
        relationshipIds: bif.relationshipIds
      }].concat(bi.interfaces.slice(1)),
      material: bi.material,
      pose: bi.pose,
      role: bi.role,
      label: bi.label,
      positionTolerance: bi.positionTolerance,
      finish: bi.finish
    };
    check(ToolingCodec.inputFingerprint(budgeted) != budgetFingerprint,
      "source error allocations enter the fingerprint");
    final r0 = context.relationships[0];
    final rel0 = r0.relationship;
    final met0 = rel0.metrology;
    context.relationships[0] = {
      id: r0.id,
      relationship: {
        id: rel0.id,
        kind: rel0.kind,
        members: rel0.members,
        tolerance: rel0.tolerance,
        metrology: {
          method: met0.method,
          instrumentReference: met0.instrumentReference,
          uncertaintyMm: materia.casting.CastingInput.Known(0.001)
        }
      }
    };
    check(ToolingCodec.encodeInput(input) == encoded,
      "context snapshots cannot be mutated through the caller's records");
    final nested = MachineAssembly();
    nested.include("station", MachineAssembly.decode(assembly.encode()), F.translation(100, 100, 100));
    final nestedContext = FoundationAssemblyContext.snapshot(nested,
      "station/base/casting",
      [{id: "left", member: "station/base/left"}, {id: "right", member: "station/base/right"}]);
    final nestedInput = FoundationToolingAdapter.snapshot(foundation, "context-fixture", 1, nestedContext);
    check(nestedContext.relationships[0].id == "station/seat-alignment"
      && nestedContext.relationships[0].relationship.id == "seat-pair",
      "saved nested assemblies retain source definitions and qualify physical paths");
    check(ToolingCodec.inputFingerprint(nestedInput) != ToolingCodec.inputFingerprint(input),
      "assembly occurrence context enters the source fingerprint");
    rejects(() -> FoundationAssemblyContext.snapshot(assembly, "base/left", bindings),
      "body binding needs a source casting");
    final wrong = FoundationAssemblyContext.snapshot(assembly,
      "base/casting",
      [{id: "left", member: "axisWitness"}, {id: "right", member: "base/right"}]);
    rejects(() -> FoundationToolingAdapter.snapshot(foundation, "context-fixture", 1, wrong),
      "Interface context omits source requirements");
    println('FoundationContextTests: $assertions assertions passed');
  }
}
