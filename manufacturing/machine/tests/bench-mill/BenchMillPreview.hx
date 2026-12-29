import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.ComponentDetail;
import materia.project.SceneArtifact;
import materia.toolpath.machining.MachiningArtifact;
import std.bytes.Bytes;

/** Bench mill preview with a toe-clamped single-tool bearing-block job. */
class BenchMillPreview {
  public static inline final ASSEMBLY_ID:String = "bench-mill";
  public static inline final TARGET_PART:String = "machining-target";
  public static function mill():Bytes {
    final mill = BenchMill();
    final scene = sceneWithDriveJerk(mill, "");
    final block = BearingBlock(BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT);
    final part = block.geometry(ComponentDetail.Preview);
    final program = BearingBlockJob.program(mill, block, part);
    scene.parts.push(AssemblyPreview.part(TARGET_PART, "Finished bearing block", part, block.materialId,
      {deflection: 0.002}));
    final withMachining:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project
    };
    MachiningArtifact.attach(withMachining, {
      mission: MillMachiningSetup.MISSION,
      program: program,
      axes: ["x", "y", "z"],
      spindle: "spindle",
      channelScope: "",
      workOffset: [for (v in mill.workOffset()) v / 1000],
      tools: [for (tool in mill.tools()) {
        number: tool.number, length: tool.length, profile: tool.profile().encode()
      }],
      stocks: ["stock"],
      toolPart: "tool",
      loadedTool: 1,
      target: TARGET_PART,
      loop: false,
      controller: {stepTickHz: BenchMill.STEP_TICK_HZ}
    });
    return SceneArtifact.encode(withMachining);
  }
  /** Enclosed mill with its pressure-clamped vise and bearing-block job. */
  public static function enclosure():Bytes return enclosed();

  /** Enclosed vise job; final G53 moves bring its datum to the doorway. */
  public static function enclosed():Bytes {
    final cell = EnclosedBenchMill();
    final mill = cell.mill;
    final scene = sceneWithDriveJerk(cell, "mill/");
    final block = BearingBlock(BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT);
    final part = block.geometry(ComponentDetail.Preview);
    final program = BearingBlockJob.program(mill, block, part, cell.loadPosition);
    scene.parts.push(AssemblyPreview.part(TARGET_PART, "Finished bearing block", part, block.materialId,
      {deflection: 0.002}));
    final withMachining:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project
    };
    MachiningArtifact.attach(withMachining, {
      mission: MillMachiningSetup.MISSION,
      program: program,
      axes: ["mill/x", "mill/y", "mill/z"],
      spindle: "mill/spindle",
      channelScope: "mill",
      workOffset: [for (v in mill.workOffset()) v / 1000],
      tools: [for (tool in mill.tools()) {
        number: tool.number, length: tool.length, profile: tool.profile().encode()
      }],
      stocks: ["mill/stock"],
      toolPart: "mill/tool",
      loadedTool: 1,
      target: TARGET_PART,
      loop: false,
      controller: {stepTickHz: BenchMill.STEP_TICK_HZ},
      controllerId: "cncController",
      loadPosition: [for (v in cell.loadPosition) v / 1000]
    });
    return SceneArtifact.encode(withMachining);
  }

  /** Axis servo jerk limits follow the assembled motor/ballscrew loads and generic 400 V amplifier assumption. */
  static function sceneWithDriveJerk(assembly:materia.machine.assembly.MachineAssembly,
      prefix:String):materia.project.SceneArtifact.SceneArtifactData {
    final scene = AssemblyPreview.scene(assembly, ASSEMBLY_ID);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Mill preview scene has no assembly definition";
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition,
      physical,
      scene.assemblyState).model;
    final drivers = Map<String, materia.machine.motion.MotorDriver>();
    for (entry in assembly.components()) {
      if ((entry.component is materia.machine.motion.MotorDriver)) {
        for (axis in ["X", "Y", "Z"]) {
          final actuatorId = prefix + "motor" + axis;
          if (entry.id == actuatorId + "Driver") {
            drivers.set(actuatorId,
              cast(entry.component, materia.machine.motion.MotorDriver));
          }
        }
      }
    }
    materia.cadbridge.ServoJerkAssumptions.apply(definition,
      model,
      drivers,
      [prefix + "x", prefix + "y", prefix + "z"],
      0.1,
      physical.metresPerUnit,
      "bench-mill axis servo commissioning; configuration-invariant Cartesian load");
    return scene;
  }

}

class BenchMillChecks {
  /** Verify each moving nut's physical series load path independently of the transmission derivation. */
  public static function stiffness():Void {
    final mill = BenchMill();
    final model = AssemblyModel("mm");
    mill.addTo(model, "");
    final definition = model.definition(BenchMillPreview.ASSEMBLY_ID);
    final state = AssemblyState(definition);
    final couplings = definition.couplings;
    if (couplings == null) throw "Bench mill definition has no couplings";
    for (drive in mill.axisDrives) {
      final spec = drive.spec;
      final id = "screw" + spec.id.toUpperCase();
      final coupling = [for (c in couplings) if (c.source == spec.id && c.target == id + "-turn") c][0];
      if (coupling.stiffnessLaw == null) throw '$id lost its changing shaft load path';
      final law = materia.assembly.PositionStiffness(coupling.stiffnessLaw);
      final values:Array<Float> = [];
      for (q in [spec.lower, (spec.lower + spec.upper) * 0.5, spec.upper]) {
        state.setJoint(spec.id, q);
        state.forwardKinematics();
        final inverse = AssemblyFrames.inverse(state.worldPose(id));
        final fixed = state.worldConnector(id + "Fixed", "axis");
        final nut = state.worldConnector(id + "Nut", "bore");
        final bearingStation = AssemblyFrames.transformPoint(inverse, fixed.x, fixed.y, fixed.z).z;
        final nutStation = AssemblyFrames.transformPoint(inverse, nut.x, nut.y, nut.z).z;
        final shaft = drive.screw.axialComplianceBetween(bearingStation, nutStation);
        final expected = 1.0 / (shaft + 1.0 / 200000.0 + 1.0 / 300000.0);
        final actual = law.at(joint -> state.joint(joint));
        if (Math.abs(actual - expected)
          > expected * 1e-9) {
          throw '$id stiffness $actual differs from its shaft, nut and bearing series $expected';
        }
        if (!(actual < 1.0 / shaft)) throw '$id omitted its nut or bearing compliance';
        values.push(actual * 1000);
      }
      if (Math.abs(values[0] - values[2]) < values[1] * 0.01) throw '$id stiffness must vary with nut station';
      println('bench mill ${spec.id} stiffness ends/middle: $values N/m');
    }
  }

  public static function run():Void {
    stiffness();
    final mill = BenchMill();
    final model = AssemblyModel("mm");
    mill.addTo(model, "");
    final definition = model.definition(BenchMillPreview.ASSEMBLY_ID);
    if (definition.schemaVersion != materia.assembly.AssemblyDefinitionCodec.VERSION)
      throw "Bench mill did not select the process-velocity assembly schema";
    var spindleBinding = false;
    var atSpeedSensor = false;
    if (definition.actuators != null) {
      for (actuator in definition.actuators) {
        if (actuator.processVelocity != null
          && actuator.processVelocity.speedChannel == "spindle.speed"
          && actuator.processVelocity.directionChannel == "spindle.direction"
          && Math.abs(actuator.processVelocity.radiansPerSpeedUnit - 2 * Math.PI / 60) < 1e-12) {
          spindleBinding = true;
        }
      }
    }
    if (definition.sensors != null) {
      for (sensor in definition.sensors) {
        if (sensor.kind == "at_speed"
          && sensor.joint == "spindle-turn" && sensor.windowLower != null && Math.abs(sensor.windowLower - 0.02) < 1e-9
          && sensor.hysteresis != null && Math.abs(sensor.hysteresis - 0.01) < 1e-9) {
          atSpeedSensor = true;
        }
      }
    }
    if (!spindleBinding
      || !atSpeedSensor) {
      throw "Spindle process channels or at-speed feedback were not derived into the assembly";
    }
    final state = AssemblyState(definition);
    final railSpec = materia.machine.motion.LinearRailBlock.metric(BenchMill.RAIL).spec;
    final guides = [
      {
        axis: "y",
        rail: "railYLeft",
        carriage: "saddle",
        blocks: ["blockYLeft", "blockYLeftRear"],
        dx: 0.0,
        dy: 0.0,
        dz: 0.05
      },
      {
        axis: "y",
        rail: "railYRight",
        carriage: "saddle",
        blocks: ["blockYRight", "blockYRightRear"],
        dx: 0.0,
        dy: 0.0,
        dz: 0.05
      },
      {
        axis: "x",
        rail: "railXFront",
        carriage: "table",
        blocks: ["blockXFront", "blockXFrontRear"],
        dx: 0.0,
        dy: 0.0,
        dz: 0.05
      },
      {
        axis: "x",
        rail: "railXBack",
        carriage: "table",
        blocks: ["blockXBack", "blockXBackRear"],
        dx: 0.0,
        dy: 0.0,
        dz: 0.05
      },
      {
        axis: "z",
        rail: "railZLeft",
        carriage: "head",
        blocks: ["blockZLeft", "blockZLeftTop"],
        dx: 0.0,
        dy: -0.05,
        dz: 0.0
      },
      {
        axis: "z",
        rail: "railZRight",
        carriage: "head",
        blocks: ["blockZRight", "blockZRightTop"],
        dx: 0.0,
        dy: -0.05,
        dz: 0.0
      }
    ];
    final observedRoom:Map<String, Float> = [];
    for (x in [0.0, 250]) {
      for (y in [0.0, 150]) {
        for (z in [-250.0, 0]) {
          state.setJoint("x", x);
          state.setJoint("y", y);
          state.setJoint("z", z);
          state.forwardKinematics();
          for (guide in guides) {
            final inverse = AssemblyFrames.inverse(state.worldConnector(guide.rail, "axis"));
            final rail = posed(mill, state, guide.rail);
            final railBounds = alongBounds(rail, inverse);
            rail.close();
            var previousUpper:Null<Float> = null;
            for (id in guide.blocks) {
              final block = posed(mill, state, id);
              final bounds = alongBounds(block, inverse);
              block.close();
              final room = Math.min(bounds.lower - railBounds.lower - railSpec.railEndMargin,
                railBounds.upper - railSpec.railEndMargin - bounds.upper);
              if (room < -1e-6) throw '$id leaves its usable rail at $x,$y,$z';
              final previousRoom = observedRoom.get(guide.axis);
              observedRoom.set(guide.axis, previousRoom == null ? room : Math.min(room, previousRoom));
              if (previousUpper != null && bounds.lower - previousUpper
                < BenchMill.BLOCK_GAP - 1e-6) {
                throw '${guide.rail} blocks lack their assembly gap';
              }
              previousUpper = bounds.upper;
            }
          }
          final gauge = state.worldConnector("spindle", "gaugeLine");
          final stock = state.worldPose("stock");
          if (Math.abs(gauge.z - mill.gaugeZero.z - z) > 1e-6 || Math.abs(stock.x - (125 - x)) > 1e-6
            || Math.abs(stock.y
            - (mill.gaugeZero.y + 75 - y)) > 1e-6) {
            throw "Bench mill table/head FK disagrees with machine coordinates";
          }
          for (pair in [
            ["saddle", "column"],
            ["table", "column"],
            ["head", "column"],
            ["table", "screwXFixed"],
            ["table", "screwXFloating"],
            ["saddle", "screwYFixed"],
            ["saddle", "screwYFloating"],
            ["head", "screwZFixed"],
            ["head", "screwZFloating"],
            ["screwXNut", "saddle"],
            ["screwXNut", "table"],
            ["screwYNut", "saddle"],
            ["screwZNut", "column"],
            ["screwXNutBracket", "saddle"],
            ["screwXNutBracket", "table"],
            ["screwYNutBracket", "saddle"],
            ["screwZNutBracket", "head"],
            ["screwZNutBracket", "column"],
            ["motorXPlate", "screwXNearBridge"],
            ["motorYPlate", "motorYBridge"],
            ["motorZPlate", "motorZPost"],
            ["screwXCoupling", "motorXPlate"],
            ["screwYCoupling", "motorYPlate"],
            ["screwZCoupling", "motorZPlate"],
            ["spindleMotor", "spindleMotorPulley"],
            ["spindleMotorShelf", "spindleMotorPulley"],
            ["spindle", "stock"],
            ["holder", "clampLeft"],
            ["holder", "clampRight"]
          ]) {
            final a = posed(mill, state, pair[0]);
            final b = posed(mill, state, pair[1]);
            final common = a.intersect(b);
            final volume = common.volume();
            final where = volume > 1e-3 ? {
              final box = common.shape.bounds();
              final lo = box.get_min();
              final hi = box.get_max();
              ' within (${lo.get_x()}, ${lo.get_y()}, ${lo.get_z()})..(${hi.get_x()}, ${hi.get_y()}, ${hi.get_z()})';
            } : "";
            common.close();
            a.close();
            b.close();
            if (volume > 1e-3) throw '${pair[0]} overlaps ${pair[1]} at $x,$y,$z by $volume mm³$where';
          }
          for (index in 0...3) {
            final id = "screw" + mill.specs[index].id.toUpperCase();
            final expected = 2 * Math.PI / mill.axisDrives[index].screw.thread.lead * [x, y, z][index];
            if (Math.abs(state.joint(id + "-turn") - expected) > 1e-6) throw '$id ratio is wrong';
          }
        }
      }
    }
    for (spec in mill.specs) {
      final measured = observedRoom.get(spec.id);
      if (measured == null || Math.abs(measured - mill.axisOvertravel(spec.id))
        > 1e-5) {
        throw '${spec.id} overtravel disagrees with the actual posed block and rail bounds';
      }
    }
    for (guide in guides) {
      for (id in guide.blocks) {
        if (mountOverlap(mill,
          state,
          id,
          guide.carriage,
          guide.dx,
          guide.dy,
          guide.dz) < 1) {
          throw '$id lacks finite contact with ${guide.carriage}';
        }
      }
    }
    final saddleSolid = mill.saddle.geometry();
    final lowerWebProbe = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-5, 5, -5, 5, 0, 5));
    final lowerWeb = saddleSolid.intersect(lowerWebProbe);
    final lowerWebVolume = lowerWeb.volume();
    lowerWeb.close();
    lowerWebProbe.close();
    saddleSolid.close();
    if (lowerWebVolume < 200) throw "The Y screw bore severed the saddle's lower load web";
    if (mountOverlap(mill, state, "screwXNutBracket", "table", 0, 0, 0.05) < 1 || mountOverlap(mill,
      state,
      "screwYNutBracket",
      "saddle",
      0,
      -0.05,
      0) < 1) {
      throw "The X/Y nut brackets lack finite bearing faces on their moving castings";
    }
    for (drive in mill.axisDrives) {
      final spec = drive.spec;
      final screw = drive.screw;
      final motor = drive.motor;
      if (!(mill.axisOvertravel(spec.id) > 0)) throw "Mill rail has no overtravel";
      final suffix = spec.id.toUpperCase();
      final couplingId = "screw" + suffix + "Coupling";
      final shaftId = "motor" + suffix + "Shaft";
      final sleeve = state.worldPose(couplingId);
      final axis = AssemblyFrames.transformVector(sleeve, 0, 0, 1);
      final face = state.worldConnector(couplingId, "sideA");
      final midpoint = state.worldConnector(couplingId, "axis");
      final shaftEnd = state.worldConnector(shaftId, "output");
      final shaftStart = state.worldConnector(shaftId, "input");
      final depth = (shaftEnd.x - face.x) * axis.x + (shaftEnd.y - face.y) * axis.y + (shaftEnd.z - face.z) * axis.z;
      final start = (shaftStart.x
        - face.x) * axis.x + (shaftStart.y - face.y) * axis.y + (shaftStart.z - face.z) * axis.z;
      final dx = shaftEnd.x - midpoint.x;
      final dy = shaftEnd.y - midpoint.y;
      final dz = shaftEnd.z - midpoint.z;
      if (start > 1e-6 || depth <= 5
        || dx * dx + dy * dy + dz * dz > 1e-12) {
        throw '${spec.id} motor shaft does not seat into its coupling';
      }
      final brake = drive.brake;
      if (brake != null) {
        final hubId = "motor" + suffix + "Brake-hub";
        final discId = "motor" + suffix + "Brake-disc";
        final hubStart = state.worldConnector(hubId, "mount");
        final hubEnd = state.worldConnector(hubId, "end");
        final hubGrip = (hubEnd.x
          - hubStart.x) * axis.x + (hubEnd.y - hubStart.y) * axis.y + (hubEnd.z - hubStart.z) * axis.z;
        if (hubGrip < motor.rating.shaftDiameter / 2) throw "Installed brake hub has insufficient shaft engagement";
        final back = state.worldConnector("motor" + suffix + "Brake-back-0", "end");
        final gap = (face.x - back.x) * axis.x + (face.y - back.y) * axis.y + (face.z - back.z) * axis.z;
        if (gap < 0.5) throw "Installed brake stator touches the rotating coupling";
        if (mountOverlap(mill,
          state,
          "motor" + suffix + "Brake-front-0",
          "motor" + suffix + "Plate",
          -axis.x * 0.05,
          -axis.y * 0.05,
          -axis.z * 0.05) < 1) {
          throw "Brake stator lacks a bearing face on the motor plate";
        }
        for (rotor in [hubId, discId]) {
          if (mountOverlap(mill, state, rotor,
            "motor" + suffix + "Plate", 0, 0, 0) > 1e-7) {
            throw "Rotating brake part interferes with the motor plate";
          }
          for (role in ["front", "shell", "back"]) {
            for (sector in 0...materia.machine.motion.ShaftBrakePart.sectorCount(motor.rating.shaftDiameter,
              role)) {
              if (mountOverlap(mill,
                state,
                rotor,
                "motor" + suffix + 'Brake-$role-$sector',
                0,
                0,
                0) > 1e-7) {
                throw "Released brake rotor interferes with its stator";
              }
            }
          }
        }
      }
      final rapid = Math.min(screw.criticalSpeed(Fixed,
        Simple), motor.rating.maxSpeed) * screw.thread.lead / (2 * Math.PI);
      if (rapid < 8000.0 / 60) throw '${spec.id} rapid is below 8 m/min';
      trace('Mill ${spec.id}: ${rapid * 60 / 1000} m/min source-derived rapid, ${mill.axisOvertravel(spec.id)} mm overtravel');
    }
    final scene = SceneArtifact.decode(BenchMillPreview.mill());
    final job = MachiningArtifact.machining(scene.extensions);
    if (job == null) throw "Mill preview has no job";
    final program = job.program;
    if (program == null) throw "Mill preview job has no program";
    final controller = materia.cnc.CncController();
    for (tool in mill.tools()) controller.toolLibrary.set(tool);
    final offset = mill.workOffset();
    controller.setWorkOffset(54, offset[0] / 1000, offset[1] / 1000, offset[2] / 1000);
    final compiled = materia.cnc.CncCompiler.compileDetailed(program,
      controller,
      materia.spatial.Vec3(mill.specs[0].initial / 1000,
      mill.specs[1].initial / 1000,
      mill.specs[2].initial / 1000));
    if (compiled.diagnostics.length != 0) throw 'Mill exported G-code does not recompile: ${compiled.diagnostics}';
    final block = BearingBlock(BenchMill.STOCK_WIDTH, BenchMill.STOCK_DEPTH, BenchMill.STOCK_HEIGHT);
    final solid = block.geometry();
    if (Math.abs(solid.volume() - (block.width * block.depth * block.height - block.removedVolume()))
      > 1) {
      throw "Bearing block removal disagrees with its solid";
    }
    // Material witnesses independently check the actual cut walls, rather than their construction parameters.
    for (sample in [{x: 0.0, y: -28.5, width: 12.0, depth: 3.0}, {x: 0.0, y: -13.0, width: 2.0, depth: 3.0}]) {
      final witness = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(sample.x - sample.width / 2,
        sample.x + sample.width / 2,
        sample.y - sample.depth / 2, sample.y + sample.depth / 2,
        17, 20));
      final material = solid.intersect(witness);
      if (Math.abs(material.volume() - witness.volume())
        > 0.001) {
        throw "Bearing-block machining leaves less than 3 mm of material at its front or seat ligament";
      }
      material.close();
      witness.close();
    }
    solid.close();
    if (mill.billOfMaterials().lines().length < 20) throw "Mill BOM lacks its drive parts";
    trace('Bench mill geometry and CNC job passed (${mill.components().length} members)');
  }
  public static function posed(mill:materia.machine.assembly.MachineAssembly, state:AssemblyState, id:String):Part {
    for (entry in mill.components()) {
      if (entry.id == id) {
        final pose = state.worldPose(id);
        final x = AssemblyFrames.transformVector(pose, 1, 0, 0);
        final z = AssemblyFrames.transformVector(pose, 0, 0, 1);
        final local = entry.component.geometry();
        final part = local.placed(Location(Plane(Vector(pose.x, pose.y, pose.z),
          Vector(x.x, x.y, x.z),
          Vector(z.x, z.y, z.z))));
        local.close();
        return part;
      }
    }
    throw 'Mill has no part "$id"';
  }
  static function alongBounds(part:Part, inverse:AssemblyFrame):{lower:Float, upper:Float} {
    final box = part.shape.bounds(), lo = box.get_min(), hi = box.get_max();
    // Mechanical connector frames use +Y as their axis, including the rail's axial connector.
    final first = AssemblyFrames.transformPoint(inverse, lo.get_x(), lo.get_y(), lo.get_z()).y;
    var lower = first, upper = first;
    for (x in [lo.get_x(), hi.get_x()]) {
      for (y in [lo.get_y(), hi.get_y()]) {
        for (z in [lo.get_z(), hi.get_z()]) {
          final along = AssemblyFrames.transformPoint(inverse, x, y, z).y;
          lower = Math.min(lower, along);
          upper = Math.max(upper, along);
        }
      }
    }
    return {lower: lower, upper: upper};
  }
  static function mountOverlap(mill:materia.machine.assembly.MachineAssembly,
      state:AssemblyState,
      bracket:String,
      carriage:String,
      dx:Float,
      dy:Float,
      dz:Float):Float {
    final mounted = posed(mill, state, bracket);
    final body = posed(mill, state, carriage);
    final pressed = mounted.translated(Vector(dx, dy, dz));
    final common = pressed.intersect(body);
    final volume = common.volume();
    common.close();
    pressed.close();
    mounted.close();
    body.close();
    return volume;
  }

}

/** Standalone mechanical and CAM checks, also called by MachineKit smoke. */
function main():Void {
  BenchMillChecks.run();
  EnclosedMillChecks.run();
}

/** Clear openings and a datum taken from the actual vise parts. */
class EnclosedMillChecks {
  public static function run():Void {
    final cell = EnclosedBenchMill();
    final state = cell.state();
    final deck = BenchMillChecks.posed(cell, state, "stand/cap");
    final tray = BenchMillChecks.posed(cell, state, "chipTray");
    final db = deck.shape.bounds();
    final tb = tray.shape.bounds();
    if (Math.abs(db.get_min().get_x() - tb.get_min().get_x()) > 1e-5 || Math.abs(db.get_max().get_x()
      - tb.get_max().get_x()) > 1e-5 || Math.abs(db.get_min().get_y() - tb.get_min().get_y()) > 1e-5
      || Math.abs(db.get_max().get_y() - tb.get_max().get_y()) > 1e-5 || Math.abs(db.get_max().get_z()
      - tb.get_min().get_z()) > 1e-5) {
      throw "Stand deck must support the complete chip tray at its underside";
    }
    deck.close();
    tray.close();
    final casting = BenchMillChecks.posed(cell, state, "stand/casting");
    final cb = casting.shape.bounds();
    if (Math.abs(cb.get_min().get_z() - 35) > 1e-5 || Math.abs(cb.get_max().get_z() - (cell.standHeight - 20))
      > 1e-5) {
      throw "Mineral casting must bridge the recessed feet and steel cap";
    }
    // A hollow service core must remain; a solid block would give a misleading mass.
    final fullVolume = (db.get_max().get_x()
      - db.get_min().get_x()) * (db.get_max().get_y() - db.get_min().get_y()) * (cell.standHeight - 43);
    if (casting.volume() >= fullVolume * 0.8
      || casting.volume() <= 0) {
      throw "Mineral pedestal must retain its service cavity";
    }
    casting.close();
    if (cell.standIds.length != 9) throw "Pedestal needs casting, cap, two seats, access panel and four feet";
    for (id in ["standSeatLeft", "standSeatRight"]) {
      final seat = BenchMillChecks.posed(cell, state, id);
      final chipTray = BenchMillChecks.posed(cell, state, "chipTray");
      final overlap = seat.intersect(chipTray);
      if (overlap.volume() > 1e-5) throw "Steel mill seats must clear the chip tray";
      if (Math.abs(seat.shape.bounds().get_max().get_z() - cell.floorOffset)
        > 1e-5) {
        throw "Mill seats must preserve the established bed height";
      }
      overlap.close();
      chipTray.close();
      seat.close();
    }
    // The X guide preserves the leaf's Y interval, so this separating plane
    // proves panel clearance for the entire continuous stroke.
    final guide = [for (joint in state.definition.joints) if (joint.id == "door") joint][0];
    if (Math.abs(guide.axis.y) > 1e-12 || Math.abs(guide.axis.z) > 1e-12) throw "Door guide is not along X";
    for (door in cell.doorIds) {
      for (panel in cell.panelIds) {
        final a = BenchMillChecks.posed(cell, state, door);
        final b = BenchMillChecks.posed(cell, state, panel);
        final leafBack = a.shape.bounds().get_max().get_y();
        final panelFront = b.shape.bounds().get_min().get_y();
        a.close();
        b.close();
        if (leafBack >= panelFront) throw '$door has no invariant separating plane from $panel';
      }
    }
    for (step in 0...11) {
      state.setJoint("door", cell.doorStroke * step / 10);
      for (door in cell.doorIds) {
        for (panel in cell.panelIds) {
          final a = BenchMillChecks.posed(cell, state, door);
          final b = BenchMillChecks.posed(cell, state, panel);
          final overlap = a.intersect(b);
          final volume = overlap.volume();
          overlap.close();
          a.close();
          b.close();
          if (volume > 0.001) throw '$door overlaps $panel at door step $step';
        }
      }
    }
    final leaf = BenchMillChecks.posed(cell, state, "doorLeft");
    final leafBounds = leaf.shape.bounds();
    final openLeft = leafBounds.get_min().get_x();
    leaf.close();
    if (openLeft <= cell.opening.x + cell.openingWidth / 2) throw "Open door does not clear the opening";
    state.setJoint("mill/z", cell.mill.specs[2].upper);
    state.setJoint("door", 0);
    final head = BenchMillChecks.posed(cell, state, "mill/head");
    for (obstructionId in ["frontTop", "doorLeft", "doorRight", "doorBottom", "doorTop", "doorWindow"]) {
      final obstruction = BenchMillChecks.posed(cell, state, obstructionId);
      final overlap = head.intersect(obstruction);
      final volume = overlap.volume();
      overlap.close();
      obstruction.close();
      if (volume > 1e-3) {
        head.close();
        throw 'Retracted head casting intersects closed doorway body $obstructionId by $volume mm³';
      }
    }
    head.close();
    final vise = cell.mill.vise;
    if (vise == null) throw "Enclosed mill has no vise";
    final cabinet = BenchMillChecks.posed(cell, state, "cabinetBottom");
    for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        final id = 'cabinetLeg${x + 1}${y + 1}';
        final leg = BenchMillChecks.posed(cell, state, id);
        final bounds = leg.shape.bounds();
        if (Math.abs(bounds.get_min().get_z()) > 1e-6
          || Math.abs(bounds.get_max().get_z() - cabinet.shape.bounds().get_min().get_z())
          > 1e-6) {
          throw "Cabinet legs must reach the floor and the cabinet bottom";
        }
        final pressed = leg.translated(Vector(0, 0, 0.1));
        final contact = pressed.intersect(cabinet);
        if (contact.volume() < 20) throw "Cabinet leg has no supporting contact with its bottom";
        if (Math.abs(leg.volume() - 168000) > 0.01) throw "Cabinet leg must retain its hollow section";
        contact.close();
        pressed.close();
        leg.close();
      }
    }
    cabinet.close();
    final processDefinition = state.definition;
    if (processDefinition.schemaVersion != materia.assembly.AssemblyDefinitionCodec.VERSION)
      throw "Enclosed mill did not keep the process-velocity schema";
    if (processDefinition.actuators == null
      || processDefinition.sensors == null) {
      throw "Enclosed mill did not export its typed actuator and sensor tables";
    }
    var doorForce:Null<Float> = null;
    var viseForce:Null<Float> = null;
    for (actuator in processDefinition.actuators) {
      if (actuator.id == "door-cylinder") doorForce = actuator.maxEffort;
      if (actuator.id == "vise-cylinder") viseForce = actuator.maxEffort;
    }
    if (doorForce == null
      || viseForce == null || Math.abs(doorForce - 294.524311274) > 0.01 || Math.abs(viseForce - 482.54863159)
      > 0.01) {
      throw 'Enclosed cylinder models do not retain their newton ratings: $doorForce/$viseForce N';
    }
    var doorOvertravel = 0.0;
    for (joint in processDefinition.joints) {
      if (joint.id == "door") {
        final compression = joint.limits.overtravel;
        if (compression != null) doorOvertravel = compression;
      }
    }
    var seenDoorClosed = false;
    var seenDoorOpen = false;
    var seenViseClamp = false;
    var seenStock = false;
    final sensors = processDefinition.sensors;
    if (sensors != null) {
      for (sensor in sensors) {
        if (sensor.id == "door-closed" && sensor.kind == "joint_switch"
          && sensor.windowLower != null) {
          seenDoorClosed = Math.abs(sensor.windowLower + doorOvertravel) < 1e-9;
        }
        if (sensor.id == "door-open" && sensor.kind == "joint_switch") seenDoorOpen = true;
        final lower = sensor.windowLower;
        final upper = sensor.windowUpper;
        if (sensor.id == "vise-clamped" && sensor.kind == "joint_switch" && lower != null && upper != null) {
          final grip = vise.grippedPosition;
          seenViseClamp = lower < grip && grip < upper && upper < vise.stroke;
        }
        if (sensor.id == "stock-present" && sensor.kind == "presence") seenStock = true;
      }
    }
    if (!seenDoorClosed || !seenDoorOpen
      || !seenViseClamp || !seenStock) {
      throw "Enclosed mill did not preserve its door, vise and part sensors";
    }
    final occurrences = state.definition.occurrences;
    final viseCylinder = [for (occurrence in occurrences) if (occurrence.id == "mill/vise/cylinder") occurrence];
    final viseRod = [for (occurrence in occurrences) if (occurrence.id == "mill/vise/clampRod") occurrence];
    final duplicateViseCylinder = [for (occurrence in occurrences) if (occurrence.id.endsWith("viseCylinder")
      || occurrence.id == "viseCylinder") occurrence];
    if (viseCylinder.length != 1 || viseRod.length != 1
      || duplicateViseCylinder.length != 0) {
      throw "The vise must own the only clamp cylinder body and rod";
    }
    final connections = cell.describe().machine.portConnections;
    var viseAirA = false;
    var viseAirB = false;
    final visePortA = vise.port("airA", "mill/vise");
    final visePortB = vise.port("airB", "mill/vise");
    for (connection in connections) {
      if (connection.toInstance == visePortA.instanceId && connection.toPort == visePortA.portName
        && connection.fromInstance == "viseValve" && connection.fromPort == "A") {
        viseAirA = true;
      }
      if (connection.toInstance == visePortB.instanceId && connection.toPort == visePortB.portName
        && connection.fromInstance == "viseValve" && connection.fromPort == "B") {
        viseAirB = true;
      }
    }
    if (!viseAirA || !viseAirB) throw "The enclosure valve must connect to the vise's exposed A/B air ports";
    state.setJoint("mill/vise/jaw", 0);
    var fixedFace = state.worldPose("mill/vise/fixedJaw").y + vise.fixedJaw.depth / 2;
    final movingFace = state.worldPose("mill/vise/movingJaw").y - vise.movingJaw.depth / 2;
    if (Math.abs((movingFace - fixedFace - BenchMill.STOCK_DEPTH) / 2 - vise.clearance)
      > 1e-9) {
      throw "Actual jaw faces do not give the loading blank clearance";
    }
    state.setJoint("mill/vise/jaw", vise.stroke);
    final closedFace = state.worldPose("mill/vise/movingJaw").y - vise.movingJaw.depth / 2;
    if (Math.abs(movingFace - closedFace - vise.stroke) > 1e-9) throw "Jaw guide does not close the opening";
    for (spec in cell.mill.specs) state.setJoint("mill/" + spec.id, 0);
    final datum = state.worldConnector("mill/vise/body", "datum");
    final stop = state.worldPose("mill/vise/endStop");
    final parallel = state.worldPose("mill/vise/parallel0");
    fixedFace = state.worldPose("mill/vise/fixedJaw").y + vise.fixedJaw.depth / 2;
    if (Math.abs(datum.x - stop.x - vise.endStop.width / 2) > 1e-9
      || Math.abs(datum.y - fixedFace) > 1e-9 || Math.abs(datum.z - parallel.z - vise.parallels.height)
      > 1e-9) {
      throw "Datum does not lie on the actual locating faces";
    }
    final offset = cell.mill.workOffset();
    final probeController = materia.cnc.CncController();
    probeController.setWorkOffset(54, offset[0] / 1000, offset[1] / 1000, offset[2] / 1000);
    final probe = materia.cnc.CncCompiler.compileDetailed("G21 G90 G54\nG0 X0 Y0 Z0\nM2",
      probeController,
      materia.spatial.Vec3(0, 0, 0));
    if (probe.diagnostics.length != 0) throw "G54 datum probe does not compile";
    var commanded:Null<materia.spatial.Vec3> = null;
    final probeFrame = materia.toolpath.path.ToolpathFrame.of(probe.program);
    for (op in probe.program.ops) {
      probeFrame.advance(op);
      switch op {
        case Move(_, geometry, _, _, _):
          final machineGeometry = materia.toolpath.geometry.GeometryOffset.translate(geometry, probeFrame.toMachine());
          commanded = materia.toolpath.geometry.GeometryTools.pointAt(machineGeometry,
            materia.toolpath.geometry.GeometryTools.length(machineGeometry));
        case MachineMove(_, geometry, _, _, _):
          commanded = materia.toolpath.geometry.GeometryTools.pointAt(geometry,
            materia.toolpath.geometry.GeometryTools.length(geometry));
        case _:
      }
    }
    if (commanded == null) throw "G54 datum probe produced no machine move";
    state.setJoint("mill/x", commanded.x * 1000);
    state.setJoint("mill/y", commanded.y * 1000);
    state.setJoint("mill/z", commanded.z * 1000);
    final probeDatum = state.worldConnector("mill/vise/body", "datum");
    final probeGauge = state.worldConnector("mill/spindle", "gaugeLine");
    if (Math.abs(probeDatum.x - probeGauge.x) > 1e-6
      || Math.abs(probeDatum.y - probeGauge.y) > 1e-6
      || Math.abs(probeDatum.z + BenchMill.STOCK_HEIGHT - (probeGauge.z - cell.mill.gravityDatumCorrectionMm()))
      > 1e-6) {
      throw "Compiled G54 zero does not align the loaded spindle gauge with the seated stock datum";
    }
    for (spec in cell.mill.specs) state.setJoint("mill/" + spec.id, 0);
    final scene = SceneArtifact.decode(BenchMillPreview.enclosed());
    final job = MachiningArtifact.machining(scene.extensions);
    if (job == null) throw "Enclosed mill has no CNC job";
    final program = job.program;
    if (program == null) throw "Enclosed mill CNC job has no program";
    final controller = materia.cnc.CncController();
    for (tool in cell.mill.tools()) controller.toolLibrary.set(tool);
    controller.setWorkOffset(54, offset[0] / 1000, offset[1] / 1000, offset[2] / 1000);
    final compiled = materia.cnc.CncCompiler.compileDetailed(program,
      controller,
      materia.spatial.Vec3(cell.mill.specs[0].initial / 1000,
      cell.mill.specs[1].initial / 1000,
      cell.mill.specs[2].initial / 1000));
    if (compiled.diagnostics.length != 0) throw "Enclosed CNC program does not compile";
    final machineMoves = [for (op in compiled.program.ops) switch op {
      case MachineMove(_, geometry, _, _, _):
        geometry;
      case _:
        null;
    }];
    var end:Null<materia.spatial.Vec3> = null;
    for (geometry in machineMoves) {
      if (geometry != null) {
        end = materia.toolpath.geometry.GeometryTools.pointAt(geometry,
          materia.toolpath.geometry.GeometryTools.length(geometry));
      }
    }
    if (end == null || Math.abs(end.x - cell.loadPosition[0] / 1000) > 1e-9
      || Math.abs(end.y - cell.loadPosition[1] / 1000) > 1e-9 || Math.abs(end.z - cell.loadPosition[2] / 1000)
      > 1e-9) {
      throw "Final G53 does not command the geometry-derived load position";
    }
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Enclosed CNC preview has no typed assembly definition";
    for (id in cell.panelIds.concat(cell.doorIds)) {
      final occurrence = [for (o in definition.occurrences) if (o.id == id) o][0];
      final part = [for (p in scene.parts) if (p.id == occurrence.definition) p][0];
      final hull = materia.spatial.ConvexHullVertices.enclosingFromMesh(part.vertices, part.vertexCount, 0.1, 0);
      if (hull.warning != null || hull.errorRatio > 0.05) throw '$id has an inaccurate collision hull';
    }
    trace('Enclosed mill: bounds ${cell.envelope.low}..${cell.envelope.high}, opening ${cell.opening.x},${cell.opening.y},${cell.opening.z}, load ${cell.loadPosition}, G54 $offset');
  }
  public static function main():Void run();
}
