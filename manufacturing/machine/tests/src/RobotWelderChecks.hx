import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.cadbridge.robot.EndEffectorControls;
import materia.machine.testing.RobotWelderPreviewFixture;
import materia.machine.testing.WeldingCellFixture;
import materia.machine.testing.WeldingWorkpieceFixture;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldSeam;
import materia.machine.welding.WeldSeams;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingMission;
import materia.machine.welding.WeldingMission.WeldAccess;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.WeldingRecipe;
import materia.machine.welding.WeldingTorch;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.WeldingArtifact;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;

/** A pose of the arm: its six joint values, in radians. */
typedef ArmPose = Array<Float>;

/** An arm pose that reaches a place on a seam, and where that is. */
typedef SeamPose = {
  var label:String;
  var angles:ArmPose;
}

/**
 * Geometry builds, the services reach the torch, the torch points down at the table, its neck
 * clears the arm, the weldment's seams are found from its geometry, and the arm reaches them with
 * the torch in the seam frames.
 */
class RobotWelderChecks {
  public static final TORCH_PARTS = ["arm/tool/torch", "arm/tool/neck", "arm/tool/nozzle"];
  public static final JOINTS = RobotWelderPreviewFixture.JOINTS;

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  public static function run():Void {
    PosedParts.scope(posed -> {
      clearance = posed;
      try runChecks() catch (error:Exception) {
        clearance = null;
        throw error;
      }
      clearance = null;
    });
  }

  static var clearance:Null<PosedParts> = null;

  static function runChecks():Void {
    final scene = SceneArtifact.decode(RobotWelderPreviewFixture.cell());
    final definition = scene.assemblyDefinition;
    final cell = WeldingCellFixture();
    if (definition == null || definition.occurrences.length != cell.components().length) {
      throw "Robot welder preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null || part.volume <= 0 || part.inertia == null) {
        throw 'Robot welder part "${part.id}" has no mass properties';
      }
    }

    checkServices(cell);
    checkTorchTool(cell, scene);
    checkSeamMission(cell);
    checkPostMission(cell);
    checkRecipeWire();

    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition(RobotWelderPreviewFixture.ASSEMBLY_ID));
    final ready = cell.readyPose();
    pose(state, ready);
    checkReadyPose(cell, state);
    final seams = WeldSeamChecks.run(cell, state);
    final poses = checkReach(cell, state, ready, seams);
    checkWholeMission(cell, scene, state, ready);
    reportChainReach(cell, state, ready, seams);
    checkClearance(cell, state, ready, poses);

    final bom = cell.billOfMaterials().lines();
    final parts = [for (line in bom) line.partNumber];
    for (prefix in [
      "WELD-TORCH-MIG-",
      "WIRE-FEEDER-",
      "WELD-SOURCE-",
      "GAS-CYLINDER-",
      "HOSE-GAS-",
      "CABLE-WELD-",
      "CABLE-WORK-",
      "WELD-WORK-CLAMP-",
      "HOSEPACK-"
    ]) {
      if ([for (number in parts) if (number.startsWith(prefix)) number].length == 0)
        throw 'The bill of materials should list $prefix equipment, got $parts';
    }
    final mass = cell.massProperties().mass;
    println('robot welder: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${bom.length} BOM lines, ${mass.roundTo(1)} kg');
  }

  static function checkServices(cell:WeldingCellFixture):Void {
    final arm = cell.arm;
    arm.validate();
    cell.validate();
    function chain(instance:String, port:String):String return cell.upstreamChain(instance, port).join(" < ");
    final power = chain("arm/tool/torch", "power");
    if (!power.contains("source/weldPositive")) throw 'Torch power should come from the power source, got $power';
    final gas = chain("arm/tool/torch", "gas");
    if (!gas.contains("cylinder/gas")) throw 'Torch gas should come from the cylinder, got $gas';
    if (!cell.upstream("arm/tool/torch", "control").external) throw "Torch control should come from the controller";
    if (!cell.upstream("source", "mains").external) throw "The power source should run from the wall";
    if (cell.port("mains").instanceId != "source") throw "The cell should expose the power source's mains";
    final supplies = [for (entry in cell.components()) if ((entry.component is WeldingPowerSource)) entry.id];
    if (supplies.join(",") != "source") throw 'Expected one power source, got $supplies';

    final controls = EndEffectorControls.derive(arm.tool, "tool");
    if (controls.arcChannel() != "tool/torch.arc" || controls.arcs[0].tcpConnector != "tcp") {
      throw 'The torch should derive an arc channel on tcp, got ${controls.arcs}';
    }
    final arc = controls.arcs[0];
    if (arc.wireSpeedChannel != "tool/torch.wire_speed" || arc.voltageChannel != "tool/torch.voltage" || arc.sensor
      != "tool/torch.weld") {
      throw 'The torch should derive wire speed, voltage and weld sensor names, got $arc';
    }
    final digital:Array<String> = [];
    for (control in controls.controls) {
      if (control is Arc(channel, member, port)) {
        digital.push('$channel>$member/$port');
      }
    }
    if (digital.join(",") != "tool/torch.arc>torch/control") {
      throw 'The arc should be a control on the torch inlet, got $digital';
    }
    if (controls.vacuumChannel() != null) throw "The welding tool has no vacuum control";
  }

  static function checkTorchTool(cell:WeldingCellFixture, scene:SceneArtifactData):Void {
    if (cell.upstreamChain("clamp", "lead").join(" < ") != "clamp/lead < source/weldNegative") {
      throw "The work clamp should be fed by the power source's work lead";
    }
    final controls = EndEffectorControls.derive(cell.arm.tool, RobotWelderPreviewFixture.TOOL_PREFIX);
    final tools = scene.robotTools;
    if (tools == null || tools.length != 1 || tools[0].kind != "torch") throw "The cell should carry one torch tool";
    final tool = tools[0];
    if (tool.contact.occurrence != "arm/tool/torch" || tool.contact.connector != "tcp") {
      throw 'The torch tool should work at the wire tip, got ${tool.contact}';
    }
    if (tool.channel != "arm/tool/torch.arc" || tool.sensor != "arm/tool/torch.weld") {
      throw 'The torch tool channels are named after the member, got ${tool.channel} and ${tool.sensor}';
    }
    final welder = WeldingArtifact.torch(tool);
    if (welder == null) throw "The torch tool should describe its welder";
    if (welder.wireSpeedChannel != "arm/tool/torch.wire_speed"
      || welder.voltageChannel != "arm/tool/torch.voltage") {
      throw "The torch tool should name its analogue channels";
    }
    near(welder.maxCurrentA, cell.source.maxCurrentA, "supply rating", 0);
    near(welder.efficiency, cell.source.efficiency, "supply efficiency", 0);
    near(welder.wireDiameterMm, cell.feeder.wireDiameterMm, "wire diameter", 0);
    near(welder.stickoutMm, controls.arcs[0].stickoutMm, "the stickout is the torch's", 0);
    near(welder.stickoutMm, WeldingTorch.STICKOUT, "stickout", 0);
    final expected = cell.weldment().members.copy();
    std.Comparison.sort(expected);
    final grounded = welder.groundedWork.copy();
    std.Comparison.sort(grounded);
    if (grounded.join(",") != expected.join(","))
      throw 'The grounded work should be the weldment ${expected.join(",")}, got ${grounded.join(",")}';
    for (other in ["table", "fixtureNear", "fixtureFar", "arm/tool/torch"]) {
      if (welder.groundedWork.contains(other)) throw '$other should not be grounded work';
    }
    final bare = WeldingEquipment.of(cell, []);
    if (bare.groundedWork.join(",") != cell.weldment().reference) {
      throw 'Without welds only the clamped plate is grounded, got ${bare.groundedWork}';
    }
    final open = materia.machine.assembly.MachineAssembly();
    open.group("Welding cell");
    open.addComponent("source", WeldingPowerSource());
    open.addComponent("feeder", materia.machine.welding.WireFeeder());
    var failed = false;
    try WeldingEquipment.of(open, []) catch (_:Exception) failed = true;
    if (!failed) throw "A power source with no work clamp should be refused";
    println('robot welder: torch tool grounded on ${grounded.join(", ")}');
  }

  static function checkSeamMission(cell:WeldingCellFixture):Void {
    final scene = SceneArtifact.decode(RobotWelderPreviewFixture.seamCell());
    final missions = scene.missions;
    if (missions == null || missions.length == 0) {
      throw "The single-seam cell should carry a mission that welds one seam";
    }
    final mission = missions[0];
    if (mission == null || mission.steps.length != 1 || mission.steps[0].kind != "weld"
      || WeldingArtifact.weld(mission.steps[0]) == null) {
      throw "The single-seam cell should carry a mission that welds one seam";
    }
    final weld:SceneArtifactWeld = WeldingArtifact.weld(mission.steps[0]) ?? throw Exception("Missing weld");
    if (weld.frame != cell.weldment().reference)
      throw 'The weld should be placed by the workpiece\'s reference member, got ${weld.frame}';
    if (weld.path.length != 1 || weld.path[0].seam != RobotWelderPreviewFixture.WELD_SEAM
      || weld.path[0].joint != "fillet") {
      throw 'The mission should weld the plate/upright fillet, got ${[for (segment in weld.path) segment.seam]}';
    }
    final segment = weld.path[0];
    near(weld.legSize, WeldingWorkpieceFixture.LEG_SIZE * 0.001, "the seam's leg", 1e-12);
    final length = Math.sqrt(Math.pow(segment.stop.position[0] - segment.start.position[0],
      2) + Math.pow(segment.stop.position[1] - segment.start.position[1],
      2) + Math.pow(segment.stop.position[2] - segment.start.position[2],
      2));
    near(length, WeldingWorkpieceFixture.PLATE_LENGTH * 0.001, "the seam's length", 1e-6);
    final process = weld.passes[0].process;
    final cellFeeder = WeldingCellFixture().feeder;
    final area = process.wireSpeed * 1000 / 60 * Math.PI * cellFeeder.wireDiameterMm
      * cellFeeder.wireDiameterMm / 4 * cellFeeder.depositionEfficiency / (process.travelSpeed * 1000);
    near(Math.sqrt(2 * area), WeldingWorkpieceFixture.LEG_SIZE, "the leg the recipe deposits", 1e-9);
    if (!(process.wireSpeed > 5 && process.wireSpeed < 12 && process.voltage > 20 && process.voltage < 30)) {
      throw 'The recipe for a ${WeldingWorkpieceFixture.LEG_SIZE} mm fillet should run near 8 m/min and 24 V, got ${process.wireSpeed} m/min and ${process.voltage} V';
    }
    final q = segment.start.rotation;
    final wire = AssemblyFrames.transformVector(AssemblyFrame(0.0, 0.0, 0.0, q[0], q[1], q[2], q[3]), 0, 0, 1);
    if (!(wire.z < -0.5)) throw 'The seam\'s wire should point down at the plate, got ${wire.z}';
    println('robot welder: mission welds ${segment.seam} (${Math.round(length * 1000)} mm) at ${process.wireSpeed.roundTo(1)} m/min, '
      + '${process.voltage.roundTo(1)} V, ${Math.fround(process.travelSpeed * 10000) / 10} mm/s');
  }

  static function checkWholeMission(cell:WeldingCellFixture,
      scene:SceneArtifactData, state:AssemblyState, ready:ArmPose):Void {
    final weldment = cell.weldment();
    final found = RobotWelderPreviewFixture.seamsOf(cell).require();
    final missions = scene.missions;
    final mission = missions == null || missions.length == 0 ? null : missions[0];
    final chains = WeldSeams.chains(found);
    if (mission == null || mission.steps.length != chains.length)
      throw 'The default mission should weld the weldment\'s ${chains.length} runs, one step each, got ${mission == null ? 0 : mission.steps.length}';
    final welded = Map<String, Int>();
    var length = 0.0;
    final carrier = WeldMetal.carrierOf(cell, weldment);
    for (step in mission.steps) {
      final weld:SceneArtifactWeld = WeldingArtifact.weld(step) ?? throw Exception("Missing weld");
      if (step.kind != "weld" || weld == null) throw "The default mission should only weld";
      if (weld.frame != weldment.reference)
        throw 'A weld should be placed by the reference member ${weldment.reference}, got ${weld.frame}';
      if (weld.metal != carrier) throw 'A weld should lay its metal on $carrier, got ${weld.metal}';
      for (index in 0...weld.path.length) {
        final segment = weld.path[index];
        welded.set(segment.seam, (welded.exists(segment.seam) ? welded.get(segment.seam) : 0) + 1);
        if (index > 0) {
          for (axis in 0...3) {
            near(segment.start.position[axis],
              weld.path[index - 1].stop.position[axis],
              "a run's sides run on from one another",
              1e-9);
          }
        }
        length += Math.sqrt(Math.pow(segment.stop.position[0] - segment.start.position[0],
          2) + Math.pow(segment.stop.position[1] - segment.start.position[1],
          2) + Math.pow(segment.stop.position[2] - segment.start.position[2],
          2));
      }
    }
    for (seam in found) {
      if (welded.get(seam.name()) != 1) {
        throw 'Seam ${seam.name()} should be welded once, not ${welded.exists(seam.name()) ? welded.get(seam.name()) : 0} times';
      }
    }
    var count = 0;
    for (_ in welded.keys()) count++;
    if (count != found.length) throw 'The mission welds $count seams, the weldment has ${found.length}';
    var expected = 0.0;
    for (seam in found) expected += seam.length();
    near(length * 1000, expected, "the mission welds the length of all the seams", 1e-6);

    final home = RobotWelderPreviewFixture.readyPlace(cell);
    final generated = RobotWelderPreviewFixture.mission(cell, 0.001);
    final foundOrder = [for (chain in chains) materia.machine.welding.WeldingMission.WeldRun(chain.seams,
      chain.closed)];
    final baseline = WeldingMission.measure(foundOrder, home);
    final ordered = WeldingMission.measure(generated.runs, home);
    final cost = (m:{air:Float, turned:Float}) -> m.air + WeldingMission.TURN_COST * m.turned;
    if (!(cost(ordered) <= cost(baseline) + 1e-9)) {
      throw 'The order should not be worse than the order found: ${cost(ordered)} against ${cost(baseline)}';
    }

    final access = CellAccess(cell, state, ready);
    final checked = RobotWelderPreviewFixture.mission(cell, 0.001, access);
    checked.require();
    if (checked.steps.length != mission.steps.length) throw "A mission of weldable seams should have a step per run";

    final refused = found[found.length - 1].name();
    final rejected = RobotWelderPreviewFixture.mission(cell, 0.001, RejectingAccess(refused, "out of reach"));
    if (!rejected.diagnostics.hasErrors() || rejected.steps.length != 0) {
      throw "A seam that cannot be welded should stop the mission";
    }
    var message = "";
    try rejected.require() catch (error:Exception) message = '$error';
    if (!message.contains(refused) || !message.contains("out of reach")) {
      throw 'The error should name the seam and why: $message';
    }

    final broken = cell.weldment().join("work/basePlate", "work/beam", 5);
    final missing = RobotWelderPreviewFixture.mission(cell, 0.001, null, broken);
    var text = "";
    try missing.require() catch (error:Exception) text = '$error';
    if (!text.contains("work/beam") || missing.steps.length != 0) {
      throw 'A joint with no seam should stop the mission, naming the members: $text';
    }
    println('robot welder: the default mission welds ${found.length} seams (${Math.round(expected)} mm) in ${generated.runs.length} runs; '
      + 'air travel ${Math.round(ordered.air)} mm and ${Math.round(ordered.turned * 180 / Math.PI)} degrees of turning against ${Math.round(baseline.air)} mm and ${Math.round(baseline.turned * 180 / Math.PI)} in the order found');
  }

  static function checkPostMission(cell:WeldingCellFixture):Void {
    final metres = 0.001;
    final step = RobotWelderPreviewFixture.postStep(cell, metres);
    final weld:SceneArtifactWeld = WeldingArtifact.weld(step) ?? throw Exception("Missing weld");
    if (weld.path.length != 4) throw 'A post\'s perimeter should be four segments, got ${weld.path.length}';
    final names = Map<String, Bool>();
    for (index in 0...4) {
      final segment = weld.path[index];
      final next = weld.path[(index + 1) % 4];
      names.set(segment.seam, true);
      for (axis in 0...3) {
        near(segment.stop.position[axis], next.start.position[axis], "a side ends where the next begins", 1e-9);
      }
      if (segment.normals[0].join(",") == next.normals[0].join(",") && segment.normals[1].join(",")
        == next.normals[1].join(",")) {
        throw "Adjacent sides of a post should lie between different faces";
      }
    }
    var count = 0;
    for (_ in names.keys()) count++;
    if (count != 4) throw "The four sides of a post should be four seams";
    final scene = SceneArtifact.decode(RobotWelderPreviewFixture.postCell());
    if (scene.missions == null || scene.missions[0].steps.length != 1) {
      throw "The post cell should carry a mission of one weld";
    }
    println('robot welder: post mission welds ${weld.path.length} sides as one step');
  }

  static function checkRecipeWire():Void {
    final standard = WeldingRecipe.fillet(5, {diameterMm: 1.2, depositionEfficiency: 0.95, maxSpeedMPerMin: 20});
    final thin = WeldingRecipe.fillet(5, {diameterMm: 1.0, depositionEfficiency: 0.95, maxSpeedMPerMin: 20});
    near(thin.wireSpeed, standard.wireSpeed, "the wire speed depends on the leg", 1e-12);
    near(thin.travelSpeed / standard.travelSpeed,
      1.0 / 1.44,
      "a 1.0 mm wire travels at (1.0 / 1.2)^2 of the 1.2 mm wire's speed",
      1e-9);
    final lossy = WeldingRecipe.fillet(5, {diameterMm: 1.2, depositionEfficiency: 0.8, maxSpeedMPerMin: 20});
    near(lossy.travelSpeed / standard.travelSpeed, 0.8 / 0.95, "a wire that deposits less travels slower", 1e-9);
    var refused = false;
    try WeldingRecipe.fillet(5,
      {diameterMm: 1.2, depositionEfficiency: 0.95, maxSpeedMPerMin: 6}) catch (_:Exception) refused = true;
    if (!refused)
      throw "A 5 mm fillet needs 8 m/min of wire, which a 6 m/min feeder cannot give: the recipe should be refused";
    final feeder = WeldingCellFixture().feeder;
    near(feeder.depositionEfficiency,
      materia.machine.welding.WireFeeder.SOLID_WIRE_EFFICIENCY,
      "the feeder's wire efficiency",
      0);
  }

  static function checkReadyPose(_cell:WeldingCellFixture, state:AssemblyState):Void {
    final tcp = state.worldConnector("arm/tool/torch", "tcp");
    final wire = AssemblyFrames.transformVector(tcp, 0, 0, 1);
    final flange = state.worldPose("arm/toolFlange");
    final flangeAxis = AssemblyFrames.transformVector(flange, 0, 0, 1);
    near(flangeAxis.z, -1, "tool axis points down in the ready pose", 1e-6);
    near(wire.x * flangeAxis.x + wire.y * flangeAxis.y + wire.z * flangeAxis.z,
      Math.cos(Math.PI / 4),
      "the wire leaves the torch 45 degrees off the flange axis",
      1e-9);
    if (!(wire.z < -0.7)) {
      throw 'The torch should point down toward the table, its wire is ${wire.x}, ${wire.y}, ${wire.z}';
    }
    final nozzle = state.worldPose("arm/tool/nozzle");
    final end = AssemblyFrames.transformPoint(nozzle, 0, 0, WeldingTorch.NOZZLE_LENGTH + WeldingTorch.TIP_PROTRUSION);
    near(end.x, tcp.x - wire.x * WeldingTorch.STICKOUT, "the contact tip ends a stickout short of the wire tip (x)",
      1e-6);
    near(end.y, tcp.y - wire.y * WeldingTorch.STICKOUT, "the contact tip ends a stickout short of the wire tip (y)",
      1e-6);
    near(end.z, tcp.z - wire.z * WeldingTorch.STICKOUT, "the contact tip ends a stickout short of the wire tip (z)",
      1e-6);
    final reach = WeldingTorch.BEND_Z + WeldingTorch.NECK_LENGTH + WeldingTorch.NOZZLE_LENGTH;
    if (!(flange.z - tcp.z > 150 && flange.z - tcp.z < reach)) {
      throw 'The wire tip should hang below the flange, got ${Math.round(flange.z - tcp.z)} mm';
    }
    if (!(tcp.z > WeldingCellFixture.TABLE_TOP - 1)) throw "The wire tip should clear the table at the ready pose";
    println('robot welder: wire tip at ${Math.round(tcp.x)}, ${Math.round(tcp.y)}, ${Math.round(tcp.z)} mm, '
      + 'wire ${round2(wire.x)}, ${round2(wire.y)}, ${round2(wire.z)} in the ready pose');
  }

  static function checkReach(cell:WeldingCellFixture,
      state:AssemblyState, ready:ArmPose, seams:Array<WeldSeam>):Array<SeamPose> {
    final poses:Array<SeamPose> = [];
    final limits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    final workpiece = state.worldPose(cell.weldment().reference);
    for (seam in seams) {
      for (fraction in seam.length() > 100 ? [0.0, 0.5, 1.0] : [0.5]) {
        final frame = seam.frameAtParameter(fraction).transformed(workpiece);
        final target = {x: frame.position.x, y: frame.position.y, z: frame.position.z};
        final wire = frame.wire();
        var found:Null<Array<Float>> = null;
        for (seed in seeds(ready)) {
          if (found == null) {
            found = materia.cadbridge.robot.ToolAxisReach.solve(state,
              {joints: JOINTS, limits: limits, occurrence: "arm/tool/torch", connector: "tcp"},
              {position: target, direction: {x: wire.x, y: wire.y, z: wire.z}},
              seed);
          }
        }
        if (found == null) {
          throw 'The seam ${seam.name()} at ${Math.round(target.x)}, ${Math.round(target.y)}, ${Math.round(target.z)} is out of reach of the torch';
        }
        poses.push({label: '${seam.name()} at $fraction', angles: found});
      }
    }
    pose(state, ready);
    return poses;
  }

  static function reportChainReach(cell:WeldingCellFixture, state:AssemblyState, ready:ArmPose,
      seams:Array<WeldSeam>):Void {
    final limits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    final workpiece = state.worldPose(cell.weldment().reference);
    var chainNumber = 0;
    for (chain in WeldSeams.chains(seams)) {
      if (chain.closed) {
        for (index in 0...chain.seams.length) {
          for (fraction in [0.0, 0.5, 1.0]) {
            for (out in [0.0, 40.0]) {
              final frame = chain.seams[index].frameAtParameter(fraction).transformed(workpiece);
              final wire = frame.wire();
              final target = {
                x: frame.position.x - wire.x * out,
                y: frame.position.y - wire.y * out,
                z: frame.position.z - wire.z * out
              };
              var found:Null<Array<Float>> = null;
              for (seed in seeds(ready)) {
                if (found == null) {
                  found = materia.cadbridge.robot.ToolAxisReach.solve(state,
                    {joints: JOINTS, limits: limits, occurrence: "arm/tool/torch", connector: "tcp"},
                    {position: target, direction: {x: wire.x, y: wire.y, z: wire.z}},
                    seed);
                }
              }
              println('chain $chainNumber side $index at $fraction, ${out} mm out: ${found == null ? "UNREACHABLE" : "reached"} (${Math.round(target.x)}, ${Math.round(target.y)}, ${Math.round(target.z)}; wire ${round2(wire.x)}, ${round2(wire.y)}, ${round2(wire.z)})');
            }
          }
        }
        chainNumber++;
      }
    }
  }

  static function checkClearance(cell:WeldingCellFixture, state:AssemblyState, ready:ArmPose,
      seams:Array<SeamPose>):Void {
    final moving = [for (entry in cell.components()) if (entry.id.startsWith("arm/")) entry.id];
    moving.push("feeder");
    final fixed = ["table", "source", "cylinder", "clamp", "fixtureNear", "fixtureFar"].concat(cell.weldment().members);
    for (entry in [{label: "the ready pose", angles: ready}].concat(seams)) {
      pose(state, entry.angles);
      try {
        for (id in moving) {
          if (!TORCH_PARTS.contains(id)) {
            for (other in fixed) checkApart(cell, state, id, other);
          }
          if (!TORCH_PARTS.contains(id) && !id.startsWith("arm/tool/")) {
            for (part in TORCH_PARTS) {
              checkApart(cell, state, part, id);
            }
          }
        }
        for (part in TORCH_PARTS) {
          for (other in fixed) checkApart(cell, state, part, other);
        }
      } catch (error:Exception) {
        throw 'At ${entry.label}: $error';
      }
    }
    pose(state, ready);
  }

  public static function checkApart(cell:WeldingCellFixture, state:AssemblyState, a:String, b:String):Void {
    var volume = 0.0;
    final active = clearance;
    if (active != null) volume = active.volume(cell, state, "Robot welder", a, b);
    else PosedParts.scope(parts -> {
      volume = parts.volume(cell, state, "Robot welder", a, b);
    });
    if (volume > 1e-3) throw '$a hits $b: ${Math.round(volume)} mm³';
  }

  public static function seeds(ready:ArmPose):Array<ArmPose> {
    final result = [ready];
    for (shoulder in [0.4, 0.8, 1.2]) {
      for (elbow in [Math.PI / 2 - 1.4, Math.PI / 2 - 0.9, Math.PI / 2 - 0.4]) {
        for (turn in [0.0, 0.5, -0.5]) {
          result.push([
            turn,
            shoulder,
            elbow,
            0,
            Math.PI / 2 - (shoulder - elbow),
            0
          ]);
        }
      }
    }
    return result;
  }

  public static function pose(state:AssemblyState, angles:ArmPose):Void
    RobotWelderPreviewFixture.pose(state, angles);

  static function round2(value:Float):Float return value.roundTo(2);
}

class CellAccess implements WeldAccess {
  final limits:Array<{lower:Float, upper:Float}>;
  final moving:Array<String>;
  final fixed:Array<String>;
  final torch:String;
  final approach:Float;

  public function new(final cell:WeldingCellFixture, final state:AssemblyState, final ready:ArmPose) {
    limits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    moving = [for (entry in cell.components()) if (entry.id.startsWith("arm/")) entry.id];
    moving.push("feeder");
    fixed = ["table", "source", "cylinder", "clamp", "fixtureNear", "fixtureFar"].concat(cell.weldment().members);
    final arc = EndEffectorControls.derive(cell.arm.tool, RobotWelderPreviewFixture.TOOL_PREFIX).arcs[0];
    torch = RobotWelderPreviewFixture.TOOL_PREFIX + "/" + arc.member;
    approach = WeldingRecipe.fillet(cell.weldment().joints[0].legSize, RobotWelderPreviewFixture.wireOf(cell)).approach;
  }

  public function problem(seam:WeldSeam):Null<String> {
    final workpiece = state.worldPose(cell.weldment().reference);
    var result:Null<String> = null;
    for (fraction in [0.0, 0.5, 1.0]) {
      for (out in [0.0, approach]) {
        if (result == null) {
          final frame = seam.frameAtParameter(fraction).transformed(workpiece);
          final wire = frame.wire();
          final target = {
            x: frame.position.x - wire.x * out,
            y: frame.position.y - wire.y * out,
            z: frame.position.z - wire.z * out
          };
          final where =
            '${Math.round(fraction * 100)}% along, ${Math.round(out)} mm out, at ${Math.round(target.x)}, ${Math.round(target.y)}, ${Math.round(target.z)}';
          var found:Null<Array<Float>> = null;
          for (seed in RobotWelderChecks.seeds(ready)) {
            if (found == null) {
              found = materia.cadbridge.robot.ToolAxisReach.solve(state,
                {joints: RobotWelderChecks.JOINTS, limits: limits, occurrence: "arm/tool/torch", connector: "tcp"},
                {position: target, direction: {x: wire.x, y: wire.y, z: wire.z}},
                seed);
            }
          }
          if (found == null) {
            result = 'out of reach of the torch ($where)';
            continue;
          }
          RobotWelderChecks.pose(state, found);
          try {
            for (id in moving) {
              final tool = RobotWelderChecks.TORCH_PARTS.contains(id);
              if (!tool) {
                for (other in fixed) RobotWelderChecks.checkApart(cell, state, id, other);
              }
              if (!tool && !id.startsWith(RobotWelderPreviewFixture.TOOL_PREFIX + "/")) {
                for (part in RobotWelderChecks.TORCH_PARTS) {
                  RobotWelderChecks.checkApart(cell, state, part, id);
                }
              }
            }
            for (part in RobotWelderChecks.TORCH_PARTS) {
              for (other in fixed) {
                RobotWelderChecks.checkApart(cell, state, part, other);
              }
            }
          } catch (error:Exception) {
            result = 'the arm or torch hits the cell ($where): $error';
          }
        }
      }
    }
    RobotWelderChecks.pose(state, ready);
    return result;
  }
}

class RejectingAccess implements WeldAccess {

  public function new(final name:String, final reason:String) {}

  public function problem(seam:WeldSeam):Null<String> return seam.name() == name ? reason : null;
}
