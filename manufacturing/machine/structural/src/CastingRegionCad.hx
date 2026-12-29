package materia.machine.structural;

import materia.cad.Shape;
import materia.cad.modeling.Model;
import materia.cad.modeling.Part;
import materia.cad.modeling.Scope;
import materia.machine.assembly.PosedParts;
import materia.casting.CastingRegion;
import materia.casting.CastingRegion.CastingRegionCodec;

/** Native evaluation of neutral finished-region expressions. All temporaries
 * close on success and failure; zero-volume contacts are not solid material.
 */
class CastingRegionCad {
  @:processWide("bounded thread-safe process-wide memo cache")
  static final localSolidCache = materia.machine.cache.Memos.parts("casting-region-local", 256);

  public static function part(region:CastingRegion):Part {
    final expression = CastingRegionCodec.copy(region);
    final scope = Scope();
    defer scope.close();
    final result = build(scope, expression);
    scope.release(result);
    return result;
  }

  static function localSolid(solid:materia.casting.CastingFeature.CastingGeometrySolid):Part {
    return switch solid {
      case Insert(body):
        InsertBodies.part(body);
      case Cut(cut):
        final key = "cut|" + materia.tooling.ToolingCodec.digest(cut);
        localSolidCache.get(key,
          () -> materia.machine.component.PartRecordings.evaluate(b -> CastingSolids.record(b, cut)));
      case Prism(profile, height):
        final key = "prism|" + height + "|" + materia.tooling.ToolingCodec.digest(profile);
        localSolidCache.get(key,
          () -> materia.machine.component.PartRecordings.evaluate(b -> CastingProfileCad.recordPrism(b,
          profile, 0, height)));
    };
  }

  static function boxesDisjoint3D(a:PosedParts.PartBox, b:PosedParts.PartBox):Bool {
    final ox = Math.min(a.maxX, b.maxX) - Math.max(a.minX, b.minX);
    final oy = Math.min(a.maxY, b.maxY) - Math.max(a.minY, b.minY);
    final oz = Math.min(a.maxZ, b.maxZ) - Math.max(a.minZ, b.minZ);
    return ox <= 1e-8 || oy <= 1e-8 || oz <= 1e-8;
  }

  @:borrowed static function build(scope:Scope, expression:CastingRegion):Part {
    return switch expression {
      case Placed(geometry):
        final local = scope.own(localSolid(geometry.solid));
        scope.own(PosedParts.moved(local, geometry.pose));
      case Drafted(id, opening, pose, depth, degrees):
        scope.own(CastingProfileCad.drafted(materia.casting.CastingDraftSections.sections(id,
          opening,
          pose,
          depth,
          degrees)));
      case Union(children):
        final operands:Array<Part> = [];
        for (child in children) {
          final operand = CastingRegionCad.build(scope, child);
          if (!operand.isEmpty()) operands.push(operand);
        }
        scope.own(operands.length == 0 ? Part(Shape.compound([])) : Part.fuseAll(operands));
      case Intersection(children):
        var result = CastingRegionCad.build(scope, children[0]);
        for (index in 1...children.length) {
          if (result.isEmpty()) break;
          final tool = CastingRegionCad.build(scope, children[index]);
          if (tool.isEmpty() || boxesDisjoint3D(PosedParts.boxOf(result), PosedParts.boxOf(tool))) {
            result = scope.own(Part(Shape.compound([])));
            break;
          }
          final common = scope.own(Model(result.shape.common(tool.shape)));
          final solids:Array<Shape> = [];
          for (solidIndex in 0.
            ..common.shape.subshapeCount(CadKit.ShapeKind.Solid)) {
            solids.push(scope.own(Model(common.shape.subshape(CadKit.ShapeKind.Solid,
              solidIndex))).shape);
          }
          result = scope.own(Part(Shape.compound(solids)));
        }
        result;
      case Difference(body, cuts):
        final source = CastingRegionCad.build(scope, body);
        final tools:Array<Part> = [];
        if (!source.isEmpty()) {
          final srcBox = PosedParts.boxOf(source);
          for (cut in cuts) {
            final tool = CastingRegionCad.build(scope, cut);
            if (!tool.isEmpty() && !boxesDisjoint3D(srcBox, PosedParts.boxOf(tool))) tools.push(tool);
          }
        }
        scope.own((source.isEmpty()
          || tools.length == 0) ? Part(source.shape.cloneShape()) : source.subtractAll(tools));
    };
  }
}
