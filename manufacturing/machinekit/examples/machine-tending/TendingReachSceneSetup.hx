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
import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadbridge.CellCollisionSnapshot;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import cadkit.parametric.GeometricConnectors;
import machinekit.robotics.CobotArm;
import machinekit.robotics.DualArmGripperTool;
import machinekit.testing.CncRouterFixture.RouterPlate;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import motionkit.robot.JointMotionPolicy;
import motionkit.robot.JointPathTiming;
import robotkit.collision.CollisionClearance;
import robotkit.manipulation.Grasp;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

typedef TendingStudyContext = {
  var cell:EnclosedBenchMill;
  var production:TendingCyclePlan;
  var transferRequests:Array<TendingTransferRequest>;
  var trayEntry:(TendingPose, String) -> Null<TendingTransferRequest>;
  var firstContact:TendingPose;
  var firstBlank:String;
  var source:CobotArm;
  var vise:machinekit.milling.PneumaticVise;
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
  var converted:cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
  var loadedHulls:Array<robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>;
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
    var transferRequests = production.transferRequests();
    // The inventory route that brings each tool to a tray slot's approach.
    function trayEntry(pose:TendingPose, tool:String):Null<TendingTransferRequest> {
      var site = switch pose {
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
    var firstRow = production.rowOf(production.firstSlot), firstColumn = production.columnOf(production.firstSlot);
    var firstContact = At(Infeed(firstRow, firstColumn), Contact);
    var firstBlank = "machine:" + TendingReachGeometry.infeedBlank(firstRow, firstColumn);
    var source = inputs.source;
    var armTool = inputs.tool;
    var gripper = armTool.spec;
    var millScene = inputs.millScene;
    var millPhysical = AssemblyPhysicalPartView.fromSceneArtifact(millScene);
    TendingReachGeometry.memory("mill physical hulls");
    var millDefinition = millScene.assemblyDefinition;
    if (millDefinition == null) throw "Mill scene has no assembly definition";
    var flat = AssemblyDefinitionFlattener.flatten(millDefinition);
    var toolWidth = armTool.envelopeWidthMm;
    var toolDepth = armTool.envelopeDepthMm;
    // The TCP sits at the finger tips: the adapter, the gripper body and its fingers below the tool flange face
    // (150 mm, as the assembled tool measures).
    var toolLength = armTool.adapterThicknessMm + gripper.bodyLength + gripper.fingerLength;
    var state = cell.state();
    for (i in 0...3) state.setJoint("mill/" + cell.mill.specs[i].id, cell.loadPosition[i]);
    state.setJoint("door", cell.doorStroke);
    // Loading and unloading occur with the jaw retracted. The loaded reference
    // assembly starts clamped; using that pose makes the load clearance penetrate it.
    state.setJoint("mill/vise/jaw", 0);
    var blank = state.worldPose("mill/stock");
    // Select the real width-compatible pinch from the stock's planar faces and collision hull.
    // Approach from above so the fingers pass through the blank while the jaws close on X,
    // clear of the vise's Y-axis clamping faces. The target TCP is the underside fingertip plane.
    var stock = new RouterPlate(null,
      BenchMill.STOCK_WIDTH,
      BenchMill.STOCK_DEPTH,
      BenchMill.STOCK_HEIGHT,
      BenchMill.STOCK_MATERIAL,
      "Bearing block blank");
    var stockShape:Part = stock.geometry();
    var stockFaces = GeometricConnectors.planarFaces(GeometricConnectors.describeFaces(stockShape.shape));
    stockShape.close();
    var stockHull:Null<Array<Float>> = null;
    for (part in millPhysical.parts) {
      if (part.id == "mill/stock") stockHull = part.collisionHull;
    }
    if (stockHull == null) throw "Reach study needs the stock's physical collision hull";
    var grasp = Grasp.find([
      for (face in stockFaces) new GraspPlane(origin: new Vec3(face.origin.x, face.origin.y, face.origin.z),
        normal: new Vec3(face.normal.x, face.normal.y, face.normal.z))
    ], [
      for (i in 0...(stockHull.length / 3).toInt()) new Vec3(stockHull[3 * i],
        stockHull[3 * i + 1],
        stockHull[3 * i + 2])
    ], new Vec3(0, 0, 1),
      gripper.minimumPartWidth(),
      gripper.expectedPartWidth,
      gripper.maximumPartWidth(),
      gripper.fingerLength,
      new Vec3(1, 0, 0));
    var graspLocal:AssemblyFrame = new AssemblyFrame(grasp.contact.x, grasp.contact.y, grasp.contact.z,
      grasp.toolRotation.x, grasp.toolRotation.y, grasp.toolRotation.z, grasp.toolRotation.w);
    var graspWorld = AssemblyFrames.compose(blank, graspLocal);
    var graspYaws:Array<Float> = [];
    for (yaw in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
      var rolled = TendingReachGeometry.graspFrame([graspWorld.x, graspWorld.y, graspWorld.z], graspWorld, yaw);
      var inStock = AssemblyFrames.inverse(AssemblyFrames.compose(AssemblyFrames.inverse(blank), rolled));
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
      for (index in 0...(stockHull.length / 3).toInt()) {
        var point = AssemblyFrames.transformPoint(inStock,
          stockHull[3 * index],
          stockHull[3 * index + 1],
          stockHull[3 * index + 2]);
        low = Math.min(low, point.x);
        high = Math.max(high, point.x);
      }
      var width = high - low;
      if (width >= gripper.minimumPartWidth() && width <= gripper.maximumPartWidth()) graspYaws.push(yaw);
    }
    if (graspYaws.length == 0) throw "Reach grasp has no roll supported by the gripper width range";
    var loadWorld = AssemblyFrames.compose(state.worldConnector("mill/vise/body", "load"), graspLocal);
    // Measure axial engagement from the hull in the grasp frame. The tool's
    // +Z points into the stock, opposite the outward approach direction.
    var graspInverse = AssemblyFrames.inverse(graspLocal);
    var minimumAxial = Math.POSITIVE_INFINITY, maximumAxial = Math.NEGATIVE_INFINITY;
    for (i in 0...(stockHull.length / 3).toInt()) {
      var point = AssemblyFrames.transformPoint(graspInverse,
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
    var gripAxialSpan = maximumAxial - minimumAxial;
    // With no axial locator, bound the bottom at one full side-face span
    // below the TCP instead of treating tool-local Z as a world height.
    var payloadFloorOffset = -gripAxialSpan;
    // Lift the complete allowed payload envelope above tray lands and vise jaws.
    var vise = cell.mill.vise;
    if (vise == null) throw "Tending reach needs the mill's preset vise";
    var seatMembers = [for (member in vise.stockContacts()) "machine:mill/vise/" + member];
    var movingJaw = state.worldPose("mill/vise/movingJaw");
    var viseJawClearance = movingJaw.z + vise.movingJaw.height - blank.z + 2 * CollisionClearance.MARGIN * 1000;
    var approach = Math.max(PartTray.SEAT_Z + 2 * CollisionClearance.MARGIN * 1000, viseJawClearance) + gripAxialSpan;
    // The TCP is at the inserted finger tips on the blank's far face. Raise it
    // by the handling approach plus blank height and clearance so the fingers
    // clear the seated part before transit; the body extends behind the TCP.
    var trayClearanceMm = approach + gripAxialSpan + 2 * CollisionClearance.MARGIN * 1000;
    var viseNormal = AssemblyFrames.transformVector(blank,
      grasp.approachAxis.x,
      grasp.approachAxis.y,
      grasp.approachAxis.z);
    var environment:Array<ReachEnvironmentHull> = [];
    var closedDoorIds:Array<String> = [], openDoorIds:Array<String> = [];
    for (occurrence in flat.occurrences) {
      if (occurrence.id != "mill/stock") {
        var sourceParts = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part];
        if (sourceParts.length != 1 || sourceParts[0].collisionHull == null)
          throw "Reach environment lost its CAD part";
        environment.push(TendingReachCollision.environmentPart(occurrence.id,
          sourceParts[0].collisionHull,
          state.worldPose(occurrence.id),
          millPhysical.metresPerUnit));
      }
    }
    var doorSweeps:Array<ReachEnvironmentHull> = [];
    // Trays are used with the door closed; enclosure transit uses the open
    // leaf. Derive both poses from its joint, including every attached part.
    var openPoses = new Map<String, AssemblyFrame>();
    for (occurrence in flat.occurrences) openPoses.set(occurrence.id, state.worldPose(occurrence.id));
    state.setJoint("door", 0);
    for (occurrence in flat.occurrences) {
      var open = openPoses.get(occurrence.id), closed = state.worldPose(occurrence.id);
      if (open == null) throw "Reach door image lost an occurrence";
      if (Math.abs(open.x - closed.x) + Math.abs(open.y - closed.y) + Math.abs(open.z - closed.z) < 1e-6) continue;
      var physical = [for (part in millPhysical.parts) if (part.id == occurrence.definition) part][0];
      var hull = physical.collisionHull;
      if (hull == null) throw "Reach closed door has no collision hull";
      var closedPart = TendingReachCollision.environmentPart("door-closed/" + occurrence.id,
        hull,
        closed,
        millPhysical.metresPerUnit);
      environment.push(closedPart);
      closedDoorIds.push("machine:" + closedPart.id);
      openDoorIds.push("machine:" + occurrence.id);
      var openHull = [for (body in environment) if (body.id == occurrence.id) body][0];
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
    var robotZone = [for (index in 0...cell.robotZoneBoxes.length) {
      var box = cell.robotZoneBoxes[index];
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
    var reachAssembly = inputs.assembly;
    var armScene = inputs.armScene;
    var armPhysical = AssemblyPhysicalPartView.fromSceneArtifact(armScene);
    TendingReachGeometry.memory("arm physical hulls");
    var sourceTool = source.tool;
    if (sourceTool == null) throw "Reach arm has no mounted tool";
    var tools = machinekit.robot.RobotScene.robotTools(sourceTool, "arm/tool");
    var toolMembers = tools[0].members;
    var spacing = TendingReachGeometry.traySpacing(armScene, armPhysical, gripper, graspLocal, tools);
    TendingReachGeometry.memory("tray spacing");
    var trayAssembly = TendingReach.trayFor(production, spacing, true);
    // The two tray banks are fixed to the tending cell, independent of tool or
    // arm selection. Their positions are derived from the cell opening and the
    // real blank-seat height. These same layouts become assembled cell parts.
    var trayWidth = trayAssembly.footprintWidth, trayDepth = trayAssembly.footprintDepth;
    var tableWidth = trayWidth + 40;
    var tableDepth = trayDepth + 40;
    var edgeGap = TendingReach.TRAY_MACHINE_EDGE_GAP_MM;
    for (argument in std.process.Environment.arguments()) {
      if (argument.startsWith("--tray-gap-mm=")) {
        if (!std.process.Environment.arguments().contains("--diagnose"))
          throw "--tray-gap-mm is only available for a read-only --diagnose run";
        edgeGap = Float.parse(argument.removePrefix("--tray-gap-mm=").trim()).unwrapOr(Float.NaN);
        if (!Math.isFinite(edgeGap) || edgeGap < 0) throw "--tray-gap-mm needs a finite non-negative distance";
      }
    }
    var trayOffset = cell.openingWidth / 2 + trayWidth / 2 + edgeGap;
    var trayX = cell.opening.x;
    var fixtureStart = environment.length;
    // Tray seats support the blank's bottom datum at the same height as the vise parallels.
    var traySeatZ = blank.z;
    var trayLayouts:Array<TendingTrayLayout> = [];
    for (side in [-1, 1]) {
      var centre = trayX + side * trayOffset;
      var id = side < 0 ? "infeedTray" : "outfeedTray";
      var sideTray = TendingReach.trayFor(production, spacing, side < 0);
      var frame = AssemblyFrames.translation(centre, 0, traySeatZ - sideTray.seat(0, 0).z);
      var slots:Array<TendingTraySlot> = [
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
        var pieceFrame = AssemblyFrames.compose(frame, piece.frame);
        environment.push(TendingReachCollision.environmentPart('$id/${piece.id}',
          piece.vertices,
          pieceFrame,
          millPhysical.metresPerUnit));
      }
    }
    var tableTop = traySeatZ - PartTray.SEAT_Z - PartTray.BASE_THICKNESS;
    var tableOffset = trayOffset;
    var tableFrame = AssemblyFrames.translation(cell.opening.x, 0, 0);
    var table = new TendingCellTable(tableWidth, tableDepth, tableTop, tableOffset);
    for (piece in table.collisionPieces()) {
      var pieceFrame = AssemblyFrames.compose(tableFrame, piece.frame);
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
    var fixtureBack = Math.NEGATIVE_INFINITY, fixtureLow = Math.POSITIVE_INFINITY, fixtureHigh = Math.NEGATIVE_INFINITY;
    for (index in fixtureStart...environment.length) {
      var vertices = TendingReachCollision.posedVertices(environment[index]);
      for (point in 0...(vertices.length / 3).toInt()) {
        fixtureBack = Math.max(fixtureBack, vertices[3 * point + 1]);
        fixtureLow = Math.min(fixtureLow, vertices[3 * point + 2]);
        fixtureHigh = Math.max(fixtureHigh, vertices[3 * point + 2]);
      }
    }
    var doorFront = Math.POSITIVE_INFINITY;
    for (body in doorSweeps) {
      var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY, front = Math.POSITIVE_INFINITY;
      var vertices = TendingReachCollision.posedVertices(body);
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
    var trayY = (doorFront - fixtureBack - CollisionClearance.MARGIN) * 1000 - TendingReach.TRAY_PLACEMENT_ALLOWANCE_MM
      - frontReserve;
    for (index in fixtureStart...environment.length) {
      var part = environment[index];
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
    var parkPose = source.ready();
    // The base joint turns the folded ready posture out of the enclosure. Keeping
    // this cell-specific park explicit avoids occupying the spindle's travel lane.
    parkPose[0] = Math.PI;
    if (graspWorld.x - toolWidth / 2 < cell.opening.x - cell.openingWidth / 2 || graspWorld.x + toolWidth / 2
      > cell.opening.x + cell.openingWidth / 2) {
      throw "Reference gripper does not fit the actual doorway";
    }
    var scene = armScene;
    var sceneDefinition = scene.assemblyDefinition;
    if (sceneDefinition == null) throw "Reach arm scene has no assembly definition";
    var converted = AssemblySimulationBridge.toRobotModel(sceneDefinition, armPhysical);
    TendingReachGeometry.memory("robot conversion");
    var toolOccurrence = "arm/" + DualArmGripperTool.GRIPPER_A_BODY;
    var baseCarrier = converted.partLinks.get("arm/baseFlange");
    var carrier = converted.partLinks.get(toolOccurrence);
    if (baseCarrier == null || carrier == null) throw "Reach arm has no base or tool link";
    var toolDefinition:Null<String> = null, tcpConnector:Null<AssemblyFrame> = null;
    var toolAssembly = AssemblyDefinitionFlattener.flatten(sceneDefinition);
    var loadedHulls = TendingReachCollision.sweepGripperClosure(converted, scene, gripper, tools);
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
    var frame = converted.model.addFrame(new Frame("reach-tcp", converted.model.links[carrier.link]));
    var tcpLocal:AssemblyFrame = new AssemblyFrame(tcpConnector.x * scene.metresPerUnit,
      tcpConnector.y * scene.metresPerUnit, tcpConnector.z * scene.metresPerUnit, tcpConnector.qx, tcpConnector.qy,
      tcpConnector.qz, tcpConnector.qw);
    var tcp = AssemblyFrames.compose(carrier.offset, tcpLocal);
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    var exchangePayloads:Array<ReachPayload> = [];
    for (body in [DualArmGripperTool.GRIPPER_A_BODY, DualArmGripperTool.GRIPPER_B_BODY]) {
      var occurrence = "arm/" + body;
      var holder = converted.partLinks.get(occurrence);
      if (holder == null) throw "Exchange envelope lost its physical gripper carrier";
      var payloadFrame = AssemblyFrames.compose(holder.offset, tcpLocal);
      var vertices:Array<Float> = [];
      for (vertex in 0...(stockHull.length / 3).toInt()) {
        var local = AssemblyFrames.transformPoint(graspInverse,
          stockHull[3 * vertex],
          stockHull[3 * vertex + 1],
          stockHull[3 * vertex + 2]);
        var point = AssemblyFrames.transformPoint(payloadFrame, local.x / 1000, local.y / 1000, local.z / 1000);
        vertices.push(point.x);
        vertices.push(point.y);
        vertices.push(point.z);
      }
      var records = [for (tool in tools) if (tool.contact.occurrence == occurrence) tool];
      if (records.length != 1 || records[0].gripper == null) throw "Reach payload needs typed gripper contacts";
      var contacts = records[0].gripper.padMembers;
      exchangePayloads.push({
        body: CellCollisionSnapshot.observation("payload:" + occurrence,
          Held("reach-arm", converted.model.links[holder.link].id),
          vertices),
        holder: occurrence,
        contacts: contacts,
        active: false
      });
    }
    var rootLink = converted.model.links[baseCarrier.link].id;
    var arm = new Manipulator(converted.model, rootLink, frame.id);
    var policy = JointMotionPolicy.mission(), motionJoints = arm.jointIndices();
    var timing = new JointPathTiming([
      for (index in 0...motionJoints.length) policy.rates(arm.robot.joints[motionJoints[index]].type,
        arm.group.limitsOf(index))
    ]);
    var clearance = TendingReachCollision.reachClearances(arm,
      TendingReachCollision.mechanismObservations(converted, toolMembers),
      source.ready(),
      [],
      false,
      converted.jointInterfaces)[0];
    TendingReachGeometry.memory("self collision world");
    var toolStandOff = toolLength + source.baseFlange.flangeDiameter + toolDepth + TendingReach.BASE_TOOL_CLEARANCE_MM;
    // The static tool envelope includes its assumed hose clearance. Keep the
    // runtime's full obstacle margin beyond that envelope at the door plane.
    var doorStandOff = toolDepth + CollisionClearance.MARGIN * 1000;
    var classBaseY = cell.opening.y - toolStandOff;
    // Keep the exterior holding pose at the checked lift height. The doorway
    // pass uses the lowest pose allowed by the upper wrist-package clearance;
    // stock and tool below the TCP are checked from their physical hulls.
    // Along the tool axis above the TCP: the tool, d6 from the flange face (it includes the flange) to the
    // last joint, and that joint's module.
    var wristPackage = toolLength + source.reference.d[5] + source.modules[5].length;
    var portalTopZ = cell.opening.z + cell.openingHeight - wristPackage - CollisionClearance.MARGIN * 1000;
    var stagingZ = Math.min(graspWorld.z + approach, portalTopZ);
    var payloadFloorZ = graspWorld.z + payloadFloorOffset;
    var floorClearance = CollisionClearance.MARGIN * 1000;
    var portalFloorZ = cell.opening.z + floorClearance - payloadFloorOffset;
    if (portalFloorZ >= portalTopZ) {
      throw 'The carried stock and wrist package do not fit the doorway height '
        + '(lower=$portalFloorZ, upper=$portalTopZ)';
    }
    // Balance the physical stock clearance below the TCP and wrist-package
    // clearance above it. This gives the articulated links room at both the
    // sill and header while the arm crosses the opening plane.
    var doorwayZ = Math.min(stagingZ, (portalFloorZ + portalTopZ) / 2);
    if (stagingZ + payloadFloorOffset < cell.opening.z + floorClearance
      || doorwayZ + payloadFloorOffset < cell.opening.z + floorClearance) {
      throw 'The wrist, gripper and carried blank do not fit through the doorway '
        + '(opening=${cell.opening.z}, stockBottom=$payloadFloorZ, staging=$stagingZ, '
        + 'portal=$doorwayZ, floorClearance=$floorClearance, portalTop=$portalTopZ)';
    }
    var firstTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    var remainingTrayTargets:Array<{pose:TendingPose, point:Array<Float>}> = [];
    // Cross at the door centre, then move sideways to the off-centre vise inside.
    var portalX = cell.opening.x;
    var insideDoor = [portalX, cell.opening.y + doorStandOff, doorwayZ];
    var viseApproach = [
      graspWorld.x + viseNormal.x * approach,
      graspWorld.y + viseNormal.y * approach,
      graspWorld.z + viseNormal.z * approach
    ];
    var loadApproach = [
      loadWorld.x + viseNormal.x * approach,
      loadWorld.y + viseNormal.y * approach,
      loadWorld.z + viseNormal.z * approach
    ];
    var viseTransitZ = Math.max(insideDoor[2], Math.max(viseApproach[2], loadApproach[2]));
    if (viseTransitZ > portalTopZ) {
      throw 'The vise transfer plane at $viseTransitZ mm does not fit under the enclosure header, which leaves $portalTopZ mm '
        + 'for the TCP below a $wristPackage mm wrist package';
    }
    function doorToVise(t:Float):Array<Float> return [
      insideDoor[0] + (viseApproach[0] - insideDoor[0]) * t,
      insideDoor[1] + (viseApproach[1] - insideDoor[1]) * t,
      viseTransitZ
    ];
    var viseTransfer = doorToVise(0.5);
    var viseTransferInner = doorToVise(0.75);
    for (tray in trayLayouts) {
      for (slot in tray.slots) {
        var site = tray.id == "infeedTray" ? Infeed(slot.row, slot.column) : Outfeed(slot.row, slot.column);
        var graspedSlot = AssemblyFrames.compose(slot.frame, graspLocal);
        var normal = AssemblyFrames.transformVector(slot.frame,
          grasp.approachAxis.x,
          grasp.approachAxis.y,
          grasp.approachAxis.z);
        var targets = TendingPoses.same(At(site, Contact), firstContact) ? firstTrayTargets : remainingTrayTargets;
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
    var baseTargets = firstTrayTargets.concat([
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
    var options = new IkOptions(1e-10, 1e-10, 250, 0.001).reaching();
    var verificationOptions = new IkOptions(1e-10, 1e-10, 1, 0.001).reaching();
    var mountedTools = new AssemblyState(reachAssembly.definition());
    var tcpA = mountedTools.worldConnector("arm/tool/gripperA/body", "tcp");
    var tcpB = mountedTools.worldConnector("arm/tool/gripperB/body", "tcp");
    var bInAFrame = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), tcpB);
    var bInA = TendingReachGeometry.transform(bInAFrame);
    var requests:Array<TendingReachRequest> = [];
    for (tool in [DualArmGripperTool.TOOL_CHANNEL_A, DualArmGripperTool.TOOL_CHANNEL_B]) {
      var offset = tool == DualArmGripperTool.TOOL_CHANNEL_A ? Transform3.identity() : bInA;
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
    var optical = mountedTools.worldConnector("arm/tool/camera", "optical");
    var cameraInA = AssemblyFrames.compose(AssemblyFrames.inverse(tcpA), optical);
    var view = new Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw).rotate(new Vec3(1, 0, 0));
    if (view.z < 0.999) throw "The wrist camera must look along the tools' approach axis";
    var cameraOffset = Transform3.fromTranslation(cameraInA.x / 1000, cameraInA.y / 1000, cameraInA.z / 1000);
    for (tray in trayLayouts) {
      var lookTray = tray.id == "infeedTray" ? InfeedTray : OutfeedTray;
      var centre = [tray.frame.x, tray.frame.y, tray.frame.z + PartTray.SEAT_Z];
      var corners = [for (point in trayAssembly.markerLabelCorners()) {
        var world = AssemblyFrames.transformPoint(tray.frame, point[0], point[1], point[2]);
        new Vec3(world.x / 1000, world.y / 1000, world.z / 1000);
      }];
      var views = lookTray == InfeedTray ? TendingPoses.CALIBRATION_VIEWS + 1 : 1;
      for (index in 0...views) {
        var tilt = TendingReachGeometry.lookTilt(index);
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
    var cameraModel = machinekit.vision.DepthCamera.model();
    var opticalRotation = new Quat(cameraInA.qx, cameraInA.qy, cameraInA.qz, cameraInA.qw);
    function viewFits(request:TendingReachRequest, yaw:Float):Bool {
      var aim = request.aim;
      if (aim == null) return true;
      var desired = TendingReachGeometry.transform(TendingReachGeometry.requestFrame(request, graspWorld, yaw));
      var camera = Transform3.from(desired.translation(), desired.rotation().multiply(opticalRotation));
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
    var selectionOrder = [for (index in 0...requests.length) if (requests[index].aim != null) index]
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
    var lateralOffsets = [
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
    var height = TendingReach.RISER_HEIGHT_MM;
    var candidates:Array<ReachPlacementCandidate> = [];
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
        var limit = (switch Int.parse(argument.removePrefix("--max-placements=").trim()) {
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
        var index = (switch Int.parse(argument.removePrefix("--placement-index=").trim()) {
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
