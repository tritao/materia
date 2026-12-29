import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;

/** Export, motion, navigation and inspection for the installed physical cell. */
class HobberScenePresentation {
  public static function build(assembly:MachineAssembly,
      machine:FlexsplineHobber,
      stroke:Float,
      scenarios:Bool = false):materia.project.SceneArtifact.SceneArtifactData {
    final scene = AssemblyPreview.scene(assembly, "hobber-enclosed");
    final pressureAngle = machine.spec.form.pressureAngle();
    final existingMotion = scene.machineMotion;
    final axes = [
      "machine/X",
      "machine/" + FlexsplineHobber.Y,
      "machine/Z",
      "machine/swivel/A",
      "machine/spindle/B",
      "machine/table/C"
    ];
    final handling:Null<materia.project.SceneArtifact.SceneArtifactHobbingHandling> = scenarios ? {
      sleeve: "machine/mandrelSleeve",
      outside: machine.mandrel.parameterNumber("outside"),
      wall: machine.mandrel.parameterNumber("sleeveWall"),
      length: machine.mandrel.parameterNumber("sleeveLength"),
      radialTravel: machine.mandrel.parameterNumber("radialFitGap"),
      retractX: hobber.HobberSkeleton.reference().xRetract,
      frontApproachMm: hobber.HobberSkeleton.reference().frontApproach,
      liftMm: hobber.HobberSkeleton.reference().frontLift
    } : null;
    final hobbing:materia.project.SceneArtifact.SceneArtifactHobbing = {
      module: machine.spec.module,
      teeth: machine.spec.teeth,
      width: machine.spec.faceWidth,
      pressureAngle: pressureAngle,
      starts: machine.hob.design.starts,
      gashes: machine.hob.design.gashes,
      outside: 32,
      length: 40,
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.25,
      tolerance: 0.001,
      feed: 5,
      cuttingSpeed: 300,
      axes: axes,
      stock: "machine/blank",
      controllerHz: 4000,
      cupLength: 40,
      cupEndThickness: 2,
      handling: handling,
      scenario: scenarios ? "cutting" : null
    };
    final enclosureGuard:materia.project.SceneArtifact.SceneArtifactEnclosureGuard = {
      doorJoint: "enclosure/door/slide",
      closedSensor: "enclosure/door/closed",
      openSensor: "enclosure/door/open",
      spindleJoints: [axes[4], axes[5]],
      axisJoints: axes.slice(0, 4),
      stroke: stroke * 0.001,
      setupSpeedLimit: 0.025,
      timeoutSeconds: 10,
      lockTravelSeconds: 0.05,
      linearStandstillTolerance: 1e-5,
      rotaryStandstillTolerance: 1e-4,
      standstillConfirmationSeconds: 0.25
    };
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Unified scene needs its assembly";
    stateDriveJerk(scene, assembly, definition);
    final motion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: existingMotion?.belts ?? [],
      program: existingMotion?.program,
      virtualDevice: existingMotion?.virtualDevice,
      contacts: existingMotion?.contacts,
      digitalProgram: existingMotion?.digitalProgram,
      pressBrake: existingMotion?.pressBrake,
      hobbing: hobbing,
      enclosureGuard: enclosureGuard,
      cableChains: existingMotion?.cableChains,
      printedPatterns: existingMotion?.printedPatterns
    };
    final existingProject = scene.project;
    final project:materia.project.SceneArtifact.SceneArtifactProject = {
      sources: existingProject?.sources,
      histories: existingProject?.histories,
      navigation: [
        {
          occurrence: "machine/bed/casting",
          label: "Open mold",
          variant: "plinth-mold",
          target: materia.machine.tooling.CastingMoldView.REFERENCE_ID
        },
        {
          occurrence: "machine/column/casting",
          label: "Open mold",
          variant: "column-mold",
          target: materia.machine.tooling.CastingMoldView.REFERENCE_ID
        }
      ],
      variant: existingProject?.variant,
      dynamicParts: existingProject?.dynamicParts ?? [],
      motions: existingProject?.motions ?? []
    };
    return HobberInspectionViews.apply({
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: motion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    }, machine, "machine/");
  }

  /**
   * State the jerk ceilings of X, Y, Z and the table that follow from the assembled drives and their amplifiers' assumed
   * current loop. The swivel's amplifier states no current loop, so its ceiling is the machine's own (`FlexsplineHobber.A_JERK`).
   */
  static function stateDriveJerk(scene:materia.project.SceneArtifact.SceneArtifactData,
      assembly:MachineAssembly,
      definition:materia.assembly.AssemblyDefinition):Void {
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition, physical,
      scene.assemblyState).model;
    final drives = ["machine/Xdrive", "machine/Ydrive", "machine/Zdrive", "machine/table-drive"];
    final drivers = Map<String, materia.machine.motion.MotorDriver>();
    for (entry in assembly.components()) {
      for (drive in drives) {
        if (entry.id == drive + "-driver") {
          final driver = entry.component.motorDriver();
          if (driver != null) drivers.set(drive, driver);
        }
      }
    }
    materia.cadbridge.ServoJerkAssumptions.apply(definition,
      model,
      drivers,
      ["machine/X", "machine/" + FlexsplineHobber.Y, "machine/Z", "machine/" + FlexsplineHobber.C],
      0.1,
      physical.metresPerUnit,
      "hobber servo commissioning; configuration-invariant axis loads");
  }
}
