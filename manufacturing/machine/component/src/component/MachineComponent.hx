package materia.machine.component;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.InertiaTensor;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.MassProperties.MassSource;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyMap;

/** Geometry generator, named connector frames, and a BOM line for one machine part.
 * `geometry()` returns a new owned Part in the component's CAD frame; the caller closes it.
 */
import materia.machine.component.PartRecordings.RecordedHistory;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import std.collections.ReadonlyArray;

class MachineComponent {
  final facetList:Array<ComponentFacet> = [];

  /** The typed facts this part states about itself; look one kind up with its class's `of`. */
  public function facets():ReadonlyArray<ComponentFacet> return facetList;

  public function coupling():Null<CouplingFacet> return CouplingFacet.of(this);

  /** Typed electrical endpoints, absent on unrelated components. */
  public function motorDrive():Null<materia.machine.contracts.MotorDrive> return null;
  public function axisMotor():Null<materia.machine.contracts.AxisMotor> return null;
  /** The flange this part bolts to a host with, when it has one; a motor's is its axis motor flange. */
  public function mountingFace():Null<MountingFace> {
    final motor = axisMotor();
    if (motor == null) return null;
    final found = motor;
    return MountingFace(found.flange.face,
      found.flange.face,
      depth -> found.mountingHoles(depth),
      null,
      found.tappedHostHoles());
  }
  /**
   * The faces where this part is bolted to another, with the holes they know (see `BoltedFace`). `JointFasteners` derives
   * the fasteners of every pair of faces that meet in an assembly; a part with none is never fastened by derivation.
   */
  public function fasteningFaces():Array<BoltedFace> return [];
  /** The faces where this part is located to another by dowel pins (see `PinnedFace`); `JointFasteners` derives the pins. */
  public function pinnedFaces():Array<materia.machine.component.BoltedFace.PinnedFace> return [];

  /** The shoulders or keys that locate this part against a thrust in both directions (see `LocatingKey`); `JointSlip` counts them for the joint of the face they name. */
  public function locatingKeys():Array<materia.machine.component.BoltedFace.LocatingKey> return [];

  var machining:Array<materia.cad.parametric.HoleSpec> = [];

  /**
   * Whether this part cuts the holes `JointFasteners` derives for it into its geometry: its `geometry()` ends with
   * `machined(...)`. A part that lacks it cannot be a drilled-to-suit host (nor a clamped face with undrawn holes);
   * deriving such a joint is refused rather than leaving the solid without the hole.
   */
  public function machinable():Bool return isRecorded();

  /** Records the holes derived for this part, once; they are cut by `machined`. */
  public function machine(cuts:ReadonlyArray<materia.cad.parametric.HoleSpec>):Void {
    if (!machinable()) throw 'Part "$designation" does not cut derived holes into its geometry';
    if (machining.length > 0) throw 'Part "$designation" is already machined';
    machining = cuts.copy();
    recordedContents = Map();
    cachedBom = null;
    cachedMass = null;
    cachedMassMaterialId = null;
    cachedMassDetail = null;
  }

  public function machinedCuts():ReadonlyArray<materia.cad.parametric.HoleSpec> return machining;

  /**
   * The derived holes as a hole table (this part's frame): tapped, clearance, counterbore and dowel, from the mating plane. A tool starts 1 mm
   * outside the plane (and a clearance hole ends 1 mm past the far face), so the table's mouth and depth are the hole's.
   */
  public function derivedRouteHoles():Array<ManufacturingRoute.RouteHole> {
    var n = 0;
    final rows:Array<ManufacturingRoute.RouteHole> = [];
    for (hole in machining) {
      for (cut in materia.cad.parametric.features.HolesFeature.cuts(hole)) {
        // The hole from its mouth; a recess from where it opens into the hole, out to the far face.
        final mouth = cut.recess ? cut.from : 0.0;
        final depth = cut.recess ? hole.depth - cut.from : hole.depth;
        final p = materia.assembly.AssemblyFrames.transformPoint(hole.frame, hole.x, hole.y, mouth);
        final q = materia.assembly.AssemblyFrames.transformVector(hole.frame, 0, 0, 1);
        final kind = hole.kind == null ? "clearance" : materia.cad.parametric.HoleSpec.HoleKinds.name(hole.kind);
        rows.push({
          id: "J" + (++n),
          kind: cut.recess ? "bore" : kind,
          thread: cut.recess ? null : materia.cad.parametric.HoleSpec.HoleKinds.designation(hole.kind),
          diameter: cut.diameter,
          nominal: cut.diameter,
          fit: cut.recess ? null : hole.fit,
          depth: depth,
          position: [p.x, p.y, p.z],
          direction: [q.x, q.y, q.z]
        });
      }
    }
    return rows;
  }

  /** Geometry caches retain instance face labels and exact coordinates. A BOM
   * revision instead names the physical machining in the part frame, independent
   * of joint IDs, cut order and sub-picometre rigid-transform roundoff. Recipe
   * input identity remains exact. The1e-12 resolution is below CAD tolerance. */
  function machiningKey(forGeometry:Bool):String {
    final out:Array<String>= [];
    for (hole in machining) {
      for (cut in materia.cad.parametric.features.HolesFeature.cuts(hole)) {
        final kind = if (cut.recess) "counterbore" else if (hole.kind == null) null
          else materia.cad.parametric.HoleSpec.HoleKinds.name(hole.kind);
        final screw = materia.cad.parametric.HoleSpec.HoleKinds.designation(hole.kind);
        final fit = cut.recess ? null : hole.fit;
        final through = cut.recess ? null : hole.through;
        if (forGeometry) {
          out.push([
            hole.frame.x,
            hole.frame.y,
            hole.frame.z,
            hole.frame.qx,
            hole.frame.qy,
            hole.frame.qz,
            hole.frame.qw,
            hole.x,
            hole.y,
            cut.diameter,
            cut.from,
            cut.to
          ].map(v -> ComponentNumberKey.encode(v)).join(",") + "," + cut.name);
        }
        else {
          final p = materia.assembly.AssemblyFrames.transformPoint(hole.frame, hole.x, hole.y, 0);
          final axis = materia.assembly.AssemblyFrames.transformVector(hole.frame, 0, 0, 1);
          final values = [p.x, p.y, p.z, axis.x, axis.y, axis.z, cut.diameter, cut.from, cut.to];
          out.push(values.map(v -> ComponentNumberKey.encode(Math.fround(v * 1e12) / 1e12)).join(",") + "|"
            + '$kind' + "|" + '$screw' + "|" + '$fit' + "|" + '$through');
        }
      }
    }
    if (!forGeometry) std.Comparison.sort(out);
    return out.join(";");
  }

  /**
   * Whether a shaft turns in this part: its bearings (a screw support, a motor mount, a motor housing, a bearing block) carry
   * a journal. A body that turns relative to the structure may touch such a part without it counting as a rubbing contact.
   */
  public function carriesJournal():Bool return false;
  /**
   * Whether this part is held by form rather than by a flat face: threaded onto a screw or into a hole (a nut, a levelling foot's
   * adjuster) or clamped round a shaft (a coupling). The face-area rule for a fixed mate does not apply to it.
   */
  public function fastensByForm():Bool return false;
  public function reducerSpec():Null<materia.machine.contracts.ElectricalRatings.ReducerSpec> return null;
  public function motorDriver():Null<materia.machine.contracts.MotorDriver> return null;
  public function electricalSource():Null<materia.machine.contracts.ElectricalRatings.ElectricalSource> return null;
  public function motorBrakeSpec():Null<materia.machine.contracts.ElectricalRatings.MotorBrakeSpec> return null;
  /** Explicit contact assumptions for this part's generated simulation hull. */
  public function simulationContact():Null<materia.project.SceneContactSurface> return null;

  /** Patterns printed on this part's faces for cameras to see. */
  public function printedPatterns():Array<PrintedPattern> return [];

  /** Typed fluid model when this component is a cylinder. */
  public function cylinderSpec():Null<materia.machine.contracts.FluidContracts.CylinderSpec> return null;

  /** Typed fluid model when this component is a directional valve. */
  public function valveSpec():Null<materia.machine.contracts.FluidContracts.ValveSpec> return null;

  /** Typed pressure data when this component supplies a fluid service. */
  public function pressureSource():Null<materia.machine.contracts.FluidContracts.PressureSource> return null;

  /** The counterbalance this part is, when it carries an axis's weight at regulated pressure. */
  public function counterbalanceSpec():Null<materia.machine.contracts.FluidContracts.CounterbalanceSpec> return null;

  /**
    The axis this part spins about when it turns (a shaft, screw, coupling, pulley or gear), as a frame in the part's
    own frame whose +Z is the axis; null for a part with no axis of its own. The assembly's structure check holds the
    joint that turns the part to that axis (`MechanicalAssembly.checkSpinAxes`).
   **/
  public function spinAxis():Null<AssemblyFrame> return null;

  function addFacet(facet:ComponentFacet):Void {
    if (facet == null) throw 'Null facet on "$designation"';
    facet.check(this);
    if ((facet is CouplingFacet) && coupling() != null) throw 'Duplicate coupling capability on "$designation"';
    facetList.push(facet);
    cachedBom = null;
  }

  public function attachFacet(facet:ComponentFacet):Void addFacet(facet);

  /** Declare that this modeled piece is supplied with another purchase. */
  public function includedInPurchase(ownerPartNumber:String):Void {
    if (IncludedInPurchase.of(this) != null) throw 'Duplicate purchase owner on "$designation"';
    addFacet(IncludedInPurchase(ownerPartNumber));
  }

  /** Author-declared drawing identity, independent of the scene designation. */
  public private(set) var drawingNumber:Null<String>;
  /** Physical material changes go through setMaterial, so mechanically typed parts can enforce their class. */
  public private(set) var materialId:String;
  /** True when this component was built from explicit, non-catalog specifications. */
  public final codeOnly:Bool;
  public var bom:BomItem {
    get {
      if (cachedBom != null) return cachedBom;
      final recipe = type;
      final valuesKey = recipe?.bomKey(values());
      final intent = ProcurementIntent.of(this);
      final procurement = intent != null ? intent.value : recipe?.procurement(values());
      final requirements = if (intent != null) intent.requirements() else if (recipe == null) []
        else recipe.requirements(values());
      final basis = engineeringMaturity();
      final maturity:Null<String> = basis == null ? null : '$basis';
      var familyId:Null<String> = null;
      var manufacturingVariant:Null<String> = null;
      var manufacturingProcess:Null<String> = null;
      if (recipe != null && recipe.manufacturingFamily != null) {
        final family = recipe.manufacturingFamily;
        final variant = family.variant(values().token(family.variantParameter));
        familyId = family.id;
        manufacturingVariant = variant.id;
        manufacturingProcess = variant.process;
      }
      final bom:BomItem = {
        partNumber: recipe == null ? (drawingNumber ?? designation) : recipe.partNumber(this),
        description: description,
        quantity: 1,
        material: MaterialLibrary.require(materialId).physical.spec,
        familyId: familyId,
        manufacturingVariant: manufacturingVariant,
        manufacturingProcess: manufacturingProcess,
        typeId: recipe?.id,
        valuesKey: valuesKey,
        fingerprint: recipe == null ? machinedRevision(revisionFingerprint())
          : BomRevision.fingerprint(recipe.bomKey(values()) + machinedSuffix(), recipe.generatorVersion),
        procurement: procurement,
        maturity: maturity,
        requirements: requirements
      };
      cachedBom = bom;
      return bom;
    }
  }
  var cachedBom:Null<BomItem>;
  final recipeInputs:Null<ComponentValues>;
  /** Components are built on several threads (sizing runs in parallel): each takes its id atomically. */
  @:processWide("ids unique in the process, allocated atomically")
  static final nextInstanceId = std.thread.AtomicInt(0);

  /** Tells this component from every other, including ones built from the same recipe. */
  public final instanceId:Int;

  var manufacturingMaterial:Null<String>;
  var cachedMass:Null<MassProperties>;
  var cachedMassMaterialId:Null<String>;
  var cachedMassDetail:Null<ComponentDetail>;
  var declaredMass:Null<MassProperties>;
  var statedMassOverGeometry:Null<Float>;
  /** Null for code-only parts and assemblies outside the v1 recipe registry. */
  public var type:Null<ComponentType> {
    get return componentType();
  }
  final connectorList:Array<Connector> = [];
  final portList:Array<ComponentPort> = [];
  final bridgeList:Array<PortBridge> = [];
  final conversionList:Array<PortBridge> = [];

  function new(public final designation:String,
      public final description:String,
      ?material:String,
      codeOnly:Bool = false,
      ?recipeValues:ComponentValues) {
    recipeInputs = recipeValues?.copy();
    instanceId = nextInstanceId.fetchAdd(1);
    if (designation == null || designation == "") throw "Machine component needs a designation";
    if (designation.byteLength() > PartNumberLint.MAX_LENGTH)
      throw 'Designation exceeds ${PartNumberLint.MAX_LENGTH} characters: $designation';
    materialId = MaterialLibrary.fromSpec(material);
    this.codeOnly = codeOnly;
  }

  /** A made part declares its drawing identity once, independently of geometry. */
  function declareDrawingNumber(number:String):Void {
    if (number == null || number.trim() == "" || drawingNumber != null)
      throw "A drawing number must be declared once and cannot be empty";
    drawingNumber = number;
    cachedBom = null;
  }

  public static function customDesignation(role:String, definingGeometry:Any):String
    return PartNumbers.geometry("CUSTOM", role, PartNumbers.exactKey(definingGeometry));

  public function materialSpec():String return MaterialLibrary.require(materialId).physical.spec;

  /** Whether the part carries current: its material conducts, or does not say (counted as conducting). */
  public function conducts():Bool return !MaterialLibrary.isInsulator(MaterialLibrary.require(materialId));

  /** Factories lock a process-specific material without changing ordinary component recipes. */
  public function lockManufacturingMaterial(spec:String):Void {
    if (spec == null || spec != materialSpec() || (manufacturingMaterial != null
      && manufacturingMaterial != spec)) {
      throw "Manufacturing material lock differs from component material";
    }
    manufacturingMaterial = spec;
  }

  public function setMaterial(spec:String):Void {
    if (manufacturingMaterial != null
      && spec != manufacturingMaterial) {
      throw "Select a manufacturing variant to change this material";
    }
    materialId = MaterialLibrary.fromSpec(spec);
    recordedContents = Map();
    cachedBom = null;
    cachedMass = null;
    cachedMassMaterialId = null;
    cachedMassDetail = null;
  }

  /** Rating maturity is supplied by engineering metadata when available. */
  public function engineeringMaturity():Null<materia.material.ValueBasis> {
    final metadata = EngineeringMetadata.of(this);
    return metadata?.ratingsBasis;
  }

  /** Code-only components override this when their generator inputs are declared. */
  public function revisionFingerprint():Null<String> return null;

  /**
   * How this part is best looked at on its own, when its shape alone does not say (see `ComponentView.derive`);
   * null leaves the choice to its bounds.
   */
  public function presentationView():Null<ComponentView> return null;

  public function hasGeometry():Bool {
    if (isRecorded()) return true;
    try {
      final part = geometry(Preview);
      part.close();
      return true;
    } catch (_:NoGeometry) return false;
  }

  /**
   * The part's geometry as recorded steps: write them with `builder`, in the part's own frame, and return the body (without the
   * derived holes, which are added as a last step). A part that records gets its solid, its hole cuts and its scene history
   * from this, so it does not also override `geometry`. Null (the default) means the part does not record yet.
   */
  public function record(_builder:materia.cad.parametric.recording.DocumentBuilder,
      _detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return null;

  /** The part's recording at `detail`, derived holes included, or null when it does not record; the caller closes it. */
  public function recording(detail:ComponentDetail =
    Preview):Null<materia.cad.parametric.Document> return PartRecordings.document(this, detail);

  var recordsGeometry:Null<Bool> = null;

  /** Whether `record` writes this part's geometry (asked once). */
  public function isRecorded():Bool {
    final known = recordsGeometry;
    if (known != null) return known;
    final probe = materia.cad.parametric.recording.DocumentBuilder();
    try {
      PartRecordings.declareInputs(this, probe);
      final records = record(probe, Preview) != null;
      probe.close();
      recordsGeometry = records;
      return records;
    } catch (error:Exception) {
      probe.close();
      throw error;
    }
  }

  @:processWide("bounded thread-safe process-wide memo cache")
  static final recordedSolids = materia.machine.cache.Memos.parts("recorded-geometry", 512);
  @:processWide("bounded thread-safe process-wide memo cache")
  static final recordedHistories = materia.machine.cache.Memo<RecordedHistory>("recorded-history", 512);

  /** What this part records by detail (`PartRecordings.content`), until its machining or material changes. */
  var recordedContents = Map<String, PartRecordings.RecordedContent>();

  /** What this part records at `detail`: the hash of its recording, saved before evaluation, and the datums it declares. */
  function recordedContent(detail:ComponentDetail):PartRecordings.RecordedContent {
    final known = recordedContents.get('$detail');
    if (known != null) return known;
    final content = PartRecordings.content(this, detail);
    if (content == null) throw NoGeometry(designation);
    recordedContents.set('$detail', content);
    return content;
  }

  /**
   * The hash of what this part records at `detail`: its solid and history are cached under it, so whatever the recording
   * reads (recipe values, a layout, a catalogue) is in the key.
   */
  function recordingKey(detail:ComponentDetail):String return recordedContent(detail).key;

  /**
   * The id of this part's recording at `detail`, from what it records rather than from the process: the same recording has
   * the same id, and a scene that carries it the same bytes, in any program.
   */
  public function recordingDocumentId(detail:ComponentDetail):materia.cad.parametric.DocumentId {
    final key = recordingKey(detail);
    return materia.cad.parametric.DocumentId("document-" + key.slice(key.startIndex(), key.utf8Bytes().textIndex(24)));
  }

  /** The part's solid: from its recording when it records, evaluated once per recording key. */
  public function geometry(detail:ComponentDetail = Preview):Part {
    if (!isRecorded()) throw NoGeometry(designation);
    return recordedSolids.get(recordingKey(detail), () -> {
      final document = recording(detail);
      if (document == null) throw NoGeometry(designation);
      // Evaluating the recording is most of the work of its history, so a part that is built keeps that too.
      final evaluated = document;
      _ = recordedHistories.get(recordingKey(detail), () -> historyOf(evaluated));
      PartRecordings.solid(evaluated);
    });
  }

  /**
   * Realizes this component's solid with `cuts` applied on top of its recording, without mutating
   * `this.machining` or invalidating any component cache (BOM, mass, recorded contents).
   * Returns a fresh owned `Part` that the caller closes.
   */
  public function geometryWithOverlay(cuts:ReadonlyArray<materia.cad.parametric.HoleSpec>,
      detail:ComponentDetail = Preview):Part {
    if (cuts.length == 0 || detail == ComponentDetail.Envelope) return geometry(detail);
    if (!machinable()) throw 'Part "$designation" does not cut derived holes into its geometry';
    if (!isRecorded()) throw NoGeometry(designation);
    final effectiveCuts:Array<materia.cad.parametric.HoleSpec> = machining.length == 0
      ? [for (cut in cuts) cut] : machining.concat([for (cut in cuts) cut]);
    final assets = materia.machine.catalog.SupplierLibraries.assetStore();
    defer assets.close();
    final builder =
      materia.cad.parametric.recording.DocumentBuilder(materia.cad.parametric.DocumentId("document-recording"), assets);
    defer builder.close();
    PartRecordings.declareInputs(this, builder);
    final body = record(builder, detail);
    if (body == null) throw NoGeometry(designation);
    final recordedBody = body;
    var result = recordedBody;
    final sheet = recordedBody as? materia.cad.sheetmetal.SheetFeature;
    builder.group("Fasteners", () -> {
      final target = sheet;
      result = builder.label(target != null ? builder.sheetHoles(target, effectiveCuts)
        : builder.holes(recordedBody, effectiveCuts), "Derived holes");
    });
    builder.output(result);
    final key = builder.digest();
    return recordedSolids.get(key, () -> PartRecordings.solid(builder.finish()));
  }

  /**
   * The named datum frames the recording declares (`DocumentBuilder.datum`), in the part's own frame: a datum's normal is the
   * frame's +Z, its x direction +X. Interfaces (bolted faces, mounts) are built from these, so they move with the geometry.
   */
  public function recordedDatums():ReadonlyMap<String, AssemblyFrame> {
    if (!isRecorded()) return [];
    return recordedContent(Preview).datums;
  }

  /** One recorded datum frame by name; throws naming the part when it is missing. */
  public function recordedDatum(name:String):AssemblyFrame {
    final frame = recordedDatums().get(name);
    if (frame == null) throw 'Recorded part "$designation" declares no datum "$name"';
    return frame;
  }

  /** The recording saved, with one row per top-level step and the faces it made, or null when the part does not record. */
  public function recordedHistory(detail:ComponentDetail = Preview):Null<RecordedHistory> {
    if (!isRecorded()) return null;
    return recordedHistories.get(recordingKey(detail), () -> {
      final document = recording(detail);
      if (document == null) throw NoGeometry(designation);
      defer document.close();
      historyOf(document);
    });
  }

  static function historyOf(document:materia.cad.parametric.Document):RecordedHistory {
    final steps = [for (row in materia.cad.parametric.TimelineModel.of(document)) if (row.parent < 0)
      {id: row.id, label: row.group == "" ? row.label : row.group + " · " + row.label, faces: row.faces}];
    return {document: materia.cad.parametric.DocumentCodec.encode(document), steps: steps};
  }

  /** The revision with the derived holes in it: the same part drilled differently is another revision. */
  function machinedRevision(revision:Null<String>):Null<String> return (revision == null
    || machining.length == 0) ? revision : BomRevision.fingerprint(revision
    + machinedSuffix(), 1);

  function machinedSuffix(forGeometry:Bool = false):String return machining.length == 0
    ? "" : "|machined:" + machiningKey(forGeometry);

  /**
   * Names the geometry `geometry(detail)` builds, with its material, for a cache of it: for a part that records, what it
   * records (the same recording builds the same shape, whichever part made it); otherwise its recipe inputs, or for a
   * component without a recipe (nothing says which components are alike) its own.
   */
  public function geometryKey(detail:ComponentDetail = Preview):String {
    // The material goes with the geometry for the caches that carry it (scene parts, masses).
    if (isRecorded()) return "recorded|" + recordingKey(detail) + "|" + materialId;
    final recipe = type;
    final suffix = materialId + "|" + '$detail';
    return recipe
      == null ? "instance|" + instanceId + "|" + suffix + machinedSuffix(true) : recipe.id + "|" + recipe.key(values())
      + "|" + suffix
      + machinedSuffix(true);
  }

  /** Runtime reuse must distinguish independently supplied implementations. Recorded solids
      already have content keys. Keep geometryKey deterministic for persisted comparisons. */
  public function geometryCacheKey(detail:ComponentDetail = Preview):String {
    final key = geometryKey(detail);
    final recipe = type;
    return recipe == null || isRecorded() ? key : recipe.cacheIdentity + "|" + key;
  }

  /**
   * How faithful the preview is. Derived where the geometry shows it: a preview that is one primitive solid (six
   * faces or fewer: a box, a cylinder, a ring or a tube) is a placeholder of the part's size, `Envelope`; any other
   * is `Nominal`. Parts dimensioned from a cited standard or datasheet declare `Datasheet`, imports of supplier CAD
   * `Supplier`.
   */
  public function geometryFidelity():GeometryFidelity {
    var preview:Part;
    try preview = geometry(Preview) catch (_:NoGeometry) return GeometryFidelity.Envelope;
    final faces = preview.shape.subshapeCount(CadKit.ShapeKind.Face);
    preview.close();
    return faces <= 6 ? GeometryFidelity.Envelope : GeometryFidelity.Nominal;
  }

  /**
   * A purchased part whose housing is mostly air and electronics, not solid material, returns its product
   * class's assumed effective density (kg/m³, `EffectiveDensities`): its mass is then its envelope's volume at
   * that density, independent of the drawn preview and of its housing material. Null computes mass from the
   * preview shape and the material's density.
   */
  function effectiveDensity():Null<Float> return null;

  /**
   * A simplified solid standing in for the part's mass, at its material's density, when the drawn preview should
   * not decide it (a motor drawn in detail keeps the mass of its body); null uses the preview. The caller owns the
   * returned part.
   */
  public function massGeometry():Null<Part> return null;

  /**
   * The volume, centroid and unit-density inertia of `geometry(Preview)`, computed exactly from the component's own
   * representation without building the solid, or null when that representation cannot give them. A component returns
   * them only where they equal integrating the preview solid, to rounding; `massProperties` then skips the solid.
   */
  public function analyticVolume():Null<VolumeProperties> return null;

  /** The selected shape supplies volume and centroid; preview is the default. Its density is kg/m³. */
  public function massProperties(detail:ComponentDetail = Preview):MassProperties return resolveMass(detail, null);

  /**
   * One owned geometry build and its matching mass data. The caller closes
   * `part`. Exporters can reuse the build instead of rebuilding the same CAD.
   */
  public function geometryWithMass(detail:ComponentDetail = Preview):{part:Part, mass:MassProperties} {
    final part = geometry(detail);
    try return {part: part, mass: resolveMass(detail, part)} catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  function resolveMass(detail:ComponentDetail, prepared:Null<Part>):MassProperties {
    if (declaredMass != null) return declaredMass;
    final cached = cachedMass;
    if (cached != null && cachedMassMaterialId == materialId && cachedMassDetail == detail) return cached;
    final stated = statedMassOverGeometry;
    if (stated != null) {
      final drawn = computedMass(null, detail, null, prepared);
      final scaled = MassProperties(stated, drawn.centreOfMass, Declared,
        drawn.inertia == null ? null : drawn.inertia.scaled(stated / drawn.mass));
      cachedMass = scaled;
      cachedMassMaterialId = materialId;
      cachedMassDetail = detail;
      return scaled;
    }
    final effective = effectiveDensity();
    final basis:ComponentDetail = effective == null ? detail : Envelope;
    final modelled = effective == null ? massGeometry() : null;
    final recipe = type;
    // Identical solids may still have different mass models or effective densities.
    final shareKey = if (recipe == null) null else recipe.cacheIdentity + "|" + recipe.key(values())
      + "|" + geometryKey(basis) + "|" + effective + (if (modelled == null) "" else "|mass-model");
    var computed = false;
    final mass = ComponentType.masses.get(shareKey, () -> {
      computed = true;
      return computedMass(effective, basis, modelled, effective == null && modelled == null ? prepared : null);
    });
    if (!computed && modelled != null) modelled.close();
    cachedMass = mass;
    cachedMassMaterialId = materialId;
    cachedMassDetail = detail;
    return mass;
  }

  /** `massProperties` worked out: analytically, else by integrating `modelled` or the geometry at `basis` (closing it unless `prepared`). */
  function computedMass(effective:Null<Float>,
      basis:ComponentDetail,
      modelled:Null<Part>,
      prepared:Null<Part>):MassProperties {
    final analytic = effective == null && modelled == null && basis == Preview ? analyticVolume() : null;
    if (analytic != null) {
      final density = MaterialLibrary.require(materialId).physical.density;
      return MassProperties(analytic.volume * 1e-9 * density,
        analytic.centre,
        Computed(Preview),
        analytic.inertia.scaled(density * 1e-9));
    }
    var owned = true;
    var part:Part;
    if (modelled != null) {
      part = modelled;
    } else if (prepared != null) {
      part = prepared;
      owned = false;
    } else {
      try part = geometry(basis) catch (_:NoGeometry) throw 'Component "$designation" has no geometry or declared mass';
    }
    var result:MassProperties;
    {
      defer {
        if (owned) part.close();
      }
      final physical = part.massProperties();
      final density = effective ?? MaterialLibrary.require(materialId).physical.density;
      result = MassProperties(physical.volume * 1e-9 * density,
        physical.centerOfMass,
        if (effective != null) EffectiveDensity(effective) else if (modelled != null) Modelled else Computed(basis),
        physical.inertiaAtDensity(density * 1e-9));
    }
    return result;
  }

  /**
   * A stated mass (a datasheet weight) whose distribution is assumed from the part's own geometry: the drawn centre of
   * mass and centroidal inertia, scaled to `kg`. For a part whose datasheet gives its weight but not where it sits.
   */
  function declareMassOverGeometry(kg:Float):Void {
    if (!Math.isFinite(kg) || kg <= 0) throw 'Component "$designation" needs a positive declared mass';
    statedMassOverGeometry = kg;
  }

  function declareMass(kg:Float, centreOfMass:Vector, ?inertia:InertiaTensor):Void {
    if (!Math.isFinite(kg) || kg <= 0) throw 'Component "$designation" needs a positive declared mass';
    if (!Math.isFinite(centreOfMass.x) || !Math.isFinite(centreOfMass.y)
      || !Math.isFinite(centreOfMass.z)) {
      throw 'Component "$designation" needs a finite declared centre of mass';
    }
    declaredMass = MassProperties(kg, centreOfMass, Declared, inertia);
  }

  public function toolSpecs():Array<ToolSpec> return [];

  public function tool(name:String, values:ComponentValues):Part {
    for (spec in toolSpecs()) {
      if (spec.name == name) return buildTool(name, spec.resolve(values));
    }
    throw 'Unknown tool "$name" for "$designation"';
  }

  function buildTool(name:String, values:ComponentValues):Part throw 'Unknown tool "$name" for "$designation"';

  public function componentType():Null<ComponentType> return null;

  /** Whether this is a `type` itself, not of a class extending it: a subclass has no use for its base's recipe or metadata. */
  function isExactly<T:MachineComponent>(type:Class<T>):Bool return type.isExactInstance(this);

  /** Snapshot of constructor inputs, with the current physical material. Existing components
   * may continue to compute their own values by overriding this method.
   */
  public function values():ComponentValues {
    if (recipeInputs == null) throw 'Component "$designation" has no recipe values';
    final result = ComponentValues();
    final recipe = componentType();
    for (name in recipeInputs.names()) {
      if (name != "material") {
        final val = recipeInputs.get(name);
        if (val != null) result.set(name, val);
      }
    }
    if (recipe == null || recipe.materialEditable) result.setToken("material", materialSpec());
    return result;
  }

  /** Typed access to stored recipe inputs; geometry remains the component's responsibility. */
  public function parameterNumber(name:String):Float {
    if (recipeInputs == null) throw 'Component "$designation" has no recipe values';
    return recipeInputs.number(name);
  }
  public function parameterToken(name:String):String {
    if (recipeInputs == null) throw 'Component "$designation" has no recipe values';
    return recipeInputs.token(name);
  }
  public function parameterCount(name:String):Int {
    if (recipeInputs == null) throw 'Component "$designation" has no recipe values';
    return recipeInputs.integer(name);
  }

  public function connectors():ReadonlyArray<Connector> return connectorList;

  public function connector(name:String):Connector {
    for (connector in connectorList) {
      if (connector.name == name) return connector;
    }
    throw 'Missing connector "$designation/$name"';
  }

  public function ports():ReadonlyArray<ComponentPort> return portList;

  public function hasPort(name:String):Bool {
    for (entry in portList) {
      if (entry.name == name) return true;
    }
    return false;
  }

  public function port(name:String):ComponentPort {
    for (entry in portList) {
      if (entry.name == name) return entry;
    }
    throw 'Missing port "$designation/$name"';
  }

  public function bridges():ReadonlyArray<PortBridge> return bridgeList;
  public function conversions():ReadonlyArray<PortBridge> return conversionList;

  /** Adds an instance with every connector frame so it can be mated by name. */
  public function addTo(model:AssemblyModel, id:String, ?pose:AssemblyFrame):Void {
    model.add(id, pose);
    for (connector in connectorList) model.connector(id, connector.name, connector.frame);
  }

  function addConnector(name:String, role:ConnectorRole, frame:AssemblyFrame):Void {
    for (existing in connectorList) {
      if (existing.name == name) throw 'Duplicate connector "$designation/$name"';
    }
    connectorList.push({name: name, role: role, frame: frame});
  }

  function addPort(entry:ComponentPort):Void {
    if (entry == null || entry.name == null || entry.name == ""
      || entry.kind == null || entry.role == null || entry.iface == null) {
      throw 'Invalid port on "$designation"';
    }
    switch entry.iface {
      case PushIn(tubeOd):
        if (!Math.isFinite(tubeOd) || tubeOd <= 0) throw 'Invalid port interface "$designation/${entry.name}"';
      case Thread(name):
        if (name == null || name == "") throw 'Invalid port interface "$designation/${entry.name}"';
      case Plug(name, pins):
        if (name == null || name == "" || pins <= 0) throw 'Invalid port interface "$designation/${entry.name}"';
      case Coupling(key, channel):
        if (key == null || key == "" || channel <= 0) throw 'Invalid port interface "$designation/${entry.name}"';
      case Unspecified:
    }
    for (existing in portList) {
      if (existing.name == entry.name) throw 'Duplicate port "$designation/${entry.name}"';
    }
    if (entry.connector != null) connector(entry.connector);
    portList.push(entry);
  }

  function addBridge(from:String, to:String):Void {
    final input = port(from);
    final output = port(to);
    if (from == to
      || input.kind != output.kind) {
      throw 'Port bridge "$designation/$from->$to" needs distinct ports of the same kind';
    }
    if (input.role == Supply) throw 'Port bridge "$designation/$from->$to" cannot use a Supply inlet';
    for (existing in bridgeList) {
      if (existing.from == from
        && existing.to == to) {
        throw 'Duplicate port bridge "$designation/$from->$to"';
      }
    }
    bridgeList.push({from: from, to: to});
  }

  /** Declare a service conversion, such as pneumatic air producing vacuum. */
  function addConversion(from:String, to:String):Void {
    final input = port(from);
    final output = port(to);
    if (from == to || input.role != Consumer || output.role
      != Supply) {
      throw 'Port conversion "$designation/$from->$to" needs a Consumer input and Supply output';
    }
    for (existing in conversionList) {
      if (existing.to
        == to) {
        throw 'Port conversion "$designation/$to" has multiple inputs';
      }
    }
    conversionList.push({from: from, to: to});
  }
}
