package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.casting.InsertSpec;
import materia.casting.InsertStages.InsertStage;
import materia.machine.component.PartRecordings;

/** Source and tooling realize the same neutral insert, without inventing a
 * component role, material or label to reconstruct contact geometry. */
class InsertGeometry {
  public static function part(authored:InsertSpec, stage:InsertStage):Part {
    final spec = InsertSpecCodec.snapshot(InsertSpecCodec.record(authored));
    final size = switch InsertBodyCodec.mouth(spec.body) {
      case Box(w, d, h):
        {width: w, depth: d, height: h};
      case Cylinder(d, _):
        {width: d, depth: d, height: InsertBodyCodec.height(spec.body)};
    };
    final drilling = InsertHoles.facet(materia.casting.InsertStages.holes(spec, stage),
      size.width,
      size.depth,
      size.height);
    var physicalBody = spec.body;
    var pose = materia.assembly.AssemblyFrames.identity();
    if (stage == materia.casting.InsertStages.InsertStage.Service) {
      if (materia.casting.InsertFinishing.assess(spec.body,
        spec.interfaces) is Resolved(steel)) {
        physicalBody = steel.body;
        pose = steel.pose;
      }
    }
    return PartRecordings.evaluate(b -> {
      final body = b.label(b.placeFrame(InsertBodies.record(b, physicalBody), pose), "insert");
      final drilled = drilling.recordDrilling(b);
      return drilled.tools.length == 0 ? body : b.cutAll(body, drilled.tools, drilled.labels);
    });
  }
}
