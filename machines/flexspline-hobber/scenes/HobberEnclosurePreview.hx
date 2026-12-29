import materia.project.FileAccess;
import materia.project.SceneArtifact;

/** Scene configuration and entry points; physical cell and presentation have their own owners. */
class HobberEnclosurePreview {
  public static function machine(?spec:materia.gear.GearSpec, gashes:Int = 12, detailedHob:Bool = false,
      ?skeleton:hobber.HobberSkeleton):FlexsplineHobber
    return FlexsplineHobber(spec, gashes, detailedHob, null, skeleton);

  /** The occurrence whose Inspector carries the machine's layout inputs: the X carriage, whose recipe holds them. */
  public static inline final LAYOUT_OCCURRENCE:String = "machine/Xbridge";

  public static function cell(?source:FlexsplineHobber):HobberCell.HobberInstalledCell
    return HobberCell.build(source ?? machine());

  /**
   * The installed machine as a scene, with an editable recipe for its layout on the X carriage. `savedDocument` is that
   * recipe as the editor last saved it: its values win over the defaults, so editing a layout input in the Inspector
   * rebuilds the whole machine from a skeleton with that input.
   */
  public static function scene(?savedDocument:String):std.bytes.Bytes {
    final t0 = std.time.Clock.unixTime();
    hobber.HobberComponents.install();
    materia.machine.document.MachineKitRecipes.register();
    final recipe = materia.cad.parametric.Document();
    var data:Null<materia.project.SceneArtifact.SceneArtifactData> = null;
    var t1 = 0.0;
    var t2 = 0.0;
    var t3 = 0.0;
    try {
      final definition = materia.machine.document.MachineKitDocuments.define(recipe,
        hobber.HobberXCarriage.carriageType());
      final instance = recipe.createInstance(LAYOUT_OCCURRENCE, definition);
      instance.restoreProperty("machinekit.occurrence",
        materia.cad.parametric.TypedProperty.text("machinekit.occurrence", LAYOUT_OCCURRENCE));
      final diagnostics:Array<String>= [];
      if (savedDocument != null) {
        materia.machine.document.MachineKitRecipes.reconcileDocument(recipe, savedDocument,
          diagnostics);
      }
      final inputs = materia.machine.component.ComponentValues();
      for (input in hobber.HobberSkeleton.layoutInputs()) {
        inputs.setNumber(input.name,
          instance.resolved(input.name));
      }
      final source = machine(materia.gear.GearSpec(1, 40, 4, materia.gear.Involute(20 * Math.PI / 180)), 4, true,
        hobber.HobberSkeleton.withInputs(inputs));
      t1 = std.time.Clock.unixTime();
      final installed = cell(source);
      t2 = std.time.Clock.unixTime();
      final built = HobberScenePresentation.build(installed.assembly, source, installed.shell.layout.stroke, true);
      t3 = std.time.Clock.unixTime();
      data = {
        extensions: built.extensions,
        lengthUnit: built.lengthUnit,
        metresPerUnit: built.metresPerUnit,
        parts: built.parts,
        assemblyDefinition: built.assemblyDefinition,
        assemblyState: built.assemblyState,
        presentation: built.presentation,
        recipeDocument: materia.cad.parametric.DocumentCodec.encode(recipe),
        recipeDiagnostics: diagnostics,
        machining: built.machining,
        mobileBase: built.mobileBase,
        missions: built.missions,
        robotTools: built.robotTools,
        robotSensors: built.robotSensors,
        machineMotion: built.machineMotion,
        controllers: built.controllers,
        signals: built.signals,
        project: built.project,
        printing: built.printing,
        wireCutting: built.wireCutting
      };
      materia.machine.document.MachineKitRecipes.forget(recipe);
      recipe.close();
    } catch (error:Exception) {
      materia.machine.document.MachineKitRecipes.forget(recipe);
      recipe.close();
      throw error;
    }
    if (std.process.Environment.variable("HOBBER_PHASES") == "1") {
      println("PHASES build=" + Math.round(t1 - t0) + "s fit=" + Math.round(t2 - t1) + "s export="
        + Math.round(t3 - t2) + "s");
      for (line in materia.machine.cache.Memos.report()) println("MEMO " + line);
      for (line in materia.cad.cache.OpCache.report()) println("OPS " + line);
    }
    return SceneArtifact.encode(data);
  }

  public static function main():Void {
    final bytes = scene();
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machines/flexspline-hobber/machine/FlexsplineHobber.hx").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Cannot locate hobber worktree";
      root = parent;
    }
    final output = root + "/machines/flexspline-hobber/build/hobber";
    FileAccess.createDirectory(({final _p = std.fs.Path.of(output).parent();
    _p?.toString() ?? "";
    }));
    FileAccess.createDirectory(output);
    FileAccess.write(output + "/hobber.mtrg", bytes);
    println("Unified hobber scene written");
  }
}
