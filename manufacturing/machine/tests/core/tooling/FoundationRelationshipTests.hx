import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InterfaceRelationship;
import materia.casting.InterfaceRequirement;
import materia.machine.assembly.MachineAssembly;
import materia.machine.design.DesignRequirement;
import materia.machine.structural.AssemblyDesignChecks;
import materia.machine.structural.CastInsert;

/** Synthetic requirements exercise persistence and assembly scope, not mill accuracy choices. */
class FoundationRelationshipTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function relationship():InterfaceRelationship return {
    id: "pair-plane",
    kind: Coplanar,
    members: [ComponentInterface("left", "mounting-plane"), ComponentInterface("right", "mounting-plane")],
    tolerance: Linear(0.005),
    metrology: {
      method: IndicatorReversal,
      instrumentReference: materia.casting.CastingInput.CastingTextInput.Known("synthetic-instrument"),
      uncertaintyMm: materia.casting.CastingInput.Known(0.002)
    }
  };
  static function fixture(relationship:InterfaceRelationship):MachineAssembly {
    final requirements:Array<InterfaceRequirement> = [{
      id: "mounting-plane",
      geometry: Plane(F.translation(0, 0, 20)),
      route: InterfaceRoute.AsSupplied,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [InterfaceFinish.AsSupplied],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: ["pair-plane"]
    }];
    final values = CastInsert.boxValues(40,
      30, 20).setToken("role", materia.casting.InsertSpec.InsertRole.GuideSeat).setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied).setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records(requirements)));
    final result = MachineAssembly();
    result.addComponent("left", CastInsert(values));
    result.addComponent("right", CastInsert(values), F.translation(60, 0, 0));
    result.addDesignRequirement(InterfaceAlignment("plane-instance", relationship));
    return result;
  }
  public static function main():Void run();

  public static function run():Void {
    final source = fixture(relationship());
    final saved = source.encode();
    final restored = MachineAssembly.decode(saved);
    check(restored.encode() == saved, "typed relationship assembly round trip");
    final requirements = restored.designRequirements();
    switch requirements[0] {
      case InterfaceAlignment(id, relationship):
        check(id == "plane-instance" && relationship.id == "pair-plane",
          "assembly occurrence and source definition IDs remain distinct");
        final mutatedRel:InterfaceRelationship = {
          id: relationship.id,
          kind: relationship.kind,
          members: relationship.members,
          tolerance: relationship.tolerance,
          metrology: {
            method: relationship.metrology.method,
            instrumentReference: relationship.metrology.instrumentReference,
            uncertaintyMm: materia.casting.CastingInput.Known(1)
          }
        };
        check(switch mutatedRel.metrology.uncertaintyMm {
          case Known(v): v == 1;
          default: false;
        },
          "defensive copy can be replaced independently");
      default:
        throw "Expected relationship requirement";
    }
    check(restored.encode() == saved, "returned relationship evidence is a defensive copy");
    final root = MachineAssembly();
    root.include("first", source);
    root.include("second", restored, F.translation(200, 0, 0));
    final nested = MachineAssembly.decode(root.encode()).designRequirements();
    check(nested.length == 2, "two independent occurrences retain the shared design definition");
    for (requirement in nested) {
      switch requirement {
        case InterfaceAlignment(id, relationship):
          check(relationship.id == "pair-plane", "nesting preserves source relationship definition references");
          final prefix = id.split("/")[0];
          for (member in relationship.members) {
            switch member {
              case ComponentInterface(part, face):
                check(part.indexOf(prefix + "/") == 0 && face == "mounting-plane",
                  "nested interface member path is remapped");
              default:
                throw "Expected component reference";
            }
          }
        default:
          throw "Expected relationship requirement";
      }
    }
    var diagnostics = AssemblyDesignChecks.check(root);
    check(!diagnostics.hasErrors(), "nested source references resolve independently of shared part definitions");
    check(diagnostics.items.count(item -> item.code == "design.interface.qualification") == 2,
      "resolved metadata does not qualify actual alignment or replication jigs");
    final baseExcessive = relationship();
    final excessive:InterfaceRelationship = {
      id: baseExcessive.id,
      kind: baseExcessive.kind,
      members: baseExcessive.members,
      tolerance: baseExcessive.tolerance,
      metrology: {
        method: baseExcessive.metrology.method,
        instrumentReference: baseExcessive.metrology.instrumentReference,
        uncertaintyMm: materia.casting.CastingInput.Known(0.006)
      }
    };
    diagnostics = AssemblyDesignChecks.check(fixture(excessive));
    check(diagnostics.items.count(item -> item.code == "design.interface.metrology") == 1,
      "uncertainty above tolerance remains a metrology warning");
    final missing = relationship();
    missing.members[1] = ComponentInterface("right", "absent");
    diagnostics = AssemblyDesignChecks.check(fixture(missing));
    check(diagnostics.hasErrors()
      && diagnostics.items.count(item -> item.message.contains("Unknown relationship precision interface")) == 1,
      "missing precision source interface is a design error");
    check(diagnostics.items.count(item -> item.code == "design.interface.relationship-reference") == 1,
      "source interface cannot reference a relationship it does not participate in");
    final baseAxis = relationship();
    final axisMembers = baseAxis.members.copy();
    axisMembers.push(MachineAxis("C"));
    final axis:InterfaceRelationship = {
      id: baseAxis.id,
      kind: Parallel,
      members: axisMembers,
      tolerance: PerLength(0.005, 300),
      metrology: baseAxis.metrology
    };
    diagnostics = AssemblyDesignChecks.check(fixture(axis));
    check(diagnostics.hasErrors()
      && diagnostics.items.count(item -> item.message.contains("Unknown relationship machine axis: C")) == 1,
      "axis labels cannot substitute for an existing machine joint");
    final rotating = fixture(axis);
    rotating.addMateOnAxis("C",
      materia.assembly.AssemblyDefinition.AssemblyJointType.Revolute,
      "left",
      "mount",
      "right",
      "mount",
      {axis: AssemblyVector(0, 0, 1)});
    check(!AssemblyDesignChecks.check(rotating).hasErrors(),
      "machine axis resolves to an explicitly named directed joint");
    final station = MachineAssembly();
    station.include("station", rotating);
    check(!AssemblyDesignChecks.check(MachineAssembly.decode(station.encode())).hasErrors(),
      "nested saved relationships remap both machine joints and interface member paths");
    final fixed = fixture(axis);
    fixed.addMate("C", materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed, "left", "mount", "right", "mount");
    diagnostics = AssemblyDesignChecks.check(fixed);
    check(diagnostics.hasErrors()
      && diagnostics.items.count(item -> item.message.contains("single directed joint")) == 1,
      "fixed connections do not become machine axes");
    final baseVersion = source.describe();
    final version:materia.machine.assembly.MachineAssemblyDescription = {
      schemaVersion: 21,
      mechanical: baseVersion.mechanical,
      machine: baseVersion.machine,
      subassemblies: baseVersion.subassemblies
    };
    var rejected = false;
    try MachineAssembly.fromDescription(version) catch (error:Exception) rejected =
      '$error'.contains("unsupported");
    check(rejected, "assembly schema rejects previous version without a compatibility reader");
    println('FoundationRelationshipTests: $assertions assertions passed');
  }
}
