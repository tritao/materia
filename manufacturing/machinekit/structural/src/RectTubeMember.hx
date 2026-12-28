package machinekit.structural;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** A cut rectangular tube with end mounting frames; dimensions are in millimetres. */
class RectTubeMember extends MachineComponent {
  public final profile:RectTube;
  public final drilling:Array<materia.casting.InsertHole>;
  public final partId:String;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(width:Float, depth:Float, wall:Float, public final length:Float,
      ?holes:Array<materia.casting.InsertHole>,
      ?partId:String) {
    if (!Math.isFinite(width + depth + wall + length)
      || !(length > 0)) {
      throw "Tube member needs finite positive dimensions";
    }
    final section = RectTube(width, depth, wall);
    super('${section.designation}-L$length', "Cut rectangular structural tube", "steel");
    profile = section;
    this.partId = partId ?? "";
    drilling = holes == null ? [] : InsertHoles.records(InsertHoles.fromNeutral(holes));
    addFacet(machinekit.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (hole in drilling) {
      final axis = AssemblyFrames.transformVector(hole.frame, 0, 0, 1);
      final normal = [axis.x, axis.y, axis.z];
      final index = if (Math.abs(axis.x) > 0.9) 0 else if (Math.abs(axis.y) > 0.9) 1 else 2;
      if (index == 2) throw "Longitudinal tube drilling needs an explicit end detail";
      final low = [-width / 2, -depth / 2, 0.0];
      final size = [width, depth, length];
      if (normal[index] < 0) low[index] += size[index] - wall;
      size[index] = wall;
      materia.casting.InsertStages.validateServiceHole(hole,
        {x: low[0], y: low[1], z: low[2], width: size[0], depth: size[1], height: size[2]});
    }
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(0, 0, length));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return InsertHoles.recordDrilled(b, profile.record(b, length), drilling, profile.width, profile.height, length);

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.rect-tube-member",
      [
        ComponentRecipeSupport.length("width", 30),
        ComponentRecipeSupport.length("depth", 30),
        ComponentRecipeSupport.length("wall", 2),
        ComponentRecipeSupport.length("length", 750),
        ComponentRecipeSupport.text("holes", InsertHoles.fromNeutral([])),
        ComponentRecipeSupport.text("partId", "")
      ],
      v -> RectTubeMember(v.number("width"),
      v.number("depth"),
      v.number("wall"),
      v.number("length"),
      InsertHoles.records(v.token("holes")),
      v.token("partId"))).numbered(v -> if (v.token("partId") != "") 'TUBE-${v.token("partId").toUpperCase()}'
      else 'TUBE-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("wall"))}-L${Dimension.format(v.number("length"))}'
      + (if (InsertHoles.records(v.token("holes")).length == 0) "" else "-DRILLED"))
      .procured(v -> InsertHoles.records(v.token("holes")).length == 0
      ? Buy(null, null, null) : Make("cutting and drilling")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("width",
    profile.width).setNumber("depth",
    profile.height).setNumber("wall",
    profile.wall).setNumber("length",
    length).setToken("material",
    materialSpec()).setToken("holes",
    InsertHoles.fromNeutral(drilling)).setToken("partId",
    partId);
}
