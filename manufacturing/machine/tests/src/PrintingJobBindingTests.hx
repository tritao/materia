import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.process.printing.PrintingMotionBinding;
import materia.machine.process.printing.PrintingMotionContext;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.project.SceneArtifact;
import materia.robot.device.DeviceBinding;
import materia.robot.model.SteadyLoads;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.toolpath.motion.ToolpathChannels;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Non-default scene placement and job values must reach the shared app/benchmark adapter. */
class PrintingJobBindingTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-12,
    '$message: expected $expected, got $actual');
  public static function run():Void {
    assertions = 0;
    final scene = SceneArtifact.decode(CoreXyPrinterPreviewFixture.printer());
    final baseJob = PrintingArtifact.printing(scene.extensions);
    final definition = scene.assemblyDefinition;
    if (baseJob == null || definition == null) throw "Printer fixture has no scene job";
    final job:SceneArtifactPrinting = {
      source: baseJob.source,
      axes: baseJob.axes,
      extruder: baseJob.extruder,
      filamentDiameter: 0.00285,
      gearRadius: baseJob.gearRadius,
      maxFlow: 2.1e-8,
      pressureAdvance: 0.031,
      pressureAdvanceWindow: 0.06,
      meltLag: baseJob.meltLag,
      rampLength: 0.0013,
      heaters: baseJob.heaters,
      controller: {stepTickHz: 1000},
      minExtrusionTemperature: baseJob.minExtrusionTemperature,
      deposit: baseJob.deposit,
      shaping: baseJob.shaping
    };
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final placement = AssemblyState(definition, scene.assemblyState);
    placement.setJoint(job.axes[0], 70);
    placement.setJoint(job.axes[1], 90);
    placement.setJoint(job.axes[2], 20);
    final raw = AssemblySimulationBridge.toRobotModel(definition, physical, placement.record()).model;
    jerkAllocationChecks(raw);
    final model = DeviceBinding.planningModel(raw, job.controller.stepTickHz);
    final context:PrintingMotionContext = {
      definition: definition,
      initialPositions: [for (id in job.axes) placement.joint(id)],
      metresPerUnit: physical.metresPerUnit,
      model: model,
      runtime: RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()),
      fixedTimestepSeconds: 0.01,
      channels: ToolpathChannels(""),
      steady: SteadyLoads()
    };
    final plainDefault = PrintingMotionBinding(job, context);
    check(!plainDefault.printer.shapers.exists(job.axes[0]) && !plainDefault.printer.shapers.exists(job.axes[1]),
      "Printer shaping must be an explicit opt-in");
    final configured = PrintingMotionBinding(job, context, null, true);
    final pose = configured.binding.solver.forward([for (_ in model.joints) 0.0]);
    near(pose.x, 0.07, "Adapter lost the scene's non-default X placement");
    near(pose.y, 0.09, "Adapter lost the scene's non-default Y placement");
    near(pose.z, 0.02, "Adapter lost the scene's non-default Z placement");
    // 40 mm belt travel / (200 full steps * 16 microsteps) at a 1 kHz step clock.
    // Deployed steps/radian are rounded once to binary32. Reciprocation gives
    // relative rate error <= u/(1-u), u=2^-24, plus double arithmetic roundoff.
    final wireUnitRoundoff = Math.pow(2.0, -24);
    check(Math.abs(configured.machine.rapidSpeed / 0.0125 - 1)
      <= wireUnitRoundoff / (1 - wireUnitRoundoff) + 64 * 2.220446049250313e-16,
      "Rapid cap did not follow the controller, belt drives and wire calibration");
    check(configured.machine.frameId == "machine" && configured.machine.rapidsAtFeed,
      "Printer machine-coordinate travel policy was lost");
    near(configured.printer.rampLength, 0.0013, "Adapter replaced the job's extrusion ramp");
    near(configured.printer.pressureAdvance, 0.031, "Adapter replaced the job's advance");
    near(configured.printer.pressureAdvanceWindow, 0.06, "Adapter replaced the job's smoothing window");
    near(configured.printer.filamentDiameter, 0.00285, "Adapter replaced the job's filament");
    near(configured.printer.maxFlow, 2.1e-8, "Adapter replaced the job's melt limit");
    check(configured.printer.shapers.exists(job.axes[0]) && configured.printer.shapers.exists(job.axes[1]),
      "Job shapers were not applied");
    final decoded = materia.cnc.CncCompiler.compileDetailed("G21\nG90\nM83\nG1 X10 F600\nG1 X20 E1 F600\n",
      configured.gcodeController());
    final expectedVolume = 0.001 * Math.PI * 0.00285 * 0.00285 / 4;
    check(Math.abs(decoded.program.depositedVolume() / expectedVolume - 1) < 1e-12,
      "G-code reader did not use the job's filament cross-section");
    final variant = PrintingMotionBinding(job, context, 0.0, false);
    near(variant.printer.pressureAdvance, 0, "Explicit no-advance comparison was ignored");
    check(!variant.printer.shapers.keys().hasNext(), "Explicit unshaped comparison was ignored");
    near(job.pressureAdvance, 0.031, "Comparison variant mutated the scene job");
    println('Printing job binding checks passed ($assertions assertions)');
  }

  /** Check all simultaneous jerk sign corners through the independent torque evaluator. */
  static function jerkAllocationChecks(model:materia.robot.model.RobotModel):Void {
    final loads = materia.robot.model.DriveLoads.of(model, null, ["x", "y", "z", "e"]);
    check(loads.length == 4, "Printer jerk assumptions cover every physical axis");
    for (corner in 0...16) {
      final rates = Map<String, Float>();
      for (index in 0...loads.length) {
        final load = loads[index];
        final limit = model.coupledLimits(load.axis).requireJerk();
        final sign = (corner & (1 << index)) == 0 ? -1.0 : 1.0;
        for (motor in load.motors) {
          final before = load.motorTorqueWithoutDrag(motor, 1.0, 0.0, 0.0);
          final after = load.motorTorqueWithoutDrag(motor, 1.0, sign * limit * 1e-6, 0.0);
          final id = motor.actuator.id;
          rates.set(id, (rates.exists(id) ? rates.get(id) : 0.0) + (after - before) / 1e-6);
        }
      }
      for (id => value in rates) {
        // Independent constants from the named catalog assumptions, not the allocator.
        final electrical = id == "motorE" ? 2.4 * 0.13 / 0.0035 : 2.4 * (0.45 / 1.68) / 0.0028;
        check(Math.abs(value) <= electrical * (1 + 1e-8),
          'Printer jerk sign corner $corner exceeds the stated current-slew budget on $id');
      }
    }
    for (id in ["x", "y", "z", "e"]) {
      final bound = model.coupledLimits(id);
      check(bound.requireJerk() > 0 && bound.jerkSource.contains("unmeasured"),
        'Printer axis $id retains its conditional jerk provenance');
    }
  }
}
