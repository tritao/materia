import materia.robot.model.Actuator;
import materia.robot.model.DriveLoads;
import materia.robot.model.DriveLoads.AxisLoad;
import materia.robot.model.ElasticNetwork;
import materia.robot.model.ElasticSolve;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;

/** Analytic span energies, shared loads and the series reduction limit. */
class BeltElasticityTests {
  public static function run():Void {
    function near(actual:Float, expected:Float, label:String):Void {
      if (Math.abs(actual - expected) > 1e-9) throw '$label: $actual versus $expected';
    }
    function model(ids:Array<String>):RobotModel {
      final value = RobotModel("belt-span-tests");
      final base = value.addLink(Link("base"));
      for (id in ids) value.addJoint(Joint(id, JointType.Continuous, base, value.addLink(Link(id + ".body"))));
      return value;
    }
    function hold(value:RobotModel, id:String):Void {
      value.addActuator(Actuator(id + ".motor", 1, 10, SimpleTransmission(id, 1, 0)));
    }
    // Plan at the spindle while the motor is the faster follower. Mechanical power
    // direction is independent of which coordinate leads the coupling.
    final spindle = model(["spindle", "spindleMotor"]);
    hold(spindle, "spindleMotor");
    final spindleBelt = spindle.addCoupling(JointCoupling("spindle-belt", "spindle", "spindleMotor", 2, 0));
    spindleBelt.efficiency = 0.8;
    final spindleLoad = DriveLoads.forAxis(spindle, "spindle");
    if (spindleLoad == null || spindleLoad.motors.length != 1) throw "Spindle belt needs one motor load";
    near(spindleLoad.motors[0].ratio, 2, "output-planned spindle keeps asymmetric tooth ratio");
    near(spindleLoad.motorTorqueWithoutDrag(spindleLoad.motors[0], 1, 0, 4),
      2.5,
      "motor supplies output torque plus belt losses");
    near(spindleLoad.motorTorqueWithoutDrag(spindleLoad.motors[0], 1, 0, -4),
      -1.6,
      "back-driven spindle loses power before reaching motor");
    final value = model(["a", "b", "motor"]);
    hold(value, "motor");
    final k = 1200.0;
    value.elasticNetworks.push(ElasticNetwork("loop",
      [],
      [
        {stiffness: k, terms: [{joint: "motor", coefficient: 1.0}, {joint: "a", coefficient: -1.0}]},
        {stiffness: k, terms: [{joint: "a", coefficient: 1.0}, {joint: "b", coefficient: -1.0}]},
        {stiffness: k, terms: [{joint: "b", coefficient: 1.0}, {joint: "motor", coefficient: -1.0}]}
      ]));
    final axes = [AxisLoad("a", false, 1, 0, false, 0), AxisLoad("b", false, 1, 0, false, 0)];
    final solved = ElasticSolve(value, axes);
    near(solved.compliance[0][0], 2 / (3 * k), "free-output stiffness is 1.5 k");
    near(solved.compliance[0][1], 1 / (3 * k), "shared span carries cross-output stretch");
    near(solved.compliance[1][0], solved.compliance[0][1], "span energy is symmetric");
    near(solved.compliance[0][0] + solved.compliance[0][1], 1 / k, "equal output loads include shared stretch");
    near(2 * solved.compliance[0][0] + solved.compliance[0][1],
      5 / (3 * k),
      "unequal output loads combine before solving");
    final restored = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(value));
    near(ElasticSolve(restored,
      axes).compliance[0][1], 1 / (3 * k), "saved RobotKit network retains shared energy");
    value.elasticNetworks[0].clearances.push({joint: "a", allowance: 0.002});
    final withClearance = ElasticSolve(value, axes);
    near(withClearance.backlash[0], 0.002, "one contact shifts its adjoining spans together");
    near(withClearance.backlash[1], 0, "a contact allowance is not duplicated at another output");
    final noClearances:Array<materia.robot.model.ElasticNetwork.ElasticClearance> = [];
    value.elasticNetworks[0].clearances = noClearances;
    value.elasticNetworks[0].spans.reverse();
    near(ElasticSolve(value, axes).compliance[0][1], 1 / (3 * k), "span order cannot change compliance");

    final common = model(["z", "a", "b", "motor"]);
    common.elasticNetworks.push(value.elasticNetworks[0]);
    common.addCoupling(JointCoupling("screw-a", "z", "a", 2, 0));
    common.addCoupling(JointCoupling("screw-b", "z", "b", 2, 0));
    hold(common, "motor");
    near(ElasticSolve(common, [AxisLoad("z", false, 1, 0, false, 0)]).compliance[0][0],
      1 / (8 * k),
      "two constrained screws combine their actual span energies");

    final series = model(["axis", "shaft", "motor"]);
    final carriage = series.addCoupling(JointCoupling("carriage", "axis", "shaft", 2, 0));
    carriage.stiffness = 1000;
    series.addCoupling(JointCoupling("reduction", "shaft", "motor", 3, 0));
    series.elasticNetworks.push(ElasticNetwork("reduction-belt",
      ["reduction"],
      [{stiffness: 4000, terms: [{joint: "shaft", coefficient: 1.0}, {joint: "motor", coefficient: -1.0 / 3}]}]));
    hold(series, "motor");
    final load = DriveLoads.forAxis(series, "axis");
    if (load == null) throw "Series belt drive has no axis";
    near(1 / load.stiffness, 1.0 / 1000 + 1.0 / (4000 * 4), "belt springs add in series with squared ratio scaling");
    // The scalar report is deliberately wrong: the shared network owns this spring.
    series.couplings[1].stiffness = 1;
    final changed = DriveLoads.forAxis(series, "axis");
    if (changed == null) throw "Series drive disappeared";
    near(changed.stiffness, load.stiffness, "network ownership prevents double-counting scalar reports");

    final mixed = model(["screw", "shaft", "motor", "orphan", "orphanOutput"]);
    mixed.addCoupling(JointCoupling("reduction", "shaft", "motor", 2, 0));
    mixed.elasticNetworks.push(ElasticNetwork("driven-belt",
      ["reduction"],
      [{stiffness: 4000, terms: [{joint: "shaft", coefficient: 1.0}, {joint: "motor", coefficient: -0.5}]}]));
    mixed.elasticNetworks[0].assumptions.push({quantity: "stiffness", label: "belt stiffness with pretension"});
    mixed.elasticNetworks.push(ElasticNetwork("unbound-belt",
      [],
      [{stiffness: 4000, terms: [{joint: "orphan", coefficient: 1.0}, {joint: "orphanOutput", coefficient: -1.0}]}]));
    hold(mixed, "screw");
    hold(mixed, "motor");
    final mixedLoads = DriveLoads.of(mixed);
    if (mixedLoads.length != 2) throw "Mixed machine needs its screw and belt axes";
    var screw:Null<AxisLoad> = null;
    var shaft:Null<AxisLoad> = null;
    for (item in mixedLoads) if (item.axis == "screw") screw = item else if (item.axis == "shaft") shaft = item;
    if (screw == null || shaft == null || screw.stiffness != 0
      || shaft.stiffness <= 0) {
      throw "Independent screw must stay rigid beside a shaft-belt network";
    }
    for (assumption in screw.assumptions) {
      if (assumption.label
        == "belt stiffness with pretension") {
        throw "Belt assumptions leaked onto an independent screw";
      }
    }
    final screwOnly = DriveLoads.of(mixed, null, ["screw"]);
    if (screwOnly.length != 1) throw "Partial plan must retain its own compliance";
    final screwElastic = screwOnly[0].elastic;
    if (screwElastic == null) throw "Partial plan must retain its own compliance";
    near(screwElastic.deflections([10])[0], 0, "held independent screw has no belt deflection");
    var wrongSize = false;
    try screwElastic.deflections([]) catch (_:Exception) wrongSize = true;
    if (!wrongSize) throw "Compliance must reject a partial force vector of the wrong size";

    // Validation must not invert an incomplete/malformed elastic spring system.
    final invalidElastic = model(["axis", "motor"]);
    invalidElastic.addCoupling(JointCoupling("path", "axis", "motor", 2, 0));
    hold(invalidElastic, "motor");
    invalidElastic.elasticNetworks.push(ElasticNetwork("missing-spring", ["path"], []));
    final invalidErrors = invalidElastic.validate();
    if (invalidErrors.length == 0) throw "Invalid belt spans must be a validation error, never a raw solve throw";

    final sharedScalar = model(["x", "y", "left", "right"]);
    for (entry in [
      {id: "xl", leader: "x", motor: "left", ratio: 1.0, spring: 1000.0},
      {id: "yl", leader: "y", motor: "left", ratio: 1.0, spring: 1000.0},
      {id: "xr", leader: "x", motor: "right", ratio: 1.0, spring: 4000.0},
      {id: "yr", leader: "y", motor: "right", ratio: -1.0, spring: 4000.0}
    ]) {
      final path = sharedScalar.addCoupling(JointCoupling(entry.id, entry.leader, entry.motor, entry.ratio, 0));
      path.stiffness = entry.spring;
    }
    hold(sharedScalar, "left");
    hold(sharedScalar, "right");
    final xPlan = DriveLoads.of(sharedScalar, null, ["x"]);
    final xElastic = xPlan[0].elastic;
    if (xElastic == null) throw "Missing x elastic compliance";
    near(xElastic.deflections([1])[0],
      (1.0 / 1000 + 1.0 / 4000) / 4,
      "partial scalar CoreXY leaves Y free instead of using 1/(1000+4000)");

    final summed = model(["out", "first", "second"]);
    final first = summed.addCoupling(JointCoupling("first-path", "first", "out", 1, 0));
    first.backlash = 0.1;
    final second = summed.addCoupling(JointCoupling("second-path", "second", "out", 1, 0));
    second.backlash = 0.2;
    summed.elasticNetworks.push(ElasticNetwork("other-belt",
      [],
      [{stiffness: 4000, terms: [{joint: "first", coefficient: 1.0}, {joint: "second", coefficient: -1.0}]}]));
    hold(summed, "first");
    hold(summed, "second");
    near(ElasticSolve(summed, [AxisLoad("out", false, 1, 0, false, 0)]).backlash[0],
      0.2,
      "parallel coupling lost motion takes its largest bound");

    final partial = model(["x", "y", "motor", "screw", "screwMotor"]);
    partial.addCoupling(JointCoupling("x-to-motor", "x", "motor", 2, 0));
    partial.addCoupling(JointCoupling("y-to-motor", "y", "motor", 2, 0));
    partial.elasticNetworks.push(ElasticNetwork("one-belt",
      [],
      [{stiffness: 4000, terms: [{joint: "x", coefficient: 1.0}, {joint: "motor", coefficient: -0.5}]}]));
    final screwPath = partial.addCoupling(JointCoupling("screw-path", "screw", "screwMotor", 2, 0));
    screwPath.stiffness = 1000;
    hold(partial, "motor");
    hold(partial, "screwMotor");
    final partialLoads = DriveLoads.of(partial);
    if (partialLoads.length != 3 || partialLoads[0].stiffness != 0
      || partialLoads[1].stiffness != 0 || partialLoads[2].stiffness <= 0 || partialLoads[2].elastic
      == null) {
      throw "A partly bound coupled pair must not suppress its independent screw's stiffness";
    }
    final partialErrors = partial.validate();
    if (partialErrors.length == 0 || !partialErrors[0].contains("under-actuated")) {
      throw 'A partly bound coupled pair needs a design diagnostic: $partialErrors';
    }
    if (!(partial.coupledLimits("x").requireEffort() > 0 && partial.coupledLimits("y").requireEffort()
      > 0)) {
      throw "Partly bound coupled axes retain the per-axis limit of their bound motor";
    }
  }
}
