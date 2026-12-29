package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.casting.CastingPatterns;
import materia.casting.InsertSpec.InsertRole;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.machine.structural.CastingFeaturePatterns;
import materia.machine.structural.MineralFoundation;

/** Mill layout on the shared casting/foundation components. Dimensions are conceptual, in mm.
 * Two chambers and a cross rib retain a front service passage. A steel cap is cast into the roof.
 */
class MillPedestal extends MineralFoundation {
  public function new(width:Float, depth:Float, height:Float, ?details:MillPedestalDetails) {
    final d = details ?? MillPedestalDetails();
    if (!Math.isFinite(width + depth + height) || width < d.minimumDimension || depth < d.minimumDimension || height
      < d.minimumDimension) {
      throw "Mill pedestal needs finite dimensions of at least " + d.minimumDimension + " mm";
    }
    final features = CastingPatterns.grid({
      width: width,
      depth: depth,
      height: height,
      wall: d.wall,
      sole: d.sole,
      roof: d.roof,
      rib: d.rib,
      columns: d.chamberColumns,
      rows: d.chamberRows
    });
    features.push(CastingFeaturePatterns.box("service-opening",
      ServiceOpening,
      [CastingPatterns.face("body.y-min")],
      {
        width: d.serviceWidth,
        depth: d.serviceDepth,
        height: d.serviceHeight,
        x: 0,
        y: -depth / 2 + d.serviceCentreInset,
        z: d.serviceFloor
      }));
    features.push(CastingFeaturePatterns.box("rib-passage",
      Clearance,
      [],
      {
        width: d.serviceWidth,
        depth: d.ribPassageDepth,
        height: d.serviceHeight,
        x: 0,
        y: 0,
        z: d.serviceFloor
      }));
    final v = ComponentValues().setNumber("width",
      width).setNumber("depth", depth).setNumber("height", height).setNumber("cornerChamfer",
      d.cornerChamfer).setToken("features",
      CastingPatterns.encode(features));
    final cap = CastInsert(CastInsert.boxValues(width, depth, d.capThickness).setToken("role",
      InsertRole.GenericMount).setToken("label",
      "mill support cap"));
    super(v,
      [{
        id: "cap",
        purpose: InsertRole.GenericMount,
        part: cap,
        openings: [
          CastingPatterns.face("body.z-max"),
          CastingPatterns.face("body.x-min"),
          CastingPatterns.face("body.x-max"),
          CastingPatterns.face("body.y-min"),
          CastingPatterns.face("body.y-max"),
          CastingPatterns.face("body.side-1"),
          CastingPatterns.face("body.side-3"),
          CastingPatterns.face("body.side-5"),
          CastingPatterns.face("body.side-7")
        ],
        pose: AssemblyFrames.translation(0, 0, height - d.capEmbedment)
      }]);
  }
}
