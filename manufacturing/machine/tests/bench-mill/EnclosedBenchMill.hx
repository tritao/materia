import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cnc.controller.RobotInterfaceRole;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssembly.RobotZoneBox;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;
import materia.machine.control.DigitalSensor;
import materia.machine.fluid.FluidManifold;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillPedestal;
import materia.machine.milling.MillSupportTray;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.fluid.pneumatic.PneumaticCylinder;
import materia.machine.fluid.pneumatic.SolenoidValve;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

typedef MillBounds = {
  var low:Array<Float>;
  var high:Array<Float>;
}

private typedef PanelSpec = {
  var w:Float;
  var d:Float;
  var h:Float;
  var x:Float;
  var y:Float;
  var z:Float;
}

/** The tending mill: the bare machine on its stand, with a preset vise and convex enclosure panels. */
class EnclosedBenchMill extends MachineAssembly {
  /** Assumed air pressure switch setpoint: three quarters of the 600 kPa regulated supply. */
  public static inline final AIR_PRESSURE_SETPOINT_PA:Float = 450000;
  /** Assumed switch hysteresis, so supply ripple near the setpoint does not chatter. */
  public static inline final AIR_PRESSURE_HYSTERESIS_PA:Float = 30000;
  public final mill:BenchMill;
  /** Whether a seated reference workpiece is part of the machine assembly. Tended stock is free. */
  public final includesWorkpiece:Bool;
  public final standHeight:Float = 750;
  public final trayThickness:Float = 2;
  public final panelThickness:Float = 2;
  public final openingWidth:Float = 600;
  public final openingHeight:Float = 500;
  public final openingSillBelowRetractedHead:Float = 400;
  public final doorStroke:Float;
  public final envelope:MillBounds;
  public final opening:AssemblyFrame;
  public private(set) var loadPosition:Array<Float> = [];
  public final floorOffset:Float;
  public final panelIds:Array<String> = [];
  public final doorIds:Array<String> = [];
  public final standIds:Array<String> = [];
  /** Controller inputs `input1` to `inputN` carry this machine's own field heads. */
  public private(set) var fieldInputCount:Int = 0;
  /** The robot zone's boxes in this assembly's frame; robot motion during a closed cycle must stay outside them. */
  public private(set) var robotZoneBoxes:Array<RobotZoneBox> = [];
  final poses = Map<String, AssemblyFrame>();

  public function new(includesWorkpiece:Bool = true) {
    super();
    doorStroke = openingWidth + 10;
    this.includesWorkpiece = includesWorkpiece;
    mill = BenchMill(true, includesWorkpiece);
    floorOffset = standHeight + trayThickness;
    envelope = sweptBounds(mill);
    final left = envelope.low[0] - 30;
    final right = Math.max(envelope.high[0] + 30, openingWidth / 2 + doorStroke + 20);
    final front = envelope.low[1] - 30;
    final back = envelope.high[1] + 30;
    final bottom = floorOffset;
    final top = floorOffset + envelope.high[2] + 30;
    final coreModel = AssemblyModel("mm");
    mill.addTo(coreModel, "");
    final retracted = AssemblyState(coreModel.definition("mill-door-head"));
    retracted.setJoint("z", mill.specs[2].upper);
    final headBottom = retracted.worldPose("head").z;
    // Keep the sill at its established load-access height and raise the header
    // to clear the cobot's upper-arm envelope at the enclosure plane.
    opening = AssemblyFrames.translation(0, front, floorOffset + headBottom - openingSillBelowRetractedHead);
    final width = right - left;
    final depth = back - front;
    final centreX = (left + right) / 2;
    final centreY = (front + back) / 2;
    group("Chip protection and enclosure");
    panel("chipTray", {w: width, d: depth, h: trayThickness, x: centreX, y: centreY, z: standHeight});
    group("Machine");
    include("mill", mill, AssemblyFrames.translation(0, 0, floorOffset));
    exposePort("mains", "mill/powerSupply", "mains");
    // Mineral-cast shell carries a steel cap; small feet are recessed under its corners.
    final deckThickness = 8.0;
    final footHeight = 35.0;
    final pedestalHeight = standHeight - deckThickness - footHeight;
    final pedestal = MillPedestal(width, depth, pedestalHeight);
    group("Stand");
    include("stand", pedestal, AssemblyFrames.translation(centreX, centreY, footHeight));
    poses.set("stand/casting", AssemblyFrames.translation(centreX, centreY, footHeight));
    poses.set("stand/cap", AssemblyFrames.translation(centreX, centreY, standHeight - 20));
    addMemberConnector("chipTray",
      "castingSeat",
      AssemblyFrames.compose(AssemblyFrames.inverse(poseOf("chipTray")),
      AssemblyFrames.compose(poseOf("stand/casting"), pedestal.body.connector("mount").frame)));
    addMate("stand-on-tray", "fixed", "chipTray", "castingSeat", "stand/casting", "mount");
    standIds.push("stand/cap");
    standIds.push("stand/casting");
    addMemberConnector("stand/cap",
      "millSeat",
      AssemblyFrames.compose(AssemblyFrames.inverse(poseOf("stand/cap")),
      AssemblyFrames.translation(0, 0, floorOffset)));
    addMemberConnector("mill/base", "standSeat", AssemblyFrames.identity());
    addMate("mill-on-stand", "fixed", "stand/cap", "millSeat", "mill/base", "standSeat");
    // Steel strips pass through sealed tray slots and bear on the bed's 25 mm side rims.
    for (side in [-1, 1]) {
      final id = side < 0 ? "standSeatLeft" : "standSeatRight";
      fixed(id,
        MillPanel(25, 550, trayThickness),
        AssemblyFrames.translation(side * 247.5, 0, standHeight),
        "stand/cap");
      standIds.push(id);
    }

    fixed("standServicePanel",
      MillPanel(400, 4, 420, "painted steel"),
      AssemblyFrames.translation(centreX, front - 2, footHeight + 130),
      "stand/casting");
    standIds.push("standServicePanel");
    for (xi in [-1, 1]) {
      for (yi in [-1, 1]) {
        final id = 'standFoot${xi + 1}${yi + 1}';
        fixed(id,
          MillPanel(100, 100, footHeight),
          AssemblyFrames.translation(centreX + xi * (width / 2 - 100), centreY + yi * (depth / 2 - 100), 0),
          "stand/casting");
        standIds.push(id);
      }
    }
    group("Chip protection and enclosure");
    panel("enclosureLeft", {
      w: panelThickness,
      d: depth,
      h: top - bottom,
      x: left - panelThickness / 2,
      y: centreY,
      z: bottom
    });
    panel("enclosureRight", {
      w: panelThickness,
      d: depth,
      h: top - bottom,
      x: right + panelThickness / 2,
      y: centreY,
      z: bottom
    });
    panel("enclosureBack", {
      w: width,
      d: panelThickness,
      h: top - bottom,
      x: centreX,
      y: back + panelThickness / 2,
      z: bottom
    });
    panel("enclosureRoof", {w: width, d: depth, h: panelThickness, x: centreX, y: centreY, z: top});
    panel("frontLeft", {
      w: -openingWidth / 2 - left,
      d: panelThickness,
      h: top - bottom,
      x: (left - openingWidth / 2) / 2,
      y: front,
      z: bottom
    });
    panel("frontRight", {
      w: right - openingWidth / 2,
      d: panelThickness,
      h: top - bottom,
      x: (right + openingWidth / 2) / 2,
      y: front,
      z: bottom
    });
    panel("frontBottom", {w: openingWidth, d: panelThickness, h: opening.z - bottom, x: 0, y: front, z: bottom});
    panel("frontTop", {
      w: openingWidth,
      d: panelThickness,
      h: top - opening.z - openingHeight,
      x: 0,
      y: front,
      z: opening.z + openingHeight
    });
    final rail = MillPanel(doorStroke + openingWidth + 20, 20, 12, "aluminium 6061");
    final railPose = AssemblyFrames.translation(doorStroke / 2, front - 16, opening.z + openingHeight + 24);
    fixed("doorRail", rail, railPose, "chipTray");
    final sliderPose = AssemblyFrames.translation(0, railPose.y, railPose.z + rail.height);
    final slider = MillPanel(40, 20, 16, "aluminium 6061");
    addComponent("doorSlider", slider, sliderPose);
    poses.set("doorSlider", sliderPose);
    addMemberConnector("doorRail", "slide", AssemblyFrames.compose(AssemblyFrames.inverse(railPose), sliderPose));
    addMemberConnector("doorSlider", "slide", AssemblyFrames.identity());
    final doorCylinder = PneumaticCylinder("ISO6432", 25, doorStroke, 300);
    addMateOnAxis("door",
      "prismatic",
      "doorRail",
      "slide",
      "doorSlider",
      "slide",
      {
        axis: AssemblyVector(1, 0, 0),
        value: 0,
        limits: {lower: 0, upper: doorStroke, velocity: null, effort: null, overtravel: doorCylinder.endStopCompliance}
      });
    final frameWidth = 25.0;
    final leafDepth = 4.0;
    final leafY = front - 10;
    doorPanel("doorLeft", {
      w: frameWidth,
      d: leafDepth,
      h: openingHeight,
      x: -(openingWidth - frameWidth) / 2,
      y: leafY,
      z: opening.z
    });
    doorPanel("doorRight", {
      w: frameWidth,
      d: leafDepth,
      h: openingHeight,
      x: (openingWidth - frameWidth) / 2,
      y: leafY,
      z: opening.z
    });
    doorPanel("doorBottom", {
      w: openingWidth - 2 * frameWidth,
      d: leafDepth,
      h: frameWidth,
      x: 0,
      y: leafY,
      z: opening.z
    });
    doorPanel("doorTop", {
      w: openingWidth - 2 * frameWidth,
      d: leafDepth,
      h: frameWidth,
      x: 0,
      y: leafY,
      z: opening.z + openingHeight - frameWidth
    });
    doorPanel("doorWindow", {
      w: openingWidth - 2 * frameWidth,
      d: leafDepth,
      h: openingHeight - 2 * frameWidth,
      x: 0,
      y: leafY,
      z: opening.z + frameWidth
    }, "polycarbonate");
    // A closed cabinet is six panels too; it keeps its real material mass.
    group("Electrical");
    final cabinetX = right + 120;
    final cabinetY = back - 100;
    final cabinetZ = standHeight;
    panel("cabinetLeft", {w: 2, d: 200, h: 300, x: cabinetX - 100, y: cabinetY, z: cabinetZ}, false);
    panel("cabinetRight", {w: 2, d: 200, h: 300, x: cabinetX + 100, y: cabinetY, z: cabinetZ}, false);
    panel("cabinetFront", {w: 200, d: 2, h: 300, x: cabinetX, y: cabinetY - 100, z: cabinetZ}, false);
    panel("cabinetBack", {w: 200, d: 2, h: 300, x: cabinetX, y: cabinetY + 100, z: cabinetZ}, false);
    panel("cabinetBottom", {w: 200, d: 200, h: 2, x: cabinetX, y: cabinetY, z: cabinetZ}, false);
    panel("cabinetTop", {w: 200, d: 200, h: 2, x: cabinetX, y: cabinetY, z: cabinetZ + 300}, false);
    // The cabinet has its own floor-supported welded tube legs.
    for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        fixed('cabinetLeg${x + 1}${y + 1}',
          materia.machine.structural.RectTubeMember(30, 30, 2, cabinetZ),
          AssemblyFrames.translation(cabinetX + x * 80, cabinetY + y * 80, 0),
          "cabinetBottom");
      }
    }
    fixed("cncController",
      materia.machine.control.CncController(4, 16, 16, 4),
      AssemblyFrames.translation(cabinetX, cabinetY, cabinetZ + 10),
      "chipTray");
    for (axis in ["X", "Y", "Z"]) {
      final axisIndex = if (axis == "X") 1 else if (axis == "Y") 2 else 3;
      connectPorts('cnc-$axis-drive',
        "cncController",
        'axis$axisIndex',
        'mill/motor${axis}Driver',
        "bus");
    }
    connectPorts("cnc-spindle-drive", "cncController", "axis4", "mill/spindleMotorDriver", "bus");
    addMemberConnector("chipTray",
      "doorOpening",
      AssemblyFrames.compose(AssemblyFrames.inverse(poseOf("chipTray")), opening));
    exposeConnector("doorOpening", "chipTray", "doorOpening");
    // The door cylinder uses the real guided-member connector as its piston endpoint.
    // The vise owns its cylinder, body and rod; this enclosure only routes air to it.
    final mountState = state();
    final doorTip = mountState.worldConnector("doorSlider", "slide");
    final quarter = Math.sqrt(0.5);
    final doorAxis:AssemblyFrame = AssemblyFrame(0, 0, 0, 0, quarter, 0, quarter);
    final doorPose:AssemblyFrame = AssemblyFrame(doorTip.x - doorCylinder.bodyLength - doorCylinder.stemLength,
      doorTip.y, doorTip.z, doorAxis.qx, doorAxis.qy, doorAxis.qz, doorAxis.qw);
    group("Door");
    addComponent("doorCylinder", doorCylinder, doorPose);
    fixed("doorCylinderRod",
      doorCylinder.movingRod(),
      AssemblyFrame(doorTip.x, doorTip.y, doorTip.z, doorAxis.qx, doorAxis.qy, doorAxis.qz, doorAxis.qw),
      "doorSlider");
    final vise = mill.vise;
    if (vise == null) throw "Enclosed bench mill needs a pneumatic vise";
    // One FRL and the existing two-outlet manifold supply both double-solenoid valves.
    final serviceX = cabinetX;
    final serviceY = cabinetY;
    group("Pneumatics");
    addComponent("airSupply", AirSupply(600000), AssemblyFrames.translation(serviceX, serviceY, cabinetZ + 12));
    addComponent("airManifold",
      FluidManifold(Pneumatic, 3),
      AssemblyFrames.translation(serviceX, serviceY, cabinetZ + 125));
    addComponent("doorValve",
      SolenoidValve(true, false),
      AssemblyFrames.translation(serviceX - 48, serviceY, cabinetZ + 180));
    addComponent("viseValve",
      SolenoidValve(true, true, true),
      AssemblyFrames.translation(serviceX + 48, serviceY, cabinetZ + 180));
    final hose:BomItem = {
      partNumber: "REF-PNEU-HOSE-6MM",
      fingerprint: materia.machine.component.BomRevision.fingerprint("pneumatic-hose|6mm|polyurethane-PU", 1),
      description: "Assumed 6 mm polyurethane air hose",
      quantity: 1,
      material: "polyurethane PU",
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [
        materia.machine.component.Procurement.ProcurementCodec.requirement("outerDiameter", "mm", null, null, 6),
        materia.machine.component.Procurement.ProcurementCodec.choice("material", "polyurethane PU")
      ]
    };
    connectPorts("supply-to-manifold", "airSupply", "air", "airManifold", "input", hose);
    connectPorts("manifold-to-door-valve", "airManifold", "out1", "doorValve", "P", hose);
    connectPorts("manifold-to-vise-valve", "airManifold", "out2", "viseValve", "P", hose);
    connectPorts("door-extend-line", "doorValve", "A", "doorCylinder", "A", hose);
    connectPorts("door-retract-line", "doorValve", "B", "doorCylinder", "B", hose);
    final viseAirA = vise.port("airA", "mill/vise");
    final viseAirB = vise.port("airB", "mill/vise");
    connectPorts("vise-extend-line", "viseValve", "A", viseAirA.instanceId, viseAirA.portName, hose);
    connectPorts("vise-retract-line", "viseValve", "B", viseAirB.instanceId, viseAirB.portName, hose);
    connectPorts("door-coil-a", "cncController", "valve1", "doorValve", "coilA");
    connectPorts("door-coil-b", "cncController", "valve2", "doorValve", "coilB");
    connectPorts("vise-coil-a", "cncController", "valve3", "viseValve", "coilA");
    connectPorts("vise-coil-b", "cncController", "valve4", "viseValve", "coilB");
    addCylinder("door-cylinder", "door", "doorCylinder", "doorValve");
    addCylinder("vise-cylinder", "mill/vise/jaw", "mill/vise/cylinder", "viseValve");
    addSwitch("door-closed",
      "door",
      {lower: -doorCylinder.endStopCompliance, upper: 5, velocity: null, effort: null},
      2);
    addSwitch("door-open", "door", {lower: doorStroke - 5, upper: doorStroke, velocity: null, effort: null}, 2);
    addSwitch("vise-open", "mill/vise/jaw", {lower: 0, upper: 0.5, velocity: null, effort: null}, 0.25);
    addSwitch("vise-clamped",
      "mill/vise/jaw",
      {lower: vise.grippedPosition - 0.5, upper: vise.grippedPosition + 0.5, velocity: null, effort: null},
      0.25);
    addPresence("stock-present", "mill/vise/datum", 25);
    // Assumed: the switch trips at three quarters of the regulated supply, before the vise and door weaken much.
    addPressureSwitch("air-pressure", "airSupply", AIR_PRESSURE_SETPOINT_PA, AIR_PRESSURE_HYSTERESIS_PA);
    // The robot zone covers what the door moves through and what it encloses: the enclosure with
    // the leaves' plane across their whole travel, and the carriage's path along its rail above
    // the opening. The fixed rail itself is no hazard, so it stays outside the field.
    function box(low:Array<Float>, high:Array<Float>):RobotZoneBox return {
      x: (low[0] + high[0]) / 2,
      y: (low[1] + high[1]) / 2,
      z: (low[2] + high[2]) / 2,
      halfX: (high[0] - low[0]) / 2,
      halfY: (high[1] - low[1]) / 2,
      halfZ: (high[2] - low[2]) / 2
    };
    final enclosed = box([left - panelThickness, leafY - leafDepth / 2, bottom],
      [right + panelThickness, back + panelThickness, top + panelThickness]);
    final carriage = box([-slider.width / 2, sliderPose.y - slider.depth / 2, sliderPose.z],
      [doorStroke + slider.width / 2, sliderPose.y + slider.depth / 2, sliderPose.z + slider.height]);
    addMemberConnector("chipTray", "robotZone", AssemblyFrames.inverse(poseOf("chipTray")));
    robotZoneBoxes = [enclosed, carriage];
    addRobotZone("robot-zone", "chipTray/robotZone", robotZoneBoxes);
    // The CNC's robot interface finds its field sensors by role, and its drives through their switches' joints.
    for (binding in [
      {sensor: "door-open", role: RobotInterfaceRole.DoorOpen},
      {sensor: "door-closed", role: RobotInterfaceRole.DoorClosed},
      {sensor: "vise-open", role: RobotInterfaceRole.ViseOpen},
      {sensor: "vise-clamped", role: RobotInterfaceRole.ViseClamped},
      {sensor: "stock-present", role: RobotInterfaceRole.PartPresent},
      {sensor: "robot-zone", role: RobotInterfaceRole.RobotZone},
      {sensor: "air-pressure", role: RobotInterfaceRole.AirPressureOk}
    ]) {
      setSensorRole(binding.sensor, binding.role);
    }
    final zoneFront = enclosed.y - enclosed.halfY;
    final zoneTop = enclosed.z + enclosed.halfZ;
    // The logical switch and its field head share an ID; each head has a real cabinet input wire.
    final viseDatum = state().worldConnector("mill/vise/body", "datum");
    final heads = [
      {id: "door-closed", kind: "reed", x: -doorStroke / 2, y: railPose.y - 25, z: railPose.z + 18},
      {
        id: "door-open",
        kind: "reed",
        x: doorStroke / 2,
        y: railPose.y - 25,
        z: railPose.z + 18
      },
      {
        id: "vise-open",
        kind: "reed",
        x: viseDatum.x - 40,
        y: viseDatum.y,
        z: viseDatum.z + 30
      },
      {
        id: "vise-clamped",
        kind: "reed",
        x: viseDatum.x - 25,
        y: viseDatum.y,
        z: viseDatum.z + 30
      },
      {
        id: "stock-present",
        kind: "presence",
        x: viseDatum.x,
        y: viseDatum.y - 30,
        z: viseDatum.z + 30
      },
      // The scanner watches the zone from the enclosure's top front corner, outside the door's travel.
      {
        id: "robot-zone",
        kind: "scanner",
        x: left - 40,
        y: Math.min(zoneFront, carriage.y - carriage.halfY) - 20,
        z: zoneTop
      },
      // The pressure switch sits on the FRL's outlet side, beside its 60 mm body.
      {id: "air-pressure", kind: "pressure", x: serviceX + 38, y: serviceY, z: cabinetZ + 52}
    ];
    group("Electrical/Sensors");
    for (i in 0...heads.length) {
      final head = heads[i];
      fixed(head.id, DigitalSensor(head.kind), AssemblyFrames.translation(head.x, head.y, head.z), "chipTray");
      connectPorts('sensor-${head.id}', head.id, "signal", "cncController", 'input${i + 1}');
    }
    fieldInputCount = heads.length;
    loadPosition = nearestLoadPosition();
  }

  function panel(id:String, box:PanelSpec, enclosure:Bool = true):Void {
    final pose = AssemblyFrames.translation(box.x, box.y, box.z);
    final part:MachineComponent = id
      == "chipTray" ? MillSupportTray(materia.machine.component.ComponentValues().setNumber("width",
      box.w).setNumber("depth",
      box.d).setNumber("height",
      box.h).setNumber("millX",
      -box.x).setNumber("millY",
      -box.y)) : MillPanel(box.w,
      box.d,
      box.h);
    if (id == "chipTray") {
      addComponent(id, part, pose);
      poses.set(id, pose);
    } else {
      fixed(id, part, pose, "chipTray");
    }
    if (enclosure) panelIds.push(id);
  }
  function doorPanel(id:String, box:PanelSpec, material:String = "steel"):Void {
    fixed(id, MillPanel(box.w, box.d, box.h, material), AssemblyFrames.translation(box.x, box.y, box.z), "doorSlider");
    doorIds.push(id);
  }
  function poseOf(id:String):AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw 'Missing pose for $id';
    return pose;
  }
  function fixed(id:String, part:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, part, pose);
    poses.set(id, pose);
    addMemberConnector(parent, '$id-seat', AssemblyFrames.compose(AssemblyFrames.inverse(poseOf(parent)), pose));
    addMemberConnector(id, "seat", AssemblyFrames.identity());
    addMate('$id-mount', "fixed", parent, '$id-seat', id, "seat");
  }
  public function state():AssemblyState {
    final model = AssemblyModel("mm");
    addTo(model, "");
    return AssemblyState(model.definition("enclosed-bench-mill"));
  }

  /** Bring the vise to the doorway beside the retracted head, within the real table travels. */
  function nearestLoadPosition():Array<Float> {
    final state = state();
    for (spec in mill.specs) state.setJoint("mill/" + spec.id, 0);
    final zero = state.worldConnector("mill/vise/body", "seat");
    final vise = mill.vise;
    if (vise == null) throw "Loading needs a preset vise";
    final clearance = materia.robot.collision.CollisionClearance.MARGIN * 1000;
    final head = state.worldPose("mill/head");
    final separation = mill.head.width / 2 + vise.body.width / 2 + clearance;
    final targetXs = Math.abs(opening.x - head.x) >= separation ? [opening.x] : [
      head.x - separation,
      head.x + separation
    ];
    var best:Null<Array<Float>> = null;
    var bestDistance = Math.POSITIVE_INFINITY;
    final trials:Array<String> = [];
    for (targetX in targetXs) {
      for (spec in mill.specs) state.setJoint("mill/" + spec.id, 0);
      final result:Array<Float> = [];
      for (spec in mill.specs) {
        if (spec.id == "z") {
          result.push(spec.upper);
          continue;
        }
        state.setJoint("mill/" + spec.id, 1);
        final shifted = state.worldConnector("mill/vise/body", "seat");
        state.setJoint("mill/" + spec.id, 0);
        final dx = shifted.x - zero.x;
        final dy = shifted.y - zero.y;
        final dz = shifted.z - zero.z;
        final value = ((targetX
          - zero.x) * dx + (opening.y - zero.y) * dy + (opening.z - zero.z) * dz) / (dx * dx + dy * dy + dz * dz);
        result.push(Math.max(spec.lower, Math.min(spec.upper, value)));
      }
      for (index in 0...mill.specs.length) state.setJoint("mill/" + mill.specs[index].id, result[index]);
      final seat = state.worldConnector("mill/vise/body", "seat");
      trials.push('target=$targetX seat=${seat.x}/${seat.y} axes=$result');
      if (Math.abs(seat.x - head.x) < separation - 1e-6
        || Math.abs(seat.x - opening.x) + vise.body.width / 2 + clearance > openingWidth / 2) {
        continue;
      }
      final distance = Math.pow(seat.x - opening.x, 2) + Math.pow(seat.y - opening.y, 2);
      if (distance < bestDistance) {
        best = result;
        bestDistance = distance;
      }
    }
    if (best
      == null) {
      throw 'The table cannot load the vise beside the head through the doorway: zero=${zero.x}/${zero.y}, head=${head.x}, separation=$separation, opening=${opening.x}/$openingWidth; ${trials.join("; ")}';
    }
    return best;
  }

  /** Local geometry is read once; FK supplies its bounds at every travel corner. */
  static function sweptBounds(mill:BenchMill):MillBounds {
    final model = AssemblyModel("mm");
    mill.addTo(model, "");
    final state = AssemblyState(model.definition("mill-envelope"));
    final parts = [for (entry in mill.components()) {
      final part = entry.component.geometry();
      final bounds = part.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      final record = {
        id: entry.id,
        low: [lo.get_x(), lo.get_y(), lo.get_z()],
        high: [hi.get_x(), hi.get_y(), hi.get_z()]
      };
      part.close();
      record;
    }];
    final result:MillBounds = {
      low: [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY],
      high: [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY]
    };
    for (x in [mill.specs[0].lower,
      mill.specs[0].upper]) {
      for (y in [mill.specs[1].lower, mill.specs[1].upper]) {
        for (z in [
          mill.specs[2].lower,
          mill.specs[2].upper
        ]) {
          state.setJoint("x", x);
          state.setJoint("y", y);
          state.setJoint("z", z);
          for (part in parts) {
            final pose = state.worldPose(part.id);
            for (px in [part.low[0], part.high[0]]) {
              for (py in [part.low[1], part.high[1]]) {
                for (pz in [
                  part.low[2],
                  part.high[2]
                ]) {
                  final p = AssemblyFrames.transformPoint(pose, px, py, pz);
                  final values = [p.x, p.y, p.z];
                  for (axis in 0...3) {
                    result.low[axis] = Math.min(result.low[axis], values[axis]);
                    result.high[axis] = Math.max(result.high[axis], values[axis]);
                  }
                }
              }
            }
          }
        }
      }
    }
    return result;
  }
}
