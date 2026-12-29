package materia.material;

import materia.material.MaterialCatalog.MaterialBlock;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.document.Field;
import std.expression.Context;
import std.expression.Expression;
import std.expression.Units;
import std.schema.Hxon;
import std.schema.Schema;

/** Reads a project's `materials.hxon` at run time, in the syntax and against the contract of the embedded built-in catalog. */
class MaterialCatalogOverlay {
  static inline final DENSITY = "density";

  /** The contract checked in as `material.schema.hxon`. */
  public static function schema():Result<Schema, String> return Schema.fromType<MaterialCatalog>();

  public static function read(source:String):Result<ReadonlyArray<MaterialBlock>, String> {
    final context = Units.si();
    final document = switch Document.parse(source) {
      case Ok(parsed): try withDensityUnits(parsed, context);
      case Err(problem): return Err(problem.describe(source));
    }
    final bound = try Hxon.bindStructDocument<MaterialCatalog>(document, context);
    return Ok(bound.value.material);
  }

  /**
   * `Embed.hxon` reads `7850kg/m3` as one quantity, but to the run-time grammar it is `7850kg` divided by a field `m3`. Give each
   * such density a unit of its own (`7850kg_m3`), so one syntax serves both.
   */
  static function withDensityUnits(document:Document, context:Context):Result<Document, String> {
    final edits:Array<{field:Field, text:String}> = [];
    for (root in document.roots) {
      for (block in root.children) {
        final field = block.field(DENSITY);
        if (field == null) continue;
        if (field.expression is Binary("/", Decimal(amount, over), Path([under]))) {
          final mass = context.units.get(over);
          final volume = context.units.get(under);
          if (mass == null || mass.dimension != Units.MASS || volume == null || volume.dimension != Units.VOLUME)
            continue;
          final unit = over + "_" + under;
          context.units.set(unit, {factor: mass.factor / volume.factor, dimension: DENSITY});
          edits.push({field: field, text: amount + unit});
        }
      }
    }
    return document.edit(edits).mapErr(problem -> problem.describe(document.source));
  }
}
