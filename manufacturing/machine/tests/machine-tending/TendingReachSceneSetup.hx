import TendingCyclePlan.TendingTransferRequest;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingPoses.TendingTray;
import TendingReach.TendingReachRequest;
import TendingReach.TendingTrayLayout;
import TendingReach.TendingTraySlot;
import TendingReachCollision.ReachClearanceCheck;
import TendingReachCollision.ReachEnvironmentHull;
import TendingReachCollision.ReachPayload;
import TendingReachGeometry.ReachPlacementCandidate;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cad.parametric.GeometricConnectors;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.CellCollisionSnapshot;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.testing.CncRouterFixture.RouterPlate;
import materia.motion.robot.JointMotionPolicy;
import materia.motion.robot.JointPathTiming;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Grasp;
import materia.robot.manipulation.IkOptions;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef TendingStudyContext = {
  var cell:EnclosedBenchMill;
  var production:TendingCyclePlan;
  var transferRequests:Array<TendingTransferRequest>;
  var trayEntry:(TendingPose, String) -> Null<TendingTransferRequest>;
  var firstContact:TendingPose;
  var firstBlank:String;
  var source:CobotArm;
  var vise:materia.machine.milling.PneumaticVise;
  var millPhysical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
  var flat:materia.assembly.AssemblyDefinition;
  var state:AssemblyState;
  var blank:AssemblyFrame;
  var stockHull:Array<Float>;
  var graspLocal:AssemblyFrame;
  var graspWorld:AssemblyFrame;
  var graspYaws:Array<Float>;
  var approach:Float;
  var trayClearanceMm:Float;
  var seatMembers:Array<String>;
  var environment:Array<ReachEnvironmentHull>;
  var closedDoorIds:Array<String>;
  var openDoorIds:Array<String>;
  var doorSweeps:Array<ReachEnvironmentHull>;
  var robotZone:Array<ReachEnvironmentHull>;
  var tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>;
  var toolMembers:Array<String>;
  var spacing:{x:Float, y:Float};
  var trayLayouts:Array<TendingTrayLayout>;
  var tableFrame:AssemblyFrame;
  var tableOffset:Float;
  var tableWidth:Float;
  var tableDepth:Float;
  var tableTop:Float;
  var parkPose:Array<Float>;
  var converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
  var loadedHulls:Array<materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>;
  var exchangePayloads:Array<ReachPayload>;
  var rootLink:String;
  var arm:Manipulator;
  var timing:JointPathTiming;
  var clearance:ReachClearanceCheck;
  var classBaseY:Float;
  var options:IkOptions;
  var verificationOptions:IkOptions;
  var requests:Array<TendingReachRequest>;
  var viewFits:(TendingReachRequest, Float) -> Bool;
  var selectionOrder:Array<Int>;
  var height:Float;
  var candidates:Array<ReachPlacementCandidate>;
  var searchCandidates:Array<ReachPlacementCandidate>;
  var placementLimit:Int;
}

/** Builds geometry, swept envelopes, requests and placement grid for `TendingReach.study`. */
class TendingReachSceneSetup {
  public static function prepare(cell:EnclosedBenchMill,
      production:TendingCyclePlan,
      inputs:TendingReachInputs,
      preferredPlacement:Null<AssemblyFrame>,
      progress:(String) -> Void):TendingStudyContext {
    final transferRequests = production.transferRequests();
    // The inventory route that brings each tool to a tray slot's approach.
    function trayEntry(pose:TendingPose, tool:String):Null<TendingTransferRequest> {
      final site = switch pose {
        case At(site, Approach) if (TendingPoses.tray(site)): site;
        case _: return null;
      };
      for (needed in transferRequests) {
        if (needed.role == Inventory && needed.tool == tool
          && TendingPoses.sameOptionalSite(needed.site, site)) {
          return needed;
        }
      }
      return null;
    }
    final firstRow = production.rowOf(production.firstSlot);
    final firstColumn = production.columnOf(production.firstSlot);
    final firstContact = At(Infeed(firstRow, firstColumn), Contact);
    final firstBlank = "machine:" + TendingReachGeometry.infeedBlank(firstRow, firstColumn);
    final source = inputs.source;
    final armTool = inputs.tool;
    final gripper = armTool.spec;
    final millScene = inputs.millScene;
    final millPhysical = AssemblyPhysicalPartView.fromSceneArtifact(millScene);
    TendingReachGeometry.memory("mill physical hulls");
    final millDefinition = millScene.assemblyDefinition;
    if (millDefinition == null) throw "Mill scene has no assembly definition";
    final flat = AssemblyDefinitionFlattener.flatten(millDefinition);
    final toolWidth = armTool.envelopeWidthMm;
    final toolDepth = armTool.envelopeDepthMm;
    // The TCP sits at the finger tips: the adapter, the gripper body and its fingers below the tool flange face
    // (150 mm, as the assembled tool measures).
    final toolLength = armTool.adapterThicknessMm + gripper.bodyLength + gripper.fingerLength;
    final state = cell.state();
    for (i in 0...3) state.setJoint("mill/" + cell.mill.specs[i].id, cell.loadPosition[i]);
    state.setJoint("door", cell.doorStroke);
    // Loading and unloading occur with the jaw retracted. The loaded reference
    // assembly starts clamped; using that pose makes the load clearance penetrate it.
    state.setJoint("mill/vise/jaw", 0);
    final blank = state.worldPose("mill/stock");
    // Select the real width-compatible pinch from the stock's planar faces and collision hull.
    // Approach from above so the fingers pass through the blank while the jaws close on X,
    // clear of the vise's Y-axis clamping faces. The target TCP is the underside fingertip plane.
    final stock = RouterPlate(null,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      BenchMill.STOCK_HEIGHT,
      BenchMill.STOCK_MATERIAL,
      "Bearing block blank");
    final stockShape:Part = stock.geometry();
    final stockFaces = GeometricConnectors.planarFaces(GeometricConnectors.describeFaces(stockShape.shape));
    stockShape.close();
    var stockHull:Null<Array<Float>> = null;
    for (part in millPhysical.parts) {
      if (part.id == "mill/stock") stockHull = part.collisionHull;
    }
    if (stockHull == null) throw "Reach study needs the stock's physical collision hull";
    final grasp = Grasp.find([
      for (face in stockFaces) GraspPlane(origin: Vec3(face.origin.x, face.origin.y, face.origin.z),
        normal: Vec3(face.normal.x, face.normal.y, face.normal.z))
    ], [
      for (i in 0...(stockHull.length / 3).toInt()) Vec3(stockHull[3 * i],
        stockHull[3 * i + 1],
        stockHull[3 * i + 2])
    ], Vec3(0, 0, 1), {
      minimumWidthMm: gripper.minimumPartWidth(),
      nominalWidthMm: gripper.expectedPartWidth,
      maximumWidthMm: gripper.maximumPartWidth(),
      fingerLengthMm: gripper.fingerLength
    }, Vec3(1, 0, 0));
    final graspLocal:AssemblyFrame = AssemblyFrame(grasp.contact.x, grasp.contact.y, grasp.contact.z,
      grasp.toolRotation.x, grasp.toolRotation.y, grasp.toolRotation.z, grasp.toolRotation.w);
    final graspWorld = AssemblyFrames.compose(blank, graspLocal);
    final graspYaws:Array<Float> = [];
    for (yaw in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
      final rolled = TendingReachGeometry.graspFrame([graspWorld.x, graspWorld.y, graspWorld.z], graspWorld, yaw);
      final inStock = AssemblyFrames.inverse(AssemblyFrames.compose(AssemblyFrames.inverse(blank), rolled));
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      for (index in 0...(stockHull.length / 3).toInt()) {
        final point = AssemblyFrames.transformPoint(inStock,
          stockHull[3 * index],
          stockHull[3 * index + 1],
          stockHull[3 * index + 2]);
        low = Math.min(low, point.x);
        high = Math.max(high, point.x);
      }
      final width = high - low;
      if (width >= gripper.minimumPartWidth() && width <= gripper.maximumPartWidth()) graspYaws.push(yaw);
    }
    if (graspYaws.length == 0) throw "Reach grasp has no roll supported by the gripper width range";
    final loadWorld = AssemblyFrames.compose(state.worldConnector("mill/vise/body", "load"), graspLocal);
    // Measure axial engagement from the hull in the grasp frame. The tool's
    // +Z points into the stock, opposite the outward approach direction.
    final graspInverse = AssemblyFrames.inverse(graspLocal);
    var minimumAxial = Math.POSITIVE_INFINITY;
    var maximumAxial = Math.NEGATIVE_INFINITY;
    for (i in 0...(stockHull.length / 3).toInt()) {
      final point = AssemblyFrames.transformPoint(graspInverse,
        stockHull[i * 3],
        stockHull[i * 3 + 1],
        stockHull[i * 3 + 2]);
      minimumAxial = Math.min(minimumAxial, point.z);
      maximumAxial = Math.max(maximumAxial, point.z);
    }
    if (!Math.isFinite(minimumAxial + maximumAxial)) throw "Reach grasp has no carried-stock collision points";
    // Side pads constrain width but have no axial locating stop. A confirmed
    // grasp can settle anywhere along the stock's side face, so reserve its
    // full axial span when lifting the second gripper past a seated workpiece.
    final gripAxialSpan = maximumAxial - minimumAxial;
    // With no axial locator, bound the bottom at one full side-face span
    // below the TCP instead of treating tool-local Z as a world height.
    final payloadFloorOffset = -gripAxialSpan;
    // Lift the complete allowed payload envelope above tray lands and vise jaws.
    final vise = cell.mill.vise;
    if (vise == null) throw "Tending reach needs the mill's preset vise";
    final seatMembers = [for (member in vise.stockContacts()) "machine:mill/vise/" + member];
    final movingJaw = state.worldPose("mill/vise/movingJaw");
    final viseJawClearance = movingJaw.z + vise.movingJaw.height - blank.z + 2 * CollisionClearance.MARGIN * 1000;
    final approach = Math.max(PartTray.SEAT_Z + 2 * CollisionClearance.MARGIN * 1000, viseJawClearance) + gripAxialSpan;
    // The TCP is at the inserted finger tips on the blank's far face. Raise it
    // by the handling approach plus blank height and clearance so the fingers
    // clear the seated part before transit; the body extends behind the TCP.
    final trayClearanceMm = approach + gripAxialSpan + 2 * CollisionClearance.MARGIN * 1000;
    final viseNormal = AssemblyFrames.transformVector(blank,
      grasp.approachAxis.x,
      grasp.approachAxis.y,
      grasp.approachAxis.z);
    final environment:Array<ReachEnvironmentHull> = [];
    final closedDoorIds:Array<String> = [];
    final openDoorIds:Array<String> = [];
    for (occurrence in flat.occurrences) {
      if (occurrence.id != "mill/stock") {
        final sourceParts = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part];
        if (sourceParts.length != 1 || sourceParts[0].collisionHull == null)
          throw "Reach environment lost its CAD part";
        environment.push(TendingReachCollision.environmentPart(occurrence.id,
          sourceParts[0].collisionHull,
          state.worldPose(occurrence.id),
          millPhysical.metresPerUnit));
      }
    }
    final doorSweeps:Array<ReachEnvironmentHull> = [];
    // Trays are used with the door closed; enclosure transit uses the open
    // leaf. Derive both poses from its joint, including every attached part.
    final openPoses = Map<String, AssemblyFrame>();
    for (occurrence in flat.occurrences) openPoses.set(occurrence.id, state.worldPose(occurrence.id));
    state.setJoint("door", 0);
    for (occurrence in flat.occurrences) {
      final open = openPoses.get(occurrence.id);
      final closed = state.worldPose(occurrence.id);
      if (open == null) throw "Reach door image lost an occurrence";
      if (Math.abs(open.x - closed.x) + Math.abs(open.y - closed.y) + Math.abs(open.z - closed.z) < 1e-6) continue;
      final physical = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part][0];
      final hull = physical.collisionHull;
      if (hull == null) throw "Reach closed door has no collision hull";
      final closedPart = TendingReachCollision.environmentPart("door-closed/" + occurrence.id,
        hull,
        closed,
        millPhysical.metresPerUnit);
      environment.push(closedPart);
      closedDoorIds.push("machine:" + closedPart.id);
      openDoorIds.push("machine:" + occurrence.id);
      final openHull = [for (body in environment) if (body.id == occurrence.id) body][0];
      // A prismatic door translates each convex part without rotation. Its
      // endpoint hull union is the complete sweep, not just two pose checks.
      doorSweeps.push(TendingReachCollision.environmentPart("door-sweep/" + occurrence.id,
        TendingReachCollision.posedVertices(openHull).concat(TendingReachCollision.posedVertices(closedPart)),
        AssemblyFrames.identity(),
        1.0));
    }
    state.setJoint("door", cell.doorStroke);
    // The mill alarms when the robot enters its zone during a cycle, so closed-door
    // handling treats each zone box as an obstacle with the usual clearance.
    final robotZone = [for (index in 0...cell.robotZoneBoxes.length) {
      final box = cell.robotZoneBoxes[index];
      TendingReachCollision.environmentPart("robot-zone/" + index,
        [for (corner in 0...8) for (axis in 0...3) switch axis {
          case 0: box.x + ((corner & 1) == 0 ? -box.halfX : box.halfX);
          case 1: box.y + ((corner & 2) == 0 ? -box.halfY : box.halfY);
          case _: box.z + ((corner & 4) == 0 ? -box.halfZ : box.halfZ);
        }], AssemblyFrames.identity(), millPhysical.metresPerUnit);
    }];
    // Build and check the real pocket geometry. The old tray envelope sat 10 mm
    // below the blank and missed the collision body the arm would actually meet.
    // Free blanks change pockets and follow the robot during a cycle; the mission
    // planner checks their live poses rather than baking one occupancy into this study.
    final reachAssembly = inputs.assembly;
    final armScene = inputs.armScene;
    final armPhysical = AssemblyPhysicalPartView.fromSceneArtifact(armScene);
    TendingReachGeometry.memory("arm physical hulls");
    final sourceTool = source.tool;
    if (sourceTool == null) throw "Reach arm has no mounted tool";
    final tools = materia.cadbridge.robot.RobotScene.robotTools(sourceTool, "arm/tool");
    final toolMembers = tools[0].members;
    final spacing = TendingReachGeometry.traySpacing(armScene, armPhysical, gripper, graspLocal, tools);
    TendingReachGeometry.memory("tray spacing");
    final trayAssembly = TendingReach.trayFor(production, spacing, true);
    // The two tray banks are fixed to the tending cell, independent of tool or
    // arm selection. Their positions are derived from the cell opening and the
    // real blank-seat height. These same layouts become assembled cell parts.
    final trayWidth = trayAssembly.footprintWidth;
    final trayDepth = trayAssembly.footprintDepth;
    final tableWidth = trayWidth + 40;
    final tableDepth = trayDepth + 40;
    var edgeGap = TendingReach.TRAY_MACHINE_EDGE_GAP_MM;
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--tray-gap-mm=")) {
        if (!std.process.Environment.arguments().contains("--diagnose"))
          throw "--tray-gap-mm is only available for a read-only --diagnose run";
        edgeGap = Float.parse(argument.removePrefix("--tray-gap-mm=").trim()).unwrapOr(Float.NaN);
        if (!Math.isFinite(edgeGap) || edgeGap < 0) throw "--tray-gap-mm needs a finite non-negative distance";
      }
    }
    final trayOffset = cell.openingWidth / 2 + trayWidth / 2 + edgeGap;
    final trayX = cell.opening.x;
    final fixtureStart = environment.length;
    // Tray seats support the blank's bottom datum at the same height as the vise parallels.
    final traySeatZ = blank.z;
    var trayLayouts:Array<TendingTrayLayout> = [];
    for (side in [-1, 1]) {
      final centre = trayX + side * trayOffset;
      final id = side < 0 ? "infeedTray" : "outfeedTray";
      final sideTray = TendingReach.trayFor(production, spacing, side < 0);
      final frame = AssemblyFrames.translation(centre, 0, traySeatZ - sideTray.seat(0, 0).z);
      final slots:Array<TendingTraySlot> = [
        for (slot in trayAssembly.seatFrames()) {
          name: 'slot-${slot.row}-${slot.column}',
          row: slot.row,
          column: slot.column,
          frame: AssemblyFrames.compose(frame, slot.frame)
        }
      ];
      trayLayouts.push({
        id: id,
        frame: frame,
        slots: slots,
        pitchX: trayAssembly.pitchX,
        pitchY: trayAssembly.pitchY,
        width: trayAssembly.width,
        depth: trayAssembly.depth
      });
      for (piece in sideTray.collisionPieces()) {
        final pieceFrame = AssemblyFrames.compose(frame, piece.frame);
        environment.push(TendingReachCollision.environmentPart('$id/${piece.id}',
          piece.vertices,
          pieceFrame,
          millPhysical.metresPerUnit));
      }
    }
    final tableTop = traySeatZ - PartTray.SEAT_Z - PartTray.BASE_THICKNESS;
    final tableOffset = trayOffset;
    var tableFrame = AssemblyFrames.translation(cell.opening.x, 0, 0);
    final table = TendingCellTable(tableWidth, tableDepth, tableTop, tableOffset);
    for (piece in table.collisionPieces()) {
      final pieceFrame = AssemblyFrames.compose(tableFrame, piece.frame);
      environment.push(TendingReachCollision.environmentPart('cellTable/${piece.id}',
        piece.vertices,
        pieceFrame,
        millPhysical.metresPerUnit));
    }
    // Check the complete initial loose-stock layout when choosing a station roll.
    // Later moving and outfeed blanks are checked at their live poses by each mission plan.
    for (tray in trayLayouts) {
      if (tray.id == "infeedTray") {
        for (slot in tray.slots) {
          environment.push(TendingReachCollision.environmentPart('${tray.id}/blank-${slot.row}-${slot.column}',
            stockHull,
            slot.frame,
            millPhysical.metresPerUnit,
            true));
        }
      }
    }
    var fixtureBack = Math.NEGATIVE_INFINITY;
    var fixtureLow = Math.POSITIVE_INFINITY;
    var fixtureHigh = Math.NEGATIVE_INFINITY;
    for (index in fixtureStart...environment.length) {
      final vertices = TendingReachCollision.posedVertices(environment[index]);
      for (point in 0...(vertices.length / 3).toInt()) {
        fixtureBack = Math.max(fixtureBack, vertices[3 * point + 1]);
        fixtureLow = Math.min(fixtureLow, vertices[3 * point + 2]);
        fixtureHigh = Math.max(fixtureHigh, vertices[3 * point + 2]);
      }
    }
    var doorFront = Math.POSITIVE_INFINITY;
    for (body in doorSweeps) {
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      var front = Math.POSITIVE_INFINITY;
      final vertices = TendingReachCollision.posedVertices(body);
      for (point in 0...(vertices.length / 3).toInt()) {
        front = Math.min(front, vertices[3 * point + 1]);
        low = Math.min(low, vertices[3 * point + 2]);
        high = Math.max(high, vertices[3 * point + 2]);
      }
      if (low <= fixtureHigh + CollisionClearance.MARGIN
        && high >= fixtureLow - CollisionClearance.MARGIN) {
        doorFront = Math.min(doorFront, front);
      }
    }
    if (!Math.isFinite(doorFront + fixtureBack + fixtureLow
      + fixtureHigh)) {
      throw "Tray placement needs finite fixture and overlapping door sweep bounds";
    }
    var frontReserve = TendingReach.TRAY_HANDLING_RESERVE_MM;
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--tray-front-reserve-mm=")) {
        if (!std.process.Environment.arguments().contains("--diagnose"))
          throw "--tray-front-reserve-mm is only available for a read-only --diagnose run";
        frontReserve = Float.parse(argument.removePrefix("--tray-front-reserve-mm=").trim()).unwrapOr(Float.NaN);
        if (!Math.isFinite(frontReserve) || frontReserve < 0)
          throw "--tray-front-reserve-mm needs a finite non-negative distance";
      }
    }
    final trayY = (doorFront - fixtureBack - CollisionClearance.MARGIN) * 1000
      - TendingReach.TRAY_PLACEMENT_ALLOWANCE_MM
      - frontReserve;
    for (index in fixtureStart...environment.length) {
      final part = environment[index];
      environment[index] = {
        id: part.id,
        vertices: part.vertices,
        frame: AssemblyFrames.translated(part.frame, 0, trayY / 1000 / part.scale, 0),
        scale: part.scale,
        loose: part.loose
      };
    }
    trayLayouts = [for (tray in trayLayouts) {
      id: tray.id,
      frame: AssemblyFrames.translated(tray.frame, 0, trayY, 0),
      slots: [for (slot in tray.slots) {
        name: slot.name,
        row: slot.row,
        column: slot.column,
        frame: AssemblyFrames.translated(slot.frame, 0, trayY, 0)
      }],
      pitchX: tray.pitchX,
      pitchY: tray.pitchY,
      width: tray.width,
      depth: tray.depth
    }];
    tableFrame = AssemblyFrames.withTranslation(tableFrame, tableFrame.x, trayY, tableFrame.z);
    TendingReachCollision.checkFixtureDoorSweep(doorSweeps, environment.slice(fixtureStart));
    TendingReachGeometry.memory("fixture hulls and door sweep");
    // `study` certifies the design inputs' actual gripper and every assembled cell pose;
    // the search below only places the base on the riser.
    final parkPose = source.ready();
    // The base joint turns the folded ready posture out of the enclosure. Keeping
    // this cell-specific park explicit avoids occupying the spindle's travel lane.
    parkPose[0] = Math.PI;
    if (graspWorld.x - toolWidth / 2 < cell.opening.x - cell.openingWidth / 2 || graspWorld.x + toolWidth / 2
      > cell.opening.x + cell.openingWidth / 2) {
      throw "Reference gripper does not fit the actual doorway";
    }
    final scene = armScene;
    final sceneDefinition = scene.assemblyDefinition;
    if (sceneDefinition == null) throw "Reach arm scene has no assembly definition";
    final converted = AssemblySimulationBridge.toRobotModel(sceneDefinition, armPhysical);
    TendingReachGeometry.memory("robot conversion");
    final toolOccurrence = "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
    final baseCarrier = converted.partLinks.get("arm/baseFlange");
    final carrier = converted.partLinks.get(toolOccurrence);
    if (baseCarrier == null || carrier == null) throw "Reach arm has no base or tool link";
    var toolDefinition:Null<String> = null;
    var tcpConnector:Null<AssemblyFrame> = null;
    final toolAssembly = AssemblyDefinitionFlattener.flatten(sceneDefinition);
    final loadedHulls = TendingReachCollision.sweepGripperClosure(converted, scene, gripper, tools);
    for (occurrence in toolAssembly.occurrences) {
      if (occurrence.id == toolOccurrence)
        toolDefinition = occurrence.definition;
    }
    for (component in toolAssembly.definitions) {
      if (component.id == toolDefinition) {
        for (connector in component.connectors) {
          if (connector.name == "tcp") tcpConnector = connector.frame;
        }
      }
    }
    if (tcpConnector == null) throw "Physical reach tool has no TCP connector";
    final frame = converted.model.addFrame(Frame("reach-tcp", converted.model.links[carrier.link]));
    final tcpLocal:AssemblyFrame = AssemblyFrame(tcpConnector.x * scene.metresPerUnit,
      tcpConnector.y * scene.metresPerUnit, tcpConnector.z * scene.metresPerUnit, tcpConnector.qx, tcpConnector.qy,
      tcpConnector.qz, tcpConnector.qw);
    final tcp = AssemblyFrames.compose(carrier.offset, tcpLocal);
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    final exchangePayloads:Array<ReachPayload> = [];
    for (body in [DualArmGripperTool.GRIPPER_A_BODY, DualArmGripperTool.GRIPPER_B_BODY]) {
      final occurrence = "arm/" + body;
      final holder = converted.partLinks.get(occurrence);
      if (holder == null) throw "Exchange envelope lost its physical gripper carrier";
      final payloadFrame = AssemblyFrames.compose(holder.offset, tcpLocal);
      final vertices:Array<Float> = [];
      for (vertex in 0...(stockHull.length / 3).toInt()) {
        final local = AssemblyFrames.transformPoint(graspInverse,
          stockHull[3 * vertex],
          stockHull[3 * vertex + 1],
          stockHull[3 * vertex + 2]);
        final point = AssemblyFrames.transformPoint(payloadFrame, local.x / 1000, local.y / 1000, local.z / 1000);
        vertices.push(point.x);
        vertices.push(point.y);
        vertices.push(point.z);
      }
      final records = [for (tool in tools) if (tool.contact.occurrence == occurrence) tool];
      if (records.length != 1 || records[0].gripper == null) throw "Reach payload needs typed gripper contacts";
      final contacts = records[0].gripper.padMembers;
      exchangePayloads.push({
        body: CellCollisionSnapshot.observation("payload:" + occurrence,
          Held("reach-arm", converted.model.links[holder.link].id),
          vertices),
        holder: occurrence,
        contacts: contacts,
        active: false
      });
    }
    final rootLink = converted.model.links[baseCarrier.link].id;
    final arm = Manipulator(converted.model, rootLink, frame.id);
    final policy = JointMotionPolicy.mission();
    final motionJoints = arm.jointIndices();
    final timing = JointPathTiming([
      for (index in 0...motionJoints.length) policy.rates(arm.robot.joints[motionJoints[index]].type,
        arm.group.limitsOf(index))
    ]);
    final clearance = TendingReachCollision.reachClearances(arm,
      TendingReachCollision.mechanismObservations(converted, toolMembers),
      source.ready(),
      converted.jointInterfaces)[0];
    TendingReachGeometry.memory("self collision world");
    final toolStandOff = toolLength + source.baseFlange.flangeDiameter + toolDepth
      + TendingReach.BASE_TOOL_CLEARANCE_MM;
    // The static tool envelope includes its assumed hose clearance. Keep the
    // runtime's full obstacle margin beyond that envelope at the door plane.
    final doorStandOff = toolDepth + CollisionClearance.MARGIN * 1000;
    final classBaseY = cell.opening.y - toolStandOff;
    // Keep the exterior holding pose at the checked lift height. The doorway
    // pass uses the lowest pose allowed by the upper wrist-package clearance;
    // stock and tool below the TCP are checked from their physical hulls.
    // Along the tool axis above the TCP: the tool, d6 from the flange face (it includes the flange) to the
    // last joint, and that joint's module.
    final wristPackage = toolLength + source.reference.d[5] + source.modules[5].length;
    final portalTopZ = cell.opening.z + cell.openingHeight - wristPackage - CollisionClearance.MARGIN * 1000;
    final stagingZ = Math.min(graspWorld.z + approach, portalTopZ);
    final payloadFloorZ = graspWorld.z + payloadFloorOffset;
    final floorClearance = CollisionClearance.MARGIN * 1000;
    final portalFloorZ = cell.opening.z + floorClearance - payloadFloorOffset;
    if (portalFloorZ >= portalTopZ) {
      throw 'The carried stock and wrist package do not fit the doorway height '
        + '(lower=$portalFloorZ, upper=$portalTopZ)';
    }
    // Balance the physical stock clearance below the TCP and wrist-package
    // clearance above it. This gives the articulated links room at both the
    // sill and header while the arm crosses the opening plane.
    final doorwayZ = Math.min(stagingZ, (portalFloorZ + portalTopZ) / 2);
    if (stagingZ + payloadFloorOffset < cell.opening.z + floorClearance
      || doorwayZ + payloadFloorOffset < cell.opening.z + floorClearance) {
      throw 'The wrist, gripper and carried blank do not fit through the doorway '
        + '(opening=${cell.opening.z}, stockBottom=$payloadFloorZ, staging=$stagingZ, '
        + 'portal=$doorwayZ, floorClearance=$floorClearance, portalTop=$portalTopZ)';
    }
    final firstTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    final remainingTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    // Cross at the door centre, then move sideways to the off-centre vise inside.
    final portalX = cell.opening.x;
    final insideDoor = [portalX, cell.opening.y + doorStandOff, doorwayZ];
    final viseApproach = [
      graspWorld.x + viseNormal.x * approach,
      graspWorld.y + viseNormal.y * approach,
      graspWorld.z + viseNormal.z * approach
    ];
    final loadApproach = [
      loadWorld.x + viseNormal.x * approach,
      loadWorld.y + viseNormal.y * approach,
      loadWorld.z + viseNormal.z * approach
    ];
    final viseTransitZ = Math.max(insideDoor[2], Math.max(viseApproach[2], loadApproach[2]));
    if (viseTransitZ > portalTopZ) {
      throw 'The vise transfer plane at $viseTransitZ mm does not fit under the enclosure header, which leaves $portalTopZ mm '
        + 'for the TCP below a $wristPackage mm wrist package';
    }
    function doorToVise(t:Float):Array<Float> return [
      insideDoor[0] + (viseApproach[0] - insideDoor[0]) * t,
      insideDoor[1] + (viseApproach[1] - insideDoor[1]) * t,
      viseTransitZ
    ];
    final viseTransfer = doorToVise(0.5);
    final viseTransferInner = doorToVise(0.75);
    for (tray in trayLayouts) {
      for (slot in tray.slots) {
        final site = tray.id == "infeedTray" ? Infeed(slot.row, slot.column) : Outfeed(slot.row, slot.column);
        final graspedSlot = AssemblyFrames.compose(slot.frame, graspLocal);
        final normal = AssemblyFrames.transformVector(slot.frame,
          grasp.approachAxis.x,
          grasp.approachAxis.y,
          grasp.approachAxis.z);
        final targets = TendingPoses.same(At(site, Contact), firstContact) ? firstTrayTargets : remainingTrayTargets;
        targets.push({
          pose: At(site, Clearance),
          point: [
            graspedSlot.x + normal.x * trayClearanceMm,
            graspedSlot.y + normal.y * trayClearanceMm,
            graspedSlot.z + normal.z * trayClearanceMm
          ]
        });
        targets.push({
          pose: At(site, Approach),
          point: [
            graspedSlot.x + normal.x * approach,
            graspedSlot.y + normal.y * approach,
            graspedSlot.z + normal.z * approach
          ]
        });
        targets.push({pose: At(site, Contact), point: [graspedSlot.x, graspedSlot.y, graspedSlot.z]});
      }
    }
    // The shared door and vise solutions follow the first real mission route
    // so IK chooses their branch from the infeed grasp, not from the vise.
    final baseTargets = firstTrayTargets.concat([
      {pose: Guide(OutsideStaging), point: [portalX, cell.opening.y - toolStandOff, stagingZ]},
      {pose: Guide(OutsideDoor), point: [portalX, cell.opening.y - doorStandOff, doorwayZ]},
      {pose: Guide(DoorwayCenter), point: [portalX, cell.opening.y, doorwayZ]},
      {pose: Guide(DoorwayInner), point: [portalX, cell.opening.y + doorStandOff / 4, doorwayZ]},
      {pose: Guide(InsideDoorway), point: [portalX, cell.opening.y + doorStandOff / 2, doorwayZ]},
      {pose: Guide(InsideDoor), point: insideDoor},
      {pose: Guide(ViseTransfer), point: viseTransfer},
      {pose: Guide(ViseTransferInner), point: viseTransferInner},
      {pose: At(ViseLoad, Approach), point: loadApproach},
      {pose: At(ViseLoad, Contact), point: [loadWorld.x, loadWorld.y, loadWorld.z]},
      {pose: At(Vise, Approach), point: viseApproach},
      {pose: At(Vise, Contact), point: [graspWorld.x, graspWorld.y, graspWorld.z]}
    ]).concat(remainingTrayTargets);
    // Exact contact interfaces need IK accuracy below their numerical tolerance.
    final options = IkOptions(1e-10, 1e-10, 250, 0.001).reaching();
    final verificationOptions = IkOptions(1e-10, 1e-10, 1, 0.001).reaching();
    final mountedTools = AssemblyState(reachAssembly.definition());
    final tcpA = mountedTools.worldConnector("arm/tool/gripperA/body", "tcp");
    final tcpB = mountedTools.worldConnector("arm/tool/gripperB/body", "tcp");
    final bInAFrame = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), tcpB);
    final bInA = TendingReachGeometry.transform(bInAFrame);
    final requests:Array<TendingReachRequest> = [];
    for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
      final offset = tool == DualArmGripperTool.TOOL_CHANNEL_A ? Transform3.identity() : bInA;
      for (entry in baseTargets) {
        requests.push({
          pose: entry.pose,
          tool: tool,
          point: entry.point,
          toolOffset: offset
        });
      }
    }
    // The wrist camera looks along the tools' approach axis from beside them. A look aims the camera's optical
    // centre at a tray's slot plane from LOOK_DISTANCE_MM, whichever gripper works there next. Tilted calibration
    // views stand farther back to retain the labels while turning about two axes.
    final optical = mountedTools.worldConnector("arm/tool/camera", "optical");
    final cameraInA = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), optical);
    final view = Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw).rotate(Vec3(1, 0, 0));
    if (view.z < 0.999) throw "The wrist camera must look along the tools' approach axis";
    final cameraOffset = Transform3.fromTranslation(cameraInA.x / 1000, cameraInA.y / 1000, cameraInA.z / 1000);
    for (tray in trayLayouts) {
      final lookTray = tray.id == "infeedTray" ? InfeedTray : OutfeedTray;
      final centre = [tray.frame.x, tray.frame.y, tray.frame.z + PartTray.SEAT_Z];
      final corners = [for (point in trayAssembly.markerLabelCorners()) {
        final world = AssemblyFrames.transformPoint(tray.frame, point[0], point[1], point[2]);
        Vec3(world.x / 1000, world.y / 1000, world.z / 1000);
      }];
      final views = lookTray == InfeedTray ? TendingPoses.CALIBRATION_VIEWS + 1 : 1;
      for (index in 0...views) {
        final tilt = TendingReachGeometry.lookTilt(index);
        for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
          requests.push({
            pose: Look(lookTray, index),
            tool: tool,
            point: centre,
            toolOffset: cameraOffset,
            aim: {
              centre: centre,
              distance: index == 0 ? TendingReach.LOOK_DISTANCE_MM : TendingReach.CALIBRATION_DISTANCE_MM,
              tilt: tilt,
              corners: corners
            }
          });
        }
      }
    }
    final cameraModel = materia.machine.control.vision.DepthCamera.model();
    final opticalRotation = Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw);
    function viewFits(request:TendingReachRequest, yaw:Float):Bool {
      final aim = request.aim;
      if (aim == null) return true;
      final desired = TendingReachGeometry.transform(TendingReachGeometry.requestFrame(request, graspWorld, yaw));
      final camera = Transform3.from(desired.translation(), desired.rotation().multiply(opticalRotation));
      return TendingCameraView.contains(cameraModel, camera, aim.corners);
    }
    // Both tools' staging choices must be final before a tray branch is
    // selected from the posture that actually precedes it in production.
    function trayStance(pose:TendingPose, isApproach:Bool):Bool return switch pose {
      case At(site, stance) if (TendingPoses.tray(site)): (stance == Approach) == isApproach;
      case _: false;
    };
    function independentApproach(index:Int):Bool
      return trayStance(requests[index].pose, true) && trayEntry(requests[index].pose, requests[index].tool) == null;
    // Camera views and unused pockets have no exchange dependencies. Reject blocked endpoints before route ranking.
    final selectionOrder = [for (index in 0...requests.length) if (requests[index].aim != null) index]
      .concat([for (index in 0...requests.length) if (independentApproach(index)) index])
      .concat([
        for (index in 0...requests.length)
          if (requests[index].aim == null && TendingPoses.traySite(requests[index].pose) == null) index
      ])
      .concat([
        for (index in 0...requests.length)
          if (trayStance(requests[index].pose, true) && !independentApproach(index)) index
      ])
      .concat([for (index in 0...requests.length) if (trayStance(requests[index].pose, false)) index]);
    // This is the pedestal location saved in the assembled cell.
    // A contact and its straight insertion must fit at one tool roll. Search
    // mounting offsets from the actual dual-tool envelope when the nominal
    // base position leaves the wrist against the retracted head.
    final lateralOffsets = [
      0.0,
      -toolWidth / 2,
      toolWidth / 2,
      -toolWidth,
      toolWidth,
      -toolWidth / 4,
      toolWidth / 4,
      -3 * toolWidth / 4,
      3 * toolWidth / 4
    ];
    // MotionKit certifies each generated polynomial separately when it admits the mission route.
    final height = TendingReach.RISER_HEIGHT_MM;
    final candidates:Array<ReachPlacementCandidate> = [];
    for (baseXOffset in lateralOffsets) {
      for (baseYOffset in [
        0.0,
        -toolDepth / 2,
        toolDepth / 2,
        -toolDepth,
        -2 * toolDepth
      ]) {
        candidates.push({
          height: height,
          baseXOffset: baseXOffset,
          baseYOffset: baseYOffset
        });
      }
    }
    if (TendingReachGeometry.prioritizePlacement(candidates,
      preferredPlacement,
      source.reference.d[3],
      classBaseY,
      true)) {
      progress("trying the design candidate nearest the previous placement first; recertifying all poses and paths");
    }
    var placementLimit = candidates.length;
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--max-placements=")) {
        final limit = (switch Int.parse(argument.removePrefix("--max-placements=").trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (limit == null || limit < 1) throw "--max-placements needs a positive count";
        placementLimit = Math.min(placementLimit, limit).toInt();
      }
    }
    var searchCandidates = candidates.slice(0, placementLimit);
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--placement-index=")) {
        final index = (switch Int.parse(argument.removePrefix("--placement-index=").trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (index == null || index < 1 || index > candidates.length)
          throw "--placement-index is outside the design grid";
        searchCandidates = [candidates[index - 1]];
      }
    }
    placementLimit = searchCandidates.length;
    return {
      cell: cell,
      production: production,
      transferRequests: transferRequests,
      trayEntry: trayEntry,
      firstContact: firstContact,
      firstBlank: firstBlank,
      source: source,
      vise: vise,
      millPhysical: millPhysical,
      flat: flat,
      state: state,
      blank: blank,
      stockHull: stockHull,
      graspLocal: graspLocal,
      graspWorld: graspWorld,
      graspYaws: graspYaws,
      approach: approach,
      trayClearanceMm: trayClearanceMm,
      seatMembers: seatMembers,
      environment: environment,
      closedDoorIds: closedDoorIds,
      openDoorIds: openDoorIds,
      doorSweeps: doorSweeps,
      robotZone: robotZone,
      tools: tools,
      toolMembers: toolMembers,
      spacing: spacing,
      trayLayouts: trayLayouts,
      tableFrame: tableFrame,
      tableOffset: tableOffset,
      tableWidth: tableWidth,
      tableDepth: tableDepth,
      tableTop: tableTop,
      parkPose: parkPose,
      converted: converted,
      loadedHulls: loadedHulls,
      exchangePayloads: exchangePayloads,
      rootLink: rootLink,
      arm: arm,
      timing: timing,
      clearance: clearance,
      classBaseY: classBaseY,
      options: options,
      verificationOptions: verificationOptions,
      requests: requests,
      viewFits: viewFits,
      selectionOrder: selectionOrder,
      height: height,
      candidates: candidates,
      searchCandidates: searchCandidates,
      placementLimit: placementLimit
    };
  }
}
