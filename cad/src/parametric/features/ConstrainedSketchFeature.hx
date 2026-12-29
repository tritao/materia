package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationCancelled;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.TopologyResolver;
import materia.cad.parametric.UnitConversion;
import materia.cad.parametric.features.ExternalProjection.ProjectedCurve;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.ProfileGeometry;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchRegion;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolveDiagnostic;
import materia.cad.sketch.SolvedSketch;
import materia.spatial.LengthUnit;
import std.collections.ReadonlyArray;

/** Support-face attachment and open-path options for `ConstrainedSketchFeature`. */
typedef SketchSupportOptions = {
  ?support:Feature,
  ?selection:SelectionRecipe,
  ?xDirection:Vector,
  ?offset:Float,
  ?flipped:Bool,
  ?face:Shape,
  ?savedFaceFingerprint:TopologyFingerprint,
  ?openPath:Bool
}

/** Serializable document feature backed by an authored constrained sketch. */
class ConstrainedSketchFeature extends Feature {
  private var authored:ConstrainedSketch;
  private final dimensionSlots:Map<String, Parameter>;
  private final dimensionKinds:Map<String, String>;
  private final retiredDimensionSlots:Map<String, Parameter>;
  private final retiredDimensionKinds:Map<String, String>;
  public private(set) var lastDiagnostic:Null<SolveDiagnostic>;
  public private(set) var lastAttemptDiagnostic:Null<SolveDiagnostic>;
  public private(set) var lastSolveSeconds:Float;
  public private(set) var lastProfileBuildSeconds:Float;
  private var committedSolution:Null<SolvedSketch>;
  private var pendingSolution:Null<SolvedSketch>;
  private var committedProfile:Null<ProfileGeometry>;
  private var pendingProfile:Null<ProfileGeometry>;
  private var pendingProfileContext:Null<EvaluationContext>;
  private var committedWorkplane:Null<Plane>;
  private var pendingWorkplane:Null<Plane>;
  public private(set) var support:Null<Feature>;
  public private(set) var supportSelection:Null<SelectionRecipe>;
  public private(set) var supportXDirection:Null<Vector>;
  /** The regions this feature takes from the sketch, by name; null means the default (see `selectedRegions`). */
  private var regionNames:Null<Array<String>> = null;
  /** Model geometry linked into the sketch (see `ExternalGeometry`). */
  private var externalList:Array<ExternalGeometry> = [];
  private var pendingExternals:Array<ExternalRefresh> = [];
  public private(set) var supportOffset:Float;
  public private(set) var supportFlipped:Bool;
  public final openPath:Bool;
  public private(set) var supportFaceReference:Null<TopologyReference>;
  private var pendingSupportFace:Null<Shape>;
  private var pendingSupportFaceFingerprint:Null<TopologyFingerprint>;

  public function new(authored:ConstrainedSketch, ?options:SketchSupportOptions) {
    super();
    final support = options?.support;
    final supportSelection = options?.selection;
    final supportXDirection = options?.xDirection;
    final supportOffset = options?.offset ?? 0.0;
    final supportFlipped = options?.flipped ?? false;
    final supportFace = options?.face;
    final savedSupportFaceFingerprint = options?.savedFaceFingerprint;
    this.supportOffset = supportOffset;
    this.supportFlipped = supportFlipped;
    this.openPath = options?.openPath ?? false;
    this.authored = authored.copy();
    dimensionSlots = Map();
    dimensionKinds = Map();
    retiredDimensionSlots = Map();
    retiredDimensionKinds = Map();
    lastDiagnostic = null;
    lastAttemptDiagnostic = null;
    lastSolveSeconds = 0;
    lastProfileBuildSeconds = 0;
    committedSolution = null;
    pendingSolution = null;
    committedProfile = null;
    pendingProfile = null;
    pendingProfileContext = null;
    committedWorkplane = null;
    pendingWorkplane = null;
    this.support = support;
    this.supportSelection = supportSelection;
    this.supportXDirection = supportXDirection;
    final hasFaceReference = supportFace != null || savedSupportFaceFingerprint != null;
    if ((support == null && (supportSelection != null || hasFaceReference || supportXDirection != null))
      || (support != null && (supportXDirection == null || (supportSelection == null && !hasFaceReference)))
      || (supportFace != null && savedSupportFaceFingerprint != null)) {
      throw "attached constrained sketches require a support face selection and an X direction";
    }
    if (hasFaceReference && supportSelection != null && (supportSelection.kind != "face"
      || supportSelection.geometry != "plane" || supportSelection.expectedCount != 1)) {
      throw "face-reference fallback must select exactly one planar face";
    }
    pendingSupportFace = supportFace?.cloneShape();
    pendingSupportFaceFingerprint = savedSupportFaceFingerprint;
    supportFaceReference = null;
    for (constraint in authored.constraints()) {
      if (isDimensional(constraint.kind) && !constraint.reference) {
        dimensionSlots.set(constraint.id, Parameter(this, "constraint." + constraint.id,
          toCanonicalDimension(authored, constraint.kind, constraint.value),
          SketchConstraint.mustBePositive(constraint.kind) ? 0 : Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
          constraint.kind == "angle" ? ParameterKind.Angle : ParameterKind.Length));
        dimensionKinds.set(constraint.id, constraint.kind);
      }
    }
  }

  /**
    The names of the regions the feature takes (see `SketchRegionNames`), or null for the default: every closed loop, with
    nested loops as holes, and an error where curves overlap. A list lets curves overlap, and takes exactly those regions.
   */
  public function selectedRegions():Null<Array<String>>
    return regionNames?.copy();

  /** Chooses the regions as one undoable document change; null returns to the default. */
  public function selectRegions(names:Null<Array<String>>):Void {
    final doc = document;
    if (doc == null)
      throw "choosing regions requires an attached document feature";
    final before = selectedRegions();
    restoreRegionSelection(names);
    doc.recordDocumentChange(ConstrainedSketchRegionsChange(this, before, names));
  }

  public function restoreRegionSelection(names:Null<Array<String>>):Void {
    if (openPath && names != null) throw ParametricError("An open path has no selectable regions");
    regionNames = names?.copy();
    markDirty();
  }

  /**
    The regions of the sketch as it is now, named: what `selectRegions` can choose from. They come from the last
    solution that solved when there is one, and from solving the current sketch otherwise, so they can be listed before
    anything has been chosen (or evaluated). Empty when the sketch does not solve.
   */
  public function availableRegions():ReadonlyArray<SketchRegion> {
    if (openPath) return [];
    var solved = committedSolution;
    var solvedFrom = authored;
    if (solved == null) {
      final candidate = ConstrainedSketch(Plane.XY(), authored.units, authored.settings);
      for (point in authored.points())
        candidate.addPoint(point);
      for (entity in authored.entities())
        candidate.addEntity(entity);
      for (constraint in authored.constraints()) {
        final slot = dimensionSlots.get(constraint.id);
        candidate.addConstraint(slot == null
          ? constraint : constraint.withValue(fromCanonicalDimension(authored, constraint.kind, slot.value)));
      }
      try {
        solved = candidate.solve();
      } catch (_:SketchSolveError) {
        return [];
      }
      solvedFrom = candidate;
    }
    final currentSolved = solved;
    if (currentSolved == null) return [];
    final geometry = SketchGeometry.build(solvedFrom, currentSolved);
    defer geometry.close();
    return geometry.regions();
  }

  public function sketch():ConstrainedSketch {
    return authored.copy();
  }

  /** Exact regions matching this context's profile, including staged parameter and support edits. */
  public function profileForEvaluation(context:EvaluationContext):ProfileGeometry {
    if (context.owner() != document) throw ParametricError("sketch profile belongs to another document");
    context.shape(this);
    if (pendingProfileContext == context && pendingProfile != null) return pendingProfile;
    if (committedProfile == null) throw ParametricError("sketch profile has not been evaluated");
    return committedProfile;
  }

  /** Solved sketch for this evaluation pass (staged or committed), including open-path sketches. */
  public function solvedForEvaluation(context:EvaluationContext):SolvedSketch {
    if (context.owner() != document) throw ParametricError("sketch belongs to another document");
    context.shape(this);
    final solved = pendingSolution ?? committedSolution;
    if (solved == null) throw ParametricError("sketch has not been evaluated");
    return solved;
  }

  /** Resolved workplane for this evaluation pass (staged or committed). */
  public function workplaneForEvaluation(context:EvaluationContext):Plane {
    if (context.owner() != document) throw ParametricError("sketch belongs to another document");
    context.shape(this);
    return pendingWorkplane ?? committedWorkplane ?? workplane();
  }

  /** Resolve the world workplane currently used to evaluate this sketch. */
  public function workplane():Plane {
    final supportFeature = support;
    if (supportFeature == null)
      return authored.plane;
    final supportShape = supportFeature.currentShape();
    if (supportShape == null)
      throw ParametricError("attached sketch support has no evaluated shape");
    final xDir = supportXDirection;
    if (xDir == null)
      throw ParametricError("attached sketch has no support X direction");
    final faceRef = supportFaceReference;
    if (faceRef == null) {
      final selection = supportSelection;
      if (selection == null)
        throw ParametricError("attached sketch has no selected support face");
      final owner = supportFeature.document;
      return FaceWorkplane.resolve(supportShape, selection, xDir, supportOffset, supportFlipped,
        selection.elementName == null || owner == null ? null : EvaluationContext(owner));
    }
    final face = faceRef.resolveFor(supportShape);
    defer face.close();
    final result = FaceWorkplane.fromFace(face, xDir, supportOffset, supportFlipped);
    return result;
  }

  /** Resolve an explicitly picked planar face on this sketch's support feature. */
  public function resolveSupportFace(fingerprint:TopologyFingerprint):Shape {
    if (support == null || supportFaceReference == null)
      throw ParametricError("constrained sketch has no repairable support face");
    if (fingerprint == null || fingerprint.kind != CadKit.ShapeKind.Face
      || fingerprint.surfaceKind != CadKit.SurfaceKind.Plane) {
      throw ParametricError("replacement support must be a planar face");
    }
    final source = support.currentShape();
    if (source == null)
      throw ParametricError("support feature has no evaluated shape");
    final resolution = TopologyResolver.resolve(source, fingerprint, CadKit.ShapeKind.Face);
    if (resolution.state != ReferenceState.Resolved) {
      throw ParametricError("selected face does not uniquely match a face on the sketch support",
        resolution.state);
    }
    final face = source.subshape(CadKit.ShapeKind.Face, resolution.index);
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) {
      face.close();
      throw ParametricError("replacement support must be a planar face");
    }
    return face;
  }

  /** Apply a user-confirmed support-face replacement as one document change. */
  public function repairSupportFace(fingerprint:TopologyFingerprint):Void {
    final doc = document;
    if (doc == null)
      throw ParametricError("support-face repair requires an attached feature");
    final reference = supportFaceReference;
    if (reference == null)
      throw ParametricError("constrained sketch has no support-face reference");
    final replacement = resolveSupportFace(fingerprint);
    defer replacement.close();
    final beforeFingerprint = reference.fingerprintData();
    final beforeState = reference.state;
    final afterFingerprint = TopologyFingerprint.capture(replacement);
    reference.rebind(replacement);
    markDirty();
    doc.recordDocumentChange(ConstrainedSketchSupportFaceChange(this, beforeFingerprint, beforeState,
      afterFingerprint));
  }

  /** Restore one side of a support-face change without recording nested history. */
  public function restoreSupportFaceReference(fingerprint:TopologyFingerprint, state:ReferenceState):Void {
    final reference = supportFaceReference;
    if (reference == null)
      throw ParametricError("constrained sketch has no support-face reference");
    var replacement:Null<Shape> = null;
    if (state == ReferenceState.Resolved || state == ReferenceState.Remapped)
      replacement = resolveSupportFace(fingerprint);
    {
      defer {
        replacement?.close();
      }
      reference.restore(replacement, fingerprint, state);
    }
    markDirty();
  }

  // ---- Placement ------------------------------------------------------------------------------------------

  /** Where the sketch lies now (see `ConstrainedSketchPlacement`). */
  public function placement():ConstrainedSketchPlacement {
    final reference = supportFaceReference;
    var face = reference?.fingerprintData() ?? pendingSupportFaceFingerprint;
    if (face == null && pendingSupportFace != null)
      face = TopologyFingerprint.capture(pendingSupportFace);
    return ConstrainedSketchPlacement(support, supportSelection, supportXDirection, supportOffset, supportFlipped,
      face, authored.plane);
  }

  /**
    Moves the sketch onto a planar `face` of `source`'s result (an earlier feature) and keeps its geometry: the sketch's own coordinates
    are measured in the plane, so the shapes land where they were drawn relative to the new face. This is also how a sketch that lost
    its support face, or that was detached, gets a new home. The x direction defaults to the one the sketch has now, so the
    sketch does not turn; `offset` and `flipped` are as for `FaceWorkplane`. One undoable change.
   */
  public function reorient(source:Feature, face:Shape, ?xDirection:Vector, offset:Float = 0,
      flipped:Bool = false):Void {
    final doc = document;
    if (doc == null)
      throw ParametricError("reorienting requires an attached document feature");
    if (face.kind() != CadKit.ShapeKind.Face || face.surfaceKind() != CadKit.SurfaceKind.Plane)
      throw ParametricError("a sketch can only be placed on a planar face");
    if (source == this || dependsOn(source, this))
      throw ParametricError("a sketch cannot be placed on a face that depends on it");
    final before = placement();
    var x = xDirection;
    if (x == null) {
      try
        x = workplane().xDirection
      catch (_:ParametricError)
        x = authored.plane.xDirection
      catch (_:materia.cad.CadKitError)
        x = authored.plane.xDirection;
    }
    final finalX = x ?? authored.plane.xDirection;
    final fingerprint = TopologyFingerprint.capture(face);
    // Refuses a face the x direction cannot lie in, before anything changes.
    FaceWorkplane.fromFace(face, finalX, offset, flipped);
    final after = ConstrainedSketchPlacement(source, null, x, offset, flipped, fingerprint, authored.plane);
    restorePlacement(after);
    doc.recordDocumentChange(ConstrainedSketchPlacementChange(this, before, after));
  }

  /** Freezes the sketch on the plane it lies on now, with no link to the model (its geometry does not move). One undoable change. */
  public function detachPlacement():Void {
    final doc = document;
    if (doc == null)
      throw ParametricError("detaching requires an attached document feature");
    if (support == null)
      return;
    final before = placement();
    final after = ConstrainedSketchPlacement(null, null, null, 0, false, null, workplane());
    restorePlacement(after);
    doc.recordDocumentChange(ConstrainedSketchPlacementChange(this, before, after));
  }

  /** Puts a placement back (undo, redo and the two operations above). */
  public function restorePlacement(next:ConstrainedSketchPlacement):Void {
    if (supportFaceReference != null) {
      supportFaceReference.close();
      supportFaceReference = null;
    }
    if (pendingSupportFace != null) {
      pendingSupportFace.close();
      pendingSupportFace = null;
    }
    pendingSupportFaceFingerprint = null;
    support = next.support;
    supportSelection = next.selection;
    supportXDirection = next.xDirection;
    supportOffset = next.offset;
    supportFlipped = next.flipped;
    authored = authored.withPlane(next.plane);
    if (support != null && next.face != null && document != null) {
      supportFaceReference = TopologyReference.fromFingerprint(this, CadKit.ShapeKind.Face, next.face, support,
        supportSelection);
    }
    markDirty();
  }

  private static function dependsOn(feature:Feature, target:Feature):Bool {
    for (dependency in feature.dependencyFeatures()) {
      if (dependency == target || dependsOn(dependency, target))
        return true;
    }
    return false;
  }

  public function addPoint(point:SketchPoint):Void {
    edit(sketch -> sketch.addPoint(point));
  }

  public function addEntity(entity:SketchEntity):Void {
    edit(sketch -> sketch.addEntity(entity));
  }

  public function addConstraint(constraint:SketchConstraint):Void {
    edit(sketch -> sketch.addConstraint(constraint));
  }

  public function replaceEntity(entity:SketchEntity):Void {
    edit(sketch -> sketch.replaceEntity(entity));
  }

  public function replacePoint(point:SketchPoint):Void {
    edit(sketch -> sketch.replacePoint(point));
  }

  public function replaceConstraint(constraint:SketchConstraint):Void {
    edit(sketch -> sketch.replaceConstraint(constraint));
  }

  /** Replace the full authored sketch as one undoable document change. */
  public function replaceSketch(sketch:ConstrainedSketch):Void {
    final doc = document;
    if (doc == null)
      throw "constrained sketch edits require an attached document feature";
    if (sketch == null)
      throw "replacement sketch must not be null";
    final before = authored.copy();
    final after = sketch.copy();
    validateReferences(after);
    restoreSketch(after);
    doc.recordDocumentChange(ConstrainedSketchChange(this, before, after.copy()));
  }

  public function removePoint(id:String):Void {
    edit(sketch -> sketch.removePoint(id));
  }

  public function removeEntity(id:String):Void {
    edit(sketch -> sketch.removeEntity(id));
  }

  public function removeConstraint(id:String):Void {
    edit(sketch -> sketch.removeConstraint(id));
  }

  private function edit(change:(ConstrainedSketch) -> Void):Void {
    final doc = document;
    if (doc == null)
      throw "constrained sketch edits require an attached document feature";
    final before = authored.copy();
    final after = authored.copy();
    change(after);
    validateReferences(after);
    restoreSketch(after);
    doc.recordDocumentChange(ConstrainedSketchChange(this, before, after.copy()));
  }

  public function restoreSketch(snapshot:ConstrainedSketch):Void {
    final next = snapshot.copy();
    validateReferences(next);
    reconcileDimensionSlots(next);
    authored = next;
    markDirty();
  }

  private function reconcileDimensionSlots(next:ConstrainedSketch):Void {
    final required:Map<String, SketchConstraint> = Map();
    // Reference dimensions are measured, not parameters.
    for (constraint in next.constraints()) {
      if (isDimensional(constraint.kind) && !constraint.reference)
        required.set(constraint.id, constraint);
    }

    final removedIds:Array<String> = [];
    for (id => value in dimensionSlots) {
      if (required.exists(id))
        continue;
      final slot = value;
      removedIds.push(id);
      if (document != null) {
        for (named in document.namedParameters()) {
          if (named.contains(slot)) {
            throw ParametricError("cannot remove dimensional constraint " + id + " while named parameter "
              + named.name + " is bound; unbind the parameter first");
          }
        }
      }
    }
    for (id => value in required) {
      final constraint = value;
      var existingKind = dimensionKinds.get(id);
      if (existingKind == null)
        existingKind = retiredDimensionKinds.get(id);
      if (existingKind != null && existingKind != constraint.kind) {
        throw ParametricError("cannot change the kind of a dimensional constraint while preserving its parameter: "
          + id);
      }
    }

    for (id in removedIds) {
      final slot = dimensionSlots.get(id);
      final kind = dimensionKinds.get(id);
      if (slot != null) {
        retiredDimensionSlots.set(id, slot);
        unregisterParameter(slot);
      }
      if (kind != null)
        retiredDimensionKinds.set(id, kind);
      dimensionSlots.remove(id);
      dimensionKinds.remove(id);
    }

    for (id => entry in required) {
      final constraint = entry;
      if (!dimensionSlots.exists(id)) {
        var slot = retiredDimensionSlots.get(id);
        if (slot != null) {
          retiredDimensionSlots.remove(id);
          retiredDimensionKinds.remove(id);
          registerParameter(slot);
          restoreDimensionValue(slot, toCanonicalDimension(next, constraint.kind, constraint.value));
        } else {
          slot = Parameter(this, "constraint." + id,
            toCanonicalDimension(next, constraint.kind, constraint.value),
            SketchConstraint.mustBePositive(constraint.kind) ? 0 : Math.NEGATIVE_INFINITY, false,
            Math.POSITIVE_INFINITY,
            constraint.kind == "angle" ? ParameterKind.Angle : ParameterKind.Length);
        }
        dimensionSlots.set(id, slot);
        dimensionKinds.set(id, constraint.kind);
      } else {
        restoreDimensionValue(dimensionSlots.get(id), toCanonicalDimension(next, constraint.kind, constraint.value));
      }
    }
  }

  override public function onAttached():Void {
    for (external in externalList)
      external.attach(this);
    if (support == null)
      return;
    if (pendingSupportFace != null) {
      supportFaceReference = TopologyReference.fromShape(this, pendingSupportFace, support, supportSelection);
      pendingSupportFace = null;
    } else if (pendingSupportFaceFingerprint != null) {
      supportFaceReference = TopologyReference.fromFingerprint(this, CadKit.ShapeKind.Face,
        pendingSupportFaceFingerprint, support, supportSelection);
      pendingSupportFaceFingerprint = null;
    }
  }

  override public function onClose():Void {
    if (pendingSupportFace != null) {
      pendingSupportFace.close();
      pendingSupportFace = null;
    }
  }

  private function restoreDimensionValue(slot:Parameter, value:Float):Void {
    if (document != null) {
      for (named in document.namedParameters()) {
        if (!named.contains(slot))
          continue;
        for (binding in named.bindings())
          binding.restore(value);
        return;
      }
    }
    slot.restore(value);
  }

  override public function parameterChanged(parameter:Parameter, oldValue:Float):Void {
    synchronizeAuthoredDimension(parameter);
    document?.recordParameterChange(parameter, oldValue);
    markDirty();
  }

  override public function parameterRestored(parameter:Parameter):Void {
    synchronizeAuthoredDimension(parameter);
    markDirty();
  }

  private function synchronizeAuthoredDimension(parameter:Parameter):Void {
    for (id => entry in dimensionSlots) {
      if (entry != parameter)
        continue;
      for (constraint in authored.constraints()) {
        if (constraint.id == id) {
          authored.replaceConstraint(constraint.withValue(fromCanonicalDimension(authored, constraint.kind,
            parameter.value)));
          return;
        }
      }
    }
  }

  private static function validateReferences(sketch:ConstrainedSketch):Void {
    final pointIds:Map<String, Bool> = Map();
    final entityIds:Map<String, Bool> = Map();
    for (point in sketch.points())
      pointIds.set(point.id, true);
    for (entity in sketch.entities()) {
      if (!pointIds.exists(entity.first)
        || (entity.kind == "line" && (entity.second == null || !pointIds.exists(entity.second)))) {
        throw "entity references a missing point: " + entity.id;
      }
      entityIds.set(entity.id, true);
    }
    for (constraint in sketch.constraints()) {
      final firstIsPoint = SketchConstraint.referencesPoint(constraint.kind, 0);
      if (firstIsPoint ? !pointIds.exists(constraint.first) : !entityIds.exists(constraint.first))
        throw "constraint references a missing object: " + constraint.id;
      if (constraint.second != null) {
        final secondIsPoint = SketchConstraint.referencesPoint(constraint.kind, 1);
        if (secondIsPoint ? !pointIds.exists(constraint.second) : !entityIds.exists(constraint.second))
          throw "constraint references a missing object: " + constraint.id;
      }
      if (constraint.third != null
        && !(SketchConstraint.referencesPoint(constraint.kind, 2) ? pointIds : entityIds).exists(constraint.third)) {
        throw "constraint references a missing object: " + constraint.id;
      }
    }
  }

  public function dimension(constraintId:String):Parameter {
    final value = dimensionSlots.get(constraintId);
    if (value == null)
      throw "constraint is not dimensional: " + constraintId;
    return value;
  }

  public function solvedSketch():Null<SolvedSketch> {
    return committedSolution;
  }

  override public function serializationType():String {
    return "constrained-sketch";
  }

  override public function dependencies():Array<FeatureId>
    return [for (feature in dependencyFeatures()) feature.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    final result:Array<Feature> = support == null ? [] : [support];
    for (external in externalList) {
      final source = external.source;
      if (source != null && !result.contains(source))
        result.push(source);
    }
    return result;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var plane = authored.plane;
    final supportFeature = support;
    if (supportFeature != null) {
      final xDir = supportXDirection;
      if (xDir == null)
        throw ParametricError("attached sketch has no support X direction");
      final faceRef = supportFaceReference;
      final selection = supportSelection;
      if (faceRef != null) {
        final selectedFace = faceRef.resolveFor(context.shape(supportFeature));
        defer selectedFace.close();
        plane = FaceWorkplane.fromFace(selectedFace, xDir, supportOffset, supportFlipped);
      } else if (selection != null) {
        plane = FaceWorkplane.resolve(context.shape(supportFeature), selection, xDir,
          supportOffset, supportFlipped, context);
      } else {
        throw ParametricError("attached sketch has no selected support face");
      }
    }
    final candidate = ConstrainedSketch(plane, authored.units, authored.settings);
    for (point in authored.points())
      candidate.addPoint(point);
    for (entity in authored.entities())
      candidate.addEntity(entity);
    for (constraint in authored.constraints()) {
      final slot = dimensionSlots.get(constraint.id);
      final value = slot == null ? constraint.value : fromCanonicalDimension(authored, constraint.kind, slot.value);
      candidate.addConstraint(constraint.withValue(value));
    }
    refreshExternals(context, plane, candidate);
    var solved:SolvedSketch;
    final solveStarted = std.time.Clock.unixTime();
    try {
      solved = candidate.solve(committedSolution, () -> context.isCancelled());
    } catch (error:Exception) {
      lastSolveSeconds = std.time.Clock.unixTime() - solveStarted;
      context.recordSketchSolve(lastSolveSeconds);
      final solveError = error as? SketchSolveError;
      if (solveError != null) {
        lastAttemptDiagnostic = solveError.diagnostic;
      }
      throw error;
    }
    lastSolveSeconds = std.time.Clock.unixTime() - solveStarted;
    context.recordSketchSolve(lastSolveSeconds);
    context.checkCancelled();
    final profileStarted = std.time.Clock.unixTime();
    var profile:materia.cad.modeling.Model;
    var geometry:Null<ProfileGeometry> = null;
    try {
      if (openPath) {
        profile = SketchProfile.openPath(candidate, solved);
      } else if (regionNames != null) {
        profile = regionProfile(candidate, solved, regionNames);
      } else {
        var hasHigherCurve = false;
        for (entity in candidate.viewEntities()) {
          if (!entity.construction && (entity.kind == "ellipse" || entity.kind == "ellipseArc"
            || entity.kind == "spline" || entity.kind == "conic")) {
            hasHigherCurve = true;
            break;
          }
        }
        if (hasHigherCurve) {
          profile = SketchProfile.build(candidate, solved);
        } else {
          geometry = SketchProfile.geometry(candidate, solved);
          profile = geometry.build();
        }
      }
    } catch (error:Exception) {
      lastProfileBuildSeconds = std.time.Clock.unixTime() - profileStarted;
      context.recordSketchProfile(lastProfileBuildSeconds);
      throw error;
    }
    lastProfileBuildSeconds = std.time.Clock.unixTime() - profileStarted;
    context.recordSketchProfile(lastProfileBuildSeconds);
    try {
      context.checkCancelled();
      final result = EvaluationResult.fromShape(profile.shape.cloneShape());
      profile.close();
      pendingSolution = solved;
      pendingProfile = geometry;
      pendingProfileContext = geometry == null ? null : context;
      pendingWorkplane = plane;
      return result;
    } catch (error:Exception) {
      profile.close();
      throw error;
    }
  }

  // ---- External geometry ----------------------------------------------------------------------------------

  /** The model geometry linked into the sketch, with its state (copies of the records; the geometry itself is in `sketch()`). */
  public function externals():Array<ExternalGeometry>
    return [for (external in externalList) external.copy()];

  public function external(id:String):Null<ExternalGeometry> {
    for (external in externalList) {
      if (external.id == id)
        return external.copy();
    }
    return null;
  }

  /**
    Projects a model edge (a subshape of `source`'s result, found now) onto the sketch plane as geometry that follows the model.
    `mode` is "reference" (construction geometry) or "defining" (part of profiles). Returns the external's id; its points and
    entity are named from it (`x0`, `x0.a`, `x0.b`, …). One undoable change.
   */
  public function addExternalEdge(source:Feature, edge:Shape, mode:String = "reference"):String
    return addExternal("edge", source, edge, mode, 0);

  public function addExternalVertex(source:Feature, vertex:Shape, mode:String = "reference"):String
    return addExternal("vertex", source, vertex, mode, 0);

  /** The model's origin as a fixed point in the sketch. */
  public function addModelOrigin(mode:String = "reference"):String
    return addExternal("origin", null, null, mode, 0);

  /** The model's x, y or z axis (0, 1, 2) as a fixed line through the projected origin. */
  public function addModelAxis(axis:Int, mode:String = "reference"):String
    return addExternal("axis", null, null, mode, axis);

  private function addExternal(kind:String, source:Null<Feature>, element:Null<Shape>, mode:String, axis:Int):String {
    final ids = addExternals([ExternalRequest(kind, source, element, axis)], mode, "");
    return ids[0];
  }

  /**
    A model face's whole outline as one item: every edge of `face` (a subshape of `source`'s result) that lies in or across the
    sketch plane becomes an external, and they share a group id, which is what is returned. Mode, breaking the link and removal take
    that id and act on every edge; the edges are still ordinary geometry, each followed on its own. Edges square to the plane
    (they would project to points) are left out. One undoable change.
   */
  public function addExternalFaceOutline(source:Feature, face:Shape, mode:String = "reference"):String {
    if (document == null)
      throw "external geometry requires an attached document feature";
    final factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw "unsupported sketch length unit: " + authored.units;
    final plane = workplane();
    return ExternalProjection.withOutline(face, plane, factor, edges -> {
      final requests = [for (edge in edges) ExternalRequest("edge", source, edge, 0)];
      final group = freshExternalId(externalList, authored, "g");
      addExternals(requests, mode, group);
      return group;
    });
  }

  private function addExternals(requests:Array<ExternalRequest>, mode:String, group:String):Array<String> {
    final doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    if (mode != "reference" && mode != "defining")
      throw "external geometry is \"reference\" or \"defining\", not " + mode;
    final plane = workplane();
    final factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw "unsupported sketch length unit: " + authored.units;
    final before = authored.copy();
    final beforeExternals = externalList.copy();
    final after = authored.copy();
    final next = externalList.copy();
    final ids:Array<String> = [];
    for (request in requests) {
      final reqElement = request.element;
      final projected = switch request.kind {
        case "edge": ExternalProjection.edge(reqElement
          ?? throw ParametricError("edge projection requires an element"), plane, factor);
        case "vertex": ExternalProjection.vertex(reqElement
          ?? throw ParametricError("vertex projection requires an element"), plane, factor);
        case "origin": ExternalProjection.origin(plane, factor);
        default: ExternalProjection.axis(plane, factor, request.axis);
      };
      final id = freshExternalId(next, after, "x");
      final external = ExternalGeometry(id, request.kind, projected.shape, request.source, mode, {
        axis: request.axis,
        group: group
      });
      final reqSource = request.source;
      if (reqElement != null && reqSource != null)
        external.reference = TopologyReference.fromShape(this, reqElement.cloneShape(), reqSource);
      ExternalProjection.build(external, projected, after);
      next.push(external);
      ids.push(id);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
    return ids;
  }

  /** The externals an id stands for: every edge of an outline when it is a group id, otherwise the one external. */
  private function membersOf(id:String):Array<ExternalGeometry> {
    final members = [for (external in externalList) if (external.group == id) external];
    return members.length > 0 ? members : [externalList[externalIndex(id)]];
  }

  /** Switches an external between "reference" (construction) and "defining" (part of profiles), as one undoable change. */
  public function setExternalMode(id:String, mode:String):Void {
    final doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    if (mode != "reference" && mode != "defining")
      throw "external geometry is \"reference\" or \"defining\", not " + mode;
    final members = membersOf(id);
    final before = authored.copy();
    final beforeExternals = externalList.copy();
    final after = authored.copy();
    final next = externalList.copy();
    for (member in members) {
      for (entity in authored.entities()) {
        if (entity.id == member.id)
          after.replaceEntity(entity.asConstruction(mode == "reference"));
      }
      final found = externalIndex(member.id);
      final changed = next[found].copy();
      changed.mode = mode;
      next[found] = changed;
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /**
    Cuts the link to the model: the geometry stays where it is, as ordinary fixed geometry (its hidden constraints become
    visible ones), and no longer follows the model. One undoable change.
   */
  public function breakExternalLink(id:String):Void {
    final doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    final members = membersOf(id);
    final before = authored.copy();
    final beforeExternals = externalList.copy();
    final after = authored.copy();
    final next = externalList.copy();
    for (external in members) {
      for (constraintId in external.constraintIds()) {
        for (constraint in authored.constraints()) {
          if (constraint.id == constraintId) {
            after.removeConstraint(constraintId);
            final cursor = std.text.TextCursor(constraintId);
            for (_ in 0...4) {
              if (cursor.advance() < 0) break;
            }
            after.addConstraint(SketchConstraint.raw(constraintId.slice(cursor.index()), constraint.kind,
              constraint.first, constraint.second, constraint.third, constraint.value));
          }
        }
      }
      next.splice(externalIndexIn(next, external.id), 1);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /** Removes an external and its geometry; refused (and nothing changed) while a constraint of the user's still names it. */
  public function removeExternal(id:String):Void {
    final doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    final members = membersOf(id);
    final before = authored.copy();
    final beforeExternals = externalList.copy();
    final after = authored.copy();
    final next = externalList.copy();
    for (external in members) {
      for (constraintId in external.constraintIds())
        after.removeConstraint(constraintId);
      final entity = external.entityId();
      if (entity != null)
        after.removeEntity(entity);
      for (pointId in external.pointIds())
        after.removePoint(pointId);
      next.splice(externalIndexIn(next, external.id), 1);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /** Points a dangling external at another element of the source, one of `externalCandidates`, or one the user picked (see `TopologyReference.retarget`). */
  public function retargetExternal(id:String, replacement:TopologyFingerprint):Void {
    final reference = externalList[externalIndex(id)].reference;
    if (reference == null)
      throw "that external has no link to the model";
    reference.retarget(replacement);
  }

  /** What a dangling external could mean, best first (empty when the model element is simply gone). */
  public function externalCandidates(id:String):ReadonlyArray<TopologyFingerprint> {
    final reference = externalList[externalIndex(id)].reference;
    return reference?.candidates() ?? [];
  }

  /** Replaces the list of externals, linking those that are new to the model and unlinking those that went (undo and redo). */
  public function restoreExternals(next:Array<ExternalGeometry>):Void {
    for (old in externalList) {
      if (!hasExternal(next, old.id))
        old.detach();
    }
    for (added in next) {
      if (document != null)
        added.attach(this);
    }
    externalList = next.copy();
    markDirty();
  }

  private static function hasExternal(list:Array<ExternalGeometry>, id:String):Bool {
    for (external in list) {
      if (external.id == id)
        return true;
    }
    return false;
  }

  private function externalIndex(id:String):Int
    return externalIndexIn(externalList, id);

  private static function externalIndexIn(list:Array<ExternalGeometry>, id:String):Int {
    for (index in 0...list.length) {
      if (list[index].id == id)
        return index;
    }
    throw "no external geometry named " + id;
  }

  private function freshExternalId(externals:Array<ExternalGeometry>, sketch:ConstrainedSketch, prefix:String):String {
    var number = 0;
    final taken = function(id:String):Bool {
      for (external in externals) {
        if (external.id == id || external.group == id)
          return true;
      }
      for (point in sketch.viewPoints()) {
        if (point.id == id || point.id.startsWith(id + "."))
          return true;
      }
      for (entity in sketch.viewEntities()) {
        if (entity.id == id)
          return true;
      }
      return false;
    };
    while (taken(prefix + number))
      number++;
    return prefix + number;
  }

  /** Finds each external in the model again and moves its geometry in `candidate` to match; an external that cannot be found keeps its last geometry and is marked dangling. */
  private function refreshExternals(context:EvaluationContext, plane:Plane, candidate:ConstrainedSketch):Void {
    pendingExternals = [];
    final factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      return;
    for (external in externalList) {
      var projected:Null<ProjectedCurve> = null;
      try {
        var found:ProjectedCurve;
        switch external.kind {
          case "origin": found = ExternalProjection.origin(plane, factor);
          case "axis": found = ExternalProjection.axis(plane, factor, external.axis);
          default:
            final reference = external.reference;
            final source = external.source;
            if (reference == null || source == null)
              throw ParametricError("the link to the model is detached");
            final element = reference.resolveFor(context.shape(source));
            defer element.close();
            found = external.kind == "vertex" ? ExternalProjection.vertex(element, plane,
              factor) : ExternalProjection.edge(element, plane, factor);
        }
        if (found.shape != external.shape)
          throw ParametricError("the model element is now a " + found.shape + ", not a " + external.shape);
        projected = found;
        external.state = "linked";
        external.message = "";
      } catch (error:Exception) {
        if ((error is EvaluationCancelled))
          throw error;
        external.state = "dangling";
        external.message = '$error';
        projected = null;
      }
      final linked = projected;
      if (linked != null) {
        ExternalProjection.refresh(external, linked, candidate);
        pendingExternals.push(ExternalRefresh(external, linked));
      }
    }
  }

  /** The face of the chosen regions; an error naming what the sketch has now when one of them is gone. */
  private function regionProfile(candidate:ConstrainedSketch, solved:SolvedSketch,
      names:Array<String>):materia.cad.modeling.Sketch {
    final geometry = SketchGeometry.build(candidate, solved);
    var regions:ReadonlyArray<SketchRegion>;
    {
      defer geometry.close();
      regions = geometry.regions();
    }
    final chosen:Array<SketchRegion> = [];
    for (name in names) {
      var found:Null<SketchRegion> = null;
      for (region in regions) {
        if (region.name == name)
          found = region;
      }
      final matched = found;
      if (matched == null) {
        throw ParametricError("sketch region " + name + " no longer exists; the sketch has "
          + [for (region in regions) region.name].join(", "));
      }
      chosen.push(matched);
    }
    return SketchProfile.fromRegions(candidate, solved, chosen);
  }

  override public function commitEvaluation():Void {
    // What was projected becomes the sketch's own record of where the geometry last was.
    for (refresh in pendingExternals)
      ExternalProjection.refresh(refresh.external, refresh.projected, authored);
    pendingExternals = [];
    if (pendingSolution == null)
      return;
    committedSolution = pendingSolution;
    committedProfile = pendingProfile;
    committedWorkplane = pendingWorkplane;
    lastDiagnostic = pendingSolution.diagnostic;
    lastAttemptDiagnostic = null;
    pendingSolution = null;
    pendingProfile = null;
    pendingProfileContext = null;
    pendingWorkplane = null;
  }

  override public function discardEvaluation():Void {
    pendingExternals = [];
    pendingSolution = null;
    pendingProfile = null;
    pendingProfileContext = null;
    pendingWorkplane = null;
  }

  private static function isDimensional(kind:String):Bool {
    return SketchConstraint.isDimension(kind);
  }

  private static function toCanonicalDimension(sketch:ConstrainedSketch, kind:String, value:Float):Float {
    return kind == "angle" ? value : UnitConversion.toCanonical(value, ParameterKind.Length, sketch.units);
  }

  private static function fromCanonicalDimension(sketch:ConstrainedSketch, kind:String, value:Float):Float {
    return kind == "angle" ? value : UnitConversion.fromCanonical(value, ParameterKind.Length, sketch.units);
  }
}

/** An external and where the model puts it now, held until the evaluation is committed. */
private class ExternalRequest {

  public function new(public final kind:String, public final source:Null<Feature>, public final element:Null<Shape>,
      public final axis:Int) {}
}

private class ExternalRefresh {

  public function new(public final external:ExternalGeometry, public final projected:ProjectedCurve) {}
}
