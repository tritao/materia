package materia.cad.authoring;

import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.component.PartFormatProvider;
import materia.component.PartFormatProvider.PartBoundsMm;
import materia.spatial.Vec3;

/** `.part.hxon` CAD parts, read through `materia-cad-ir` without a CAD kernel. */
class CadPartFormatProvider implements PartFormatProvider {
  public function new() {}

  public function describe(documentId:String, source:String, version:String,
      ?sourcePath:String):Result<ComponentDescriptor, String>
    return PurePartComponent.describe(documentId, source, version, sourcePath);

  public function resolveReference(registry:ComponentRegistry, reference:String,
      ?version:String):Result<ComponentDescriptor, String>
    return PurePartComponent.resolveReference(registry, reference, version);

  public function partBoundsMm(part:Blueprint):Null<PartBoundsMm> {
    final source = part.partSource();
    if (source == null) return null;
    if (FeatureGraphLowerer.lowerPartProgram(source) is Ok(program)) {
      final b = program == null ? null : FeatureGraphProgram.estimateBounds(program);
      if (b != null && Math.isFinite(b.minX) && Math.isFinite(b.minY) && Math.isFinite(b.minZ)
        && Math.isFinite(b.maxX) && Math.isFinite(b.maxY) && Math.isFinite(b.maxZ)) {
        return {low: Vec3(b.minX, b.minY, b.minZ), high: Vec3(b.maxX, b.maxY, b.maxZ)};
      }
    }
    return null;
  }
}
