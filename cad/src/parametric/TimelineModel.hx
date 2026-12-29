package materia.cad.parametric;

import materia.cad.parametric.features.BooleanFeature;

/** One history row: a feature as a view lists it. */
typedef TimelineRow = {
  var id:Int;
  var label:String;
  var group:String;
  /** The feature's serialization type, for an icon or a filter. */
  var kind:String;
  var active:Bool;
  /** Left out of the shown history by the rollback marker. */
  var rolledBack:Bool;
  /** The row this one is a part of: a cutting or joining tool belongs to the boolean that applies it; -1 for a top-level step. */
  var parent:Int;
  /** Indices of the output shape's faces this step created and that still exist. */
  var faces:Array<Int>;
}

/**
 * A UI-free view of a document's history: one row per feature in authoring order (with the rollback marker applied), with each feature's group, the step
 * that owns it, and the output faces it created. Face ownership comes from the creating feature's tag in the element
 * name (`block:box.-y`, `f12:box.-y` for a step with no name); a tool's faces belong to the boolean that consumed the tool, so a cut owns the walls it made.
 */
class TimelineModel {
  /** Index the displayed topology. Only booleans in this output's ancestry can own tool faces. */
  public static function faceOrigins(document:Document):Array<FaceOrigin> {
    final output = document.displayedFeature();
    if (output == null) return [];
    final shape = output.currentShape();
    if (shape == null) return [];
    final visible = Map<Int, Bool>();
    collect(output, visible);
    final parents = toolOwners(document, visible);
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final result:Array<FaceOrigin> = [];
    for (index in 0...names.length) {
      final maker = document.featureByTag(materia.cad.ElementNames.creatorTag(names[index]));
      if (maker == null || !visible.exists(maker.id.toInt())) continue;
      final creator = maker.id.toInt();
      var owner = creator;
      for (_ in 0...document.featureCount()) {
        final next = parents.get(owner);
        if (next == null) break;
        owner = next;
      }
      result.push(FaceOrigin(index:, name: names[index], creator:, owner:));
    }
    return result;
  }

  public static function of(document:Document):Array<TimelineRow> {
    final parents = toolOwners(document);
    final faces = Map<Int, Array<Int>>();
    for (face in faceOrigins(document)) {
      final owned = faces.get(face.owner) ?? [];
      owned.push(face.index);
      faces.set(face.owner, owned);
    }
    final rows:Array<TimelineRow> = [];
    for (index in 0...document.featureCount()) {
      final feature = document.featureAt(index);
      final id = feature.id.toInt();
      final owned = faces.get(id);
      rows.push({
        id: id,
        label: feature.label != "" ? feature.label : defaultLabel(feature),
        group: feature.group,
        kind: feature.serializationType(),
        active: feature.active,
        rolledBack: document.rollbackIndex >= 0 && index > document.rollbackIndex,
        parent: parents.exists(id) ? parents.get(id) : -1,
        faces: owned ?? []
      });
    }
    return rows;
  }

  /** A registered type's own row name; otherwise the saved type. */
  static function defaultLabel(feature:Feature, ?registry:FeatureTypeRegistry):String {
    final type = feature.serializationType();
    final codec = FeatureTypeRegistry.resolveOrDefault(type, registry);
    return codec?.defaultLabel(feature) ?? type;
  }

  /**
   * For every feature that exists only to feed a boolean's second operand, or a union's parts, the first such boolean or union. The walk stops at a
   * boolean: a tool that was itself built by booleans (a body made, then joined) keeps those steps of its own.
   */
  static function toolOwners(document:Document, ?visible:Map<Int, Bool>):Map<Int, Int> {
    final owners = Map<Int, Int>();
    for (index in 0...document.featureCount()) {
      final feature = document.featureAt(index);
      if (!feature.active || (visible != null && !visible.exists(feature.id.toInt()))) continue;
      // A multi-tool cut's tools are its sub-steps, as a boolean's are.
      final cutAll = feature as? materia.cad.parametric.features.CutAllFeature;
      if (cutAll != null) {
        final base = Map<Int, Bool>();
        collect(cutAll.target, base);
        final tools = Map<Int, Bool>();
        for (tool in cutAll.tools) {
          if (tool.active) collectTool(tool, tools);
        }
        for (id in tools.keys()) {
          if (!base.exists(id) && !owners.exists(id)) owners.set(id, cutAll.id.toInt());
        }
        continue;
      }
      // A union is made of its parts: they are its sub-steps, so the union's row carries their faces.
      final union = feature as? materia.cad.parametric.features.UnionAllFeature;
      if (union != null) {
        final parts = Map<Int, Bool>();
        for (part in union.parts) {
          if (part.active) collectTool(part, parts);
        }
        for (id in parts.keys()) {
          if (!owners.exists(id)) owners.set(id, union.id.toInt());
        }
        continue;
      }
      final boolean = feature as? BooleanFeature;
      if (boolean == null) continue;
      final base = Map<Int, Bool>();
      collect(boolean.first, base);
      final tool = Map<Int, Bool>();
      collectTool(boolean.second, tool);
      for (id in tool.keys()) {
        if (!base.exists(id) && !owners.exists(id)) owners.set(id, boolean.id.toInt());
      }
    }
    return owners;
  }

  static function collectTool(feature:Feature, into:Map<Int, Bool>):Void {
    if ((feature is BooleanFeature)) return;
    final id = feature.id.toInt();
    if (into.exists(id)) return;
    into.set(id, true);
    for (dependency in feature.dependencyFeatures()) {
      if (dependency.active) collectTool(dependency, into);
    }
  }

  static function collect(feature:Feature, into:Map<Int, Bool>):Void {
    final id = feature.id.toInt();
    if (into.exists(id)) return;
    into.set(id, true);
    for (dependency in feature.dependencyFeatures()) {
      if (dependency.active) collect(dependency, into);
    }
  }
}

/** The original maker and the operation that used it on the displayed solid. */
struct FaceOrigin {
  public final index:Int;
  public final name:String;
  public final creator:Int;
  public final owner:Int;
}
