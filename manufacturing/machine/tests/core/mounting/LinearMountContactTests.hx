import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.casting.CastingInput;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.structural.InsertMountPattern.MountHoleErrorAllocation;
import materia.machine.structural.MountHoleDerivation;
import materia.machine.structural.MountServiceScrews;
import materia.machine.structural.MountedElement;

/** Review fixture, not a production mount or a frozen-router geometry change. */
class LinearMountContactTests {
  static var count = 0;
  static function check(ok:Bool, message:String):Void {
    count++;
    if (!ok) throw message;
  }
  public static function main():Void {
    final rack = materia.machine.motion.transmission.GearRack.catalogue("29-15-055");
    final element = MountedElement.of(rack);
    final washer = materia.machine.standard.FlatWasher.metric("M6");
    final width = 28.0;
    final height = 20.0;
    final length = rack.spec.lengthMm + 40;
    // Receiver +Z is the side-bolt axis. The rack back plane is independent.
    final holeHeight = -rack.spec.pitchHeightMm + rack.spec.holeHeightMm;
    final pose = F.fromRotationMatrix(holeHeight,
      -rack.spec.lengthMm / 2,
      height + washer.thickness + rack.spec.faceWidthMm,
      [0, -1, 0, 0, 0, 1, -1, 0, 0]);
    final stock = {x: -width / 2, y: -length / 2, z: 0.0, width: width, depth: length, height: height};
    final allocation:MountHoleErrorAllocation = {
      placementOffsetMm: Unresolved("placementOffsetMm"),
      placementAngleRad: Unresolved("placementAngleRad"),
      assemblyAdjustmentMm: Unresolved("assemblyAdjustmentMm"),
      cureBowMm: Unresolved("cureBowMm"),
      machiningErrorMm: Unresolved("machiningErrorMm"),
      pitchAccumulationMm: Unresolved("pitchAccumulationMm"),
      requiredMarginMm: Unresolved("requiredMarginMm")
    };
    final derived = MountHoleDerivation.derive(stock,
      C45Bright,
      {
        component: rack,
        path: "rack",
        fingerprint: element.fingerprint("rack"),
        placement: pose,
        connectors: element.connectors.map(c -> c.name)
      },
      {
        thread: element.thread,
        clearanceDiameter: element.bore.diameter,
        clearanceReference: element.bore.reference,
        permitted: [TransferAfterCasting],
        allocation: allocation
      });
    final facet = materia.machine.structural.InsertHoles.facet(derived.holes, width, length, height);
    final member = materia.machine.structural.LinearMountSteel.receiver(width, length, height, derived);
    final parts:Array<Part> = [];
    final cache = PosedParts();
    function own(p:Part):Part {
      parts.push(p);
      return p;
    }
    final output = std.process.Environment.variable("LINEAR_MOUNT_EXPORT");
    if (output != null && !std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    final bolts:Array<std.json.JsonValue> = [];
    final contacts:Array<std.json.JsonValue> = [];
    var minimumClearance = Math.POSITIVE_INFINITY;
    {
      defer {
        for (p in parts) p.close();
        cache.close();
      }
      final receiver = own(member.geometry());
      final registry = materia.machine.structural.StructuralComponents.registry();
      final recipe = materia.machine.structural.LinearMountSteel.recipeType();
      final rebuilt = registry.byId(recipe.id).create(member.values());
      check(registry.category(recipe.id) != null && registry.kind(recipe.id) != null,
        "shared receiver recipe is classified");
      check(recipe.key(rebuilt.values()) == recipe.key(member.values()),
        "shared receiver recipe round trips its source drilling");
      check(Math.abs(rebuilt.massProperties().mass - member.massProperties().mass) < 1e-12,
        "rebuild preserves computed steel mass");
      check(!(member is materia.machine.structural.CastInsert), "welded-host receiver is not a cast-in insert");
      var changed = false;
      try member.setMaterial("steel") catch (_:Exception) changed = true;
      check(changed, "C45 thread policy cannot be retained after switching material");
      final assembly = materia.machine.assembly.MachineAssembly();
      assembly.addComponent("receiver", member, F.identity());
      final restored = materia.machine.assembly.MachineAssembly.decode(assembly.encode());
      check(restored.encode() == assembly.encode(),
        "receiver and source drilling round trip through assembly encoding");
      final state = materia.cad.modeling.AssemblyState(assembly.definition());
      final fem = materia.machine.structural.fem.AssemblyFemExport.bodies(assembly, state, ".", _ -> false);
      check(fem.parts.length == 1 && Math.abs(fem.totalMassKg - member.massProperties().mass) < 1e-12,
        "shared receiver mass and inertia enter existing FEM export exactly once");
      if (output != null) {
        std.fs.Files.writeText(output + '/fem-mass.json',
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(fem), "  ")).unwrap();
      }
      final model:materia.machine.structural.LinearMountCompliance.MountComplianceRecord = {
        schema: 1,
        host: "pad",
        element: "rack",
        frame: F.translation(0, 0, 10),
        terms: [{
          name: "receiver-bending",
          members: ["receiver"],
          xMPerN: 1e-8,
          yMPerN: 2e-8,
          zMPerN: 3e-8,
          reference: "deliberate test values; not router design inputs",
          assumed: true
        }]
      };
      final supported = materia.machine.assembly.MachineAssembly();
      final compliant = materia.machine.structural.LinearMountSteel(member.values().setToken("compliance",
        materia.project.CanonicalJson.write(model)));
      supported.addComponent("receiver", compliant, F.translation(10, 20, 30));
      supported.addComponent("pad",
        materia.machine.structural.LinearMountSteel(ComponentValues().setNumber("width", width).setNumber("length",
        length).setNumber("thickness",
        8)),
        F.translation(10, 20, 22));
      supported.addComponent("rack", rack, F.compose(F.translation(10, 20, 30), pose));
      final saved = materia.machine.assembly.MachineAssembly.decode(supported.encode());
      check(saved.encode() == supported.encode(), "compliance recipe survives saved assembly round trip");
      final supportedFem = materia.machine.structural.fem.AssemblyFemExport.bodies(saved,
        materia.cad.modeling.AssemblyState(saved.definition()),
        ".",
        _ -> false);
      check(supportedFem.mounts.length == 1
        && supportedFem.mounts[0].hostId == "pad" && supportedFem.mounts[0].elementId == "rack",
        "FEM discovers mount interface and resolves its real bodies automatically");
      check(Math.abs(supportedFem.mounts[0].frameMm.z - 40) < 1e-9, "exported mount frame follows receiver pose");
      check(Math.abs(supportedFem.mounts[0].stiffnessNPerMLocal.y - 5e7) < 1e-6,
        "export preserves directional flexibility in SI");
      var bodyMass = 0.0;
      for (body in supportedFem.parts) bodyMass += body.massKg;
      check(Math.abs(supportedFem.totalMassKg - bodyMass) < 1e-12 && supportedFem.parts.length == 3,
        "compliance export creates neither duplicate bodies nor additional lumped mass");
      final term = model.terms[0];
      model.terms[0] = {
        name: term.name,
        members: ["missing"],
        xMPerN: term.xMPerN,
        yMPerN: term.yMPerN,
        zMPerN: term.zMPerN,
        reference: term.reference,
        assumed: term.assumed
      };
      final broken = materia.machine.assembly.MachineAssembly();
      broken.addComponent("receiver",
        materia.machine.structural.LinearMountSteel(member.values().setToken("compliance",
        materia.project.CanonicalJson.write(model))));
      broken.addComponent("pad", member);
      broken.addComponent("rack", rack, pose);
      var refused = false;
      try materia.machine.structural.fem.AssemblyFemExport.bodies(broken,
        materia.cad.modeling.AssemblyState(broken.definition()),
        ".",
        _ -> false) catch (_:Exception) refused = true;
      check(refused, "FEM rejects a missing load-path member instead of exporting a hidden rigid support");
      if (output != null) {
        std.fs.Files.writeText(output + '/fem-compliance.json',
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(supportedFem), "  ")).unwrap();
      }

      final placed = own(cache.posed(rack, pose));
      check(receiver.valid() && placed.valid(), "receiver and supplier rack are valid native solids");
      check(Math.abs(placed.distance(receiver) - washer.thickness) < 1e-6,
        "rack stand-off equals actual washer thickness");
      final spacers:Array<Part> = [];
      for (i in 0...derived.holes.length) {
        final hole = derived.holes[i];
        final localSeat = F.compose(element.connectors[i].frame,
          F.translation(0, -element.bore.counterboreDepth, 0));
        final seat = F.compose(pose, localSeat);
        final screw = MountServiceScrews.select("rack/" + hole.id,
          element,
          seat,
          facet.holes[i],
          hole.frame,
          [20, 25, 30, 35]);
        check(screw.length == 25, "real M6x25 fits counterbore, grip, thread, tip gap and back wall");
        final screwPose = F.compose(seat, F.inverse(screw.connector("head").frame));
        final screwBody = own(cache.posed(screw, screwPose));
        final spacer = own(cache.posed(washer, F.translation(hole.frame.x, hole.frame.y, height)));
        spacers.push(spacer);
        final toRack = spacer.distance(placed);
        final toSteel = spacer.distance(receiver);
        check(toRack < 1e-6 && toSteel < 1e-6, "real washer closes both sides of the rack load path");
        bolts.push(materia.project.CanonicalJson.toJsonValue({
          connector: element.connectors[i].name,
          size: "M6",
          lengthMm: screw.length,
          counterboreBearing: F.record(seat),
          washerThicknessMm: washer.thickness
        }));
        contacts.push(materia.project.CanonicalJson.toJsonValue({
          connector: element.connectors[i].name,
          toRackMm: toRack,
          toSteelMm: toSteel
        }));
        if (output != null) {
          screwBody.shape.exportStep(output + '/bolt${i+1}.step');
          spacer.shape.exportStep(output + '/washer${i+1}.step');
        }
      }
      final pinion = materia.machine.motion.transmission.HelicalPinion(ComponentValues().setToken("hand", "left"));
      for (i in 0...9) {
        final station = 25 + i * (rack.spec.lengthMm - 50) / 8;
        final gear = own(cache.posed(pinion,
          F.translation(holeHeight - pinion.pitchDiameter() / 2,
          -rack.spec.lengthMm / 2 + station,
          height + washer.thickness - (pinion.n("faceWidth") - rack.spec.faceWidthMm) / 2),
          Envelope));
        var gap = gear.distance(receiver);
        for (spacer in spacers) gap = Math.min(gap, gear.distance(spacer));
        check(gap >= 0.5, "pinion conservative envelope clears receiver and support hardware");
        minimumClearance = Math.min(minimumClearance, gap);
        if (output != null && i == 4) gear.shape.exportStep(output + '/pinion-envelope.step');
      }
      // Thin backing route: real through clearance, washer and nut; no blind tap.
      final rail = materia.machine.motion.LinearRail.metric("HGH25CA", 400, materia.machine.motion.LinearRail.NOMINAL);
      final railElement = MountedElement.of(rail);
      final backingThickness = 8.0;
      final railPose = materia.machine.assembly.AxisBuilder.orient(0,
        -200,
        backingThickness + rail.spec.railHeight,
        [0.0, 0, 1],
        [0.0, 1, 0]);
      final backing = materia.machine.structural.SeatedPlate("TEST-THIN-BACKING", 40, 440, backingThickness,
        "thin backing fixture",
        [{name: "rail", frame: F.identity(), holes: rail.mountingConnectors().map(c -> {
          final p = F.compose(railPose,
            c.frame);
          return {x: p.x, y: p.y, diameter: 7.0};
        })}], {material: "steel"});
      final backingBody = own(backing.geometry());
      final railBody = own(cache.posed(rail, railPose));
      check(backingBody.distance(railBody) < 1e-6, "thin backing retains the rail datum and real base contact");
      for (c in railElement.connectors) {
        final railSeat = F.compose(railPose,
          F.compose(c.frame, F.translation(0, -railElement.bore.counterboreDepth, 0)));
        final stack = materia.machine.structural.MountThroughBolts.select(c.name,
          railElement,
          railSeat,
          materia.assembly.AssemblyFrames.axial(railSeat.x, railSeat.y, 0),
          [20, 25, 30, 35, 40]);
        final w = own(cache.posed(stack.washer, stack.washerPose));
        final n = own(cache.posed(stack.nut, stack.nutPose));
        check(w.distance(backingBody) < 1e-6 && w.distance(n) < 1e-6, "nut and washer close the backing load path");
        check(stack.projectionMm >= 2 * stack.screw.thread.pitch - 1e-6,
          "two pitches project beyond the fully engaged nut");
        check(stack.screw.length - stack.screw.threadLength <= stack.gripMm + stack.washer.thickness + 1e-6,
          "unthreaded shank stays outside the nut");
      }
      if (output != null) {
        receiver.shape.exportStep(output + '/receiver.step');
        placed.shape.exportStep(output + '/rack.step');
        std.fs.Files.writeText(output + '/contact.json',
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
            reviewOnly: true,
            scope: "One sourced 500 mm section; no host brackets, adjustment bar, joints, replication, modes or fatigue qualified",
            rackDesignation: rack.spec.designation,
            sourceFingerprint: element.fingerprint("rack"),
            receiverMm: stock,
            receiverMaterial: "C45; engineering plate dimensions",
            receiverMassKg: receiver.volume() * 7850e-9,
            minimumPinionClearanceMm: minimumClearance,
            bolts: bolts,
            contacts: contacts
          }),
          "  ")).unwrap();
      }
    }
    println('LinearMountContactTests: $count assertions passed; minimum pinion/receiver clearance $minimumClearance mm');
  }
}
