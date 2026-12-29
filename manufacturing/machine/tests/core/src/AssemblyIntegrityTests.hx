import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.AssemblyIntegrity.IntegrityOptions;
import materia.machine.assembly.AssemblyIntegrity.IntegrityReport;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.assembly.RackMount;
import materia.machine.assembly.Sense;
import materia.machine.assembly.Transmission;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.structural.SeatedPlate;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;

/** `AssemblyIntegrity` on small assemblies with one defect each, and on their sound versions. */
class AssemblyIntegrityTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'Assembly integrity: $message';
  }

  static function codes(report:IntegrityReport):Array<String> return [for (item in report.errors()) item.code];

  static function expectClean(report:IntegrityReport, label:String):Void check(report.errors().length == 0,
    '$label should be sound, found: ${[for (item in report.errors()) item.message].join("; ")}');

  static function expectOnly(report:IntegrityReport, wanted:Array<String>, label:String):Void {
    final found = codes(report);
    for (code in wanted) check(found.contains(code), '$label should report $code, found $found');
    for (code in found) {
      check(wanted.contains(code),
        '$label should not report $code: ${[for (item in report.errors()) item.message].join("; ")}');
    }
  }

  /** A plate on a plate, `lift` mm above (negative: sunk into) the lower one's top. */
  static function stack(lift:Float, baseZ:Float = 0):AxisBuilder {
    final builder = AxisBuilder();
    builder.place("base", GantryPlate("TEST-INTEGRITY-BASE", "Integrity base", 100, 100, 10),
      AssemblyFrames.translation(0, 0, baseZ));
    builder.attach("top",
      GantryPlate("TEST-INTEGRITY-TOP", "Integrity top", 50, 50, 10),
      AssemblyFrames.translation(0, 0, baseZ + 10 + lift),
      "base");
    return builder;
  }

  static function beltSupports():Void {
    function loop(lift:Float):AxisBuilder {
      final builder = AxisBuilder();
      builder.place("base", GantryPlate("TEST-BELT-BASE", "Base", 100, 100, 10), AssemblyFrames.identity());
      for (side in ["left", "right"]) {
        builder.attach(side, GantryPlate("TEST-BELT-" + side, "Pulley contact", 10, 10, 10),
          AssemblyFrames.translation(side == "left" ? -20 : 20, 0, 10), "base");
        builder.addMemberConnector(side, "wrap", AssemblyFrames.identity());
      }
      builder.attach("belt", GantryPlate("TEST-BELT-ENVELOPE", "Closed loop envelope", 50, 10, 2),
        AssemblyFrames.translation(0, 0, 20 + lift), "base");
      builder.addBeltPath({
        belt: "belt",
        wraps: [
          {instanceId: "left", connectorName: "wrap"}, {instanceId: "right", connectorName: "wrap"}
        ]
      });
      return builder;
    }
    expectClean(AssemblyIntegrity.check(loop(0), {floorZ: 0}),
      "a stationary belt envelope is supported by its declared pulley contacts");
    expectOnly(AssemblyIntegrity.check(loop(2), {floorZ: 0}),
      ["integrity.support.gap", "integrity.support.ground"],
      "a declared belt path cannot conceal missing physical support");
  }

  static function interfaceLayers():Void {
    function layered(width:Float, thickness:Float, declared:Bool):AxisBuilder {
      final builder = stack(1);
      final layer:MachineComponent = declared
        ? materia.machine.structural.LinearMountReplication(materia.machine.component.ComponentValues()
        .setNumber("width", width).setNumber("length", width).setNumber("thickness", thickness))
        : GantryPlate("TEST-UNDECLARED-LAYER", "Undeclared layer", width, width, thickness);
      builder.attach("layer", layer, AssemblyFrames.translation(0, 0, 10), "base");
      builder.attach("cap", GantryPlate("TEST-LAYER-CAP", "Carried member", 20, 20, 2),
        AssemblyFrames.translation(0, 0, 21), "top");
      return builder;
    }
    expectClean(AssemblyIntegrity.check(layered(80, 1, true), {floorZ: 0, minContactArea: 625}),
      "a declared physical layer supports both faces of a fixed mate");
    check(codes(AssemblyIntegrity.check(layered(80, 0.5, true), {floorZ: 0})).contains("integrity.support.gap"),
      "a layer missing its upper contact cannot bridge a mate gap");
    check(codes(AssemblyIntegrity.check(layered(80, 1, false), {floorZ: 0})).contains("integrity.support.gap"),
      "an undeclared intervening body cannot conceal a mate gap");
    check(codes(AssemblyIntegrity.check(layered(10, 1, true),
      {floorZ: 0, minContactArea: 625})).contains("integrity.contact.area"),
      "a declared layer must supply the required contact area on both sides");
  }

  public static function run():Void {
    interfaceLayers();
    for (id in ["machine/bed/rail-seat-bolt1", "guide00", "column/lifting-point2"])
      check(materia.machine.assembly.OccurrenceNames.problems(id).length == 0, 'readable occurrence $id');
    for (id in ["bed/anchor-deadbeef-bolt", "anchor-ABCDEF12", "seat-1.25", "seat-.5", "seat-2."])
      check(materia.machine.assembly.OccurrenceNames.problems(id).length > 0, 'unreadable occurrence $id rejected');
    var namingRejected = false;
    try materia.machine.assembly.OccurrenceNames.requireReadable(["sound-role", "anchor-deadbeef"])
    catch (_:Exception) namingRejected = true;
    check(namingRejected, "export naming check rejects unreadable paths");
    final badNames = AxisBuilder();
    badNames.place("anchor-deadbeef", GantryPlate("TEST-NAMING-PLATE", "Naming test", 20, 20, 5),
      AssemblyFrames.identity());
    expectOnly(AssemblyIntegrity.check(badNames), ["assembly.occurrence-name"],
      "assembly integrity rejects hashed occurrence ids");
    beltSupports();
    expectClean(AssemblyIntegrity.check(stack(0), {floorZ: 0}), "a plate standing on a plate on the floor");
    expectOnly(AssemblyIntegrity.check(stack(5)),
      ["integrity.support.gap", "integrity.support.ground"],
      "a plate fixed 5 mm above its base");
    expectOnly(AssemblyIntegrity.check(stack(-2)), ["integrity.overlap"], "a plate sunk 2 mm into its base");
    expectOnly(AssemblyIntegrity.check(stack(0, 5), {floorZ: 0}),
      ["integrity.support.ground"],
      "a stack 5 mm above the floor");
    expectClean(AssemblyIntegrity.check(stack(0, 5)), "a stack with no floor stated");
    sweeps();
    seated();
    racks();
    screws();
    screwAxes();
    strictChecks();
    journals();
    isolation();
    println("assembly integrity: support, interference, sweep, drive and isolation checks pass");
  }

  /**
   * A live copper bar on a steel base is joined to it; with a phenolic block between them it is not, and an aluminium
   * block between them joins them again (through the block, which the path names).
   */
  static function isolation():Void {
    function bar(between:Null<String>):AxisBuilder {
      final builder = AxisBuilder();
      final base = GantryPlate("TEST-ISO-BASE", "Isolation base", 100, 100, 10);
      base.setMaterial("steel");
      builder.place("base", base, AssemblyFrames.translation(0, 0, 0));
      var under = "base";
      var z = 10.0;
      if (between != null) {
        final block = GantryPlate("TEST-ISO-BLOCK", "Isolation block", 40, 40, 5);
        block.setMaterial(between);
        builder.attach("block", block, AssemblyFrames.translation(0, 0, z), "base");
        under = "block";
        z += 5;
      }
      final live = GantryPlate("TEST-ISO-LIVE", "Live bar", 30, 30, 10);
      live.setMaterial("copper");
      builder.attach("live", live, AssemblyFrames.translation(0, 0, z), under);
      return builder;
    }
    final apart:IntegrityOptions = {floorZ: 0.0, electricallyApart: [{live: "live", ground: "base"}]};
    expectOnly(AssemblyIntegrity.check(bar(null), apart), ["integrity.live-path"], "a copper bar on a steel base");
    expectClean(AssemblyIntegrity.check(bar("phenolic laminate"), apart), "a copper bar on a phenolic block");
    final through = AssemblyIntegrity.check(bar("aluminium 6061"), apart);
    expectOnly(through, ["integrity.live-path"], "a copper bar on an aluminium block");
    check(through.errors()[0].message.contains("live - block - base"),
      'the live path should name the block: ${through.errors()[0].message}');
  }

  /** The new checks are off unless asked for; `strict` turns on the running gap, contact area and flange cut-out. */
  static function strictChecks():Void {
    final strict:IntegrityOptions = {strict: true};
    // A face that only rubs: a wall flush with the side of the block that runs past it. No volume is shared, so the
    // overlap check passes; the running gap does not.
    function rubbing(clear:Float):AxisBuilder {
      final builder = AxisBuilder();
      final up = [0.0, 0, 1];
      final along = [1.0, 0, 0];
      final block = LinearRailBlock.metric("MGN12C");
      final rail = LinearRail.metric("MGN12C", 300);
      // The rail's frame is on its running surface; its foot stands on the base.
      final top = 10 + rail.spec.railHeight;
      builder.place("base", GantryPlate("TEST-STRICT-BASE", "Strict base", 400, 120, 10),
        AssemblyFrames.translation(150, 0, 0));
      builder.attach("rail", rail, AxisBuilder.orient(0, 0, top, up, along), "base");
      builder.slide({id: "x", lower: 0, upper: 100, initial: 0},
        "rail",
        "block",
        block,
        AxisBuilder.orient(50, 0, top, up, along),
        {x: 1.0, y: 0.0, z: 0.0});
      final wallY = block.spec.blockWidth / 2 + clear + 5;
      builder.attach("wall",
        GantryPlate("TEST-STRICT-WALL", "Strict wall", 300, 10, 40),
        AssemblyFrames.translation(150, wallY, 10),
        "base");
      return builder;
    }
    expectClean(AssemblyIntegrity.check(rubbing(0)), "a block running along a flush wall, new checks off");
    expectOnly(AssemblyIntegrity.check(rubbing(0), strict), ["integrity.gap"], "a block rubbing a wall");
    expectOnly(AssemblyIntegrity.check(rubbing(0.5), strict),
      ["integrity.gap"],
      "a block running 0.5 mm from a wall");
    expectClean(AssemblyIntegrity.check(rubbing(5), strict), "a block running 5 mm from a wall");
    expectClean(AssemblyIntegrity.check(rubbing(0.5), {runningGap: 0.25}),
      "a block 0.5 mm from a wall against a 0.25 mm running gap");

    // A part carried by a 20 x 20 tab on a large plate.
    function tabbed(tab:Float):AxisBuilder {
      final builder = AxisBuilder();
      builder.place("base", GantryPlate("TEST-STRICT-BASE2", "Strict base", 200, 200, 10),
        AssemblyFrames.translation(0, 0, 0));
      builder.attach("tab", GantryPlate("TEST-STRICT-TAB", "Strict tab", tab, tab, 40),
        AssemblyFrames.translation(0, 0, 10), "base");
      builder.attach("load", GantryPlate("TEST-STRICT-LOAD", "Strict load", 120, 120, 10),
        AssemblyFrames.translation(0, 0, 50), "tab");
      return builder;
    }
    expectClean(AssemblyIntegrity.check(tabbed(20)), "a part on a 20 mm tab, new checks off");
    expectOnly(AssemblyIntegrity.check(tabbed(20), strict), ["integrity.contact.area"], "a part on a 20 x 20 mm tab");
    expectClean(AssemblyIntegrity.check(tabbed(60), strict), "a part on a 60 x 60 mm tab");

    // A servo on a plate: cut for its pilot and bolts, drilled for the shaft only, or no plate under its flange.
    final motor = LeadshineServo.model("ELM2H-0400LA60E");
    function motorOn(plate:MachineComponent):AxisBuilder {
      final builder = AxisBuilder();
      builder.place("plate", plate, AssemblyFrames.translation(0, 0, 0));
      builder.attach("motor", motor, AssemblyFrames.translation(0, 0, 0), "plate");
      return builder;
    }
    final cut = GantryPlate("TEST-STRICT-MOTOR-PLATE", "Strict motor plate", 100, 100, 8, motor,
      AssemblyFrames.translation(0, 0, 0));
    expectClean(AssemblyIntegrity.check(motorOn(cut), strict), "a servo on a plate cut for it");
    final shaftOnly = AssemblyIntegrity.check(motorOn(ShaftHolePlate()), strict);
    check(codes(shaftOnly).contains("integrity.mount.cutout"),
      'a plate with a shaft hole only must lack the cut-out, found ${codes(shaftOnly)}');
    final plain =
      AssemblyIntegrity.check(motorOn(GantryPlate("TEST-STRICT-UNCUT", "Strict uncut plate", 100, 100, 8)), strict);
    check(codes(plain).contains("integrity.mount.cutout"),
      'an uncut plate must lack the cut-out, found ${codes(plain)}');
  }

  /**
   * A shaft turns in a bearing of body A. A cap in A (it carries a journal, too) stands 0.5 mm from the shaft's end: the shaft
   * runs in its own mount, which is fine. A motor fixed in an unrelated body B (it carries a journal, too) stands 1 mm from the
   * shaft's side: that is not the bearing the shaft turns in, so it is still a rubbing contact (`integrity.gap`). The sweep
   * turns the shaft, so the shaft and the parts it stands near move relative to each other.
   */
  static function journals():Void {
    function build(withMotor:Bool):AxisBuilder {
      final builder = AxisBuilder();
      final up = [0.0, 0, 1];
      final along = [1.0, 0, 0];
      builder.place("base", GantryPlate("TEST-JOURNAL-BASE", "Journal base", 90, 30, 10),
        AssemblyFrames.translation(25, 0, 0));
      builder.attach("bearing", JournalBox("BEARING", 20, 20, 20, true), AssemblyFrames.translation(0, 0, 10),
        "base");
      builder.hang("shaft", JournalBox("SHAFT", 10, 10, 40, false), AxisBuilder.orient(10, 0, 20, up, along),
        "bearing");
      builder.addMateOnAxis("turn", "continuous", "bearing", "to-shaft", "shaft", "attach-shaft",
        {axis: AssemblyVector(1, 0, 0), value: 0});
      builder.attach("cap", JournalBox("CAP", 10, 30, 30, true), AssemblyFrames.translation(55.5, 0, 10), "base");
      if (withMotor) {
        builder.place("mountB", GantryPlate("TEST-JOURNAL-BASE-B", "Journal base B", 90, 30, 10),
          AssemblyFrames.translation(25, 35, 0));
        builder.attach("motor", JournalBox("MOTOR", 30, 34, 30, true), AssemblyFrames.translation(35, 23, 10),
          "mountB");
      }
      return builder;
    }
    final options:IntegrityOptions = {runningGap: 2.0, sweepStates: [["turn" => Math.PI / 2]]};
    expectClean(AssemblyIntegrity.check(build(false), options),
      "a shaft turning 0.5 mm from a cap of its own bearing's body");
    expectOnly(AssemblyIntegrity.check(build(true), options),
      ["integrity.gap"],
      "a shaft turning 1 mm from a motor fixed in an unrelated body");
  }

  /** A block on a rail meets a stop only at the far end of its travel: the rest state is sound, the sweep is not. */
  static function sweeps():Void {
    function slider(withStop:Bool):AxisBuilder {
      final builder = AxisBuilder();
      final up = [0.0, 0, 1];
      final along = [1.0, 0, 0];
      builder.place("rail", LinearRail.metric("MGN12C", 300), AxisBuilder.orient(0, 0, 0, up, along));
      builder.slide({id: "x", lower: 0, upper: 100, initial: 0},
        "rail",
        "block",
        LinearRailBlock.metric("MGN12C"),
        AxisBuilder.orient(50, 0, 0, up, along),
        {x: 1.0, y: 0.0, z: 0.0});
      if (withStop) {
        builder.attach("stop",
          GantryPlate("TEST-INTEGRITY-STOP", "Integrity stop", 20, 30, 20),
          AssemblyFrames.translation(170, 0, 0),
          "rail");
      }
      return builder;
    }
    expectClean(AssemblyIntegrity.check(slider(false)), "a block on a rail");
    expectOnly(AssemblyIntegrity.check(slider(true), {initialState: ["x" => 100.0], sweepStates: []}),
      ["integrity.overlap"], "the requested initial pose runs the block into its stop");
    expectClean(AssemblyIntegrity.check(slider(true), {initialState: ["x" => 50.0], sweepStates: []}),
      "a clear requested initial pose");
    expectOnly(AssemblyIntegrity.check(slider(true)),
      ["integrity.sweep"],
      "a block that runs into a stop at the end of its travel");
  }

  /** A rail mounted on a plate's seat and a block on the rail: poses, the axis's direction and support all follow from the seats. */
  static function seated():Void {
    final builder = AxisBuilder();
    final rail = LinearRail.metric("MGN12C", 300);
    // The seat is where the rail's base sits: on the plate's top, +Y (a connector's axis) up, +Z along the rail.
    final plate = SeatedPlate("TEST-SEATED-PLATE",
      400,
      100,
      10,
      "Integrity base",
      [{name: "rail", holes: [], frame: AxisBuilder.orient(-150, 0, 10, [0.0, 0, 1], [1.0, 0, 0])}]);
    builder.place("base", plate, AssemblyFrames.translation(0, 0, 0));
    builder.mount("rail", rail, "base", "base", "rail");
    builder.slideOn({id: "x",
      lower: 0, upper: 200, initial: 50}, "rail", "block", LinearRailBlock.metric("MGN12C"), 50);
    final direction = builder.axisDirection("x");
    check(Math.abs(direction[0] - 1) < 1e-12 && Math.abs(direction[1]) < 1e-12 && Math.abs(direction[2]) < 1e-12,
      'the axis runs along the rail, got $direction');
    final model = AssemblyModel("mm");
    builder.addTo(model, "");
    final state = AssemblyState(model.definition("seated"));
    function describe(pose:materia.assembly.AssemblyRecord.AssemblyFrame):String return '(${pose.x}, ${pose.y}, ${pose.z} | ${pose.qx}, ${pose.qy}, ${pose.qz}, ${pose.qw})';
    for (x in [0.0, 200.0]) {
      state.setJoint("x", x);
      state.forwardKinematics();
      final block = state.worldPose("block");
      final railPose = state.worldPose("rail");
      // The block rides on the rail's running surface with the rail's orientation.
      check(Math.abs(block.x - (-100 + x)) < 1e-9 && Math.abs(block.y) < 1e-9
        && Math.abs(block.z - (10 + rail.spec.railHeight)) < 1e-9 && Math.abs(block.qx - railPose.qx) < 1e-9
        && Math.abs(block.qy - railPose.qy) < 1e-9 && Math.abs(block.qz - railPose.qz) < 1e-9,
        'the block rides the rail: at x = $x the block is at ${describe(block)}, the rail at ${describe(railPose)}');
    }
    expectClean(AssemblyIntegrity.check(builder, {floorZ: 0}), "a block on a rail seated on a plate");
  }

  /**
   * A carriage on a rail whose motor's pinion rolls on a fixed rack. `driveRack` derives the rack's place and the
   * coupling's sense: rolling on the rack's pitch line, a pinion turning positively about +Y (its shaft's direction)
   * carries its centre along +X, by one pitch radius per radian. The same drive with the sense reversed by hand must be
   * found by the drive check.
   */
  static function racks():Void {
    function axis(reversed:Bool):AxisBuilder {
      final builder = AxisBuilder();
      final spec:AxisSpec = {id: "x", lower: 0.0, upper: 100.0, initial: 25.0};
      final along = [1.0, 0, 0];
      final up = [0.0, 0, 1];
      builder.place("rail", LinearRail.metric("MGN12C", 300), AxisBuilder.orient(0, 0, -20, up, along));
      builder.slide(spec,
        "rail",
        "carriage",
        LinearRailBlock.metric("MGN12C"),
        AxisBuilder.orient(60, 0, -20, up, along),
        {x: 1.0, y: 0.0, z: 0.0});
      final motor = NemaStepper.frame(17);
      builder.attach("motor",
        motor,
        AxisBuilder.orient(60, 30 - motor.variant.shaftLength, 10, up, [0, 1, 0]),
        "carriage");
      final pinion = SpurGear(1, 20, 8);
      final rack = Rack(1, 100, 8);
      final pose = AxisBuilder.orient(60, 30, 10, up, [0, 1, 0]);
      final driver = (motorId:String) -> {
        builder.attach("driver",
          MotorDriver("GENERIC-TMC2209",
          materia.machine.control.power.PhaseRmsCurrent(1.5),
          16,
          materia.machine.control.power.DcVoltage(24)),
          AssemblyFrames.translation(0, -100, 0),
          "rail");
        return "driver";
      };
      final fixtureTop = 10 - pinion.pitchDiameter / 2 - 1.25 * rack.moduleSize - rack.barHeight;
      builder.place("rackFixture",
        GantryPlate("TEST-RACK-FIXTURE",
        "anchored rack test fixture",
        rack.length + 2 * Math.PI * rack.moduleSize,
        8,
        10),
        AssemblyFrames.translation(110, 34, fixtureTop - 10));
      final rackMount = RackMount("rackFixture",
        AxisBuilder.orient(0, 0, 10, up, along),
        "rackFixture",
        [{first: "$rack", second: "rackFixture"}]);
      if (!reversed) {
        builder.driveRack({
          axis: spec,
          id: "pinion",
          motor: "motor",
          pinion: pinion,
          pose: pose,
          rackMount: rackMount,
          rackId: "rack",
          rack: rack,
          driverForMotor: driver
        });
      }
      else {
        final placement = builder.rackPlacement(spec, pinion, pose, rackMount, rack);
        builder.attach("rack", rack, placement.pose, "rackFixture");
        builder.hang("pinion", pinion, pose, "motor");
        final ratio = builder.addTransmission("pinion-rack",
          "x",
          "pinion-turn",
          RackAndPinion("pinion", "rack"),
          placement.sense == Same ? Opposite : Same);
        builder.addMateOnAxis("pinion-turn",
          "continuous",
          "motor",
          "to-pinion",
          "pinion",
          "attach-pinion",
          {axis: AssemblyVector(0, 1, 0), value: ratio * spec.initial});
        builder.addMotor("motor", "pinion-turn", "motor", driver("motor"));
      }
      return builder;
    }
    final derived = axis(false);
    final model = AssemblyModel("mm");
    derived.addTo(model, "");
    final state = AssemblyState(model.definition("rack"));
    function turnAt(x:Float):Float {
      state.setJoint("x", x);
      state.forwardKinematics();
      return state.joint("pinion-turn");
    }
    function pinionAngle(x:Float):Float {
      state.setJoint("x", x);
      state.forwardKinematics();
      final pose = state.worldPose("pinion");
      // The pinion's local +X, seen along +Y (its shaft): its angle about +Y.
      final axisX = AssemblyFrames.transformVector(pose, 1, 0, 0);
      return Math.atan2(axisX.x, axisX.z);
    }
    // Module 1, 20 teeth: a 10 mm pitch radius.
    final turn = turnAt(40) - turnAt(30);
    check(Math.abs(turn - 1) < 1e-9, 'the pinion turns +1 rad about +Y for 10 mm along +X, got $turn');
    final posed = pinionAngle(40) - pinionAngle(30);
    check(Math.abs(posed - 1) < 1e-9, 'the pinion\'s pose turns with its joint: +1 rad about +Y for 10 mm, got $posed');
    final drives =
      [for (item in AssemblyIntegrity.check(derived).errors()) if (item.code.startsWith("integrity.drive")) item];
    check(drives.length == 0, 'the derived rack drive rolls, found: ${[for (item in drives) item.message].join("; ")}');
    final reversed = [for (item in AssemblyIntegrity.check(axis(true)).errors()) item.code];
    check(reversed.contains("integrity.drive.slip"), 'a hand-reversed rack sense is a slip, found $reversed');
  }

  /**
   * A nut on a slide and a right-hand screw beside it. `screwSense` derives the coupling's sense from the thread and the
   * slide's direction; the same drive with the sense reversed by hand must be found by the drive check.
   */
  static function screws():Void {
    function axis(reversed:Bool):AxisBuilder {
      final builder = AxisBuilder();
      final spec:AxisSpec = {id: "z", lower: 0.0, upper: 50.0, initial: 10.0};
      final up = [0.0, 1, 0];
      final vertical = [0.0, 0, 1];
      builder.place("rail", LinearRail.metric("MGN12C", 200), AxisBuilder.orient(0, 0, 0, up, vertical));
      builder.slide(spec,
        "rail",
        "carriage",
        LinearRailBlock.metric("MGN12C"),
        AxisBuilder.orient(0, 0, 60, up, vertical),
        {x: 0.0, y: 0.0, z: 1.0});
      final thread = LeadScrewThread(MetricTrapezoidal, 8, 2, 4);
      builder.hang("screw", LeadScrew(thread, 150), AxisBuilder.orient(40, 30, -10, [1.0, 0, 0], vertical), "rail");
      builder.attach("screwNut",
        LeadScrewNut(thread, 4, false),
        AxisBuilder.orient(40, 30, 55, [1.0, 0, 0], vertical),
        "carriage");
      final sense = builder.screwSense("z", vertical);
      final ratio = builder.addTransmission("screw-lead",
        "z",
        "screw-turn",
        LeadScrew("screw", "screwNut"),
        if (reversed)(if (sense == Same) Opposite else Same) else sense);
      builder.addMateOnAxis("screw-turn",
        "continuous",
        "rail",
        "to-screw",
        "screw",
        "attach-screw",
        {axis: AssemblyVector(0, 0, 1), value: ratio * spec.initial});
      return builder;
    }
    final derived =
      [for (item in AssemblyIntegrity.check(axis(false)).errors()) if (item.code.startsWith("integrity.drive")) item];
    check(derived.length == 0,
      'the derived screw sense follows the thread, found: ${[for (item in derived) item.message].join("; ")}');
    final reversed = [for (item in AssemblyIntegrity.check(axis(true)).errors()) item.code];
    check(reversed.contains("integrity.drive.slip"), 'a hand-reversed screw sense is a slip, found $reversed');
  }

  /**
   * Parts that spin about their own axis (a screw, a pulley) must turn on a joint along it: the structural check finds a
   * joint across the axis or about a parallel line beside it, however the part is driven. A pulley carried by a limited
   * arm swing about another pivot is no spin.
   */
  static function screwAxes():Void {
    final thread = LeadScrewThread(MetricTrapezoidal, 8, 2, 4);
    function found(part:MachineComponent, type:String, axis:AssemblyVector,
        offset:Float):Int {
      final a = materia.machine.assembly.MachineAssembly();
      a.addComponent("frame", LinearRail.metric("MGN12C", 200));
      a.addComponent("part", part, AssemblyFrames.translation(40, 30, 0));
      a.addMemberConnector("frame", "bearing", AssemblyFrames.translation(40 + offset, 30, 0));
      a.addMemberConnector("part", "journal", AssemblyFrames.translation(offset, 0, 0));
      a.addMateOnAxis("turn", type, "frame", "bearing", "part", "journal", {axis: axis});
      return [for (item in a.check().items) if (item.code == "assembly.spin-axis") item].length;
    }
    check(found(LeadScrew(thread, 150), "continuous", AssemblyVector(0, 0, 1), 0) == 0,
      "a screw turning about its own axis passes");
    check(found(LeadScrew(thread, 150), "continuous", AssemblyVector(1, 0, 0), 0) == 1,
      "a screw turning across its axis is found");
    check(found(LeadScrew(thread, 150), "continuous", AssemblyVector(0, 0, 1), 5) == 1,
      "a screw turning about a line 5 mm beside its axis is found");
    check(found(LeadScrew(thread, 150), "revolute", AssemblyVector(0, 1, 0), 0) == 1,
      "a screw on a revolute joint across its axis is found");
    final pulley = () -> materia.machine.motion
      .transmission.TimingPulley(materia.machine.motion.transmission.TimingBeltProfile.HTD5M,
      20, 20, 15);
    check(found(pulley(), "continuous", AssemblyVector(0, 0, 1), 0) == 0,
      "a pulley spinning about its own axis passes");
    check(found(pulley(), "continuous", AssemblyVector(0, 1, 0), 0) == 1,
      "a pulley spinning across its axis is found");
    check(found(pulley(), "revolute", AssemblyVector(0, 1, 0), 30) == 0,
      "a pulley on a limited arm swing is not checked as a spin");
  }
}

/** A plate drilled for a motor shaft and nothing else: no pilot bore, no bolt holes. */
class ShaftHolePlate extends MachineComponent {
  public function new() super("TEST-SHAFT-HOLE-PLATE", "Plate with a shaft hole only", "aluminium 6061", true);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.subtract(b.block(100, 100, 8), b.cylinderZ(7, -1, 9));
}

/** A box of steel that may carry a journal (a bearing or a motor), for the journal rule's test. */
class JournalBox extends MachineComponent {

  public function new(name:String, final w:Float, final d:Float, final h:Float, final journal:Bool) {
    super('TEST-JOURNAL-$name-${w}x${d}x$h', 'Journal test box $name', "steel", true);
  }

  override public function hasGeometry():Bool return true;

  override public function carriesJournal():Bool return journal;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.block(w, d, h), "box");
}

/** Standalone run. */
function main():Void AssemblyIntegrityTests.run();
