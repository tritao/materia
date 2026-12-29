package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Nominal locating pins and stepped bore masks; supplier fits need qualification. */
class ToolingPin extends MachineComponent {
  static final recipe = Once<ComponentType>();
  static function parameters():Array<materia.machine.component.ComponentParameter> return [
    P.length("diameter", 6),
    P.length("length", 40),
    P.length("headDiameter", 0),
    P.length("headLength", 0)
  ];
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.tooling.plain-pin",
      parameters(),
      v -> ToolingPin(v),
      false, {materialEditable: false})
      .numbered(v -> 'TOOL-PIN-${Dimension.format(v.number("diameter"))}x${Dimension.format(v.number("length"))}'
      + (v.number("headDiameter") == 0
      ? "" : '-H${Dimension.format(v.number("headDiameter"))}x${Dimension.format(v.number("headLength"))}'))
      .procured(_ -> Buy(null, null, null)));
  }
  public function new(?input:ComponentValues) {
    final v = P.resolve(parameters(), input);
    if (v.number("diameter") <= 0 || v.number("length") <= 0) throw "Pin dimensions must be positive";
    final headDiameter = v.number("headDiameter");
    final headLength = v.number("headLength");
    if (headDiameter < 0 || headLength < 0
      || (headDiameter == 0) != (headLength == 0) || (headDiameter > 0 && (headDiameter <= v.number("diameter")
      || headLength >= v.number("length")))) {
      throw "Invalid stepped tooling pin head";
    }
    if (v.get("material") != null && v.token("material") != "steel") throw "Tooling pin requires steel";
    final suffix = headDiameter == 0 ? "" : "-HEAD-" + headDiameter + "x" + headLength;
    final description = headDiameter == 0 ? "Nominal plain locating pin" : "Nominal stepped bore mask";
    super("TOOLING-PIN-" + v.number("diameter") + "x" + v.number("length") + suffix, description, "steel", false, v);
    addConnector("mount", Mount, F.identity());
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function setMaterial(spec:String):Void {
    if (spec != "steel") throw "Tooling pin requires steel";
    super.setMaterial(spec);
  }
  /** A bore mask's frame in its hole's frame (z = 0 at the entry, +z into the bore): a pin already runs along
   *  +z; a threaded mask is a set screw, which is turned so its socket stays at the entry. */
  public static function boreSeat(mask:MachineComponent):materia.assembly.AssemblyRecord.AssemblyFrame return (mask is materia.machine
    .standard.SocketSetScrew)
    ? materia.machine.standard.SocketSetScrew.boreSeat() : F.identity();

  public static function boreMask(hole:materia.casting.InsertHole, ?plugLength:Float):MachineComponent {
    if (hole.thread != null) {
      if (plugLength == null) throw "Threaded bore protection requires a selected plug length: " + hole.id;
      if (hole.counterbore != null) throw "Threaded counterbore protection needs a sealing cap: " + hole.id;
      return materia.machine.standard.SocketSetScrew
        .forThread(materia.machine.structural.InsertHoles.threadSpec(hole.thread).mating(),
        plugLength);
    }
    return ToolingPin(ComponentValues().setNumber("diameter",
      hole.diameter).setNumber("length", hole.depth).setNumber("headDiameter",
      hole.counterbore?.diameter ?? 0).setNumber("headLength",
      hole.counterbore?.depth ?? 0));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final shaft = b.label(b.cylinderZ(parameterNumber("diameter") / 2, 0, parameterNumber("length")), "Shaft");
    if (parameterNumber("headDiameter") == 0) return shaft;
    final head = b.label(b.cylinderZ(parameterNumber("headDiameter") / 2, 0, parameterNumber("headLength")), "Head");
    return b.label(b.unionAll([shaft, head]), "Stepped pin");
  }
}
