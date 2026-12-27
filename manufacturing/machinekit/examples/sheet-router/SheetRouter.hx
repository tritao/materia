import machinekit.gantry.Gantry;
import machinekit.gantry.GantryParts.GantryPlate;
import machinekit.assembly.AxisBuilder;
import machinekit.component.AssumedCatalogComponent;
import machinekit.component.BomItem;
import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.ProcurementIntent;
import machinekit.routing.AtcSpindle;
import machinekit.routing.Collet;
import machinekit.routing.DustShoe;
import machinekit.routing.Spoilboard;
import machinekit.routing.ToolFork;
import machinekit.routing.ToolHolder;
import machinekit.routing.ToolLengthSetter;
import machinekit.routing.ToolRack;
import machinekit.routing.VacuumBlower;
import machinekit.routing.VacuumTable;
import machinekit.structural.FrameAssembly;
import machinekit.structural.LevelingFoot;
import machinekit.structural.RectTube;
import machinekit.structural.WeldedFrame;
import machinekit.structural.WeldedFrame.FrameWeld;
import machinekit.control.ControlCabinet;
import machinekit.fluid.FluidManifold;
import machinekit.pneumatic.AirSupply;
import machinekit.pneumatic.PneumaticCylinder;
import machinekit.pneumatic.SolenoidValve;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import cadkit.modeling.Vector;

/** Full-sheet reference machine; dimensions and bought-part ratings remain assumed. */
class SheetRouter extends Gantry {
  public final routerSpec:SheetRouterSpec;
  public final spindle:AtcSpindle;
  public final rack:ToolRack;
  public final shoe:DustShoe;
  public final table:VacuumTable;
  public final gaugeZero:AssemblyFrame;
  public final boardTop:Float;
  public final workOrigin:AssemblyFrame;
  public final rackPose:AssemblyFrame;
  public final base:WeldedFrame;
  public function new(?layout:SheetRouterSpec) {
    var chosen = layout ?? new SheetRouterSpec();
    super(chosen.gantry(), "SRT");
    routerSpec = chosen;
    spindle = new AtcSpindle();
    var reach = spindle.n("diameter") / 2 + 18;
    gaugeZero = F.translation(flangeZero.x, flangeZero.y - reach, flangeZero.z - 240);
    boardTop = gaugeZero.z - chosen.travelZ - chosen.longestTool;
    workOrigin = F.translation(0, gaugeZero.y, boardTop);
    table = new SheetRouterServiceTable(new ComponentValues().setNumber("width", chosen.workX).setNumber("length",
      chosen.workY));
    var board = new Spoilboard(new ComponentValues().setNumber("width",
      chosen.workX).setNumber("length", chosen.workY));
    var bedBottom = boardTop - board.n("thickness") - table.n("height");
    var left = requiredPose(zeroPoses, "frameLeft").x, right = requiredPose(zeroPoses, "frameRight").x;
    var front = requiredPose(zeroPoses, "frameFront").y, back = requiredPose(zeroPoses, "frameBack").y;
    base = buildBase(left, right, front, back, requiredPose(zeroPoses, "frameFront").z - 50, bedBottom,
      workOrigin.y, routerSpec.workY);
    rack = new ToolRack(new ComponentValues().setNumber("pitch", 220).setNumber("forkHeight",
      160).setNumber("coverStroke",
      600));
    rackPose = F.translation(chosen.workX / 2, gaugeZero.y + chosen.workY + 280, boardTop - 20);
    shoe = new DustShoe(new ComponentValues().setNumber("diameter", 150).setNumber("brushLength",
      40).setNumber("hoseRise",
      20).setNumber("hoseOffset",
      120).setNumber("hoseAngle",
      3 * Math.PI / 2));
    homeAfter("y", ["z", "x"]);
    bindMotorBrake("motorZ", "motorZ", "sheet-router/z-brake.release", "sheet-router/z-brake.released", 250, 100);
    // Raise the complete Z pattern, table and rack together: keep 149 mm below the ram
    // and recover 60 mm of beam-to-tip lever without shortening rail/block coverage.
    // The spindle stands upright, ahead of the slide; gauge is below its body.
    attach("spindleMount", new SheetSpindleSaddle("SRT-SPINDLE-SADDLE", spindle.n("diameter"), reach), gaugeZero,
      "zCarriage");
    attach("spindle", spindle, gaugeZero, "spindleMount");
    attach("spindleRelease",
      spindle.releaseCylinder(),
      F.compose(gaugeZero, F.translation(0, 0, spindle.n("length"))),
      "spindle");
    exposeConnector("spindleGauge", "spindle", "gauge");
    var holder = new ToolHolder();
    attach("holder", holder, gaugeZero, "spindle");
    var collet = new Collet(new ComponentValues().setNumber("toolDiameter", 12));
    attach("collet", collet, F.compose(gaugeZero, F.translation(0, 0, -holder.n("gaugeLength"))), "holder");
    attach("longestTool",
      new SheetRouterTool(chosen.longestTool - holder.n("gaugeLength")),
      F.compose(gaugeZero, F.translation(0, 0, -holder.n("gaugeLength"))),
      "holder");
    exposeConnector("toolTip", "longestTool", "tip");
    attach("base", base, F.identity(), "frameFront");
    buildChainSupports();
    var foot = new LevelingFoot();
    for (side in 0...2) {
      for (end in 0...4) {
        var x = side == 0 ? left : right, y = end == 3 ? 1575 : front + (back - front) * end / 2;
        attach('foot${side}${end}', foot, F.translation(x, y, 0), "base");
        attach('footCap${side}${end}', new SheetFootCap("SRT-FOOT-CAP"), F.translation(x, y, 88), "base");
      }
    }
    attach("vacuumTable", table, F.translation(chosen.workX / 2, gaugeZero.y + chosen.workY / 2, bedBottom), "base");
    attach("spoilboard",
      board,
      F.translation(chosen.workX / 2, gaugeZero.y + chosen.workY / 2, boardTop - board.n("thickness")),
      "vacuumTable");
    for (i in 0...table.zoneCount()) {
      var valve = table.zoneValve(i), zone = F.compose(zeroPose("vacuumTable"), table.zoneFrame(i));
      var row = (i / 2).toInt(), serviceY = zone.y + SheetRouterServiceTable.portOffsetY + (row == 1 ? 300 : 0);
      attach('zoneValve${i+1}',
        valve,
        F.translation(i % 2 == 0 ? left - 300 : right + 300, serviceY, bedBottom - valve.n("length")),
        "base");
      connectPorts('zone${i+1}', 'zoneValve${i+1}', "outlet", "vacuumTable", 'zone${i+1}');
    }
    for (side in 0...2) {
      var ys = [for (row in 0...3) zeroPose('zoneValve${row*2+side+1}').y], x = side == 0 ? left - 230 : right + 230;
      attach(side == 0 ? "vacuumServiceStandLeft" : "vacuumServiceStandRight",
        new SheetValveServiceStand(x, ys),
        F.identity(),
        "base");
    }
    attach("vacuumBlower", new VacuumBlower(), F.translation(right + 300, (front + back) / 2, 0), "base");
    attach("vacuumHeader", new SheetVacuumHeader("SRT-VACUUM-HEADER-4", 4),
      F.translation(right + 400, (front + back) / 2 + 600, 100), "base");
    attach("leftVacuumHeader",
      new SheetVacuumHeader("SRT-VACUUM-HEADER-3", 3),
      F.translation(left - 500, (front + back) / 2 + 600, 100),
      "base");
    connectPorts("vacuumFeed", "vacuumBlower", "vacuum", "vacuumHeader", "input");
    connectPorts("vacuumLeftTrunk", "vacuumHeader", "out1", "leftVacuumHeader", "input");
    for (row in 0...3) {
      connectPorts('vacuumLeftBranch$row', "leftVacuumHeader", 'out${row+1}', 'zoneValve${row*2+1}', "inlet");
      connectPorts('vacuumRightBranch$row', "vacuumHeader", 'out${4-row}', 'zoneValve${row*2+2}', "inlet");
    }
    // Forks open towards -Y, so their approach remains inside the extra Y travel.
    attach("toolRack", rack, rackPose, "base");
    // Retain the 880 mm plinth. The closed rack case supports the outer
    // pockets' 330 mm overhang; do not widen the solid plinth.
    attach("rackSupport",
      new GantryPlate("SRT-RACK-SUPPORT", "rack support", 880, 180, rackPose.z - bedBottom),
      F.translation(rackPose.x, rackPose.y, bedBottom),
      "base");
    for (i in 0...rack.parameterCount("pockets")) {
      var pocket = F.compose(rackPose, rack.pocketFrame(i));
      var pose:AssemblyFrame = new AssemblyFrame(pocket.x, pocket.y - rack.n("depth") / 2 - 50, pocket.z - 12, 0, 0, 1,
        0);
      attach('fork${i+1}', new ToolFork(), pose, "toolRack");
      attach('forkRiser${i+1}',
        new GantryPlate("SRT-FORK-RISER", "fork riser", 80, 12, pose.z - rackPose.z - rack.n("height")),
        F.translation(pose.x, rackPose.y - rack.n("depth") / 2 + 6, rackPose.z + rack.n("height")),
        "toolRack");
    }
    attach("setterPad",
      new GantryPlate("SRT-SETTER-PEDESTAL", "setter pedestal", 100, 100, boardTop - bedBottom),
      F.translation(100, rackPose.y - 220, bedBottom),
      "base");
    attach("setter", new ToolLengthSetter(), F.translation(100, rackPose.y - 220, boardTop), "setterPad");
    exposeConnector("setterTrigger", "setter", "trigger");
    attach("airSupply", new AirSupply(), F.translation(right + 300, front, 100), "base");
    attach("airManifold", new FluidManifold(Pneumatic, 2), F.translation(right + 300, front, 230), "base");
    connectPorts("airFeed", "airSupply", "air", "airManifold", "input");
    var shoeZero = F.compose(gaugeZero, F.translation(0, 0, 40));
    lift("shoeLift", "shoe", shoe, shoeZero, "spindle", shoe.liftCylinder(), shoe.n("liftStroke"), 0);
    var coverZ = Math.max(rackPose.z + rack.n("forkHeight") + 60,
      zeroPose("frameBack").z + spec.frameSection().height / 2 + 5);
    var cover = new SheetRouterAtcCover("SRT-ATC-COVER", rack.parameterCount("pockets") * rack.n("pitch") + 20);
    lift("rackCoverLift",
      "rackCover",
      cover,
      F.translation(rackPose.x, rackPose.y + rack.n("coverStroke"), coverZ),
      "toolRack",
      rack.coverCylinder(),
      rack.n("coverStroke"),
      0);
    var cabinetPose = F.translation(right + 600, front + 600, 0);
    attach("vfd", new machinekit.power.Vfd(), F.compose(cabinetPose, F.translation(-180, 0, 200)), "base");
    attach("brakeResistor",
      new machinekit.power.BrakeResistor(),
      F.compose(cabinetPose, F.translation(400, 0, 1050)),
      "base");
    attach("mainBreaker",
      new machinekit.power.CircuitBreaker(),
      F.compose(cabinetPose, F.translation(0, 0, 600)),
      "base");
    attach("mainContactor",
      new machinekit.power.Contactor(), F.compose(cabinetPose, F.translation(80, 0, 600)), "base");
    attach("safetyRelay",
      new machinekit.control.SafetyRelay(),
      F.compose(cabinetPose, F.translation(180, 0, 600)),
      "base");
    attach("emergencyStop",
      new machinekit.hmi.EmergencyStop(new ComponentValues().setInteger("blocks", 2)),
      F.compose(cabinetPose, F.translation(0, 200, 900)),
      "base");
    connectPorts("spindleMotor", "vfd", "motor", "spindle", "motor");
    connectPorts("vfdBrake", "vfd", "brake_resistor", "brakeResistor", "brake");
    // Safety contacts are physical parts only; SR17 authors and validates their wiring.
    var io:Array<{id:String, part:AssumedCatalogComponent}> = [];
    for (member in components()) {
      if ((member.component is AssumedCatalogComponent)) {
        io.push({
          id: member.id,
          part: cast(member.component, AssumedCatalogComponent)
        });
      }
    }
    attach("cabinet", ControlCabinet.forParts(io), F.translation(right + 600, front + 600, 0), "base");
    var connections = describe().machine.portConnections;
    for (member in components()) {
      for (port in member.component.ports()) {
        if (port.required == true) {
          var connected = false;
          for (edge in connections) {
            if ((edge.fromInstance == member.id
              && edge.fromPort == port.name) || (edge.toInstance == member.id && edge.toPort == port.name)) {
              connected = true;
            }
          }
          if (!connected) exposePort(member.id + "-" + port.name, member.id, port.name);
        }
      }
    }

    SheetRouterSizing.applyDriveJerkAssumptions(this);
  }
  function lift(joint:String,
      id:String,
      part:MachineComponent,
      pose:AssemblyFrame,
      parent:String,
      cylinder:PneumaticCylinder,
      stroke:Float,
      initial:Float):Void {
    var along = joint == "rackCoverLift" ? [0.0, -1.0, 0.0] : [0.0, 0.0, -1.0];
    var anchorX = joint == "rackCoverLift" ? 120.0 : -150.0;
    var anchorZ = joint == "rackCoverLift" ? 60.0 : 40.0;
    var up = joint == "rackCoverLift" ? [0.0, 0.0, 1.0] : [0.0, 1.0, 0.0];
    hang(id, part, pose, parent);
    seatAt(parent, joint + "Axis", F.translation(pose.x + anchorX, pose.y, pose.z + anchorZ));
    addMemberConnector(id, joint + "Axis", F.translation(anchorX, 0, anchorZ));
    addMateOnAxis(joint,
      "prismatic",
      parent,
      joint + "Axis",
      id,
      joint + "Axis",
      new AssemblyVector(along[0], along[1], along[2]),
      initial,
      {lower: 0.0, upper: stroke, velocity: null, effort: null});
    var c = joint + "Cylinder", v = joint + "Valve";
    // Cylinder and guided tip share the same axis and default extension.
    var extension = initial - cylinder.bodyLength - cylinder.stemLength;
    var body = AxisBuilder.orient(pose.x + anchorX + along[0] * extension,
      pose.y + along[1] * extension,
      pose.z + anchorZ + along[2] * extension,
      up,
      along);
    attach(c, cylinder, body, parent);
    if (joint == "shoeLift") attach(joint + "Bracket", new SheetShoeLiftBracket("SRT-SHOE-LIFT-BRACKET"), pose, id);
    else attach(joint + "Bracket",
      new GantryPlate("SRT-LIFT-ROD-BRACKET", "lift rod bracket", 80, 20, anchorZ),
      F.translation(pose.x + anchorX, pose.y, pose.z),
      id);
    attach(joint + "Rod",
      cylinder.movingRod(),
      AxisBuilder.orient(pose.x + anchorX, pose.y, pose.z + anchorZ, up, along),
      id);
    attach(v,
      new SolenoidValve(),
      F.translation(pose.x + (joint == "shoeLift" ? -220 : 220), pose.y, pose.z + 200),
      parent);
    connectPorts(joint + "Air", "airManifold", joint == "shoeLift" ? "out1" : "out2", v, "P");
    connectPorts(joint + "A", v, "A", c, "A");
    connectPorts(joint + "B", v, "B", c, "B");
    addCylinder(joint + "Drive", joint, c, v);
    addSwitch(joint + "Retracted", joint, {lower: 0.0, upper: 0.25, velocity: null, effort: null}, 0.1);
    addSwitch(joint + "Extended", joint, {lower: stroke - 0.25, upper: stroke, velocity: null, effort: null}, 0.1);
  }
  function buildChainSupports():Void {
    var beam = zeroPose("beam"), frame = zeroPose("frameLeft"), carriage = zeroPose("xCarriage");
    function box(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):SheetChainBox return {
      x: (x0 + x1) / 2,
      y: (y0 + y1) / 2,
      z: z0,
      w: x1 - x0,
      d: y1 - y0,
      h: z1 - z0
    };
    function support(id:String,
        parent:String,
        boxes:Array<SheetChainBox>,
        end:AssemblyFrame,
        ?cuts:Array<SheetChainBox>):Void attach(id,
      new SheetChainSupport("SRT-" + id.toUpperCase(), id, boxes, end, cuts),
      F.identity(),
      parent);
    for (binding in cableChainBindings) {
      var end = cableChainEnd(binding.axis, 0), fixed = binding.pose;
      if (binding.axis == "y") {
        support("chainYMovingBracket",
          "beam",
          [
            box(beam.x - 100, beam.y - 40, beam.z + 100, beam.x + 60, beam.y + 40, beam.z + 112),
            box(end.x - 20, end.y - 30, beam.z + 112, end.x + 20, end.y, end.z - 15.5),
            box(end.x - 25, end.y - 10, end.z - 17.5, end.x + 25, end.y, end.z + 17.5)
          ],
          end,
          [box(end.x - 20, end.y - 11, end.z - 12.5, end.x + 20, end.y + 1, end.z + 12.5)]);
        var post = frame.x - 400;
        support("chainYFixedBracket", "frameLeft", [
          // Keep the mounting arm below the Y preload unit swept envelope.
          box(post - 20, fixed.y - 20, frame.z - 12, frame.x - 50, fixed.y + 20, frame.z), box(post - 20,
            fixed.y - 20,
            frame.z,
            post + 20,
            fixed.y + 20,
            fixed.z - 15.5), box(post - 20,
            fixed.y - 20,
            fixed.z - 27.5,
            fixed.x + 25,
            fixed.y + 20,
            fixed.z - 15.5)
        ], fixed);
      } else {
        var plate = cast(component("xCarriage"), GantryPlate);
        var carriageTop = carriage.z + plate.depth / 2;
        support("chainXMovingBracket",
          "xCarriage",
          [
            box(carriage.x - 40, carriage.y - 40, carriageTop - 12, carriage.x + 40, carriage.y + 40, carriageTop),
            box(carriage.x - 35, carriage.y - 15, carriageTop, carriage.x - 5, carriage.y + 15, end.z - 15.5),
            box(end.x - 40, carriage.y - 20, end.z - 27.5, end.x, end.y + 25, end.z - 15.5),
            box(end.x - 10, end.y - 25, end.z - 17.5, end.x, end.y + 25, end.z + 17.5)
          ],
          end,
          [box(end.x - 11, end.y - 20, end.z - 12.5, end.x + 1, end.y + 20, end.z + 12.5)]);
        var post = beam.y + 420;
        support("chainXFixedBracket",
          "beam",
          [
            box(fixed.x - 20, beam.y + 50, beam.z, fixed.x + 20, post + 20, beam.z + 12),
            box(fixed.x - 20, post - 20, beam.z + 12, fixed.x + 20, post + 20, fixed.z - 15.5),
            box(fixed.x - 20, fixed.y - 25, fixed.z - 27.5, fixed.x + 20, post + 20, fixed.z - 15.5)
          ],
          fixed);
      }
    }
  }
  static function requiredPose(poses:Map<String, AssemblyFrame>, id:String):AssemblyFrame {
    var pose = poses.get(id);
    if (pose == null) throw 'Missing zero pose for $id';
    return pose;
  }
  static function buildBase(left:Float, right:Float, front:Float, back:Float, top:Float, bed:Float,
      workOriginY:Float, workY:Float):WeldedFrame {
    var frame = new FrameAssembly(), ids:Array<String> = [], welds:Array<FrameWeld> = [];
    var tube = new RectTube(100, 100, 6), cross = new RectTube(100, 80, 4);
    function member(id:String, a:Array<Float>, b:Array<Float>, profile:RectTube):Void {
      frame.point(id + "a", a[0], a[1], a[2]);
      frame.point(id + "b", b[0], b[1], b[2]);
      frame.member(id, id + "a", id + "b", profile);
      ids.push(id);
    }
    for (side in 0...2) {
      var x = side == 0 ? left : right;
      member('lower$side', [x, front, 180], [x, back, 180], tube);
      for (end in 0...4) {
        var y = end == 3 ? 1575 : front + (back - front) * end / 2;
        member('post$side$end', [x, y, 100], [x, y, top], tube);
        welds.push({a: 'lower$side', b: 'post$side$end', legSize: 6});
      }
    }
    for (i in 0...7) {
      var y = workOriginY + workY * i / 6;
      member('tableCross$i', [left, y, bed - 40], [right, y, bed - 40], cross);
      // Side stringers meet every table crossmember.
      for (side in 0...2) welds.push({a: 'tableSide$side', b: 'tableCross$i', legSize: 5});
    }
    member("rackCross",
      [left, workOriginY + workY + 260, bed - 40],
      [right, workOriginY + workY + 260, bed - 40],
      cross);
    for (side in 0...2) {
      welds.push({a: 'tableSide$side', b: "rackCross", legSize: 5});
      var x = side == 0 ? left : right;
      member('tableSide$side', [x, front, bed - 40], [x, back, bed - 40], cross);
      for (end in 0...4) welds.push({a: 'tableSide$side', b: 'post$side$end', legSize: 5});
    }
    // Triangulate side, end and lower planes without crossing the work envelope.
    var brace = new RectTube(80, 80, 4);
    for (side in 0...2) {
      for (bay in 0...2) {
        var x = side == 0 ? left : right,
          y0 = front + (back - front) * bay / 2,
          y1 = front + (back - front) * (bay + 1) / 2;
        member('sideBrace${side}${bay}a', [x, y0, 180], [x, y1, top], brace);
        member('sideBrace${side}${bay}b', [x, y1, 180], [x, y0, top], brace);
        welds.push({a: 'sideBrace${side}${bay}a', b: 'sideBrace${side}${bay}b', legSize: 5});
        for (name in ['sideBrace${side}${bay}a', 'sideBrace${side}${bay}b']) {
          welds.push({a: name, b: 'lower$side', legSize: 5});
          welds.push({a: name, b: 'post$side$bay', legSize: 5});
          welds.push({a: name, b: 'post$side${bay+1}', legSize: 5});
        }
      }
    }
    for (end in 0...2) {
      var y = end == 0 ? front : back;
      // The front mouth must pass a full sheet at boardTop; keep its braces below the plenum.
      var endTop = end == 0 ? Math.min(top, 430) : top;
      member('endBrace${end}a', [left, y, 180], [right, y, endTop], brace);
      member('endBrace${end}b', [right, y, 180], [left, y, endTop], brace);
      welds.push({a: 'endBrace${end}a', b: 'endBrace${end}b', legSize: 5});
      for (name in ['endBrace${end}a', 'endBrace${end}b']) {
        for (side in 0...2) {
          welds.push({
            a: name,
            b: 'post$side${end*2}',
            legSize: 5
          });
        }
      }
    }
    for (bay in 0...2) {
      var y0 = front + (back - front) * bay / 2, y1 = front + (back - front) * (bay + 1) / 2;
      member('planBrace${bay}a', [left, y0, 180], [right, y1, 180], brace);
      member('planBrace${bay}b', [right, y0, 180], [left, y1, 180], brace);
      welds.push({a: 'planBrace${bay}a', b: 'planBrace${bay}b', legSize: 5});
      for (name in ['planBrace${bay}a', 'planBrace${bay}b']) {
        for (side in 0...2) {
          welds.push({
            a: name,
            b: 'lower$side',
            legSize: 5
          });
        }
      }
    }
    return new WeldedFrame("SRT-BASE-FRAME", 'sheet-router-$workY', frame, ids, [], welds,
      [left, right, front, back, top, bed, workOriginY, workY], 1);
  }
  /** Axis coordinate needed to bring the spindle gauge to a world position. */
  public function gaugeCoordinates(world:AssemblyFrame):Array<Float> return [
    world.x - gaugeZero.x,
    world.y - gaugeZero.y,
    gaugeZero.z - world.z
  ];
}

class SheetRouterTool extends MachineComponent {
  public final length:Float;
  public function new(length:Float) {
    super('REFERENCE-ROUTER-TOOL-$length', 'Longest assumed router tool envelope', 'steel', true);
    this.length = length;
    addFacet(new ProcurementIntent(NotSupplied));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    addConnector("tip", Axis, F.translation(0, 0, -length));
  }
  override function get_bom():BomItem {
    var item = super.get_bom();
    return {
      partNumber: "REFERENCE-ROUTER-TOOL-" + Dimension.format(length),
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }
  override public function revisionFingerprint():Null<String> {
    var number = ComponentNumberKey.encode;
    return BomRevision.fingerprint(["SheetRouterTool", materialSpec(), number(length)].join("|"),
      1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> return b.label(b.cylinderZ(6, -length, 0), "Tool");
}

/** Offset lifting bracket passes below the moving plate and outside its side boxes. */
class SheetShoeLiftBracket extends MachineComponent {
  public function new(drawing:String) {
    super("SHEET-SHOE-OFFSET-LIFT", "Offset shoe lift bracket", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("welding and machining")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber, materialSpec()];
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    return b.label(b.unionAll([
      b.label(box(110, 20, 6, -120, 0, -20), "Arm"),
      b.label(box(20, 20, 60, -150, 0, -20), "Upright"),
      b.label(box(40, 20, 6, -150, 0, 34), "Lift tab")
    ]), "Bracket");
  }
}

/** Two spaced clamps react spindle moments into a vertical plate through a bolt couple. */
class SheetSpindleSaddle extends MachineComponent {
  public final diameter:Float;
  public final reach:Float;
  public function new(drawing:String, diameter:Float, reach:Float) {
    super('SHEET-SPINDLE-SADDLE-$diameter-$reach', "Two-level spindle clamp saddle", "aluminium 6061", true);
    this.diameter = diameter;
    this.reach = reach;
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("machining")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    for (x in [-50.0, 50.0]) {
      for (z in [110.0, 230.0]) addConnector('mount$x-$z', Mount, F.translation(x, reach, z));
    }
  }
  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber, materialSpec(), ComponentNumberKey.encode(diameter), ComponentNumberKey.encode(reach)];
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var parts:Array<cadkit.parametric.Feature> = [b.label(box(160, 16, 160, 0, reach - 8, 90), "Back plate")];
    for (k => z in [100.0, 220.0]) {
      parts.push(b.label(b.cylinderZ(diameter / 2 + 20, z, z + 20), 'Clamp ring ${k + 1}'));
      parts.push(b.label(box(120, reach, 20, 0, reach / 2, z), 'Web ${k + 1}'));
    }
    var tools:Array<cadkit.parametric.Feature> = [b.cylinderZ(diameter / 2 + 0.2, 89, 251)], labels = ["Spindle bore"];
    for (k => z in [100.0, 220.0]) {
      tools.push(box(2, diameter + 40, 22, 0, -(diameter + 40) / 2, z - 1));
      labels.push('Clamp slit ${k + 1}');
    }
    for (x in [-50.0, 50.0]) {
      for (z in [110.0, 230.0]) {
        tools.push(b.cylinderAlong(new Vector(x, reach + 1, z), new Vector(0, -1, 0), 3.3, 0, 18));
        labels.push('Mount bolt ${labels.length - 2}');
      }
    }
    // Trim the ring flats to the actual plate mounting plane.
    tools.push(box(diameter + 100, 100, 200, 0, reach + 50, 80));
    labels.push("Mounting plane");
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Saddle"), tools, labels), "Machined saddle");
  }
}

/** Assumed common vacuum header; zone isolation stays in the six separate valves. */
class SheetVacuumHeader extends MachineComponent {
  public final outletXs:Array<Float>;
  public function new(drawing:String, branches:Int = 6) {
    super('SHEET-VACUUM-HEADER-$branches', '$branches-branch vacuum distribution header', "aluminium 6061", true);
    outletXs = branches == 4 ? [-200.0,
      -100.0, 50.0, 200.0] : [for (i in 0...branches) -200.0 + 400.0 * i / (branches - 1)];
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("machining")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    addConnector("input", Mount, F.translation(250, 0, 50));
    addPort({name: "input", kind: Vacuum, role: Consumer, iface: Thread("G2"), required: true, connector: "input"});
    for (i in 1...branches + 1) {
      addConnector('out$i', Mount, F.translation(outletXs[i - 1], 0, 100));
      addPort({name: 'out$i', kind: Vacuum, role: Supply, iface: Thread("G2"), required: true, connector: 'out$i'});
      addBridge("input", 'out$i');
    }
  }
  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber, materialSpec()];
    for (x in outletXs) inputs.push(ComponentNumberKey.encode(x));
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var tools:Array<cadkit.parametric.Feature> = [b.cylinderAlong(new Vector(-235, 0, 50), Vector.X(), 30, 0, 486)],
      labels = ["Manifold bore"];
    for (k => x in outletXs) {
      tools.push(b.cylinderZ(25, 50, 101, x, 0));
      labels.push('Outlet ${k + 1}');
    }
    return b.label(b.cutAll(b.label(b.boxBetween(-250, 250, -50, 50, 0, 100), "Header block"), tools, labels),
      "Header");
  }
}

/** Nominal M20 threaded leg cap: bore is the semantic thread's major-diameter envelope. */
class SheetFootCap extends MachineComponent {
  public function new(drawing:String) {
    super("SHEET-LEG-CAP-M20", "Assumed M20 threaded leg cap", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("machining")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber, materialSpec()];
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.cutAll(b.label(b.boxBetween(-50, 50, -50, 50, 0, 12), "Cap"), [b.cylinderZ(10, -1, 13)],
      ["Thread bore"]), "Bored cap");
}

typedef SheetChainBox = {
  var x:Float;
  var y:Float;
  var z:Float;
  var w:Float;
  var d:Float;
  var h:Float;
}

/** Welded chain support envelopes; feet sit outside the moving motor housings. */
class SheetChainSupport extends MachineComponent {
  final boxes:Array<SheetChainBox>;
  final cuts:Array<SheetChainBox>;
  public function new(drawing:String, id:String, boxes:Array<SheetChainBox>, end:AssemblyFrame,
      ?cuts:Array<SheetChainBox>) {
    super("SHEET-" + id, "Cable-chain support " + id, "steel", true);
    this.boxes = boxes;
    this.cuts = cuts ?? [];
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("welding and machining")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    for (box in boxes) {
      if (box.w <= 0 || box.d <= 0 || box.h <= 0) throw "Invalid chain support dimensions";
    }
    addConnector("chain", Mount, end);
  }
  override public function revisionFingerprint():Null<String> {
    var inputs = [drawingNumber, materialSpec()];
    for (box in boxes) {
      for (v in [box.x, box.y, box.z, box.w, box.d, box.h]) inputs.push(ComponentNumberKey.encode(v));
    }
    inputs.push("cuts");
    for (box in cuts) {
      for (v in [box.x, box.y, box.z, box.w, box.d, box.h]) inputs.push(ComponentNumberKey.encode(v));
    }
    return BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var body = b.label(b.unionAll([for (k => member in boxes) b.label(box(member.w, member.d, member.h, member.x,
      member.y, member.z), 'Member ${k + 1}')]), "Support");
    if (cuts.length == 0) return body;
    return b.label(b.cutAll(body, [for (c in cuts) box(c.w, c.d, c.h, c.x, c.y, c.z)],
      [for (k in 0...cuts.length) 'Cut ${k + 1}']), "Cut support");
  }
}
