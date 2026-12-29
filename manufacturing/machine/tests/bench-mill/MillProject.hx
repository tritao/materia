import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.component.MassProperties;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillSpindleIntegrity;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorMount;
import materia.machine.motion.SupportedScrewDrive;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Main mill views. Both configurations use the same frame/Z/spindle assembly path.
 * Study-specific checks remain executable separately; old projects are view aliases.
 */
class MillProject {
  public static function baseMold():Bytes return moldScene(Base);
  public static function columnMold():Bytes return moldScene(Column);
  static function moldScene(casting:MillMoldSetup.MillMoldCasting):Bytes {
    final data = SceneArtifact.decode(MillMoldPreview.scene(smallFrame(), casting));
    final baseProject = data.project;
    if (baseProject == null) throw "Mold scene missing project metadata";
    final updatedData:SceneArtifact.SceneArtifactData = {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: data.recipeDiagnostics,
      machining: data.machining,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: {
        sources: baseProject.sources,
        histories: baseProject.histories,
        navigation: [{
          occurrence: materia.machine.tooling.CastingMoldView.REFERENCE_ID,
          label: "Back to Small",
          variant: "small",
          target: casting == Base ? "frame/base/casting" : "frame/column/casting"
        }],
        variant: baseProject.variant,
        dynamicParts: baseProject.dynamicParts,
        motions: baseProject.motions
      },
      printing: data.printing,
      wireCutting: data.wireCutting
    };
    return SceneArtifact.encode(updatedData);
  }

  public static function smallFrame(?casting:MillCastingDetails):BenchMillFrame {
    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final guide = LinearRailBlock.metric(BenchMill.RAIL,
      LinearRailBlock.SUPPLIER);
    final z = MillFramePreview.zLayout(reference, f, guide);
    final xy = MillXYStageLayout(f,
      z.spindleY,
      BenchMill.RAIL,
      guide,
      SupportedScrewDrive.m60dBk12());
    return BenchMillFrame.create(f, z, xy, casting);
  }
  public static function smallAssembly():MachineAssembly {
    return MillFramePreview.concept(BenchMill(false, false), smallFrame());
  }
  public static function small():Bytes {
    final frame = smallFrame();
    if (frame.xyAxis == null) throw "Small mill frame requires its XY stage";
    final xy:MillXYStageLayout = frame.xyAxis;
    final bytes = MillMachiningSetup(MillFramePreview.concept(BenchMill(false, false), frame),
      ["xyStage/x", "xyStage/y", "zAxis/z"],
      "xyStage/table",
      xy.tableTop).scene("mill-small",
      ["250 x 160 x 250 mm mechanical mill with shared bearing-block mission."]);
    final data = SceneArtifact.decode(bytes);
    final baseProject:materia.project.SceneArtifact.SceneArtifactProject = data.project ?? {
      dynamicParts: [], motions: []
    };
    final updatedData:SceneArtifact.SceneArtifactData = {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: data.recipeDiagnostics,
      machining: data.machining,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: {
        sources: baseProject.sources,
        histories: baseProject.histories,
        navigation: [
          {
            occurrence: "frame/base/casting",
            label: "Open mold",
            variant: "small-base-mold",
            target: materia.machine.tooling.CastingMoldView.REFERENCE_ID
          },
          {
            occurrence: "frame/column/casting",
            label: "Open mold",
            variant: "small-column-mold",
            target: materia.machine.tooling.CastingMoldView.REFERENCE_ID
          }
        ],
        variant: baseProject.variant,
        dynamicParts: baseProject.dynamicParts,
        motions: baseProject.motions
      },
      printing: data.printing,
      wireCutting: data.wireCutting
    };
    return SceneArtifact.encode(updatedData);
  }
  public static function large():Bytes {
    final layout = MillCapacityLayout();
    return MillMachiningSetup(MillCapacityStudy.build(layout, false),
      ["xyStage/x", "xyStage/y", "zAxis/z"],
      "xyStage/table",
      layout.tableTop).scene("mill-large",
      ["400 x 300 x 380 mm packaging study; XY drives are not fitted. Shared bearing-block mission uses kinematic preview bounds."]);
  }

  /** The mill views' scene: AssemblyPreview's, so identical parts share one definition and its hulls.
   * Imported bearing mass substitutes are for display only, not sizing.
   */
  public static function scene(assembly:MachineAssembly, id:String, diagnostics:Array<String>):Bytes {
    final data = AssemblyPreview.scene(assembly, id, 0, displayMass);
    final updatedData:SceneArtifact.SceneArtifactData = {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: diagnostics.concat(["Imported bearing masses use display-only steel-volume estimates; not engineering sizing inputs."]),
      machining: data.machining,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: data.project,
      printing: data.printing,
      wireCutting: data.wireCutting
    };
    return SceneArtifact.encode(updatedData);
  }

  /** A motor mount without a published weight shows its drawing's steel volume; every other part its own mass. */
  static function displayMass(component:MachineComponent):MassProperties {
    if (!(component is MotorMount) || cast(component, MotorMount).spec.massKg != null)
      return component.massProperties();
    final geometry = component.geometry();
    final props = geometry.massProperties();
    geometry.close();
    return MassProperties(props.volume * 1e-9 * 7850,
      props.centerOfMass,
      materia.machine.component.MassProperties.MassSource.Computed(Preview));
  }

  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    final dir = root + "/manufacturing/machine/tests/bench-mill/build/mill";
    std.fs.Files.createDirectory(dir).unwrap();
    final assembly = smallAssembly();
    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final z = MillFramePreview.zLayout(reference, f, LinearRailBlock.metric(BenchMill.RAIL, LinearRailBlock.SUPPLIER));
    MillSpindleIntegrity.checkPayload(assembly, z).throwIfErrors();
    MillSpindleIntegrity.checkMotorRemoval(assembly, z.spindle.motorRemoval()).throwIfErrors();
    final bytes = small();
    final decoded = SceneArtifact.decode(bytes);
    for (id in [
      "xyStage/screwX",
      "xyStage/screwY",
      "zAxis/screw",
      "spindle/drawbar",
      "spindle/cylinder",
      "spindle/motor",
      "spindle/belt"
    ]) {
      if (decoded.parts.count(p -> p.id == id) != 1) throw "Unified small scene is missing " + id;
    }
    final exported = decoded.assemblyDefinition;
    if (exported == null) throw "Unified small scene is missing its assembly";
    var owned = 0;
    for (occurrence in assembly.definition().occurrences) {
      if (occurrence.includePath != null) {
        owned++;
        if (exported.occurrences.count(o -> o.id == occurrence.id && o.includePath == occurrence.includePath)
          != 1) {
          throw "Unified small scene lost assembly ownership for " + occurrence.id;
        }
      }
    }
    if (owned == 0) throw "Unified small scene ownership check needs authored subassemblies";
    std.fs.Files.write(dir + "/small.mtrg", bytes).unwrap();
    std.fs.Files.writeText(dir + "/small.assembly.json", assembly.encode()).unwrap();
    println("Unified small mill payload, motor removal and scene completeness passed");
    MillCapacityStudy.main();
    std.fs.Files.write(dir + "/large.mtrg", large()).unwrap();
    println("Unified mill project: small and large scenes generated");
  }
}
