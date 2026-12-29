package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cam.foam.FoamCutSettings;
import materia.cam.foam.FoamJob;
import materia.cam.foam.FoamKerfField;
import materia.cam.hotwire.HotWireTestParts;
import materia.cnc.CncController;
import materia.cnc.hotwire.HotWirePostSettings;
import materia.cnc.hotwire.HotWireSettings;
import materia.cnc.hotwire.HotWireWriter;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.motionbridge.MachineKitRobotCompiler;
import materia.motion.robot.HomingDatum;
import materia.process.foam.WireFoamThermalModel;
import materia.project.SceneArtifact;
import materia.robot.device.DeviceBinding;
import materia.spatial.Vec3;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.motion.WireBinding;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;
import std.bytes.Bytes;

/** CAD-owned hot-wire examples. The same installed geometry and electrical
    mapping drive CAM, posting and playback. Material/thermal coefficients are
    explicitly assumed; the scenes do not claim manufactured-part accuracy. */
class FoamCutterJobsFixture {
  public static function star():Bytes return build("star", HotWireTestParts.starPrism(), 0.3);
  public static function wing():Bytes return build("wing", HotWireTestParts.wingPanel(), 0.6);
  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  /** Referenced logical tower coordinates, including the wired home end and
      its switch/step uncertainty, through the same device model as playback. */
  public static function home(cutter:FoamCutterFixture):Array<Float> {
    final blueprint = MachineKitRobotCompiler.compileAxes(cutter, cutter.specs);
    final model = DeviceBinding.planningModel(blueprint.model, FoamCutterFixture.STEP_TICK_HZ);
    return [for (id in ["x", "y", "u", "v"]) {
      final axes = [for (axis in blueprint.axes) if (axis.id == id) axis];
      if (axes.length != 1) throw "Foam example lost its physical home axis " + id;
      HomingDatum.forAxis(model, id, axes[0].lowerLimit, axes[0].upperLimit);
    }];
  }

  static function build(name:String, target:Part, length:Float):Bytes {
    defer target.close();
    final cutter = FoamCutterFixture();
    final material = HotWireMaterial.eps();
    final heat = WireFoamThermalModel(0.2, 160, true);
    final box = target.shape.bounds();
    final low = box.get_min();
    final high = box.get_max();
    // Sacrificial foam below the target leaves the installed outer guides
    // room for extrapolated taper and keeps the cut above the locating stop.
    final base = 0.15;
    final margin = 0.01;
    final minX = low.get_x() / 1000 - margin;
    final maxX = high.get_x() / 1000 + margin;
    final bottom = -base;
    final top = high.get_z() / 1000 + margin;
    // These scenes contain loaded stock during referencing. Keep it ahead
    // of the actual startup wire and both horizontal home approaches; the
    // rear locating-stop setup would require loading after referencing.
    function start(id:String):Float {
      final axes = [for (axis in cutter.specs) if (axis.id == id) axis];
      if (axes.length != 1) throw "Foam example needs one installed axis " + id;
      return axes[0].initial;
    }
    final leftStart = cutter.notchAt(-1, cutter.wireSlots[0], start("x"), start("y"));
    final rightStart = cutter.notchAt(1, cutter.wireSlots[0], start("u"), start("v"));
    final origin = p(Math.max(leftStart.x, rightStart.x) / 1000 + 0.1 - minX, -length / 2,
      FoamCutterFixture.TABLE_TOP / 1000 + base);
    final frame = WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), 0, length);
    final stock = SetupStock({
      minX: minX,
      maxX: maxX,
      minY: 0,
      maxY: length,
      top: top,
      bottom: bottom,
      safeZ: top + 0.02
    });
    final setup = Setup("1", origin, stock, frame);
    final plant = FoamCutterHeatingFixture.plant(cutter);
    final heater = FoamCutterHeatingFixture.binding(cutter);
    final wire = plant.wires[0];
    final resistance = heater.resistance;
    if (resistance == null) throw "Foam job needs its installed heater resistance";
    final contact = length + material.maxKerf;
    final conductance = wire.loss * (1 - contact / (cutter.wires[0].length / 1000))
      + heat.conductancePerLength * contact;
    final volts = Math.sqrt(wire.ohms(FoamCutterFixture.WORKING_CELSIUS) * conductance
      * (FoamCutterFixture.WORKING_CELSIUS - plant.ambient));
    if (!Math.isFinite(volts) || volts > heater.maxVolts)
      throw "Foam job heat forecast exceeds the installed supply";
    final watts = volts * volts / resistance;
    final preheat = FoamCutterHeatingFixture.preheatSeconds(cutter, watts);
    final field = FoamKerfField(material, heat.cuttingPowerPerLength(FoamCutterFixture.WORKING_CELSIUS),
      cutter.wires[0].spec.diameter / 1000);
    final settings = FoamCutSettings.forMaterial(0.005, watts, preheat, field, {
      clearance: margin,
      tolerance: 0.00005,
      blend: FoamCutterHeatingFixture.CORNER_TOLERANCE
    });
    // Playback references its axes before submission. Use the actual wired
    // datum (vertical homes are at the top), not zero or the preview pose.
    final initial = home(cutter);
    final geometry = cutter.wireKinematics(cutter.wireSlots[0], FoamCutterFixture.WORKING_CELSIUS,
      origin.y * 1000, (origin.y + length) * 1000);
    final points = geometry.stationPoints(initial);
    final localA = frame.local(p(points[0] - origin.x, points[1] - origin.y, points[2] - origin.z));
    final localB = frame.local(p(points[3] - origin.x, points[4] - origin.y, points[5] - origin.z));
    final authored = FoamJob(setup, {a: localA, b: localB}, settings).fromSolid(target, name).finish();
    final left = cutter.notchAt(-1, cutter.wireSlots[0], 0, 0);
    final right = cutter.notchAt(1, cutter.wireSlots[0], 0, 0);
    final towerFrame = WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), left.y / 1000, right.y / 1000);
    final installed = WireBinding(cutter.wireSetKinematics(FoamCutterFixture.WORKING_CELSIUS, left.y, right.y));
    final post = HotWireSettings(Mach3, p(left.x / 1000, left.y / 1000, left.z / 1000),
      p(right.x / 1000, right.y / 1000, right.z / 1000), 1000, heater.maxVolts * heater.maxVolts / resistance, 1, {
        wires: installed.installedSet(towerFrame),
        powerScale: Voltage,
        cvTolerance: FoamCutterHeatingFixture.CORNER_TOLERANCE
      });
    final controller = CncController(HotWire, null, null, post);
    final code = HotWireWriter.write(authored, controller, initial,
      HotWirePostSettings(0.00001, 100000, 0.5, 0.000001, 0.1));
    final scene = AssemblyPreview.scene(cutter, "foam-" + name);
    final definition = scene.assemblyDefinition;
    FoamCutterJobsFixture.applyAxisJerk(cutter, scene);
    final machine = scene.machineMotion;
    if (definition == null) throw "Foam job lost its assembly";
    if (machine == null) throw "Foam job lost its controller";
    // Stock and target share the authored setup's CAD frame. The occurrence
    // places both in the machine; the reference target has no physical body.
    final foam = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(minX * 1000, maxX * 1000, 0,
      length * 1000, bottom * 1000, top * 1000));
    scene.parts.push(AssemblyPreview.part("foam-geometry", "Foam stock", foam, "eps", {deflection: 0.01}));
    definition.definitions.push({id: "foam-geometry", connectors: []});
    definition.occurrences.push({
      id: "foam",
      definition: "foam-geometry",
      initialPose: AssemblyFrames.translation(origin.x * 1000, origin.y * 1000, origin.z * 1000)
    });
    scene.parts.push(AssemblyPreview.part("wire-target",
      name == "star" ? "Star prism target" : "NACA 2412 wing target", target, "eps", {deflection: 0.01}));
    scene.parts[scene.parts.length - 1].comparisonTarget = true;
    final cutting = FoamCutterHeatingFixture.sceneJob(cutter, code, ["foam"], 0.5, heat,
      {target: "wire-target", material: material});
    scene.extensions = (scene.extensions ?? []).concat([WireCuttingArtifact.wireExtension(cutting)]);
    return SceneArtifact.encode(scene);
  }

  public static inline final ASSEMBLY_ID:String = "foam-cutter";

  /**
   * Apply commissioning stepper jerk ceilings to the four independent hot-wire axes from their
   * installed NEMA motors and assembly inertia.
   */
  public static function applyAxisJerk(cutter:FoamCutterFixture,
      scene:materia.project.SceneArtifact.SceneArtifactData):Void {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Foam cutter preview lost its assembly";
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition, physical,
      scene.assemblyState).model;
    final motors = Map<String, materia.machine.motion.NemaStepper>();
    for (row in cutter.components()) {
      switch row.component {
        case motor is materia.machine.motion.NemaStepper: motors.set(row.id, motor);
        case _:
      }
    }
    materia.cadbridge.StepperJerkAssumptions.apply(definition,
      model,
      motors, {
        axes: ["x", "y", "u", "v"],
        volts: FoamCutterFixture.SUPPLY_VOLTS,
        voltageFraction: 0.1,
        metresPerUnit: physical.metresPerUnit,
        provenance: "foam-cutter commissioning; configuration-invariant Cartesian inertia"
      });
  }

  /**
   * Geometry, joints and initial pose of the cutter. The demo program moves the wire's two ends round a tapered
   * rectangle, the right end's smaller than the left's (axis units are metres).
   */
  public static function cutter():Bytes {
    final cutter = FoamCutterFixture();
    final scene = AssemblyPreview.scene(cutter, ASSEMBLY_ID);
    applyAxisJerk(cutter, scene);
    final machine = scene.machineMotion;
    if (machine == null) throw "Foam cutter preview lost its machine motion";
    return SceneArtifact.encode(AssemblyPreview.withWork(scene, machineMotion: {
      belts: machine.belts,
      program: {
        positionTolerance: 2.5e-5,
        axes: ["x", "y", "u", "v"],
        loop: true,
        waypoints: [
          [1.0, 0.3, 1.0, 0.3],
          [1.3, 0.3, 1.25, 0.35],
          [1.3, 0.6, 1.25, 0.55],
          [1.0, 0.6, 1.05, 0.55],
          [1.0, 0.3, 1.05, 0.35],
          [1.0, 0.3, 1.0, 0.3]
        ]
      },
      virtualDevice: true,
      contacts: machine.contacts,
      digitalProgram: machine.digitalProgram,
      pressBrake: machine.pressBrake,
      hobbing: machine.hobbing,
      enclosureGuard: machine.enclosureGuard,
      cableChains: machine.cableChains,
      printedPatterns: machine.printedPatterns
    }));
  }
}
