import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.ir.SheetDefinition.SheetDefinitions;
import materia.drawing.dxf.Segment;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumbers;
import materia.material.MaterialLibrary;

/** Authored flat stock; physics receives its sheet graph rather than recovering it from this preview. */
class BendingBlank extends MachineComponent {
  final sheet:Sheet;

  public function new(sheet:Sheet) {
    super(PartNumbers.geometry("BENDING", "BLANK", SheetDefinitions.encode(SheetDefinitionCodec.describe(sheet))),
      "Authored bending blank", MaterialLibrary.require(sheet.material.id).physical.spec, true);
    this.sheet = sheet.copy();
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final pattern = FlatPattern.of(sheet);
    final blanks:Array<Feature> = [];
    final openings:Array<Feature> = [];
    for (region in pattern.regions()) {
      for (k => loop in region.loops()) {
        final solid = b.extrude(b.profile([for (segment in loop) edge(segment)], pattern.plane), sheet.thickness(),
          pattern.plane.normal, true);
        if (k == 0) blanks.push(b.label(solid, "Outline"));
        else openings.push(b.label(solid, 'Opening ${openings.length + 1}'));
      }
    }
    final blank = b.label(b.unionAll(blanks), "Flat blank");
    return openings.length == 0 ? blank : b.label(b.cutAll(blank, openings), "Openings");
  }

  static function edge(segment:Segment):ProfileEdge {
    if (segment.isLine()) {
      return Straight(Vector(segment.start.x, segment.start.y),
        Vector(segment.end.x, segment.end.y));
    }
    final centre = segment.arcCenter();
    return Arc(Vector(centre.x, centre.y), segment.radius, segment.startAngle, segment.startAngle + segment.sweep,
      segment.sweep < 0);
  }
}
