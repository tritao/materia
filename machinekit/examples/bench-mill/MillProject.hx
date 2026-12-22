import std.bytes.Bytes;
import machinekit.milling.*;
import machinekit.motion.*;
import machinekit.assembly.*;
import machinekit.component.*;
import materia.project.SceneArtifact;

/** Main mill views. Both configurations use the same frame/Z/spindle assembly path.
 * Study-specific checks remain executable separately; old projects are view aliases.
 */
class MillProject {
  public static function baseMold():Bytes return moldScene(Base);
  public static function columnMold():Bytes return moldScene(Column);
  static function moldScene(casting:MillMoldSetup.MillMoldCasting):Bytes {
    var data = SceneArtifact.decode(MillMoldPreview.scene(smallFrame(), casting));
    var project:materia.project.SceneArtifact.SceneArtifactProject = cast data.project;
    project.navigation = [{
      occurrence: machinekit.tooling.CastingMoldView.REFERENCE_ID,
      label: "Back to Small",
      variant: "small",
      target: casting == Base ? "frame/base/casting" : "frame/column/casting"
    }];
    return SceneArtifact.encode(data);
  }

  public static function smallFrame(?casting:MillCastingDetails):BenchMillFrame {
    var reference = new BenchMill(false, false),
      f = MillFramePreview.layout(reference),
      guide = LinearRailBlock.metric(BenchMill.RAIL,
        LinearRailBlock.SUPPLIER);
    var z = MillFramePreview.zLayout(reference, f, guide),
      xy = new MillXYStageLayout(f,
        z.spindleY,
        BenchMill.RAIL,
        guide,
        SupportedScrewDrive.m60dBk12());
    return BenchMillFrame.create(f, z, xy, casting);
  }
  public static function smallAssembly():MachineAssembly {
    return MillFramePreview.concept(new BenchMill(false, false), smallFrame());
  }
  public static function small():Bytes {
    var frame = smallFrame();
    if (frame.xyAxis == null) throw "Small mill frame requires its XY stage";
    var xy:MillXYStageLayout = cast frame.xyAxis;
    var bytes = new MillMachiningSetup(MillFramePreview.concept(new BenchMill(false, false), frame),
      ["xyStage/x", "xyStage/y", "zAxis/z"],
      "xyStage/table",
      xy.tableTop).scene("mill-small",
      ["250 x 160 x 250 mm mechanical mill with shared bearing-block mission."]);
    var data = SceneArtifact.decode(bytes);
    if (data.project == null) data.project = {dynamicParts: [], motions: []};
    var project:materia.project.SceneArtifact.SceneArtifactProject = cast data.project;
    project.navigation = [
      {
        occurrence: "frame/base/casting",
        label: "Open mold",
        variant: "small-base-mold",
        target: machinekit.tooling.CastingMoldView.REFERENCE_ID
      },
      {
        occurrence: "frame/column/casting",
        label: "Open mold",
        variant: "small-column-mold",
        target: machinekit.tooling.CastingMoldView.REFERENCE_ID
      }
    ];
    return SceneArtifact.encode(data);
  }
  public static function large():Bytes {
    var layout = new MillCapacityLayout();
    return new MillMachiningSetup(MillCapacityStudy.build(layout, false),
      ["xyStage/x", "xyStage/y", "zAxis/z"],
      "xyStage/table",
      layout.tableTop).scene("mill-large",
      ["400 x 300 x 380 mm packaging study; XY drives are not fitted. Shared bearing-block mission uses kinematic preview bounds."]);
  }

  /** The mill views' scene: AssemblyPreview's, so identical parts share one definition and its hulls.
  * Imported bearing mass substitutes are for display only, not sizing.
  */
  public static function scene(assembly:MachineAssembly, id:String, diagnostics:Array<String>):Bytes {
    var data = AssemblyPreview.scene(assembly, id, 0, displayMass);
    data.recipeDiagnostics =
      diagnostics.concat(["Imported bearing masses use display-only steel-volume estimates; not engineering sizing inputs."]);
    return SceneArtifact.encode(data);
  }

  /** A motor mount without a published weight shows its drawing's steel volume; every other part its own mass. */
  static function displayMass(component:MachineComponent):MassProperties {
    if (!Std.isOfType(component, MotorMount) || cast(component, MotorMount).spec.massKg != null)
      return component.massProperties();
    var geometry = component.geometry(), props = geometry.massProperties();
    geometry.close();
    return new MassProperties(props.volume * 1e-9 * 7850,
      props.centerOfMass,
      machinekit.component.MassProperties.MassSource.Computed(Preview));
  }

  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT"),
      dir = root + "/machinekit/examples/bench-mill/build/mill";
    std.fs.Files.createDirectory(dir).unwrap();
    var assembly = smallAssembly(), reference = new BenchMill(false, false), f = MillFramePreview.layout(reference);
    var z = MillFramePreview.zLayout(reference, f, LinearRailBlock.metric(BenchMill.RAIL, LinearRailBlock.SUPPLIER));
    MillSpindleIntegrity.checkPayload(assembly, z).throwIfErrors();
    MillSpindleIntegrity.checkMotorRemoval(assembly, z.spindle.motorRemoval()).throwIfErrors();
    var bytes = small();
    var decoded = SceneArtifact.decode(bytes);
    for (id in [
      "xyStage/screwX",
      "xyStage/screwY",
      "zAxis/screw",
      "spindle/drawbar",
      "spindle/cylinder",
      "spindle/motor",
      "spindle/belt"
    ]) if (decoded.parts.filter(p -> p.id == id).length != 1) throw "Unified small scene is missing " + id;
    var exported = decoded.assemblyDefinition;
    if (exported == null) throw "Unified small scene is missing its assembly";
    var owned = 0;
    for (occurrence in assembly.definition().occurrences) if (occurrence.includePath != null) {
      owned++;
      if (exported.occurrences.filter(o -> o.id == occurrence.id && o.includePath == occurrence.includePath).length
        != 1) throw "Unified small scene lost assembly ownership for " + occurrence.id;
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
