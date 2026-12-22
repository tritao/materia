package cadkit.parametric.features;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationCancelled;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyReference;
import cadkit.parametric.TopologyResolver;
import cadkit.parametric.UnitConversion;
import cadkit.parametric.features.ExternalProjection.ProjectedCurve;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.ProfileGeometry;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.SketchRegion;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolveDiagnostic;
import cadkit.sketch.SolvedSketch;
import spatialkit.LengthUnit;

/** Serializable document feature backed by an authored constrained sketch. */
class ConstrainedSketchFeature extends Feature {
  private var authored:ConstrainedSketch;
  private final dimensionSlots:Map<String, Parameter>;
  private final dimensionKinds:Map<String, String>;
  private final retiredDimensionSlots:Map<String, Parameter>;
  private final retiredDimensionKinds:Map<String, String>;
  public var lastDiagnostic(default, null):Null<SolveDiagnostic>;
  public var lastAttemptDiagnostic(default, null):Null<SolveDiagnostic>;
  public var lastSolveSeconds(default, null):Float;
  public var lastProfileBuildSeconds(default, null):Float;
  private var committedSolution:Null<SolvedSketch>;
  private var pendingSolution:Null<SolvedSketch>;
  private var committedProfile:Null<ProfileGeometry>;
  private var pendingProfile:Null<ProfileGeometry>;
  private var pendingProfileContext:Null<EvaluationContext>;
  public var support(default, null):Null<Feature>;
  public var supportSelection(default, null):Null<SelectionRecipe>;
  public var supportXDirection(default, null):Null<Vector>;
  public var supportOffset(default, null):Float;
  public var supportFlipped(default, null):Bool;
  /** The regions this feature takes from the sketch, by name; null means the default (see `selectedRegions`). */
  private var regionNames:Null<Array<String>> = null;
  /** Model geometry linked into the sketch (see `ExternalGeometry`). */
  private var externalList:Array<ExternalGeometry> = [];
  private var pendingExternals:Array<ExternalRefresh> = [];
  public var supportFaceReference(default, null):Null<TopologyReference>;
  private var pendingSupportFace:Null<Shape>;
  private var pendingSupportFaceFingerprint:Null<TopologyFingerprint>;

  public function new(authored:ConstrainedSketch, ?support:Feature, ?supportSelection:SelectionRecipe,
      ?supportXDirection:Vector,
      supportOffset:Float = 0, supportFlipped:Bool = false, ?supportFace:Shape,
      ?savedSupportFaceFingerprint:TopologyFingerprint) {
    super();
    this.authored = authored.copy();
    dimensionSlots = new Map();
    dimensionKinds = new Map();
    retiredDimensionSlots = new Map();
    retiredDimensionKinds = new Map();
    lastDiagnostic = null;
    lastAttemptDiagnostic = null;
    lastSolveSeconds = 0;
    lastProfileBuildSeconds = 0;
    committedSolution = null;
    pendingSolution = null;
    committedProfile = null;
    pendingProfile = null;
    pendingProfileContext = null;
    this.support = support;
    this.supportSelection = supportSelection;
    this.supportXDirection = supportXDirection;
    this.supportOffset = supportOffset;
    this.supportFlipped = supportFlipped;
    var hasFaceReference = supportFace != null || savedSupportFaceFingerprint != null;
    if ((support == null && (supportSelection != null || hasFaceReference || supportXDirection != null))
      || (support != null && (supportXDirection == null || (supportSelection == null && !hasFaceReference)))
      || (supportFace != null && savedSupportFaceFingerprint != null))
      throw "attached constrained sketches require a support face selection and an X direction";
    if (hasFaceReference && supportSelection != null && (supportSelection.kind != "face"
      || supportSelection.geometry != "plane" || supportSelection.expectedCount != 1))
      throw "face-reference fallback must select exactly one planar face";
    pendingSupportFace = supportFace == null ? null : supportFace.cloneShape();
    pendingSupportFaceFingerprint = savedSupportFaceFingerprint;
    supportFaceReference = null;
    for (constraint in authored.constraints())
      if (isDimensional(constraint.kind) && !constraint.reference) {
        dimensionSlots.set(constraint.id, new Parameter(this, "constraint." + constraint.id,
          toCanonicalDimension(authored, constraint.kind, constraint.value),
          SketchConstraint.mustBePositive(constraint.kind) ? 0 : -1e300, false, 1e300,
          constraint.kind == "angle" ? ParameterKind.Angle : ParameterKind.Length));
        dimensionKinds.set(constraint.id, constraint.kind);
      }
  }

  /**
		The names of the regions the feature takes (see `SketchRegionNames`), or null for the default: every closed loop, with
		nested loops as holes, and an error where curves overlap. A list lets curves overlap, and takes exactly those regions.
	*/
  public function selectedRegions():Null<Array<String>>
    return regionNames == null ? null : regionNames.copy();

  /** Chooses the regions as one undoable document change; null returns to the default. */
  public function selectRegions(names:Null<Array<String>>):Void {
    var doc = document;
    if (doc == null)
      throw "choosing regions requires an attached document feature";
    var before = selectedRegions();
    restoreRegionSelection(names);
    doc.recordDocumentChange(new ConstrainedSketchRegionsChange(this, before, names));
  }

  public function restoreRegionSelection(names:Null<Array<String>>):Void {
    regionNames = names == null ? null : names.copy();
    markDirty();
  }

  /**
		The regions of the sketch as it is now, named: what `selectRegions` can choose from. They come from the last
		solution that solved when there is one, and from solving the current sketch otherwise, so they can be listed before
		anything has been chosen (or evaluated). Empty when the sketch does not solve.
	*/
  public function availableRegions():Array<SketchRegion> {
    var solved = committedSolution;
    var solvedFrom = authored;
    if (solved == null) {
      var candidate = new ConstrainedSketch(Plane.XY(), authored.units, authored.settings);
      for (point in authored.points())
        candidate.addPoint(point);
      for (entity in authored.entities())
        candidate.addEntity(entity);
      for (constraint in authored.constraints()) {
        var slot = dimensionSlots.get(constraint.id);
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
    var geometry = SketchGeometry.build(solvedFrom, cast solved);
    try {
      var found = geometry.regions();
      geometry.close();
      return found;
    } catch (error:Dynamic) {
      geometry.close();
      throw error;
    }
  }

  public function sketch():ConstrainedSketch {
    return authored.copy();
  }

  /** Exact regions matching this context's profile, including staged parameter and support edits. */
  public function profileForEvaluation(context:EvaluationContext):ProfileGeometry {
    if (context.owner() != document) throw new ParametricError("sketch profile belongs to another document");
    context.shape(this);
    if (pendingProfileContext == context && pendingProfile != null) return pendingProfile;
    if (committedProfile == null) throw new ParametricError("sketch profile has not been evaluated");
    return committedProfile;
  }

  /** Resolve the world workplane currently used to evaluate this sketch. */
  public function workplane():Plane {
    var supportFeature = support;
    if (supportFeature == null)
      return authored.plane;
    var supportShape = supportFeature.currentShape();
    if (supportShape == null)
      throw new ParametricError("attached sketch support has no evaluated shape");
    var xDir = supportXDirection;
    if (xDir == null)
      throw new ParametricError("attached sketch has no support X direction");
    var faceRef = supportFaceReference;
    if (faceRef == null) {
      var selection = supportSelection;
      if (selection == null)
        throw new ParametricError("attached sketch has no selected support face");
      return FaceWorkplane.resolve(supportShape, selection, xDir,
        supportOffset, supportFlipped);
    }
    var face = faceRef.resolveFor(supportShape);
    try {
      var result = FaceWorkplane.fromFace(face, xDir, supportOffset, supportFlipped);
      face.close();
      return result;
    } catch (error:Dynamic) {
      face.close();
      throw error;
    }
  }

  /** Resolve an explicitly picked planar face on this sketch's support feature. */
  public function resolveSupportFace(fingerprint:TopologyFingerprint):Shape {
    if (support == null || supportFaceReference == null)
      throw new ParametricError("constrained sketch has no repairable support face");
    if (fingerprint == null || fingerprint.kind != CadKit.ShapeKind.Face
      || fingerprint.surfaceKind != CadKit.SurfaceKind.Plane)
      throw new ParametricError("replacement support must be a planar face");
    var source = support.currentShape();
    if (source == null)
      throw new ParametricError("support feature has no evaluated shape");
    var resolution = TopologyResolver.resolve(source, fingerprint, CadKit.ShapeKind.Face);
    if (resolution.state != ReferenceState.Resolved)
      throw new ParametricError("selected face does not uniquely match a face on the sketch support",
        resolution.state);
    var face = source.subshape(CadKit.ShapeKind.Face, resolution.index);
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) {
      face.close();
      throw new ParametricError("replacement support must be a planar face");
    }
    return face;
  }

  /** Apply a user-confirmed support-face replacement as one document change. */
  public function repairSupportFace(fingerprint:TopologyFingerprint):Void {
    var doc = document;
    if (doc == null)
      throw new ParametricError("support-face repair requires an attached feature");
    var reference = supportFaceReference;
    if (reference == null)
      throw new ParametricError("constrained sketch has no support-face reference");
    var replacement = resolveSupportFace(fingerprint);
    var beforeFingerprint = reference.fingerprintData();
    var beforeState = reference.state;
    var afterFingerprint = TopologyFingerprint.capture(replacement);
    try {
      reference.rebind(replacement);
      markDirty();
      doc.recordDocumentChange(new ConstrainedSketchSupportFaceChange(this, beforeFingerprint, beforeState,
        afterFingerprint));
    } catch (error:Dynamic) {
      replacement.close();
      throw error;
    }
    replacement.close();
  }

  /** Restore one side of a support-face change without recording nested history. */
  public function restoreSupportFaceReference(fingerprint:TopologyFingerprint, state:ReferenceState):Void {
    var reference = supportFaceReference;
    if (reference == null)
      throw new ParametricError("constrained sketch has no support-face reference");
    var replacement:Null<Shape> = null;
    if (state == ReferenceState.Resolved || state == ReferenceState.Remapped)
      replacement = resolveSupportFace(fingerprint);
    try {
      reference.restore(replacement, fingerprint, state);
    } catch (error:Dynamic) {
      if (replacement != null)
        replacement.close();
      throw error;
    }
    if (replacement != null)
      replacement.close();
    markDirty();
  }

  // ---- Placement ------------------------------------------------------------------------------------------

  /** Where the sketch lies now (see `ConstrainedSketchPlacement`). */
  public function placement():ConstrainedSketchPlacement {
    var reference = supportFaceReference;
    var face = reference != null ? reference.fingerprintData() : pendingSupportFaceFingerprint;
    if (face == null && pendingSupportFace != null)
      face = TopologyFingerprint.capture(pendingSupportFace);
    return new ConstrainedSketchPlacement(support, supportSelection, supportXDirection, supportOffset, supportFlipped,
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
    var doc = document;
    if (doc == null)
      throw new ParametricError("reorienting requires an attached document feature");
    if (face.kind() != CadKit.ShapeKind.Face || face.surfaceKind() != CadKit.SurfaceKind.Plane)
      throw new ParametricError("a sketch can only be placed on a planar face");
    if (source == this || dependsOn(source, this))
      throw new ParametricError("a sketch cannot be placed on a face that depends on it");
    var before = placement();
    var x = xDirection;
    if (x == null) {
      try
        x = workplane().xDirection
      catch (_:ParametricError)
        x = authored.plane.xDirection
      catch (_:cadkit.CadKitError)
        x = authored.plane.xDirection;
    }
    var fingerprint = TopologyFingerprint.capture(face);
    // Refuses a face the x direction cannot lie in, before anything changes.
    cadkit.sketch.FaceWorkplane.fromFace(face, cast x, offset, flipped);
    var after = new ConstrainedSketchPlacement(source, null, x, offset, flipped, fingerprint, authored.plane);
    restorePlacement(after);
    doc.recordDocumentChange(new ConstrainedSketchPlacementChange(this, before, after));
  }

  /** Freezes the sketch on the plane it lies on now, with no link to the model (its geometry does not move). One undoable change. */
  public function detachPlacement():Void {
    var doc = document;
    if (doc == null)
      throw new ParametricError("detaching requires an attached document feature");
    if (support == null)
      return;
    var before = placement();
    var after = new ConstrainedSketchPlacement(null, null, null, 0, false, null, workplane());
    restorePlacement(after);
    doc.recordDocumentChange(new ConstrainedSketchPlacementChange(this, before, after));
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
    if (support != null && next.face != null && document != null)
      supportFaceReference = TopologyReference.fromFingerprint(this, CadKit.ShapeKind.Face, next.face, support,
        supportSelection);
    markDirty();
  }

  private static function dependsOn(feature:Feature, target:Feature):Bool {
    for (dependency in feature.dependencyFeatures())
      if (dependency == target || dependsOn(dependency, target))
        return true;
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
    var doc = document;
    if (doc == null)
      throw "constrained sketch edits require an attached document feature";
    if (sketch == null)
      throw "replacement sketch must not be null";
    var before = authored.copy();
    var after = sketch.copy();
    validateReferences(after);
    restoreSketch(after);
    doc.recordDocumentChange(new ConstrainedSketchChange(this, before, after.copy()));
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

  private function edit(change:ConstrainedSketch->Void):Void {
    var doc = document;
    if (doc == null)
      throw "constrained sketch edits require an attached document feature";
    var before = authored.copy();
    var after = authored.copy();
    change(after);
    validateReferences(after);
    restoreSketch(after);
    doc.recordDocumentChange(new ConstrainedSketchChange(this, before, after.copy()));
  }

  public function restoreSketch(snapshot:ConstrainedSketch):Void {
    var next = snapshot.copy();
    validateReferences(next);
    reconcileDimensionSlots(next);
    authored = next;
    markDirty();
  }

  private function reconcileDimensionSlots(next:ConstrainedSketch):Void {
    var required:Map<String, SketchConstraint> = new Map();
    // Reference dimensions are measured, not parameters.
    for (constraint in next.constraints())
      if (isDimensional(constraint.kind) && !constraint.reference)
        required.set(constraint.id, constraint);

    var removedIds:Array<String> = [];
    for (id in dimensionSlots.keys()) {
      if (required.exists(id))
        continue;
      var slot = dimensionSlots.get(id);
      removedIds.push(id);
      if (document != null)
        for (named in document.namedParameters())
          if (named.contains(slot))
            throw new ParametricError("cannot remove dimensional constraint " + id + " while named parameter "
              + named.name + " is bound; unbind the parameter first");
    }
    for (id in required.keys()) {
      var constraint = required.get(id);
      var existingKind = dimensionKinds.get(id);
      if (existingKind == null)
        existingKind = retiredDimensionKinds.get(id);
      if (existingKind != null && existingKind != constraint.kind)
        throw new ParametricError("cannot change the kind of a dimensional constraint while preserving its parameter: "
          + id);
    }

    for (id in removedIds) {
      var slot = dimensionSlots.get(id);
      var kind = dimensionKinds.get(id);
      if (slot != null) {
        retiredDimensionSlots.set(id, slot);
        unregisterParameter(slot);
      }
      if (kind != null)
        retiredDimensionKinds.set(id, kind);
      dimensionSlots.remove(id);
      dimensionKinds.remove(id);
    }

    for (id in required.keys()) {
      var constraint = required.get(id);
      if (!dimensionSlots.exists(id)) {
        var slot = retiredDimensionSlots.get(id);
        if (slot != null) {
          retiredDimensionSlots.remove(id);
          retiredDimensionKinds.remove(id);
          registerParameter(slot);
          restoreDimensionValue(slot, toCanonicalDimension(next, constraint.kind, constraint.value));
        } else {
          slot = new Parameter(this, "constraint." + id,
            toCanonicalDimension(next, constraint.kind, constraint.value),
            SketchConstraint.mustBePositive(constraint.kind) ? 0 : -1e300, false, 1e300,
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
    if (document != null)
      document.recordParameterChange(parameter, oldValue);
    markDirty();
  }

  override public function parameterRestored(parameter:Parameter):Void {
    synchronizeAuthoredDimension(parameter);
    markDirty();
  }

  private function synchronizeAuthoredDimension(parameter:Parameter):Void {
    for (id in dimensionSlots.keys()) {
      if (dimensionSlots.get(id) != parameter)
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
    var pointIds:Map<String, Bool> = new Map();
    var entityIds:Map<String, Bool> = new Map();
    for (point in sketch.points())
      pointIds.set(point.id, true);
    for (entity in sketch.entities()) {
      if (!pointIds.exists(entity.first)
        || (entity.kind == "line" && (entity.second == null || !pointIds.exists(entity.second))))
        throw "entity references a missing point: " + entity.id;
      entityIds.set(entity.id, true);
    }
    for (constraint in sketch.constraints()) {
      var firstIsPoint = SketchConstraint.referencesPoint(constraint.kind, 0);
      if (firstIsPoint ? !pointIds.exists(constraint.first) : !entityIds.exists(constraint.first))
        throw "constraint references a missing object: " + constraint.id;
      if (constraint.second != null) {
        var secondIsPoint = SketchConstraint.referencesPoint(constraint.kind, 1);
        if (secondIsPoint ? !pointIds.exists(constraint.second) : !entityIds.exists(constraint.second))
          throw "constraint references a missing object: " + constraint.id;
      }
      if (constraint.third != null
        && !(SketchConstraint.referencesPoint(constraint.kind, 2) ? pointIds : entityIds).exists(constraint.third))
        throw "constraint references a missing object: " + constraint.id;
    }
  }

  public function dimension(constraintId:String):Parameter {
    var value = dimensionSlots.get(constraintId);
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

  override public function dependencyFeatures():Array<Feature> {
    var result:Array<Feature> = support == null ? [] : [support];
    for (external in externalList) {
      var source = external.source;
      if (source != null && result.indexOf(source) < 0)
        result.push(source);
    }
    return result;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var plane = authored.plane;
    var supportFeature = support;
    if (supportFeature != null) {
      var xDir = supportXDirection;
      if (xDir == null)
        throw new ParametricError("attached sketch has no support X direction");
      var faceRef = supportFaceReference;
      var selection = supportSelection;
      if (faceRef != null) {
        var selectedFace = faceRef.resolveFor(context.shape(supportFeature));
        try {
          plane = FaceWorkplane.fromFace(selectedFace, xDir, supportOffset, supportFlipped);
          selectedFace.close();
        } catch (error:Dynamic) {
          selectedFace.close();
          throw error;
        }
      } else if (selection != null) {
        plane = FaceWorkplane.resolve(context.shape(supportFeature), selection, xDir,
          supportOffset, supportFlipped);
      } else {
        throw new ParametricError("attached sketch has no selected support face");
      }
    }
    var candidate = new ConstrainedSketch(plane, authored.units, authored.settings);
    for (point in authored.points())
      candidate.addPoint(point);
    for (entity in authored.entities())
      candidate.addEntity(entity);
    for (constraint in authored.constraints()) {
      var slot = dimensionSlots.get(constraint.id);
      var value = slot == null ? constraint.value : fromCanonicalDimension(authored, constraint.kind, slot.value);
      candidate.addConstraint(constraint.withValue(value));
    }
    refreshExternals(context, plane, candidate);
    var solved:SolvedSketch;
    var solveStarted = std.time.Clock.unixTime();
    try {
      solved = candidate.solve(committedSolution, () -> context.isCancelled());
    } catch (error:Dynamic) {
      lastSolveSeconds = std.time.Clock.unixTime() - solveStarted;
      context.recordSketchSolve(lastSolveSeconds);
      if (Std.isOfType(error, SketchSolveError)) {
        var solveError:SketchSolveError = cast error;
        lastAttemptDiagnostic = solveError.diagnostic;
      }
      throw error;
    }
    lastSolveSeconds = std.time.Clock.unixTime() - solveStarted;
    context.recordSketchSolve(lastSolveSeconds);
    context.checkCancelled();
    var profileStarted = std.time.Clock.unixTime();
    var profile:cadkit.modeling.Sketch;
    var geometry:Null<ProfileGeometry> = null;
    try {
      if (regionNames != null) {
        profile = regionProfile(candidate, solved, regionNames);
      } else {
        var hasHigherCurve = false;
        for (entity in candidate.viewEntities())
          if (!entity.construction && (entity.kind == "ellipse" || entity.kind == "ellipseArc"
            || entity.kind == "spline" || entity.kind == "conic")) {
            hasHigherCurve = true;
            break;
          }
        if (hasHigherCurve) {
          profile = SketchProfile.build(candidate, solved);
        } else {
          geometry = SketchProfile.geometry(candidate, solved);
          profile = geometry.build();
        }
      }
    } catch (error:Dynamic) {
      lastProfileBuildSeconds = std.time.Clock.unixTime() - profileStarted;
      context.recordSketchProfile(lastProfileBuildSeconds);
      throw error;
    }
    lastProfileBuildSeconds = std.time.Clock.unixTime() - profileStarted;
    context.recordSketchProfile(lastProfileBuildSeconds);
    try {
      context.checkCancelled();
      var result = EvaluationResult.fromShape(profile.shape.cloneShape());
      profile.close();
      pendingSolution = solved;
      pendingProfile = geometry;
      pendingProfileContext = geometry == null ? null : context;
      return result;
    } catch (error:Dynamic) {
      profile.close();
      throw error;
    }
  }

  // ---- External geometry ----------------------------------------------------------------------------------

  /** The model geometry linked into the sketch, with its state (copies of the records; the geometry itself is in `sketch()`). */
  public function externals():Array<ExternalGeometry>
    return [for (external in externalList) external.copy()];

  public function external(id:String):Null<ExternalGeometry> {
    for (external in externalList)
      if (external.id == id)
        return external.copy();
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
    var ids = addExternals([new ExternalRequest(kind, source, element, axis)], mode, "");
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
    var factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw "unsupported sketch length unit: " + authored.units;
    var plane = workplane();
    var requests:Array<ExternalRequest> = [];
    for (index in 0...face.subshapeCount(CadKit.ShapeKind.Edge)) {
      var edge = face.subshape(CadKit.ShapeKind.Edge, index);
      if (ExternalProjection.perpendicular(edge, plane, factor))
        continue;
      requests.push(new ExternalRequest("edge", source, edge, 0));
    }
    if (requests.length == 0)
      throw new ParametricError("the face has no edge that shows in the sketch plane");
    var group = freshExternalId(externalList, authored, "g");
    addExternals(requests, mode, group);
    return group;
  }

  private function addExternals(requests:Array<ExternalRequest>, mode:String, group:String):Array<String> {
    var doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    if (mode != "reference" && mode != "defining")
      throw "external geometry is \"reference\" or \"defining\", not " + mode;
    var plane = workplane();
    var factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      throw "unsupported sketch length unit: " + authored.units;
    var before = authored.copy(), beforeExternals = externalList.copy();
    var after = authored.copy();
    var next = externalList.copy();
    var ids:Array<String> = [];
    for (request in requests) {
      var projected = switch request.kind {
        case "edge": ExternalProjection.edge(cast request.element, plane, factor);
        case "vertex": ExternalProjection.vertex(cast request.element, plane, factor);
        case "origin": ExternalProjection.origin(plane, factor);
        default: ExternalProjection.axis(plane, factor, request.axis);
      };
      var id = freshExternalId(next, after, "x");
      var external = new ExternalGeometry(id, request.kind, projected.shape, request.source, mode, request.axis, null,
        group);
      if (request.element != null && request.source != null)
        external.reference = TopologyReference.fromShape(this, request.element.cloneShape(), cast request.source);
      ExternalProjection.build(external, projected, after);
      next.push(external);
      ids.push(id);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(new ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
    return ids;
  }

  /** The externals an id stands for: every edge of an outline when it is a group id, otherwise the one external. */
  private function membersOf(id:String):Array<ExternalGeometry> {
    var members = [for (external in externalList) if (external.group == id) external];
    return members.length > 0 ? members : [externalList[externalIndex(id)]];
  }

  /** Switches an external between "reference" (construction) and "defining" (part of profiles), as one undoable change. */
  public function setExternalMode(id:String, mode:String):Void {
    var doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    if (mode != "reference" && mode != "defining")
      throw "external geometry is \"reference\" or \"defining\", not " + mode;
    var members = membersOf(id);
    var before = authored.copy(), beforeExternals = externalList.copy();
    var after = authored.copy();
    var next = externalList.copy();
    for (member in members) {
      for (entity in authored.entities())
        if (entity.id == member.id)
          after.replaceEntity(entity.asConstruction(mode == "reference"));
      var found = externalIndex(member.id);
      var changed = next[found].copy();
      changed.mode = mode;
      next[found] = changed;
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(new ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /**
		Cuts the link to the model: the geometry stays where it is, as ordinary fixed geometry (its hidden constraints become
		visible ones), and no longer follows the model. One undoable change.
	*/
  public function breakExternalLink(id:String):Void {
    var doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    var members = membersOf(id);
    var before = authored.copy(), beforeExternals = externalList.copy();
    var after = authored.copy();
    var next = externalList.copy();
    for (external in members) {
      for (constraintId in external.constraintIds())
        for (constraint in authored.constraints())
          if (constraint.id == constraintId) {
            after.removeConstraint(constraintId);
            after.addConstraint(SketchConstraint.raw(constraintId.substr(4), constraint.kind, constraint.first,
              constraint.second, constraint.third, constraint.value));
          }
      next.splice(externalIndexIn(next, external.id), 1);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(new ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /** Removes an external and its geometry; refused (and nothing changed) while a constraint of the user's still names it. */
  public function removeExternal(id:String):Void {
    var doc = document;
    if (doc == null)
      throw "external geometry requires an attached document feature";
    var members = membersOf(id);
    var before = authored.copy(), beforeExternals = externalList.copy();
    var after = authored.copy();
    var next = externalList.copy();
    for (external in members) {
      for (constraintId in external.constraintIds())
        after.removeConstraint(constraintId);
      var entity = external.entityId();
      if (entity != null)
        after.removeEntity(entity);
      for (pointId in external.pointIds())
        after.removePoint(pointId);
      next.splice(externalIndexIn(next, external.id), 1);
    }
    restoreSketch(after);
    restoreExternals(next);
    doc.recordDocumentChange(new ConstrainedSketchExternalChange(this, before, after.copy(), beforeExternals,
      next.copy()));
  }

  /** Points a dangling external at another element of the source, one of `externalCandidates`, or one the user picked (see `TopologyReference.retarget`). */
  public function retargetExternal(id:String, replacement:TopologyFingerprint):Void {
    var reference = externalList[externalIndex(id)].reference;
    if (reference == null)
      throw "that external has no link to the model";
    reference.retarget(replacement);
  }

  /** What a dangling external could mean, best first (empty when the model element is simply gone). */
  public function externalCandidates(id:String):Array<TopologyFingerprint> {
    var reference = externalList[externalIndex(id)].reference;
    return reference == null ? [] : reference.candidates();
  }

  /** Replaces the list of externals, linking those that are new to the model and unlinking those that went (undo and redo). */
  public function restoreExternals(next:Array<ExternalGeometry>):Void {
    for (old in externalList)
      if (!hasExternal(next, old.id))
        old.detach();
    for (added in next)
      if (document != null)
        added.attach(this);
    externalList = next.copy();
    markDirty();
  }

  private static function hasExternal(list:Array<ExternalGeometry>, id:String):Bool {
    for (external in list)
      if (external.id == id)
        return true;
    return false;
  }

  private function externalIndex(id:String):Int
    return externalIndexIn(externalList, id);

  private static function externalIndexIn(list:Array<ExternalGeometry>, id:String):Int {
    for (index in 0...list.length)
      if (list[index].id == id)
        return index;
    throw "no external geometry named " + id;
  }

  private function freshExternalId(externals:Array<ExternalGeometry>, sketch:ConstrainedSketch, prefix:String):String {
    var number = 0;
    var taken = function(id:String):Bool {
      for (external in externals)
        if (external.id == id || external.group == id)
          return true;
      for (point in sketch.viewPoints())
        if (point.id == id || point.id.startsWith(id + "."))
          return true;
      for (entity in sketch.viewEntities())
        if (entity.id == id)
          return true;
      return false;
    };
    while (taken(prefix + number))
      number++;
    return prefix + number;
  }

  /** Finds each external in the model again and moves its geometry in `candidate` to match; an external that cannot be found keeps its last geometry and is marked dangling. */
  private function refreshExternals(context:EvaluationContext, plane:Plane, candidate:ConstrainedSketch):Void {
    pendingExternals = [];
    var factor = LengthUnit.tryMillimetresPerUnit(authored.units);
    if (factor == null)
      return;
    for (external in externalList) {
      var projected:Null<ProjectedCurve> = null;
      try {
        switch external.kind {
          case "origin": projected = ExternalProjection.origin(plane, factor);
          case "axis": projected = ExternalProjection.axis(plane, factor, external.axis);
          default:
            var reference = external.reference, source = external.source;
            if (reference == null || source == null)
              throw new ParametricError("the link to the model is detached");
            var element = reference.resolveFor(context.shape(source));
            try {
              projected = external.kind == "vertex" ? ExternalProjection.vertex(element, plane,
                factor) : ExternalProjection.edge(element, plane, factor);
              element.close();
            } catch (error:Dynamic) {
              element.close();
              throw error;
            }
        }
        var found:ProjectedCurve = cast projected;
        if (found.shape != external.shape)
          throw new ParametricError("the model element is now a " + found.shape + ", not a " + external.shape);
        external.state = "linked";
        external.message = "";
      } catch (error:Dynamic) {
        if (Std.isOfType(error, EvaluationCancelled))
          throw error;
        external.state = "dangling";
        external.message = Std.string(error);
        projected = null;
      }
      if (projected != null) {
        var found:ProjectedCurve = cast projected;
        ExternalProjection.refresh(external, found, candidate);
        pendingExternals.push(new ExternalRefresh(external, found));
      }
    }
  }

  /** The face of the chosen regions; an error naming what the sketch has now when one of them is gone. */
  private function regionProfile(candidate:ConstrainedSketch, solved:SolvedSketch,
      names:Array<String>):cadkit.modeling.Sketch {
    var geometry = SketchGeometry.build(candidate, solved);
    var regions:Array<SketchRegion>;
    try {
      regions = geometry.regions();
      geometry.close();
    } catch (error:Dynamic) {
      geometry.close();
      throw error;
    }
    var chosen:Array<SketchRegion> = [];
    for (name in names) {
      var found:Null<SketchRegion> = null;
      for (region in regions)
        if (region.name == name)
          found = region;
      if (found == null)
        throw new ParametricError("sketch region " + name + " no longer exists; the sketch has "
          + [for (region in regions) region.name].join(", "));
      chosen.push(cast found);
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
    lastDiagnostic = pendingSolution.diagnostic;
    lastAttemptDiagnostic = null;
    pendingSolution = null;
    pendingProfile = null;
    pendingProfileContext = null;
  }

  override public function discardEvaluation():Void {
    pendingExternals = [];
    pendingSolution = null;
    pendingProfile = null;
    pendingProfileContext = null;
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
  public final kind:String;
  public final source:Null<Feature>;
  public final element:Null<Shape>;
  public final axis:Int;

  public function new(kind:String, source:Null<Feature>, element:Null<Shape>, axis:Int) {
    this.kind = kind;
    this.source = source;
    this.element = element;
    this.axis = axis;
  }
}

private class ExternalRefresh {
  public final external:ExternalGeometry;
  public final projected:ProjectedCurve;

  public function new(external:ExternalGeometry, projected:ProjectedCurve) {
    this.external = external;
    this.projected = projected;
  }
}
