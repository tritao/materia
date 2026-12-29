import materia.machine.gantry.Gantry;
import materia.machine.gantry.GantrySpec;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.machine.gantry.GantrySpec.GantryMotor;
import materia.machine.gantry.GantrySpec.GantryStructure;
import materia.machine.gantry.GantrySpec.GantryOptions;
import materia.machine.component.ComponentValues;
import materia.machine.motion.AxisMotor;
import materia.machine.motion.CableChain;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.PlanetaryReducer;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.transmission.HelicalRack;
import materia.machine.motion.transmission.PreloadedPinionMount;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.structural.RectTube;
import materia.machine.structural.RectTubeMember;
import materia.cad.modeling.AssemblyState;

class SheetRouterNewAxesChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-7,
    label + ': ' + a + ' vs ' + b);
  static function reject(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function fixture(?options:GantryOptions, ?x:GantryDrive, ?y:GantryDrive, ?z:GantryDrive):Gantry {
    final rack:GantryDrive = HelicalRack(1.5, 20, 20, Math.acos(3 * Math.PI / 10));
    final screw:GantryDrive = Screw(LeadScrewThread(materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball,
      16,
      5,
      1,
      materia.machine.motion.LeadScrewThread.LeadScrewHand.RightHand,
      13));
    return Gantry(GantrySpec(300,
      200,
      100,
      {
        driveX: x ?? rack,
        driveY: y ?? rack,
        driveZ: z ?? screw,
        railProfile: "HGH20CA",
        supplyVoltage: materia.machine.control.power.DcVoltage(560),
        motor: options?.motor,
        motorX: options?.motorX,
        motorY: options?.motorY,
        motorZ: options?.motorZ,
        reducer: options?.reducer,
        reducerX: options?.reducerX,
        reducerY: options?.reducerY,
        reducerZ: options?.reducerZ,
        preload: options?.preload,
        structure: options?.structure,
        cableChain: options?.cableChain,
        supplyCurrent: options?.supplyCurrent
      }));
  }
  static function options():GantryOptions return {
    motor: Servo("GENERIC-HV-SERVO-750W"),
    motorX: Servo("GENERIC-HV-SERVO-400W"),
    motorZ: BrakedServo("400"),
    reducer: PlanetaryReducer(),
    reducerX: PlanetaryReducer(ComponentValues().setNumber("bore", 14)),
    preload: PreloadedPinionMount(),
    structure: Steel(RectTube(80, 80, 4), RectTube(100, 80, 4)),
    cableChain: CableChain()
  };
  public static function run():Int {
    final gantry = fixture(options());
    gantry.check().throwIfErrors();
    check(true, 'servo/steel assembly validates');
    check((gantry.component('frameFront') is RectTubeMember), 'steel frame uses steel tube members');
    check(gantry.component('beam').materialSpec() == 'steel', 'steel beam material');
    check(gantry.component('motorZ').motorBrakeSpec() != null, 'Z brake remains a typed physical capability');
    final scene = materia.machine.assembly.AssemblyPreview.scene(gantry, 'sr2-servo-gantry', 256);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw 'No compiled assembly';
    final motors = definition.actuators;
    final couplings = definition.couplings;
    if (motors == null || couplings == null) throw 'No compiled drives';
    check(motors.length == 4, 'four compiled servo axes');
    var y = 0;
    for (motor in motors) {
      check(motor.drive == 'servo', 'servo drive family');
      if (motor.id == 'motorZ') {
        check(motor.gearRatio == null, 'direct Z screw');
        continue;
      }
      near(motor.gearRatio ?? throw Exception("Missing gear ratio"), 5, 'installed reducer ratio');
      near(motor.gearEfficiency ?? throw Exception("Missing gear efficiency"), 0.95,
        'installed reducer efficiency');
      final inertia = motor.rotorInertia;
      check(inertia != null && inertia > 0, 'motor plus reducer inertia');
      for (coupling in couplings) {
        if (coupling.target == motor.joint) {
          near(Math.abs(coupling.ratio), Math.PI / 50, '100 mm/revolution rack');
          if (coupling.source == 'y') y++;
        }
      }
    }
    check(y == 2, 'both Y motors retain one linear leader for skew grouping');
    for (joint in definition.joints) {
      if (joint.id == 'y') {
        near(joint.limits.rackingTolerance ?? throw Exception("Missing racking tolerance"),
          0.5,
          'shared Y skew bound');
      }
    }
    final state = AssemblyState(definition);
    final home = state.worldConnector('flange', 'face');
    state.setJoint('x', 300);
    state.setJoint('y', 200);
    state.setJoint('z', 100);
    state.forwardKinematics();
    final far = state.worldConnector('flange', 'face');
    near(far.x - home.x, 300, 'servo FK X');
    near(far.y - home.y, 200, 'servo FK Y');
    near(far.z - home.z, -100, 'servo FK Z');
    for (binding in gantry.cableChainBindings) {
      final first = gantry.cableChainEnd(binding.axis, 0);
      final last = gantry.cableChainEnd(binding.axis, binding.travel);
      final direction = gantry.axisDirection(binding.axis);
      final travel = binding.travel;
      near(last.x - first.x, direction[0] * travel, 'chain end X follows axis');
      near(last.y - first.y, direction[1] * travel, 'chain end Y follows axis');
      final parent = gantry.zeroPose(binding.carrier);
      near(first.x, parent.x, 'chain starts at carriage X');
      near(first.y, parent.y, 'chain starts at carriage Y');
      near(first.z, parent.z, 'chain starts at carriage Z');
    }
    check(gantry.cableChainBindings.length == 2, 'both long-axis cable chains assembled');
    for (id in [
      'pinionXReducer',
      'pinionYLeftReducer',
      'pinionYRightReducer',
      'pinionXPreload',
      'pinionXOutputShaft',
      'motorXPlate'
    ]) {
      final part = gantry.component(id).geometry();
      check(part.valid() && part.volume() > 0, 'new axis hardware geometry ' + id);
      part.close();
    }
    final source = cast(gantry.component('powerSupply'), PowerSupply);
    check(source.regenerativePower > 0, 'supply regeneration derived from motor curves');
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition,
      materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    check(model.validate().length == 0, 'servo gantry robot model validates');
    near(model.coupledLimits('y').requireVelocity(), 5.0 / 3, '750 W servo speed through 5:1 reducer');
    check(model.coupledLimits('y').requireAcceleration() > 0, 'motor-derived acceleration includes physical mass');
    final baseOpts = options();
    final smaller:GantryOptions = {
      motor: Servo('GENERIC-HV-SERVO-400W'),
      motorX: baseOpts.motorX,
      motorZ: baseOpts.motorZ,
      reducer: PlanetaryReducer(ComponentValues().setNumber('bore', 14)),
      reducerX: baseOpts.reducerX,
      preload: baseOpts.preload,
      structure: baseOpts.structure,
      cableChain: baseOpts.cableChain
    };
    final revised = fixture(smaller);
    revised.check().throwIfErrors();
    near(AxisMotor.of(revised.component('motorX')).shaftDiameter, 14, '400 W shaft fits matching reducer');
    final reducedScrew:GantryOptions = {
      motor: baseOpts.motor,
      motorX: baseOpts.motorX,
      motorZ: baseOpts.motorZ,
      reducer: baseOpts.reducer,
      reducerX: baseOpts.reducerX,
      preload: null,
      structure: baseOpts.structure,
      cableChain: baseOpts.cableChain
    };
    final screw = LeadScrewThread(materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.MetricTrapezoidal, 12,
      3);
    final screwMachine = fixture(reducedScrew, Screw(screw), Screw(screw));
    screwMachine.check().throwIfErrors();
    check(screwMachine.component('screwXReducer').reducerSpec() != null, 'servo screw reducer stage');
    final ball = LeadScrewThread(materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball,
      16,
      5,
      1,
      materia.machine.motion.LeadScrewThread.LeadScrewHand.RightHand,
      13);
    final ballMachine = fixture(reducedScrew, Screw(ball), Screw(ball));
    ballMachine.check().throwIfErrors();
    check(ballMachine.component('screwXFixedBracketRiser') != null,
      'reduced ball screw bearing clears reducer housing');
    final bad:GantryOptions = {
      motor: baseOpts.motor,
      motorX: baseOpts.motorX,
      motorZ: baseOpts.motorZ,
      reducer: PlanetaryReducer(ComponentValues().setNumber('bore', 14)),
      reducerX: baseOpts.reducerX,
      preload: baseOpts.preload,
      structure: baseOpts.structure,
      cableChain: baseOpts.cableChain
    };
    reject(() -> fixture(bad), 'reducer shaft mismatch rejected');
    final starved:GantryOptions = {
      motor: baseOpts.motor,
      motorX: baseOpts.motorX,
      motorZ: baseOpts.motorZ,
      reducer: baseOpts.reducer,
      reducerX: baseOpts.reducerX,
      preload: baseOpts.preload,
      structure: baseOpts.structure,
      cableChain: baseOpts.cableChain,
      supplyCurrent: materia.machine.control.power.DcCurrent(1)
    };
    reject(() -> {
      final assembly = materia.cad.modeling.AssemblyModel('mm');
      fixture(starved).addTo(assembly, '');
    }, 'undersized shared supply rejected');
    final belt = options();
    reject(() -> fixture(belt, Belt(TimingBeltProfile.GT2, 20, 9)), 'unsupported reducer/belt combination rejected');
    println('SR2 servo/steel checks: ' + assertions + ' assertions passed');
    return assertions;
  }
}
