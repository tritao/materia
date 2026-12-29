package materia.machine.structural;

import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.RackMesh;
import materia.machine.assembly.RackMount;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.assembly.RackMount.RackContactLink;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachinedPlate;
import materia.machine.motion.transmission.GearRackRun;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.standard.FastenerThreads;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.standard.SocketSetScrew;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertHole;

typedef RackConnectionResult = {
  var bearingMPa:Float;
  var netMPa:Float;
  var webBendingMPa:Float;
  var boltTensionN:Float;
  var boltTensionCapacityN:Float;
  var slipDemandN:Float;
  var slipCapacityN:Float;
  var washerBearingMPa:Float;
  var washerBearingLimitMPa:Float;
  var punchingDemandN:Float;
  var punchingCapacityN:Float;
  var boltInteraction:Float;
  var baseTearoutCapacityN:Float;
  var baseBearingMPa:Float;
  var webThreadEngagementMm:Float;
  var webThreadStrippingCapacityN:Float;
  var pass:Bool;
}

typedef RackConnectionScreen = {
  var id:String;
  var loadsN:{tangential:Float, radial:Float, axial:Float};
  var result:RackConnectionResult;
}

typedef LinearRackDriveSpec = {
  axis:AxisSpec,
  direction:Array<Float>,
  pinion:MachineComponent,
  pinionPose:AssemblyFrame,
  rack:GearRackRun,
  rackId:String
}

typedef LinearRackHostSpec = {
  host:String,
  tubeId:String,
  hostFace:AssemblyFrame,
  serviceFace:AssemblyFrame
}

/** Physical welded-host rack mount, assembled from the shared RM2 steel,
 * replication and source-hole derivation. Dimensions are engineering inputs.
 * Host face is explicit; this factory never guesses a side from a bounding box. */
class LinearRackMount {
  public final receiverFrames:Array<AssemblyFrame>;
  public final connectionScreens:Array<RackConnectionScreen>;
  function new(public final mount:RackMount, public final members:Array<String>, frames:Array<AssemblyFrame>,
      screens:Array<RackConnectionScreen>) {
    receiverFrames = frames;
    connectionScreens = screens;
  }
  static function hole(id:String, diameter:Float, depth:Float, frame:AssemblyFrame):InsertHole {
    final h = InsertHoles.records(InsertHoles.through(diameter, depth))[0];
    return {
      id: id,
      frame: frame,
      diameter: h.diameter,
      depth: h.depth,
      extent: h.extent,
      thread: h.thread,
      tapDrill: h.tapDrill,
      threadDepth: h.threadDepth,
      clearanceDiameter: h.clearanceDiameter,
      counterbore: h.counterbore,
      relief: h.relief,
      limits: h.limits
    };
  }
  public static function build(builder:AxisBuilder,
      id:String,
      drive:LinearRackDriveSpec,
      hostSpec:LinearRackHostSpec):LinearRackMount {
    final axis = drive.axis;
    final direction = drive.direction;
    final pinion = drive.pinion;
    final pinionPose = drive.pinionPose;
    final rack = drive.rack;
    final rackId = drive.rackId;
    final host = hostSpec.host;
    final tubeId = hostSpec.tubeId;
    final hostFace = hostSpec.hostFace;
    final serviceFace = hostSpec.serviceFace;
    RackGeometry.relation(pinion, rack, 1);
    final up = F.transformVector(hostFace, 0, 1, 0);
    final wheel = RackGeometry.pinion(pinion);
    final upArray = [up.x, up.y, up.z];
    final backDistance = wheel.diameter / 2 + rack.section.spec.pitchHeightMm;
    final datum = AxisBuilder.orient(pinionPose.x - backDistance * up.x,
      pinionPose.y - backDistance * up.y,
      pinionPose.z - backDistance * up.z,
      upArray,
      direction);
    final tube = builder.component(tubeId) as? RectTubeMember
      ?? throw Exception("Rack cleats require an explicit RHS host");
    final tubeDrilling = tube.drilling.copy();
    var padDrilling:Array<InsertHole> = [];
    var pad:Null<MachinedPlate> = null;
    if (host != tubeId) {
      final hostPad = builder.component(host) as? MachinedPlate
        ?? throw Exception("Rack pad must be explicit plate stock");
      pad = hostPad;
      if (hostPad is MountDrilledPlate) padDrilling = hostPad.holes();
    }
    final tentative = RackMesh.layout(axis, direction, pinion, pinionPose, datum, rack).pose;
    final tubeInverse = F.inverse(builder.zeroPose(tubeId));
    // The caller owns the accessible side: +Z points into the RHS and +Y
    // along its length. A service face is never inferred from a box.
    final serviceLocal = F.compose(tubeInverse, serviceFace);
    final serviceNormal = F.transformVector(serviceLocal, 0, 0, 1);
    final serviceAlong = F.transformVector(serviceFace, 0, 1, 0);
    if (Math.abs(Math.abs(serviceLocal.x) - tube.profile.width / 2) > 1e-6
      || Math.abs(serviceLocal.y) > 1e-6 || Math.abs(serviceNormal.x + serviceLocal.x / (tube.profile.width / 2)) > 1e-6
      || Math.abs(serviceNormal.y) + Math.abs(serviceNormal.z) > 1e-6 || Math.abs(serviceAlong.x
      - direction[0]) + Math.abs(serviceAlong.y - direction[1]) + Math.abs(serviceAlong.z - direction[2])
      > 1e-6) {
      throw "Rack service face must be the declared neutral-height RHS side, inward and along travel";
    }
    final first = F.transformPoint(F.compose(tubeInverse, tentative), 0, 0, 0);
    final last = F.transformPoint(F.compose(tubeInverse, tentative), 0, 0, rack.length);
    final tubeDirection = F.transformVector(tubeInverse, direction[0], direction[1], direction[2]);
    if (Math.abs(tubeDirection.z - 1) > 1e-9) throw "Rack mount requires host length along positive axis travel";
    // Retain the conservative 29 mm host end margin of the prototype;
    // the outer base bolt is 12 mm inboard from each rack end. Service
    // entry is now at section centre on the declared side face.
    final pitch = Math.PI * wheel.moduleSize;
    final low = Math.ceil((17 - Math.min(first.z, last.z)) / pitch) * pitch;
    final high = Math.floor((tube.length - 17 - Math.max(first.z, last.z)) / pitch) * pitch;
    if (low > high) throw "Rack sections and end anchors cannot fit the declared tube";
    final phaseOffset = Math.max(low, Math.min(0, high));
    final placed = RackMesh.layout(axis, direction, pinion, pinionPose, datum, rack, phaseOffset).pose;
    if (pad != null) {
      final padInverse = F.inverse(builder.zeroPose(host));
      final p0 = F.transformPoint(F.compose(padInverse, placed), 0, 0, 0);
      final p1 = F.transformPoint(F.compose(padInverse, placed),
        0,
        0,
        rack.length);
      // Extend only mounting stock, preserving its centre/height and every
      // rail datum. Frame tubes are not lengthened to accommodate racks.
      final depth = 5 * Math.ceil(Math.max(pad.depth, 2 * (Math.max(Math.abs(p0.y), Math.abs(p1.y)) + 2)) / 5);
      if (depth > pad.depth) {
        final widened = MachinedPlate(pad.drawingNumber,
          "extended rail/rack datum pad",
          pad.width,
          depth,
          pad.height);
        widened.setMaterial(pad.materialSpec());
        pad = widened;
      }
    }
    final source = MountedElement.of(rack);
    final length = rack.section.spec.lengthMm;
    // Independent receivers must not butt into a tolerance-dependent
    // load path. The sourced racks retain their 500 mm joint pitch;
    // finished receiver stock stops 1 mm short at each end.
    final receiverLength = length - 2;
    if (rackId == null
      || rackId.trim() == "") {
      throw "Rack support requires the installed rack occurrence identity";
    }
    if (length != 500) throw "This five-cleat layout requires 500 mm source sections";
    final washer = FlatWasher.metric("M6");
    final members:Array<String> = [];
    final links:Array<RackContactLink> = [];
    final frames:Array<AssemblyFrame> = [];
    final screens:Array<RackConnectionScreen> = [];
    final parents:Map<String, String> = [];
    function attach(name:String, part:MachineComponent, pose:AssemblyFrame, parent:String):Void {
      builder.place(name, part, pose);
      members.push(name);
      parents.set(name, parent);
    }
    final unknown =
      materia.casting.CastingInput.Unresolved("Transfer drill after alignment; measured fabrication error pending");
    final allocation:materia.machine.structural.InsertMountPattern.MountHoleErrorAllocation = {
      placementOffsetMm: unknown,
      placementAngleRad: unknown,
      assemblyAdjustmentMm: unknown,
      cureBowMm: unknown,
      machiningErrorMm: unknown,
      pitchAccumulationMm: unknown,
      requiredMarginMm: unknown
    };
    for (sectionIndex in 0...rack.count) {
      final prefix = id + 'Section${sectionIndex+1}';
      final sectionPose = F.compose(placed,
        F.translation(0, 0, sectionIndex * length));
      final localRack = F.fromRotationMatrix(rack.section.spec.pitchHeightMm - rack.section.spec.holeHeightMm,
        length / 2,
        18 + 2 * washer.thickness + rack.section.spec.faceWidthMm,
        [0, 1, 0, 0, 0, -1, -1, 0, 0]);
      final frame = F.compose(sectionPose, F.inverse(localRack));
      frames.push(frame);
      final localRun = F.compose(F.inverse(frame), placed);
      final sectionConnectors = source.connectors.filter(c -> c.name.startsWith('section${sectionIndex+1}-'));
      // Section translation is along the receiver's Y axis. Use the first
      // section frame for the common transverse height, avoiding cancellation
      // from a large along-axis translation in later sections.
      final hostLocal = F.transformPoint(F.inverse(F.compose(placed, F.inverse(localRack))),
        hostFace.x + 4 * up.x,
        hostFace.y + 4 * up.y,
        hostFace.z + 4 * up.z);
      final baseX = hostLocal.x;
      final cleatHeight = 13 - baseX;
      final derived = MountHoleDerivation.derive({
        x: -13.0,
        y: -receiverLength / 2,
        z: 0.0,
        width: 26.0,
        depth: receiverLength,
        height: 18.0
      },
        C45Bright,
        {
          component: rack,
          path: rackId,
          fingerprint: source.fingerprint(rackId),
          placement: localRun,
          connectors: sectionConnectors.map(c -> c.name)
        },
        {
          thread: source.thread,
          clearanceDiameter: source.bore.diameter,
          clearanceReference: source.bore.reference,
          permitted: [TransferAfterCasting],
          allocation: allocation
        });
      final holes = derived.holes.copy();
      final anchors = [-220.0, -125.0, 0.0, 125.0, 220.0];
      final locating:Array<{frame:AssemblyFrame, id:String}> = [];
      if (rack.finishPinDiameter > 0) {
        for (pin in 1...3) {
          final sourceConnector = 'section${sectionIndex+1}-pinPilot$pin';
          final connector = F.compose(localRun, rack.connector(sourceConnector).frame);
          final normal = F.transformVector(connector, 0, 1, 0);
          if (Math.abs(normal.x) + Math.abs(normal.y) > 1e-8
            || Math.abs(normal.z - 1) > 1e-8) {
            throw "Rack pilot is not normal to its receiver";
          }
          final entry = F.fromRotationMatrix(connector.x, connector.y, 18, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
          final h = hole('locating-' + sourceConnector, rack.finishPinDiameter, 11, entry);
          holes.push({
            id: h.id,
            frame: h.frame,
            diameter: h.diameter,
            depth: h.depth,
            extent: Blind,
            thread: h.thread,
            tapDrill: h.tapDrill,
            threadDepth: h.threadDepth,
            clearanceDiameter: h.clearanceDiameter,
            counterbore: h.counterbore,
            relief: h.relief,
            limits: h.limits
          });
          locating.push({frame: connector, id: 'LocatingPin$pin'});
        }
      }
      for (i in 0...anchors.length) {
        for (y in [-14.0, 14.0]) {
          final h =
            InsertHoles.records(InsertHoles.tappedBlind(InsertHoles.metricThread(FastenerThreads.coarse(6).mating()),
            18))[0];
          holes.push({
            id: 'anchor${i+1}-' + y,
            frame: F.translation(3, anchors[i] + y, 0),
            diameter: h.diameter,
            depth: h.depth,
            extent: h.extent,
            thread: h.thread,
            tapDrill: h.tapDrill,
            threadDepth: h.threadDepth,
            clearanceDiameter: h.clearanceDiameter,
            counterbore: h.counterbore,
            relief: h.relief,
            limits: h.limits
          });
        }
      }
      // The adjustment bar is machined integrally with the receiver.
      // It stays 5 mm below the rack back; only the push screws touch the
      // rack. It is not a fixed locating lip. No hidden nuts occupy the pad.
      for (y in derived.holes.map(h -> h.frame.y)) {
        final h =
          InsertHoles.records(InsertHoles.tappedThrough(InsertHoles.metricThread(FastenerThreads.coarse(4).mating()),
          6))[0];
        holes.push({
          id: "push-" + y,
          frame: F.fromRotationMatrix(-19, y, 29.1, [0, 0, 1, 0, 1, 0, -1, 0, 0]),
          diameter: h.diameter,
          depth: h.depth,
          extent: h.extent,
          thread: h.thread,
          tapDrill: h.tapDrill,
          threadDepth: h.threadDepth,
          clearanceDiameter: h.clearanceDiameter,
          counterbore: h.counterbore,
          relief: h.relief,
          limits: h.limits
        });
      }
      // Source pilots cannot be silently crowded by the cleat screws.
      // This drove the web pair out to +/-14 mm. Keep at least 4 mm of
      // finished steel between every pair of axial bores/major threads.
      for (a in 0...holes.length) {
        for (b in a + 1...holes.length) {
          final holeA = holes[a];
          final second = holes[b];
          final fa = F.transformVector(holeA.frame, 0, 0, 1);
          final fb = F.transformVector(second.frame,
            0,
            0,
            1);
          if (Math.abs(fa.z) < 0.999 || Math.abs(fb.z) < 0.999) continue;
          final firstThread = holeA.thread;
          final secondThread = second.thread;
          final ra = (firstThread?.majorDiameter ?? holeA.diameter) / 2;
          final rb = (secondThread?.majorDiameter ?? second.diameter) / 2;
          if (Math.sqrt(Math.pow(holeA.frame.x - second.frame.x, 2) + Math.pow(holeA.frame.y - second.frame.y,
            2)) < ra + rb + 4) {
            throw "Receiver bores violate the 4 mm net-ligament rule: " + holeA.id + " / " + second.id;
          }
        }
      }
      final receiver = LinearMountSteel(LinearMountSteel.receiver(26, receiverLength, 18,
        derived).values().setNumber("flangeWidth",
        36.6).setNumber("flangeThickness",
        6).setToken("holes",
        InsertHoles.fromNeutral(holes)).setToken("partId", prefix + "Receiver"));
      final receiverId = prefix + "Receiver";
      attach(receiverId, receiver, frame, prefix + "Cleat1");
      // One side-wall window per section. Feed the covered cassettes
      // end-first, turn at the tube's neutral height, slide at most 220 mm
      // and lift with guide rods/magnet. Legs below the tube cannot block
      // this route; no underside socket windows are needed with cages.
      final serviceCentre = F.transformPoint(F.inverse(serviceFace), frame.x, frame.y, frame.z);
      final window = F.compose(tubeInverse, F.compose(serviceFace, F.translation(0, serviceCentre.y, 0)));
      tubeDrilling.push(hole(prefix + "-cassette-entry", 24, tube.profile.wall, window));
      for (pin in locating) {
        // 6 h6 ground C45 pin; match-ream both parts to 6 H7 only after
        // push-screw adjustment and joint-gauge pitch setting. It is a
        // locating fit, not credited with carrying the cutting load.
        final start = pin.frame;
        final pinAxis = F.transformVector(start, 0, -1, 0);
        final pinLength = 30.0;
        final engagement = pinLength - rack.section.spec.faceWidthMm - 2 * washer.thickness;
        if (engagement < 6
          || engagement > 9) {
          throw "Rack locating pin lacks receiver engagement or blind-tip clearance";
        }
        attach(prefix + pin.id,
          materia.machine.motion.SteppedShaft([{diameter: 6.0, length: pinLength}]),
          F.compose(frame,
          AxisBuilder.orient(start.x, start.y, start.z, [0.0, 1, 0], [pinAxis.x, pinAxis.y, pinAxis.z])),
          receiverId);
      }
      for (index in 0...derived.holes.length) {
        attach(prefix + "Push" + (index + 1),
          SocketSetScrew.forThread(FastenerThreads.coarse(4), 12),
          F.compose(frame, AxisBuilder.orient(-20, derived.holes[index].frame.y, 29.1, [0.0, 1, 0], [-1.0, 0, 0])),
          receiverId);
      }
      // x in this frame is radial up, z is outward from the receiver.
      for (i in 0...derived.holes.length) {
        final h = derived.holes[i];
        final seat = F.compose(localRun,
          F.compose(sectionConnectors[i].frame, F.translation(0, -source.bore.counterboreDepth, 0)));
        final screw = MountServiceScrews.select(h.id,
          source,
          seat,
          InsertHoles.facet(holes, 26, receiverLength, 18).holes[i],
          h.frame,
          [20, 25, 30]);
        final screwFrame = F.compose(frame, F.compose(seat, F.inverse(screw.connector("head").frame)));
        // Two sourced 1.6 mm washers retain the pitch/mesh plane while
        // opening the old 1.1 mm pinion-face clearance to 2.7 mm.
        final spacer = prefix + 'Spacer${i+1}';
        final inner = spacer + "Inner";
        attach(inner, washer, F.compose(frame, F.translation(h.frame.x, h.frame.y, 18)), receiverId);
        attach(spacer, washer, F.compose(frame, F.translation(h.frame.x, h.frame.y, 18 + washer.thickness)), inner);
        attach(prefix + 'RackBolt${i+1}', screw, screwFrame, receiverId);
        links.push({first: "$rack", second: spacer});
        links.push({first: spacer, second: inner});
        links.push({first: inner, second: receiverId});
      }
      for (i in 0...anchors.length) {
        final localCleat = LinearMountCleat(ComponentValues().setNumber("height", cleatHeight).setToken("endBias",
          if (i == 0) "front" else if (i == anchors.length - 1) "back" else "middle"));
        final cleatId = prefix + 'Cleat${i+1}';
        final screen = localCleat.connection(1000, 400, 400);
        screens.push({id: cleatId, loadsN: {tangential: 1000, radial: 400, axial: 400}, result: screen});
        if (!screen.pass) throw "Rack cleat connection fails the stated envelope: " + cleatId;
        final local = F.fromRotationMatrix(baseX, anchors[i], 0, [0, 0, 1, 0, 1, 0, -1, 0, 0]);
        final cleatFrame = F.compose(frame,
          local);
        attach(cleatId, localCleat, cleatFrame, cleatId + "Replication");
        final layerId = cleatId + "Replication";
        attach(layerId,
          LinearMountReplication(ComponentValues().setNumber("width",
          LinearMountCleat.BASE_WIDTH).setNumber("length",
          LinearMountCleat.BODY_LENGTH).setNumber("thickness",
          4)),
          F.compose(cleatFrame, F.translation(LinearMountCleat.BASE_WIDTH / 2, localCleat.bodyShift, -4)),
          host);
        links.push({first: receiverId, second: cleatId});
        links.push({first: cleatId, second: layerId});
        links.push({first: layerId, second: host});
        final cleatElement = MountedElement(localCleat,
          [localCleat.connector("base--18"), localCleat.connector("base-18")],
          {
            diameter: 6.6,
            counterboreDiameter: 13,
            counterboreDepth: 8,
            reference: "LinearMountCleat engineering drawing; recessed M6 base pair"
          },
          FastenerThreads.coarse(6).mating());
        final cassette = LinearMountNutCassette.fromElement(cleatElement,
          F.translation(-LinearMountCleat.BOLT_X, 0, 0),
          58,
          18,
          true);
        final underside = -(4 + (pad?.height ?? 0) + tube.profile.wall);
        final cassetteFrame = F.compose(cleatFrame, F.translation(LinearMountCleat.BOLT_X, 0, underside - 10));
        final cassetteId = cleatId + "NutCassette";
        attach(cassetteId, cassette, cassetteFrame, tubeId);
        attach(cassetteId + "Cover", cassette.cover(), F.compose(cassetteFrame, F.translation(0, 0, -2)), cassetteId);
        for (h in cassette.coverThreads()) {
          attach(cassetteId + h.id + "Bolt",
            SocketHeadCapScrew.metric("M3", 6),
            F.compose(cassetteFrame, AxisBuilder.orient(h.frame.x, h.frame.y, -2, [0.0, 1, 0], [0.0, 0, -1])),
            cassetteId + "Cover");
        }
        if (Math.sqrt(18 * 18 + 15 * 15) > 24 || Math.sqrt(58 * 58 + 18 * 18)
          > tube.profile.width - 2 * tube.profile.wall || Math.sqrt(58 * 58 + 15 * 15) > tube.profile.height
          - 2 * tube.profile.wall) {
          throw "Captive-nut cassette cannot be inserted and turned inside the host";
        }
        for (webIndex in 0...2) {
          final y = webIndex == 0 ? -14.0 : 14.0;
          final screw = SocketHeadCapScrew.metric("M6",
            LinearMountCleat.WEB_BOLT_LENGTH, Steel109);
          final flat = FlatWasher.metric("M6");
          attach(cleatId + "WebWasher" + (webIndex + 1),
            flat,
            F.compose(cleatFrame,
            AxisBuilder.orient(LinearMountCleat.webWasherSeat(), y, cleatHeight - 10, [0.0, 1, 0], [1.0, 0, 0])),
            cleatId);
          attach(cleatId + "WebBolt" + (webIndex + 1),
            screw,
            F.compose(cleatFrame,
            AxisBuilder.orient(LinearMountCleat.webBoltSeat(), y, cleatHeight - 10, [0.0, 1, 0], [1.0, 0, 0])),
            cleatId + "WebWasher" + (webIndex + 1));
        }
        final layerHoles:Array<InsertHole> = [];
        for (baseIndex in 0...2) {
          final y = baseIndex == 0 ? -18.0 : 18.0;
          final boltId = cleatId + "BaseBolt" + (baseIndex + 1);
          final seat = F.compose(cleatFrame,
            F.translation(LinearMountCleat.BOLT_X, y, LinearMountCleat.BASE - 8 + 1.6));
          final topPoint = F.transformPoint(cleatFrame, LinearMountCleat.BOLT_X, y, -4);
          final top = AxisBuilder.orient(topPoint.x,
            topPoint.y,
            topPoint.z,
            [direction[0], direction[1], direction[2]],
            [-up.x, -up.y, -up.z]);
          // Explicit RHS top/underside in its source coordinates.
          var localTop = F.compose(F.inverse(builder.zeroPose(tubeId)), top);
          localTop = F.withTranslation(localTop, localTop.x, tube.profile.height / 2, localTop.z);
          tubeDrilling.push(hole(boltId + "-tube", 6.6, tube.profile.wall, localTop));
          if (pad != null) {
            padDrilling.push(hole(boltId + "-pad",
              6.6,
              pad.height,
              F.compose(F.inverse(builder.zeroPose(host)), top)));
          }
          final layerHole = hole(boltId + "-compound",
            6.6,
            4,
            F.compose(F.inverse(builder.zeroPose(layerId)), F.compose(top, F.translation(0, 0, -4))));
          // The layer is compression bedding, not tapped steel. Its drilled
          // clearance ligament is a stated compound manufacturing input.
          layerHoles.push({
            id: layerHole.id,
            frame: layerHole.frame,
            diameter: layerHole.diameter,
            depth: layerHole.depth,
            extent: layerHole.extent,
            thread: layerHole.thread,
            tapDrill: layerHole.tapDrill,
            threadDepth: layerHole.threadDepth,
            clearanceDiameter: layerHole.clearanceDiameter,
            counterbore: layerHole.counterbore,
            relief: layerHole.relief,
            limits: {
              policyId: layerHole.limits.policyId,
              threaded: layerHole.limits.threaded,
              minBack: layerHole.limits.minBack,
              minWall: 1.5,
              minClearance: layerHole.limits.minClearance,
              overrides: layerHole.limits.overrides.concat([{name: "minWall", value: 1.5}])
            }
          });
          final back = F.compose(builder.zeroPose(tubeId), F.compose(localTop, F.translation(0, 0, tube.profile.wall)));
          final dx = back.x - seat.x;
          final dy = back.y - seat.y;
          final dz = back.z - seat.z;
          final grip = -(dx * up.x + dy * up.y + dz * up.z);
          final nut = HexNut.metric("M6");
          final flat = FlatWasher.metric("M6");
          final boltLength = 5 * Math.ceil((grip + flat.thickness + nut.height + 2) / 5);
          if (boltLength - grip > 15) throw "Host bolt tip obstructs the neutral-height cassette transfer corridor";
          final screw = SocketHeadCapScrew.metric("M6", boltLength, Steel109);
          if (boltLength - screw.threadLength > grip + flat.thickness) throw "Host bolt plain shank reaches its nut";
          attach(boltId + "HeadWasher",
            flat,
            F.compose(cleatFrame, F.translation(LinearMountCleat.BOLT_X, y, LinearMountCleat.BASE - 8)),
            cleatId);
          attach(boltId, screw, seat, boltId + "HeadWasher");
          final down = AxisBuilder.orient(back.x, back.y, back.z, direction, [-up.x, -up.y, -up.z]);
          attach(boltId + "Washer", flat, down, tubeId);
          attach(boltId + "Nut", nut, F.compose(down, F.translation(0, 0, flat.thickness)), boltId + "Washer");
        }
        builder.replaceComponent(layerId,
          LinearMountReplication(ComponentValues().setNumber("width",
          LinearMountCleat.BASE_WIDTH).setNumber("length",
          LinearMountCleat.BODY_LENGTH).setNumber("thickness",
          4).setToken("holes",
          InsertHoles.fromNeutral(layerHoles))));
      }
    }
    final drilledTube = RectTubeMember(tube.profile.width,
      tube.profile.height,
      tube.profile.wall,
      tube.length,
      tubeDrilling,
      "RACK-" + tubeId);
    builder.replaceComponent(tubeId, drilledTube);
    if (pad != null) {
      builder.replaceComponent(host,
        MountDrilledPlate(ComponentValues().setNumber("width", pad.width).setNumber("depth",
        pad.depth).setNumber("height",
        pad.height).setToken("hostMaterial",
        pad.materialSpec()).setToken("holes",
        InsertHoles.fromNeutral(padDrilling)).setToken("partId",
        "RACK-" + host)));
    }
    for (name in members) {
      final parent = parents.get(name);
      if (parent == null) throw 'Missing rack mount parent for "$name"';
      builder.connect(parent, name);
      builder.addMate(name + "-mount", "fixed", parent, "to-" + name, name, "attach-" + name);
    }
    final localDatum = F.compose(F.inverse(builder.zeroPose(host)), datum);
    return LinearRackMount(RackMount(host, localDatum, id + "Section1Spacer1", links, phaseOffset),
      members,
      frames,
      screens);
  }
}
