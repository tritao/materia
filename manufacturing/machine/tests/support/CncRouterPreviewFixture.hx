package materia.machine.testing;

import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.ComponentDetail;
import materia.machine.motion.NemaStepper;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Materia project entrypoint for the desktop CNC router. */
class CncRouterPreviewFixture {
  public static inline final ASSEMBLY_ID:String = "cnc-router";

  /** Id of the finished motor plate in the scene: the machining target, not a part of the machine. */
  public static inline final TARGET_PART:String = "machining-target";
  /**
   * Largest gap between the target's mesh and the plate, in millimetres: a tenth of the 0.02 mm the
   * app counts as on target, so the mesh's chords on round walls do not read as cuts into the part.
   */
  static inline final TARGET_DEFLECTION:Float = 0.002;

  /**
   * Geometry, joints and initial pose of the router (parts with equal designations share geometry),
   * and its machining job: CAM made from the motor plate it mills, with the plate as the target.
   */
  public static function router(belts:Bool = false, foldedZ:Bool = false):Bytes {
    final router = CncRouterFixture(belts, foldedZ);
    final scene = AssemblyPreview.scene(router, ASSEMBLY_ID);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "CNC router preview scene has no assembly definition";
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition,
      physical, scene.assemblyState).model;
    final motors = Map<String, NemaStepper>();
    for (row in router.components()) {
      if ((row.component is NemaStepper)) {
        motors.set(row.id,
          row.component);
      }
    }
    materia.cadbridge.StepperJerkAssumptions.apply(definition,
      model,
      motors, {
        axes: ["x", "y", "z"],
        volts: CncRouterFixture.SUPPLY_VOLTS,
        voltageFraction: 0.1,
        metresPerUnit: physical.metresPerUnit,
        provenance: "desktop-router commissioning; configuration-invariant Cartesian inertia"
      });
    final plate = motorPlate();
    final part = plate.geometry(ComponentDetail.Preview);
    final program = MountPlateJobFixture.program(router, plate, part);
    scene.parts.push(AssemblyPreview.part(TARGET_PART,
      "Finished motor plate",
      part,
      plate.materialId,
      {deflection: TARGET_DEFLECTION}));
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
      machining: {
        program: program,
        axes: ["x", "y", "z"],
        spindle: "spindle",
        channelScope: "",
        workOffset: [for (value in CncRouterFixture.workOffset()) value / 1000],
        tools: [for (tool in router.tools()) {
          number: tool.number, length: tool.length, profile: tool.profile().encode()
        }],
        stocks: ["stock"],
        sacrificial: ["spoilboard"],
        toolPart: "tool",
        loadedTool: 1,
        target: TARGET_PART,
        loop: true,
        controller: {stepTickHz: CncRouterFixture.STEP_TICK_HZ}
      },
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(withMachining);
  }

  /** The same router with belts on X and Y instead of lead screws. */
  public static function beltRouter():Bytes return router(true);

  /** The same screw router with the Z motor folded below the gantry through a 2:1 belt. */
  public static function foldedZRouter():Bytes return router(false, true);

  /** The part the router mills from its stock block. */
  public static function motorPlate():NemaMountPlateFixture return NemaMountPlateFixture(NemaStepper.frame(23),
    CncRouterFixture.STOCK_WIDTH,
    CncRouterFixture.STOCK_DEPTH,
    CncRouterFixture.STOCK_HEIGHT,
    6);
}
