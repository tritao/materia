import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.LinearMountReplication;
import materia.machine.structural.LinearMountSteel;
import materia.machine.structural.MountHoleDerivation;
import materia.machine.structural.MountServiceScrews;
import materia.machine.structural.MountThroughBolts;
import materia.machine.structural.MountedElement;

/** Review assembly only; frozen router remains untouched. Shared stock, source
 * holes, real hardware and assumed replication all retain their own identities. */
class LinearMountAssemblyTests {
  static var checks = 0;
  static function check(ok:Bool, text:String):Void {
    checks++;
    if (!ok) throw text;
  }
  public static function main():Void {
    final rack = materia.machine.motion.transmission.GearRack.catalogue("29-15-055");
    final source = MountedElement.of(rack);
    final washer = materia.machine.standard.FlatWasher.metric("M6");
    final height = 22.0;
    final thickness = 20.0;
    final length = 540.0;
    final radius = 50 / Math.PI;
    final back = 58 - radius - rack.spec.pitchHeightMm;
    final centre = back + rack.spec.holeHeightMm;
    final foot = centre - height / 2 - 12;
    final rackPose = F.fromRotationMatrix(rack.spec.pitchHeightMm - rack.spec.holeHeightMm,
      250,
      thickness + washer.thickness + rack.spec.faceWidthMm,
      [0, 1, 0, 0, 0, -1, -1, 0, 0]);
    final stock = {x: -height / 2, y: -length / 2, z: 0.0, width: height, depth: length, height: thickness};
    final u = materia.casting.CastingInput.Unresolved("Study placement/transfer accuracy not measured");
    final allocation:materia.machine.structural.InsertMountPattern.MountHoleErrorAllocation = {
      placementOffsetMm: u,
      placementAngleRad: u,
      assemblyAdjustmentMm: u,
      cureBowMm: u,
      machiningErrorMm: u,
      pitchAccumulationMm: u,
      requiredMarginMm: u
    };
    final derived = MountHoleDerivation.derive(stock,
      C45Bright,
      {
        component: rack,
        path: "rack",
        fingerprint: source.fingerprint("rack"),
        placement: rackPose,
        connectors: source.connectors.map(c -> c.name)
      },
      {
        thread: source.thread,
        clearanceDiameter: source.bore.diameter,
        clearanceReference: source.bore.reference,
        permitted: [TransferAfterCasting],
        allocation: allocation
      });
    final stations = derived.holes.map(h -> h.frame.y);
    final anchors:Array<Float> = [];
    std.Comparison.sort(stations);
    for (i in 0...stations.length - 1) anchors.push((stations[i] + stations[i + 1]) / 2);
    final holes = derived.holes.copy();
    for (i in 0...anchors.length) {
      final baseH = InsertHoles.records(InsertHoles.through(7, foot))[0];
      holes.push({
        id: 'anchor${i+1}',
        frame: F.fromRotationMatrix(-height / 2, anchors[i], 31.1, [0, 0, -1, 0, 1, 0, 1, 0, 0]),
        diameter: baseH.diameter,
        depth: baseH.depth,
        extent: baseH.extent,
        thread: baseH.thread,
        tapDrill: baseH.tapDrill,
        threadDepth: baseH.threadDepth,
        clearanceDiameter: baseH.clearanceDiameter,
        counterbore: {diameter: 11, depth: 6},
        relief: baseH.relief,
        limits: baseH.limits
      });
    }
    final thread4 = materia.machine.standard.FastenerThreads.coarse(4).mating();
    for (i in 0...stations.length) {
      final baseH = InsertHoles.records(InsertHoles.tappedThrough(InsertHoles.metricThread(thread4), foot))[0];
      holes.push({
        id: 'push${i+1}',
        frame: F.fromRotationMatrix(-height / 2 - foot, stations[i], 31.1, [0, 0, 1, 0, 1, 0, -1, 0, 0]),
        diameter: baseH.diameter,
        depth: baseH.depth,
        extent: baseH.extent,
        thread: baseH.thread,
        tapDrill: baseH.tapDrill,
        threadDepth: baseH.threadDepth,
        clearanceDiameter: baseH.clearanceDiameter,
        counterbore: baseH.counterbore,
        relief: baseH.relief,
        limits: baseH.limits
      });
    }
    final member = LinearMountSteel(LinearMountSteel.receiver(height, length, thickness,
      derived).values().setNumber("flangeWidth",
      44.9).setNumber("flangeThickness",
      foot).setToken("holes",
      InsertHoles.fromNeutral(holes)));
    final assembly = materia.machine.assembly.MachineAssembly();
    assembly.addComponent("receiver", member);
    assembly.addComponent("rack", rack, rackPose);
    // One 140 mm replicated datum covers the rail and outward rack support.
    final rail = materia.machine.motion.LinearRail.metric("HGH25CA", 400, materia.machine.motion.LinearRail.NOMINAL);
    // The source pinion pose is its axial face start, not its centre.
    final pinion = materia.machine.motion.transmission.HelicalPinion(ComponentValues().setToken("hand", "left"));
    final pinionWidth = pinion.n("faceWidth");
    final pinionFaceStart = thickness + washer.thickness + (rack.spec.faceWidthMm - pinionWidth) / 2;
    final pinionAxialCentre = pinionFaceStart + pinionWidth / 2;
    final railWidthCoordinate = pinionAxialCentre - 60;
    final padWidthCoordinate = railWidthCoordinate + 20;
    final anchorPadX = pinionAxialCentre - padWidthCoordinate;
    check(Math.abs(railWidthCoordinate + 28.9) < 1e-9, "rail datum is anchored to the pinion axial centre");
    final railPose = materia.machine.assembly.AxisBuilder.orient(
      -centre + 12 + rail.spec.railHeight,
      -200,
      railWidthCoordinate,
      [1.0, 0, 0],
      [0.0, 1, 0]);
    final padHoles:Array<materia.casting.InsertHole> = [];
    final layerHoles:Array<materia.casting.InsertHole> = [];
    function clearance(id:String, x:Float, y:Float, d:Float):Void {
      for (pair in [{depth: 8.0, rows: padHoles}, {depth: 4.0, rows: layerHoles}]) {
        final baseH = InsertHoles.records(InsertHoles.through(d, pair.depth))[0];
        pair.rows.push({
          id: id,
          frame: AssemblyFrame(x, y, baseH.frame.z, baseH.frame.qx, baseH.frame.qy, baseH.frame.qz, baseH.frame.qw),
          diameter: baseH.diameter,
          depth: baseH.depth,
          extent: baseH.extent,
          thread: baseH.thread,
          tapDrill: baseH.tapDrill,
          threadDepth: baseH.threadDepth,
          clearanceDiameter: baseH.clearanceDiameter,
          counterbore: baseH.counterbore,
          relief: baseH.relief,
          limits: baseH.limits
        });
      }
    }
    for (i in 0...anchors.length) clearance('anchor${i+1}', anchorPadX, -anchors[i], 7);
    for (i in 0...stations.length) clearance('push-access${i+1}', anchorPadX, -stations[i], 3.5);
    for (c in rail.mountingConnectors()) {
      final p = F.compose(railPose, c.frame);
      clearance('rail-' + c.name, -20, -p.y, 7);
    }
    final padPose = F.fromRotationMatrix(-centre, 0, padWidthCoordinate, [0, 0, 1, 0, -1, 0, 1, 0, 0]);
    final layerPose = F.compose(padPose, F.translation(0, 0, 8));
    final pad = LinearMountSteel(ComponentValues().setNumber("width", 140).setNumber("length",
      length).setNumber("thickness",
      8).setToken("stock",
      "weldable-mild-steel").setToken("role",
      "host-pad").setToken("holes",
      InsertHoles.fromNeutral(padHoles)));
    final layer = LinearMountReplication(ComponentValues().setNumber("width",
      140).setNumber("length", length).setNumber("thickness",
      4).setToken("holes",
      InsertHoles.fromNeutral(layerHoles)));
    assembly.addComponent("pad", pad, padPose);
    assembly.addComponent("replication", layer, layerPose);
    assembly.addComponent("rail", rail, railPose);
    final parts:Array<Part> = [];
    final cache = materia.machine.assembly.PosedParts();
    function own(p:Part):Part {
      parts.push(p);
      return p;
    }
    function placed(c:MachineComponent,
        p:AssemblyFrame):Part return own(cache.posed(c, p));
    function clear(a:Part, b:Part, text:String):Void {
      final common = own(a.intersect(b));
      check(common.volume() < 1e-7, text);
    }
    final output = std.process.Environment.variable("LINEAR_MOUNT_EXPORT");
    if (output != null && !std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    final selected:Array<std.json.JsonValue> = [];
    {
      defer {
        for (p in parts) p.close();
        cache.close();
      }
      final receiverBody = placed(member,
        F.identity());
      final rackBody = placed(rack, rackPose);
      final padBody = placed(pad, padPose);
      final layerBody = placed(layer,
        layerPose);
      final railBody = placed(rail, railPose);
      check(receiverBody.valid() && receiverBody.solidCount() == 1,
        "receiver, integral adjustment bar and foot form one solid");
      check(receiverBody.distance(layerBody) < 1e-6 && layerBody.distance(padBody) < 1e-6,
        "rack support bears on the actual shared replicated datum");
      check(railBody.distance(layerBody) < 1e-6, "master rail uses the same datum");
      clear(receiverBody, rackBody, "receiver clears the rack apart from stand-off washers");
      final sourceFacet = InsertHoles.facet(holes, height, length, thickness);
      for (i in 0...derived.holes.length) {
        final h = derived.holes[i];
        final seat = F.compose(rackPose,
          F.compose(source.connectors[i].frame, F.translation(0, -source.bore.counterboreDepth, 0)));
        final bolt = MountServiceScrews.select(h.id, source, seat, sourceFacet.holes[i], h.frame, [20, 25, 30]);
        final boltPose = F.compose(seat, F.inverse(bolt.connector("head").frame));
        final spacerPose = F.translation(h.frame.x, h.frame.y, thickness);
        final spacerBody = placed(washer, spacerPose);
        check(spacerBody.distance(receiverBody) < 1e-6 && spacerBody.distance(rackBody) < 1e-6,
          "rack stand-off washer closes both physical contacts");
        assembly.addComponent('rack-bolt${i+1}', bolt, boltPose);
        assembly.addComponent('rack-spacer${i+1}', washer, spacerPose);
      }
      final ids = [for (i in 0...anchors.length) 'hole-anchor${i+1}'];
      final footElement = MountedElement(member,
        ids.map(id -> member.connector(id)),
        {
          diameter: 7,
          counterboreDiameter: 11,
          counterboreDepth: 6,
          reference: "Engineering foot clearance/counterbore; source geometry in receiver recipe"
        },
        source.thread);
      for (i in 0...anchors.length) {
        final connector = member.connector(ids[i]);
        final seat = F.compose(connector.frame, F.translation(0, -6, 0));
        final bolt = MountThroughBolts.select(ids[i],
          footElement,
          seat,
          F.alongY(-centre, anchors[i], 31.1, 1, 0, 0),
          [20, 25, 30]);
        final boltBody = placed(bolt.screw,
          bolt.screwPose);
        final nutBody = placed(bolt.nut, bolt.nutPose);
        final washerBody = placed(bolt.washer,
          bolt.washerPose);
        clear(boltBody, padBody, "foot bolt clears the welded-pad drilling");
        clear(boltBody, receiverBody, "foot bolt seats in its real counterbore");
        check(nutBody.distance(washerBody) < 1e-6 && washerBody.distance(padBody) < 1e-6,
          "outboard nut bears on the welded pad without an inaccessible tube nut");
        assembly.addComponent('anchor-bolt${i+1}', bolt.screw, bolt.screwPose);
        assembly.addComponent('anchor-nut${i+1}', bolt.nut, bolt.nutPose);
        assembly.addComponent('anchor-washer${i+1}', bolt.washer, bolt.washerPose);
        selected.push(materia.project.CanonicalJson.toJsonValue({
          connector: ids[i],
          lengthMm: bolt.screw.length,
          gripMm: bolt.gripMm,
          projectionMm: bolt.projectionMm
        }));
      }
      for (i in 0...stations.length) {
        final screw = materia.machine.standard.SocketSetScrew.forThread(thread4.mating(), 12);
        final pose = F.fromRotationMatrix(-20, stations[i], 31.1, [0, 0, -1, 0, 1, 0, 1, 0, 0]);
        final tip = F.compose(pose, screw.connector("tip").frame);
        final body = placed(screw, pose);
        check(Math.abs(tip.x + 8) < 1e-8, "adjuster tip sets the actual rack back rather than a fixed lip");
        check(body.distance(rackBody) < 1e-6, "real adjuster reaches the rack back");
        assembly.addComponent('adjuster${i+1}', screw, pose);
        final keyPose = F.fromRotationMatrix(-20, stations[i], 31.1, [0, 0, -1, 0, 1, 0, 1, 0, 0]);
        final keyBody =
          own(PartRecordings.evaluate(b -> b.placeFrame(b.extrude(b.polygon(materia.cad.modeling.Polygon.regular(6,
          1.9)), 80), keyPose)));
        clear(keyBody, padBody, "adjuster key passes the real outboard pad opening");
        clear(keyBody, layerBody, "adjuster key passes the replicated datum opening");
      }
      for (i in 0...9) {
        final gear = own(cache.posed(pinion,
          F.translation(rack.spec.pitchHeightMm - rack.spec.holeHeightMm + radius, -225 + i * 56.25, pinionFaceStart),
          Envelope));
        check(gear.distance(receiverBody) >= 1.0, "pinion envelope clears complete receiver/foot");
      }
      final block = materia.machine.motion.LinearRailBlock.metric("HGH25CA",
        materia.machine.motion.LinearRailBlock.NOMINAL);
      for (i in 0...9) {
        final pose = materia.machine.assembly.AxisBuilder.orient(
          -centre + 12 + rail.spec.railHeight,
          -200 + i * 50,
          railWidthCoordinate,
          [1.0, 0, 0],
          [0.0, 1, 0]);
        final body = placed(block, pose);
        check(body.distance(receiverBody) > 1, "guide block sweep clears outboard foot");
      }
      final reload = materia.machine.assembly.MachineAssembly.decode(assembly.encode());
      check(reload.encode() == assembly.encode(),
        "physical support and all catalogue hardware survive saved assembly reload");
      final fem = materia.machine.structural.fem.AssemblyFemExport.bodies(reload,
        materia.cad.modeling.AssemblyState(reload.definition()),
        ".",
        _ -> false);
      var mass = 0.0;
      for (m in assembly.components()) mass += m.component.massProperties().mass;
      check(Math.abs(fem.totalMassKg - mass) < 1e-10, "all physical mount members enter FEM mass once");
      if (output != null) {
        receiverBody.shape.exportStep(output + "/receiver.step");
        padBody.shape.exportStep(output + "/pad.step");
        layerBody.shape.exportStep(output + "/replication.step");
        std.fs.Files.writeText(output + "/assembly.json", assembly.encode()).unwrap();
        std.fs.Files.writeText(output + "/mass.json",
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(fem), "  ")).unwrap();
        std.fs.Files.writeText(output + "/geometry.json",
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
            reviewOnly: true,
            sourceRack: rack.spec.designation,
            lengthMm: length,
            footMm: foot,
            receiverHeightMm: height,
            receiverThicknessMm: thickness,
            flangeWidthMm: 44.9,
            anchors: selected,
            datumMm: {
              carrier: 12,
              rackBack: back,
              pinionCentre: 58,
              pinionAxialCentre: pinionAxialCentre,
              railWidth: railWidthCoordinate,
              padWidth: padWidthCoordinate
            },
            limitations: [
              "Local 500 mm rack/400 mm rail fixture; not a complete router clearance sweep",
              "Assumed replication product/creep unresolved",
              "Welded pad/tube load and fatigue qualification pending",
              "Nominal guide block used; supplier sweep still required",
              "No new SR-D3 pass"
            ]
          }),
          "  ")).unwrap();
      }
    }
    println('LinearMountAssemblyTests: $checks assertions passed');
  }
}
