import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingInput;
import materia.machine.assembly.AxisBuilder;
import materia.machine.motion.LinearRail;
import materia.machine.motion.transmission.GearRack;
import materia.machine.structural.InsertMountPattern.MountHoleErrorAllocation;
import materia.machine.structural.MountHoleDerivation;

class LinearMountTests {
  static var count = 0;
  static function check(ok:Bool, message:String):Void {
    count++;
    if (!ok) throw message;
  }
  static function rejected(work:() -> Void, message:String):Void {
    var fails = false;
    try work() catch (_:Exception) fails = true;
    check(fails, message);
  }
  static function allocation():MountHoleErrorAllocation return {
    placementOffsetMm: Unresolved("placementOffsetMm"),
    placementAngleRad: Unresolved("placementAngleRad"),
    assemblyAdjustmentMm: Unresolved("assemblyAdjustmentMm"),
    cureBowMm: Unresolved("cureBowMm"),
    machiningErrorMm: Unresolved("machiningErrorMm"),
    pitchAccumulationMm: Unresolved("pitchAccumulationMm"),
    requiredMarginMm: Unresolved("requiredMarginMm")
  };
  public static function main():Void {
    final rail = LinearRail.metric("HGH25CA", 400, LinearRail.NOMINAL);
    final pose = AxisBuilder.orient(0, -200, 35, [0.0, 0, 1], [0.0, 1, 0]);
    final steel = {x: -20.0, y: -220.0, z: 0.0, width: 40.0, depth: 440.0, height: 20.0};
    final result = MountHoleDerivation.derive(steel,
      C45Bright,
      {
        component: rail,
        path: "rail",
        fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("fixture")).toHex(),
        placement: pose,
        connectors: rail.mountingConnectors().map(c -> c.name)
      },
      {
        thread: rail.mountingThread(),
        clearanceDiameter: rail.mountingHole().diameter,
        clearanceReference: rail.mountingHole().reference,
        permitted: [TransferAfterCasting],
        allocation: allocation()
      });
    check(result.holes.length == rail.mountingConnectors().length, "rail holes follow actual connectors");
    for (i in 0...result.holes.length) {
      final h = result.holes[i];
      final r = result.requirements[i];
      check(Math.abs(h.frame.z - 20) < 1e-8, "thread starts on receiver steel, not rail or compound");
      check(r.connectorId == rail.mountingConnectors()[i].name, "connector identity retained");
      check(switch r.budget.placementOffsetMm {
        case Unresolved(_):
          true;
        default:
          false;
      }, "unknown budget remains pending");
      check(result.routes[i].route == TransferAfterCasting, "pending budget selects permitted transfer proposal");
    }
    final rack = GearRack.catalogue("29-15-055");
    // Rack drills across its width, independently of the replicated back plane.
    final rackPose = F.fromRotationMatrix(0, -250, 45, [0, -1, 0, 0, 0, 1, -1, 0, 0]);
    final rackSteel = {x: -25.0, y: -270.0, z: 0.0, width: 50.0, depth: 540.0, height: 20.0};
    final holes = MountHoleDerivation.derive(rackSteel,
      C45Bright,
      {
        component: rack,
        path: "rack",
        fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("supplier")).toHex(),
        placement: rackPose,
        connectors: rack.mountingConnectors().map(c -> c.name)
      },
      {
        thread: rack.mountingThread(),
        clearanceDiameter: rack.mountingHole().diameter,
        clearanceReference: rack.mountingHole().reference,
        permitted: [TransferAfterCasting],
        allocation: allocation()
      });
    check(holes.holes.length == 4, "catalogue rack supplies four holes, not assumed 100 mm pitch");
    check(Math.abs(holes.holes[1].frame.y - holes.holes[0].frame.y - 125) < 1e-8, "supplier rack pitch retained");
    rejected(() -> {
      MountHoleDerivation.derive(steel,
        C45Bright,
        {
          component: rail,
          path: "rail",
          fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("fixture")).toHex(),
          placement: F.identity(),
          connectors: ["mount1"]
        },
        {
          thread: rail.mountingThread(),
          clearanceDiameter: 7,
          clearanceReference: "fixture",
          permitted: [TransferAfterCasting],
          allocation: allocation()
        });
    }, "wrong normal fails");
    rejected(() -> {
      MountHoleDerivation.derive(steel,
        C45Bright,
        {
          component: rail,
          path: "rail",
          fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("fixture")).toHex(),
          placement: pose,
          connectors: ["mount1", "mount1"]
        },
        {
          thread: rail.mountingThread(),
          clearanceDiameter: 7,
          clearanceReference: "fixture",
          permitted: [TransferAfterCasting],
          allocation: allocation()
        });
    }, "duplicate connector fails");
    for (pair in [
      {element: materia.machine.structural.MountedElement.of(rail), holes: result},
      {element: materia.machine.structural.MountedElement.of(rack), holes: holes}
    ]) {
      final element = pair.element;
      final placed = element.component == rail ? pose : rackPose;
      final h = pair.holes.holes[0];
      final facet = materia.machine.structural.InsertHoles.facet(pair.holes.holes, 50, 600, 20);
      final localSeat = F.compose(element.connectors[0].frame, F.translation(0, -element.bore.counterboreDepth, 0));
      final seat = F.compose(placed, localSeat);
      final screw = materia.machine.structural.MountServiceScrews.select("fixture",
        element,
        seat,
        facet.holes[0],
        h.frame,
        [12, 16, 20, 25, 30, 35]);
      check(screw.length > 0, "shared fastener selector finds positive grip and policy engagement");
      if (element.component == rack) {
        check(Math.abs(localSeat.x - 7) < 1e-9,
          "rack head seats at actual counterbore bottom x7");
      }
      check(element.fingerprint("fixture") == element.fingerprint("fixture"), "element identity stable");
    }
    rejected(() -> {
      materia.machine.structural.MountedElement.of(materia.machine.motion.LinearScale(100, 200));
    }, "generic tape scale cannot invent mounting holes");
    var inputs:materia.machine.structural.LinearMountDatum.ReplicationLayerInputs = {
      compoundReference: "fixture assumptions, not supplier limits",
      minimumMm: 2,
      maximumMm: 8,
      fixtureErrorMm: 0.5,
      cureDistortionMm: 0.1
    };
    switch materia.machine.structural.LinearMountDatum.allowance(inputs) {
      case LayerInterval(lo, hi):
        check(Math.abs(lo - 2.6) < 1e-9 && Math.abs(hi - 7.4) < 1e-9,
          "one shared replication interval includes both error bounds");
      default:
        throw "Known fixture layer interval expected";
    }
    inputs = {
      compoundReference: inputs.compoundReference,
      minimumMm: inputs.minimumMm,
      maximumMm: inputs.maximumMm,
      fixtureErrorMm: inputs.fixtureErrorMm,
      cureDistortionMm: null
    };
    switch materia.machine.structural.LinearMountDatum.allowance(inputs) {
      case AwaitLayerInputs(missing):
        check(missing.contains("cureDistortionMm"), "missing cure input remains pending");
      default:
        throw "Unknown layer must not resolve";
    }
    inputs = {
      compoundReference: inputs.compoundReference,
      minimumMm: inputs.minimumMm,
      maximumMm: inputs.maximumMm,
      fixtureErrorMm: inputs.fixtureErrorMm,
      cureDistortionMm: 4
    };
    rejected(() -> {
      materia.machine.structural.LinearMountDatum.allowance(inputs);
    }, "impossible layer envelope fails");
    inputs = {
      compoundReference: inputs.compoundReference,
      minimumMm: inputs.minimumMm,
      maximumMm: inputs.maximumMm,
      fixtureErrorMm: inputs.fixtureErrorMm,
      cureDistortionMm: 0.1
    };
    final assembly = materia.machine.assembly.MachineAssembly();
    function plate(name:String,
        material:String):materia.machine.structural.SeatedPlate return materia.machine.structural.SeatedPlate("TEST-"
      + name.toUpperCase(),
      60,
      60,
      20,
      name,
      [],
      {material: material});
    assembly.addComponent("pad", plate("welded pad", "steel"));
    assembly.addComponent("receiver", plate("receiver", "steel C45"));
    assembly.addComponent("layer", plate("replication fixture", "plastic"));
    assembly.addComponent("push",
      materia.machine.standard.SocketSetScrew.forThread(materia.machine.standard.FastenerThreads.metric(4, 0.7), 16));
    assembly.addComponent("lock", materia.machine.standard.SocketHeadCapScrew.metric("M6", 20, Steel88));
    final datum = materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture thermal relief"),
      F.identity(),
      {sideBar: "receiver", receiver: "receiver", layer: "layer", pushes: ["push"], locks: ["lock"]},
      inputs);
    datum.validateMembers(assembly);
    check(datum.hostMember() == "pad", "welded host retains its separate identity");
    var expected = 0.0;
    for (m in assembly.components()) {
      if (m.id != "pad") expected += m.component.massProperties().mass;
    }
    check(Math.abs(datum.addedMassKg(assembly) - expected) < 1e-12, "shared bar/receiver contributes mass once");
    rejected(() -> {
      materia.machine.structural.LinearMountDatum(RetainedInsert("pad", "fixture"),
        F.identity(),
        {sideBar: "receiver", receiver: "receiver", layer: "layer", pushes: ["push"], locks: ["lock"]},
        inputs).validateMembers(assembly);
    }, "welded steel cannot masquerade as a cast insert");
    rejected(() -> {
      materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture"),
        F.identity(),
        {sideBar: "layer", receiver: "receiver", layer: "layer", pushes: ["push"], locks: ["lock"]},
        inputs).validateMembers(assembly);
    }, "compound cannot receive lateral clamp loads");
    rejected(() -> {
      materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture"),
        F.identity(),
        {sideBar: "receiver", receiver: "receiver", layer: "layer", pushes: [], locks: ["lock"]},
        inputs);
    }, "missing side adjustment fails");
    rejected(() -> {
      materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture"),
        F.identity(),
        {sideBar: "receiver", receiver: "receiver", layer: "layer", pushes: ["missing"], locks: ["lock"]},
        inputs).validateMembers(assembly);
    }, "missing support hardware fails");
    final values = materia.machine.structural.CastInsert.boxValues(40, 440, 20).setToken("role",
      materia.casting.InsertSpec.InsertRole.GenericMount);
    final source = materia.machine.structural.CastInsert(values);
    final castSeat = materia.machine.structural.InsertMountPattern.derive(source,
      {
        component: rail,
        path: "rail",
        fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("fixture")).toHex(),
        placement: pose,
        connectors: rail.mountingConnectors().map(c -> c.name)
      },
      {
        thread: rail.mountingThread(),
        clearanceDiameter: 7,
        clearanceReference: "fixture",
        permitted: [TransferAfterCasting],
        allocation: allocation()
      });
    check(castSeat.insertSpec().holes.length == result.holes.length, "cast adapter uses identical shared derivation");
    check(source.insertSpec().holes.length == 0, "derivation leaves the source insert unchanged");
    rejected(() -> {
      materia.machine.structural.InsertHoles
        .tappedBlind(materia.machine.structural.InsertHoles.metricThread(rail.mountingThread()),
        8,
        C45Bright);
    }, "legacy 8 mm backing cannot silently acquire a blind M6 thread");
    rejected(() -> {
      MountHoleDerivation.derive(steel,
        C45Bright,
        {
          component: rail,
          path: "rail",
          fingerprint: "not-a-fingerprint",
          placement: pose,
          connectors: ["mount1"]
        },
        {
          thread: rail.mountingThread(),
          clearanceDiameter: 7,
          clearanceReference: "fixture",
          permitted: [TransferAfterCasting],
          allocation: allocation()
        });
    }, "invalid lineage fingerprint fails on welded route too");
    final badSteel = {x: -20.0, y: -220.0, z: 0.0, width: 40.0, depth: Math.NaN, height: 20.0};
    rejected(() -> {
      MountHoleDerivation.derive(badSteel,
        C45Bright,
        {
          component: rail,
          path: "rail",
          fingerprint: std.crypto.Sha256.digest(std.bytes.Bytes.ofString("fixture")).toHex(),
          placement: pose,
          connectors: ["mount1"]
        },
        {
          thread: rail.mountingThread(),
          clearanceDiameter: 7,
          clearanceReference: "fixture",
          permitted: [TransferAfterCasting],
          allocation: allocation()
        });
    }, "nonfinite receiver geometry fails");
    final sharedReceiver = materia.machine.structural.LinearMountSteel.receiver(40, 440, 20, result);
    check(sharedReceiver.mountingRequirements().length == rail.mountingConnectors().length,
      "same physical receiver recipe retains rail lineage as well as rack lineage");
    rejected(() -> {
      materia.machine.structural.LinearMountSteel(sharedReceiver.values().setNumber("thickness", 8));
    }, "a thinner receiver cannot retain deep service holes from the previous design");
    assembly.addComponent("washer", materia.machine.standard.FlatWasher.metric("M6"));
    final ownedDatum = materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture relief"),
      F.identity(),
      {
        sideBar: "receiver",
        receiver: "receiver",
        layer: "layer",
        pushes: ["push"],
        locks: ["lock"],
        otherMembers: ["washer", "receiver"]
      },
      inputs);
    check(Math.abs(ownedDatum.addedMassKg(assembly)
      - datum.addedMassKg(assembly) - materia.machine.standard.FlatWasher.metric("M6").massProperties().mass) < 1e-12,
      "other hardware included once, overlapping receiver not duplicated");
    rejected(() -> {
      materia.machine.structural.LinearMountDatum(RelievedWeldedPad("pad", "fixture"),
        F.identity(),
        {
          sideBar: "receiver",
          receiver: "receiver",
          layer: "layer",
          pushes: ["push"],
          locks: ["lock"],
          otherMembers: ["pad"]
        },
        inputs).validateMembers(assembly);
    }, "shared host cannot become added mount mass");
    final axial = materia.machine.structural.LinearMountCompliance.axialMPerN(4, 900, 4e9);
    check(Math.abs(axial - 1.111111111111111e-9) < 1e-20, "layer axial flexibility uses SI units");
    check(Math.abs(materia.machine.structural.LinearMountCompliance.axialMPerN(4, 900, 4e9, 2) - axial / 2) < 1e-20,
      "parallel pads add stiffness");
    final bar = materia.machine.structural.LinearMountCompliance.barMPerN(100, 28, 20, 210e9);
    check(Math.abs(materia.machine.structural.LinearMountCompliance.barMPerN(200, 28, 20, 210e9) / bar - 8) < 1e-12,
      "bar bending follows span cubed");
    final record:materia.machine.structural.LinearMountCompliance.MountComplianceRecord = {
      schema: 1,
      host: "pad",
      element: "rail",
      frame: F.identity(),
      terms: [
        {
          name: "compound",
          members: ["layer"],
          xMPerN: axial,
          yMPerN: axial,
          zMPerN: axial,
          reference: "fixture E=4 GPa assumed",
          assumed: true
        },
        {
          name: "receiver",
          members: ["receiver"],
          xMPerN: bar,
          yMPerN: bar,
          zMPerN: bar,
          reference: "simply supported fixture; assumed support",
          assumed: true
        }
      ]
    };
    final compliance = materia.machine.structural.LinearMountCompliance(record);
    check(Math.abs(compliance.stiffnessNPerM().x - 1 / (axial + bar)) < 1e-6,
      "series flexibility is summed before inversion");
    final firstTerm = record.terms[0];
    record.terms[0] = {
      name: firstTerm.name,
      members: firstTerm.members,
      xMPerN: 0,
      yMPerN: firstTerm.yMPerN,
      zMPerN: firstTerm.zMPerN,
      reference: firstTerm.reference,
      assumed: firstTerm.assumed
    };
    rejected(() -> {
      materia.machine.structural.LinearMountCompliance(record);
    }, "unknown or rigid default direction fails");
    check(compliance.snapshot().terms[0].xMPerN == axial, "facet owns a snapshot of its inputs");
    rejected(() -> {
      materia.machine.structural.LinearMountCompliance.axialMPerN(4, 900, Math.NaN);
    }, "nonfinite mechanics input fails");
    check(materia.machine.structural.LinearMountCompliance.decode("null") == null,
      "legacy member has no invented compliance");
    println('LinearMountTests: $count assertions passed');
  }
}
