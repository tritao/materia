package materia.tooling;

import materia.casting.CastingRecordCodec;
import materia.tooling.ToolingEnums.ToolingLengthUnit;
import materia.tooling.ToolingEnums.CoatedFace;
import materia.tooling.ToolingEnums.StockDirection;
import materia.casting.InsertSpec.InsertRole;
import materia.casting.InsertSpec.InsertFinish;
import materia.project.CanonicalJson;
import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingPrism;
import materia.casting.CastingPrism.CastingPoint2;
import materia.tooling.casting.CastingToolingInput;
import materia.casting.CastingFeature;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;
import materia.casting.CastingSolid;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.tooling.casting.CastingSetup;
import materia.tooling.casting.CastingSetup.CoreStrategy;
import std.json.JsonObject;
import std.json.JsonValue;

/** Strict, detached and deterministic records. No native geometry or inventory effects.
 * Named collections are sorted by ID; profile vertices retain their geometric order.
 * Inputs are explicitly millimetres; other units require conversion before this boundary.
 */
class ToolingCodec {
  public static inline var FORMAT = "materia.casting-tooling";
  public static inline var VERSION = 28;
  public static inline var MAX_RECORDS = 512;
  public static inline var MAX_TEXT_BYTES = 2097152;

  public static function encode(document:ToolingDocument):String {
    var text = canonical({format: FORMAT, version: VERSION, document: documentRecord(copy(document))}) + "\n";
    checkSize(text);
    return text;
  }

  public static function decode(text:String):ToolingDocument {
    checkSize(text);
    var raw = CastingRecordCodec.parseJsonValue(text).asObject();
    if (raw == null) throw "Expected tooling object: tooling";
    object(raw, ["format", "version", "document"], "tooling");
    if (string(raw,
      "format") != FORMAT || integer(raw, "version") != VERSION) throw "Unsupported tooling format or version";
    return readDocument(requireObj(raw, "document", "tooling"));
  }

  /** Persist source geometry once when a native source component needs no mold setup. */
  public static function encodeInput(input:CastingToolingInput):String {
    var text = canonical({format: FORMAT + "-source", version: VERSION, input: inputRecord(copyInput(input))}) + "\n";
    checkSize(text);
    return text;
  }

  public static function decodeInput(text:String):CastingToolingInput {
    checkSize(text);
    var raw = CastingRecordCodec.parseJsonValue(text).asObject();
    if (raw == null) throw "Expected tooling object: tooling source";
    object(raw, ["format", "version", "input"], "tooling source");
    if (string(raw, "format") != FORMAT + "-source" || integer(raw,
      "version") != VERSION) throw "Unsupported tooling source format or version";
    return readInput(requireObj(raw, "input", "tooling source"));
  }

  /** Accepts typed records through exactly the same validation as decoded JSON. */
  public static function copy(document:ToolingDocument):ToolingDocument return readDocument(documentRecord(document));

  public static function snapshot(raw:JsonValue):ToolingDocument
    return readDocument(CastingRecordCodec.requireObject(raw, "document"));

  static function readDocument(raw:JsonObject):ToolingDocument {
    object(raw, ["input", "setup", "recipe"], "document");
    var input = readInput(requireObj(raw, "input", "document"));
    var document:ToolingDocument = {
      input: input,
      setup: readSetup(requireObj(raw, "setup", "document"), input),
      recipe: readRecipe(requireObj(raw, "recipe", "document"))
    };
    materia.tooling.casting.CastingStrategies.resolve(document);
    return document;
  }

  public static function inputFingerprint(input:CastingToolingInput):String return digest(inputRecord(copyInput(input)));

  public static function recipeFingerprint(recipe:ToolingRecipe):String return digest(recipeRecord(copyRecipe(recipe)));

  public static function documentFingerprint(document:ToolingDocument):String
    return digest({format: FORMAT, version: VERSION, document: documentRecord(copy(document))});

  public static function copyInput(input:CastingToolingInput):CastingToolingInput return readInput(inputRecord(input));

  public static function inputRecord(input:CastingToolingInput):JsonObject {
    return CastingRecordCodec.parseJsonObject(canonical({
      id: input.id,
      revision: input.revision,
      lengthUnit: input.lengthUnit,
      envelope: input.envelope,
      features: input.features,
      datumScheme: input.datumScheme,
      liftingPoints: materia.casting.CastingLiftingPoint.CastingLiftingPoints.records(input.liftingPoints),
      interfaces: materia.casting.InterfaceRequirement.InterfaceRequirements.records(input.interfaces),
      interfaceContext: input.interfaceContext
        == null
        ? null : materia.casting.CastingInterfaceContext.CastingInterfaceContexts.record(input.interfaceContext),
      postCureInserts: [for (row in input.postCureInserts) {
        insert: insertRecord(row.insert), bond: materia.casting.PostCureBond.PostCureBonds.records([row.bond])[0]
      }],
      inserts: [for (i in input.inserts) insertRecord(i)]
    }));
  }

  static function insertRecord(i:CastingToolingInsert):JsonValue {
    var spec = CastingRecordCodec.requireObject(materia.casting.InsertSpec.InsertSpecCodec.record({
      body: i.body,
      holes: i.holes,
      origin: i.origin,
      anchorage: i.anchorage,
      interfaces: i.interfaces
    }), "insert spec");
    return CanonicalJson.toJsonValue({
      id: i.id,
      body: spec.field("body"),
      holes: spec.field("holes"),
      origin: spec.field("origin"),
      anchorage: spec.field("anchorage"),
      interfaces: spec.field("interfaces"),
      pose: i.pose,
      role: i.role,
      label: i.label,
      positionTolerance: i.positionTolerance,
      material: i.material,
      finish: i.finish
    });
  }

  public static function documentRecord(document:ToolingDocument):JsonObject
    return CastingRecordCodec.parseJsonObject(canonical({
      input: inputRecord(document.input),
      setup: document.setup,
      recipe: recipeRecord(document.recipe)
    }));

  public static function inputSnapshot(raw:JsonValue):CastingToolingInput
    return readInput(CastingRecordCodec.requireObject(raw, "input"));

  static function readInput(raw:JsonObject):CastingToolingInput {
    object(raw,
      [
        "id",
        "revision",
        "lengthUnit",
        "envelope",
        "features",
        "postCureInserts",
        "inserts",
        "datumScheme",
        "interfaces",
        "interfaceContext",
        "liftingPoints"
      ],
      "input");
    if (string(raw, "lengthUnit") != "mm") throw "Tooling input requires explicit mm units";
    var envelope:Array<CastingPrism> = [for (p in array(raw, "envelope"))
      readPrism(CastingRecordCodec.requireObject(p, "prism"))];
    if (envelope.length == 0) throw "Tooling input needs an envelope";
    var features = materia.casting.CastingFeatureCodec.snapshot(JsonValue.List(array(raw, "features")));
    var inserts:Array<CastingToolingInsert> = [for (i in array(raw, "inserts"))
      readInsert(CastingRecordCodec.requireObject(i, "insert"))];
    var liftingRaw = CastingRecordCodec.jsonField(raw, "liftingPoints");
    var lifting = materia.casting.CastingLiftingPoint.CastingLiftingPoints.snapshot(liftingRaw == null
      ? JsonValue.Null : liftingRaw);
    materia.casting.CastingLiftingPoint.CastingLiftingPoints.validate(lifting, [for (insert in inserts) {
      id: insert.id, role: insert.role, spec: {
        body: insert.body,
        holes: insert.holes,
        origin: insert.origin,
        anchorage: insert.anchorage,
        interfaces: insert.interfaces
      }
    }]);
    var postCure = [for (rawRow in array(raw, "postCureInserts")) {
      var row = CastingRecordCodec.requireObject(rawRow, "post-cure insert");
      object(row, ["insert", "bond"], "post-cure insert");
      var insert = readInsert(requireObj(row, "insert", "post-cure insert"));
      var bondRaw = CastingRecordCodec.jsonField(row, "bond");
      var bond = materia.casting.PostCureBond.PostCureBonds
        .snapshot(JsonValue.List([bondRaw == null ? JsonValue.Null : bondRaw]))[0];
      if (bond.insertId != insert.id || inserts.filter(other -> other.id
        == insert.id).length > 0) throw "Post-cure insert identity conflicts with the source: " + insert.id;
      {
        insert:insert, bond:bond
      };
    }];
    unique(postCure, row -> row.insert.id, "post-cure inserts");
    unique(envelope, p -> p.id, "envelope");
    unique(features, f -> f.id, "features");
    unique(inserts, i -> i.id, "inserts");
    var byId = new Map<String, CastingToolingInsert>();
    for (i in inserts) byId.set(i.id, i);
    var referenced = new Map<String, Bool>();
    for (f in features) {
      if (f.kind == InsertRecess) {
        var owner = f.owner;
        var i = owner == null ? null : byId.get(owner);
        if (i == null || owner == null || referenced.exists(owner)) throw 'Invalid insert reference on ${f.id}';
        if (canonical(f.geometry.solid) != canonical(materia.casting.CastingFeature.CastingGeometrySolid.Insert(i.body))
          || !sameFrame(f.geometry.pose,
          i.pose)) throw 'Insert recess ${f.id} does not match insert ${i.id}';

        referenced.set(i.id, true);
      }
    }
    for (i in inserts) if (!referenced.exists(i.id)) throw 'Missing recess for insert ${i.id}';
    materia.casting.CastingCavities.derive(envelope, features);
    var interfacesRaw = CastingRecordCodec.jsonField(raw, "interfaces");
    var interfaces = materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(interfacesRaw == null ? JsonValue.Null : interfacesRaw);
    var datumField = CastingRecordCodec.jsonField(raw, "datumScheme");
    var datumScheme = datumField == null
      ? null : materia.casting.FoundationDatumScheme.FoundationDatums.snapshot(datumField);
    if (datumScheme != null) {
      if (datumScheme.foundationId != string(raw, "id")) throw "Foundation datum scheme belongs to a different source";
      materia.casting.FoundationDatumScheme.FoundationDatums.validateSource(datumScheme,
        envelope, features, [for (insert in inserts) {
          id: insert.id, pose: insert.pose, holes: insert.holes, interfaces: insert.interfaces
        }], interfaces);
    }
    var contextField = CastingRecordCodec.jsonField(raw, "interfaceContext");
    var context = contextField == null
      ? null : materia.casting.CastingInterfaceContext.CastingInterfaceContexts.snapshot(contextField);
    if (context != null) {
      validateInterfaceBindings(context, interfaces, inserts);
      validateJointBindings(context, interfaces, inserts);
    }
    return {
      id: string(raw, "id"),
      revision: revision(raw),
      lengthUnit: ToolingLengthUnit.Millimetres,
      datumScheme: datumScheme,
      interfaceContext: context,
      interfaces: interfaces,
      envelope: envelope,
      features: features,
      postCureInserts: postCure,
      liftingPoints: lifting,
      inserts: inserts
    };
  }

  static function validateJointBindings(context:materia.casting.CastingInterfaceContext,
      interfaces:Array<materia.casting.InterfaceRequirement>,
      inserts:Array<CastingToolingInsert>):Void {
    var sources = context.jointSources;
    for (body in sources.bodies) if (body.member == context.bodyMember) {
      var owners = [for (binding in context.inserts) binding.member];
      std.Comparison.sort(owners);
      if (!sameFrame(body.pose, materia.assembly.AssemblyFrames.identity())
        || canonical(owners) != canonical(body.insertMembers) || canonical(body.interfaces)
        != canonical(interfaces)) throw "Joint context differs from source casting interfaces or ownership";
    }
    for (source in sources.inserts) {
      var bindings = context.inserts.filter(binding -> binding.member == source.member);
      if (bindings.length == 0) continue;
      var input = inserts.filter(insert -> insert.id == bindings[0].id)[0];
      var expected:materia.casting.InsertSpec = {
        body: input.body,
        holes: input.holes,
        origin: input.origin,
        anchorage: input.anchorage,
        interfaces: input.interfaces
      };
      if (!sameFrame(source.pose, input.pose) || canonical(source.spec)
        != canonical(expected)) throw "Joint context differs from source insert or pose: " + source.member;
    }
    for (fact in context.sources) switch fact {
      case Precision(member, requirement, pose):
        var body = sources.bodies.filter(body -> body.member == member),
          insert = sources.inserts.filter(insert -> insert.member == member);
        if (body.length + insert.length == 0) continue;
        var available = body.length == 1 ? body[0].interfaces : insert[0].spec.interfaces;
        var expected = available.filter(r -> r.id == requirement.id),
          actualPose = body.length == 1 ? body[0].pose : insert[0].pose;
        if (expected.length != 1 || canonical(expected[0]) != canonical(requirement) || !sameFrame(actualPose,
          pose)) throw "Joint context differs from shared precision source: " + member + "/" + requirement.id;
      case Axis(_, _, _):
    }
  }

  static function validateInterfaceBindings(context:materia.casting.CastingInterfaceContext,
      interfaces:Array<materia.casting.InterfaceRequirement>,
      inserts:Array<CastingToolingInsert>):Void {
    if (context.inserts.length != inserts.length) throw "Interface context must bind every source insert";
    validateInterfaceOwner(context, context.bodyMember, materia.assembly.AssemblyFrames.identity(), interfaces);
    for (insert in inserts) {
      var bindings = context.inserts.filter(binding -> binding.id == insert.id);
      if (bindings.length != 1) throw "Missing interface context insert binding: " + insert.id;
      validateInterfaceOwner(context, bindings[0].member, insert.pose, insert.interfaces);
    }
  }

  static function validateInterfaceOwner(context:materia.casting.CastingInterfaceContext,
      member:String,
      pose:AssemblyFrame,
      requirements:Array<materia.casting.InterfaceRequirement>):Void {
    var count = 0;
    for (source in context.sources) switch source {
      case Precision(owner, requirement, sourcePose):
        if (owner != member) continue;
        count++;
        var expected = requirements.filter(expected -> expected.id == requirement.id);
        if (expected.length != 1
          || canonical(materia.casting.InterfaceRequirement.InterfaceRequirements.records(expected))
          != canonical(materia.casting.InterfaceRequirement.InterfaceRequirements.records([requirement]))
          || !sameFrame(pose,
          sourcePose)) throw "Interface context differs from source requirement or pose: " + member + "/"
          + requirement.id;
      case Axis(_, _, _):
    }
    if (count != requirements.length) throw "Interface context omits source requirements: " + member;
  }

  static function readPrism(raw:JsonObject):CastingPrism {
    object(raw, ["id", "profile", "height", "pose"], "prism");
    var profile:Array<CastingPoint2> = [for (rawPoint in array(raw, "profile", 64)) {
      var p = CastingRecordCodec.requireObject(rawPoint, "profile point");
      object(p, ["x", "y"], "profile point");
      {
        x:number(p, "x"), y:number(p, "y")
      };
    }];
    if (profile.length < 3) throw "Prism needs at least three profile vertices";
    // Every other vertex must lie strictly left of every directed edge. This
    // rejects clockwise, degenerate, concave and self-intersecting profiles.
    for (n in 0...profile.length) {
      var a = profile[n], b = profile[(n + 1) % profile.length];
      for (k in 0...profile.length) if (k != n && k != (n + 1) % profile.length) {
        var c = profile[k], cross = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
        if (!Math.isFinite(cross) || cross <= 0) throw "Prism profile must be strictly convex and CCW";
      }
    }
    return {id: string(raw, "id"), profile: profile, height: positive(raw, "height"), pose: frame(raw, "pose")};
  }

  static function readInsert(raw:JsonObject):CastingToolingInsert {
    object(raw,
      [
        "id",
        "body",
        "holes",
        "origin",
        "anchorage",
        "interfaces",
        "pose",
        "role",
        "label",
        "positionTolerance",
        "material",
        "finish"
      ],
      "insert");
    var source:materia.casting.InsertSpec;
    try source = materia.casting.InsertSpec.InsertSpecCodec.snapshot(CanonicalJson.toJsonValue({
      body: CastingRecordCodec.jsonField(raw, "body"),
      holes: CastingRecordCodec.jsonField(raw, "holes"),
      origin: CastingRecordCodec.jsonField(raw, "origin"),
      anchorage: CastingRecordCodec.jsonField(raw, "anchorage"),
      interfaces: CastingRecordCodec.jsonField(raw, "interfaces")
    })) catch (error:Exception) throw "Invalid insert " + string(raw,
      "id") + ": " + '$error';
    var body = source.body;
    var matRaw = CastingRecordCodec.jsonField(raw, "material");
    var material = materia.casting.InsertMaterial.InsertMaterials.snapshot(matRaw == null ? JsonValue.Null : matRaw);
    switch source.origin {
      case Fabricated(manufacturing):
        if (manufacturing.material.grade
          != material.grade) throw "Insert manufacturing grade differs from source stock";
      case Catalogue(_):
    }
    var boreWidth = switch InsertBodies.mouth(body) {
      case Box(w, d, _):
        Math.min(w, d);
      case Cylinder(diameter, _):
        diameter;
    };
    var holes = source.holes;
    for (hole in holes) {
      var diameter = hole.relief == null ? hole.diameter : hole.relief.diameter;
      if (hole.counterbore != null) diameter = Math.max(diameter, hole.counterbore.diameter);
      if (diameter >= boreWidth) throw "Insert bore consumes its seat";
    }
    return {
      id: string(raw, "id"),
      body: body,
      holes: holes,
      origin: source.origin,
      anchorage: source.anchorage,
      interfaces: source.interfaces,
      pose: frame(raw, "pose"),
      role: insertRole(string(raw, "role")),
      label: string(raw, "label"),
      positionTolerance: positive(raw, "positionTolerance"),
      material: material,
      finish: insertFinish(string(raw, "finish"))
    };
  }

  static function readSetup(raw:JsonObject, input:CastingToolingInput):CastingSetup {
    object(raw, ["id", "revision", "sourceFingerprint", "sourceToMold", "fillHeightMm", "freeboardMm"], "setup");
    var fingerprint = string(raw, "sourceFingerprint");
    if (fingerprint != inputFingerprint(input)) throw "Stale tooling setup: source fingerprint does not match";
    return {
      id: string(raw, "id"),
      revision: revision(raw),
      sourceFingerprint: fingerprint,
      fillHeightMm: number(raw, "fillHeightMm"),
      freeboardMm: nonnegative(raw, "freeboardMm"),
      sourceToMold: frame(raw, "sourceToMold")
    };
  }

  public static function stockSnapshot(p:JsonValue):materia.tooling.panel.PanelStockSpec
    return readStock(CastingRecordCodec.requireObject(p, "panel stock"));

  static function readStock(p:JsonObject):materia.tooling.panel.PanelStockSpec {
    object(p,
      [
        "materialSpec",
        "nominalThickness",
        "measuredThickness",
        "thicknessVariation",
        "width",
        "height",
        "coatedFace",
        "allowedRotations",
        "directionConstraint"
      ],
      "panel stock");
    var thickness = positive(p, "measuredThickness"), variation = nonnegative(p, "thicknessVariation");
    if (variation >= thickness) throw "Panel thickness variation consumes stock";
    var face = coatedFace(string(p, "coatedFace"));
    var rotations:Array<Int> = [];
    for (value in array(p, "allowedRotations", 2)) {
      var rotation = integerValue(value, "value");
      if ((rotation != 0
        && rotation != 90) || rotations.indexOf(rotation) >= 0) throw "Invalid or duplicate panel stock rotation";
      rotations.push(rotation);
    }
    std.Comparison.sort(rotations);
    var direction = stockDirection(string(p, "directionConstraint"));
    if (rotations.length == 0
      || (direction == "width-aligned" && rotations.indexOf(90) >= 0)) throw "Invalid panel direction constraint";
    return {
      materialSpec: string(p, "materialSpec"),
      nominalThickness: positive(p, "nominalThickness"),
      measuredThickness: thickness,
      thicknessVariation: variation,
      width: positive(p, "width"),
      height: positive(p, "height"),
      coatedFace: face,
      allowedRotations: rotations,
      directionConstraint: direction
    };
  }

  public static function recipeRecord(recipe:ToolingRecipe):JsonValue return CanonicalJson.toJsonValue({
    id: recipe.id,
    revision: recipe.revision,
    panel: recipe.panel,
    core: recipe.core,
    former: recipe.former,
    featureRules: recipe.featureRules,
    designReview: recipe.designReview,
    jointClearance: recipe.jointClearance,
    jointLiningAllowance: recipe.jointLiningAllowance,
    jointMachiningAllowance: recipe.jointMachiningAllowance,
    hardware: recipe.hardware,
    coreWireAxis: recipe.coreWireAxis,
    adhesiveLineThickness: recipe.adhesiveLineThickness,
    mixDensityKgM3: recipe.mixDensityKgM3,
    steelDensityKgM3: recipe.steelDensityKgM3,
    handlingLoadFactor: recipe.handlingLoadFactor,
    linerThickness: recipe.linerThickness,
    routerDiameter: recipe.routerDiameter,
    minimumLigament: recipe.minimumLigament,
    resinSpec: recipe.resinSpec,
    releaseSystem: materia.tooling.ReleaseSystem.ReleaseSystems.record(recipe.releaseSystem),
    adhesiveSpec: recipe.adhesiveSpec,
    processEvidence: recipe.processEvidence
  });

  public static function copyRecipe(recipe:ToolingRecipe):ToolingRecipe
    return readRecipe(CastingRecordCodec.requireObject(recipeRecord(recipe), "recipe"));

  static function readRecipe(raw:JsonObject):ToolingRecipe {
    object(raw,
      [
        "featureRules",
        "former",
        "id",
        "revision",
        "panel",
        "core",
        "jointClearance",
        "linerThickness",
        "routerDiameter",
        "adhesiveLineThickness",
        "mixDensityKgM3",
        "steelDensityKgM3",
        "handlingLoadFactor",
        "coreWireAxis",
        "hardware",
        "jointLiningAllowance",
        "jointMachiningAllowance",
        "minimumLigament",
        "resinSpec",
        "releaseSystem",
        "adhesiveSpec",
        "processEvidence",
        "designReview"
      ],
      "recipe");
    var limits = requireObj(raw, "designReview", "casting review limits");
    object(limits,
      [
        "minimumCornerRadiusMm",
        "minimumInsertCoverMm",
        "minimumInsertEdgeMm",
        "minimumFixingAccessMm",
        "minimumLiftingPoints",
        "removalClearanceMm"
      ],
      "casting review limits");
    function optionalLimit(key:String):Null<Float> return CastingRecordCodec.jsonField(limits, key) == null
      ? null : nonnegative(limits, key);
    var lifting:Null<Int> = CastingRecordCodec.jsonField(limits, "minimumLiftingPoints") == null
      ? null : integer(limits,
      "minimumLiftingPoints");
    if (lifting != null && lifting < 0) throw "Invalid minimum lifting points";
    var p = requireObj(raw, "panel", "panel stock"), c = requireObj(raw, "core", "core stock");
    var hw = requireObj(raw, "hardware", "tooling hardware");
    object(hw,
      [
        "plugDepth",
        "plugMaterial",
        "sealMargin",
        "sealMaterial",
        "minimumBridgeWidth",
        "locatingPinDiameter",
        "supportScrewDiameter",
        "supportClearanceDiameter",
        "secondaryPinTravel",
        "padDepth",
        "labelOffset",
        "datumThickness",
        "datumPostWidth",
        "formerFlangeThickness",
        "formerFlangeMargin",
        "fixturePinDiameter",
        "fixturePinEmbed",
        "fixturePinSpacing",
        "fixtureReceiver",
        "fixtureSlotToolDiameter"
      ],
      "tooling hardware");
    var hardware:materia.tooling.ToolingRecipe.ToolingHardware = {
      plugDepth: positive(hw, "plugDepth"),
      plugMaterial: string(hw, "plugMaterial"),
      sealMargin: nonnegative(hw, "sealMargin"),
      sealMaterial: string(hw, "sealMaterial"),
      minimumBridgeWidth: positive(hw, "minimumBridgeWidth"),
      locatingPinDiameter: positive(hw, "locatingPinDiameter"),
      supportScrewDiameter: positive(hw, "supportScrewDiameter"),
      supportClearanceDiameter: positive(hw, "supportClearanceDiameter"),
      secondaryPinTravel: positive(hw, "secondaryPinTravel"),
      padDepth: positive(hw, "padDepth"),
      labelOffset: positive(hw, "labelOffset"),
      datumThickness: positive(hw, "datumThickness"),
      datumPostWidth: positive(hw, "datumPostWidth"),
      formerFlangeThickness: positive(hw, "formerFlangeThickness"),
      formerFlangeMargin: positive(hw, "formerFlangeMargin"),
      fixturePinDiameter: positive(hw, "fixturePinDiameter"),
      fixturePinEmbed: positive(hw, "fixturePinEmbed"),
      fixturePinSpacing: positive(hw, "fixturePinSpacing"),
      fixtureReceiver: materia.tooling.ToolingRecipe.FixtureReceivers.decode(string(hw, "fixtureReceiver")),
      fixtureSlotToolDiameter: positive(hw, "fixtureSlotToolDiameter")
    };
    if (hardware.supportClearanceDiameter
      <= hardware.supportScrewDiameter) throw "Hardware clearance must exceed screw diameter";
    object(c,
      [
        "materialSpec",
        "width",
        "depth",
        "height",
        "densityKgM3",
        "compressionStrengthPa",
        "compressionStrainFraction",
        "maximumTemperatureC",
        "evidence"
      ],
      "core stock");
    var panel = readStock(p), variation = panel.thicknessVariation;
    if (nonnegative(raw, "jointClearance") + 1e-8 < variation + nonnegative(raw,
      "jointLiningAllowance") + nonnegative(raw,
      "jointMachiningAllowance")) throw "Joint clearance below stock variation and allowances";
    if (positive(raw, "handlingLoadFactor") < 1) throw "Handling load factor must be at least one";
    var strength = nullableNumber(c, "compressionStrengthPa", true),
      strain = nullableNumber(c,
        "compressionStrainFraction",
        true);
    if ((strength == null) != (strain == null)
      || (strain != null && strain >= 1)) throw "Compression strength requires a strain fraction between zero and one";
    var featureRulesRaw = CastingRecordCodec.jsonField(raw, "featureRules");
    var formerRaw = CastingRecordCodec.jsonField(raw, "former");
    var releaseRaw = CastingRecordCodec.jsonField(raw, "releaseSystem");
    return {featureRules: materia.tooling.casting.CastingStrategies.snapshotRules(featureRulesRaw == null
      ? JsonValue.Null : featureRulesRaw),
      former: materia.tooling.casting.FormerConstruction.recipeSnapshot(formerRaw == null
      ? JsonValue.Null : formerRaw), id: string(raw,
      "id"), revision: revision(raw), panel: panel, core: {
        materialSpec: string(c, "materialSpec"),
        width: positive(c, "width"),
        depth: positive(c, "depth"),
        height: positive(c, "height"),
        densityKgM3: nullableNumber(c, "densityKgM3", true),
        compressionStrengthPa: strength,
        compressionStrainFraction: strain,
        maximumTemperatureC: nullableNumber(c, "maximumTemperatureC", false),
        evidence: evidence(c, "evidence")
      }, adhesiveLineThickness: positive(raw,
      "adhesiveLineThickness"), mixDensityKgM3: positive(raw,
      "mixDensityKgM3"), steelDensityKgM3: positive(raw,
      "steelDensityKgM3"), handlingLoadFactor: positive(raw,
      "handlingLoadFactor"), coreWireAxis: switch string(raw,
      "coreWireAxis") {
        case "x":
          materia.tooling.ToolingRecipe.CoreWireAxis.X;
        case "y":
          materia.tooling.ToolingRecipe.CoreWireAxis.Y;
        case "z":
          materia.tooling.ToolingRecipe.CoreWireAxis.Z;
        default:
          throw "Invalid core wire axis";
      }, hardware: hardware,
        jointLiningAllowance: nonnegative(raw, "jointLiningAllowance"), jointMachiningAllowance: nonnegative(raw,
        "jointMachiningAllowance"), jointClearance: nonnegative(raw,
        "jointClearance"), linerThickness: nonnegative(raw,
        "linerThickness"), routerDiameter: positive(raw,
        "routerDiameter"), minimumLigament: positive(raw,
        "minimumLigament"), resinSpec: string(raw,
        "resinSpec"),
        releaseSystem: materia.tooling.ReleaseSystem.ReleaseSystems.snapshot(releaseRaw == null
        ? JsonValue.Null : releaseRaw), adhesiveSpec: string(raw,
        "adhesiveSpec"), processEvidence: evidence(raw,
        "processEvidence"), designReview: {
          minimumCornerRadiusMm: optionalLimit("minimumCornerRadiusMm"),
          minimumInsertCoverMm: optionalLimit("minimumInsertCoverMm"),
          minimumInsertEdgeMm: optionalLimit("minimumInsertEdgeMm"),
          minimumFixingAccessMm: optionalLimit("minimumFixingAccessMm"),
          minimumLiftingPoints: lifting,
          removalClearanceMm: optionalLimit("removalClearanceMm")
        }};
  }

  public static function coatedFace(value:String):CoatedFace return switch value {
    case "positive-z":
      CoatedFace.PositiveZ;
    case "negative-z":
      CoatedFace.NegativeZ;
    case "both":
      CoatedFace.Both;
    case "none":
      CoatedFace.Uncoated;
    default:
      throw "Invalid coated face";
  };

  public static function stockDirection(value:String):StockDirection return switch value {
    case "free":
      StockDirection.Free;
    case "width-aligned":
      StockDirection.WidthAligned;
    default:
      throw "Invalid panel direction constraint";
  };

  public static function insertRole(value:String):InsertRole {
    for (role in materia.casting.InsertSpec.InsertRoles.values()) if ((role:String) == value) return role;
    throw "Invalid insert role";
  }

  public static function insertFinish(value:String):InsertFinish {
    for (finish in materia.casting.InsertSpec.InsertFinishes.values()) if ((finish:String) == value) return finish;
    throw "Invalid insert finish";
  }

  static function requireObj(raw:JsonObject, key:String, label:String):JsonObject {
    var value = CastingRecordCodec.jsonField(raw, key);
    var obj = value == null ? null : value.asObject();
    if (obj == null) throw 'Expected tooling object: $label';
    return obj;
  }

  static function object(o:JsonObject, fields:Array<String>, label:String):Void {
    for (entry in o) if (fields.indexOf(entry.name) < 0) throw 'Unknown $label field: ${entry.name}';
    for (key in fields) if (!o.has(key)) throw 'Missing $label field: $key';
  }

  static function array(o:JsonObject, key:String, limit:Int = MAX_RECORDS):Array<JsonValue> {
    var result = o.array(key);
    if (result == null) throw 'Expected tooling array: $key';
    if (result.length > limit) throw 'Too many tooling records: $key';
    return result;
  }

  static function stringValue(v:JsonValue, key:String):String {
    var result = v.asText();
    if (result == null) throw 'Expected tooling text: $key';
    if (result.trim().length == 0
      || result.length > 2048 || AssemblyCodec.containsNul(result)) throw 'Invalid tooling text: $key';
    if (key == "id" || key == "featureId" || key == "insertId") ToolingIds.validate(result);
    return result;
  }

  static function string(o:JsonObject, key:String):String {
    var result = o.string(key);
    if (result == null) throw 'Expected tooling text: $key';
    if (result.trim().length == 0
      || result.length > 2048 || AssemblyCodec.containsNul(result)) throw 'Invalid tooling text: $key';
    if (key == "id" || key == "featureId" || key == "insertId") ToolingIds.validate(result);
    return result;
  }

  static function nullableString(o:JsonObject,
      key:String):Null<String> return CastingRecordCodec.jsonField(o, key) == null ? null : string(o, key);

  static function number(o:JsonObject, key:String):Float {
    var value = o.number(key);
    if (value == null || !Math.isFinite(value)) throw 'Expected finite tooling number: $key';
    return value;
  }

  static function integerValue(v:JsonValue, key:String):Int {
    var n = v.asNumber();
    if (n == null || !Math.isFinite(n)) throw 'Expected finite tooling number: $key';
    if (n < 0 || n > 2147483647 || n != Math.floor(n)) throw 'Expected tooling integer: $key';
    return n.toInt();
  }

  static function integer(o:JsonObject, key:String):Int {
    var n = number(o, key);
    if (n < 0 || n > 2147483647 || n != Math.floor(n)) throw 'Expected tooling integer: $key';
    return n.toInt();
  }

  static function revision(o:JsonObject):Int {
    var n = integer(o, "revision");
    if (n < 1) throw "Tooling revision must be positive";
    return n;
  }

  static function positive(o:JsonObject, key:String):Float {
    var n = number(o, key);
    if (n <= 0) throw 'Expected positive tooling dimension: $key';
    return n;
  }

  static function nonnegative(o:JsonObject, key:String):Float {
    var n = number(o, key);
    if (n < 0) throw 'Expected nonnegative tooling value: $key';
    return n;
  }

  static function nullableNumber(o:JsonObject, key:String, mustBePositive:Bool):Null<Float>
    return CastingRecordCodec.jsonField(o, key) == null ? null : (mustBePositive ? positive(o, key) : number(o, key));

  static function evidence(o:JsonObject, key:String):Array<String> {
    var result:Array<String> = [];
    for (value in array(o, key, 64)) {
      var text = stringValue(value, "value");
      if (result.indexOf(text) >= 0) throw 'Duplicate evidence reference: $text';
      result.push(text);
    }
    std.Comparison.sort(result);
    return result;
  }

  static function frame(raw:JsonObject, key:String):AssemblyFrame {
    var p = requireObj(raw, key, key);
    object(p, ["x", "y", "z", "qx", "qy", "qz", "qw"], key);
    var result:AssemblyFrame = {
      x: number(p, "x"),
      y: number(p, "y"),
      z: number(p, "z"),
      qx: number(p, "qx"),
      qy: number(p, "qy"),
      qz: number(p, "qz"),
      qw: number(p, "qw")
    };
    AssemblyCodec.validateFrame(result);
    var norm = result.qx * result.qx + result.qy * result.qy + result.qz * result.qz + result.qw * result.qw;
    if (Math.abs(norm - 1) > 1e-8) throw "Tooling frame requires a unit quaternion";
    return result;
  }

  static function sameFrame(a:AssemblyFrame, b:AssemblyFrame):Bool {
    if (Math.abs(a.x - b.x) > 1e-8 || Math.abs(a.y - b.y) > 1e-8 || Math.abs(a.z - b.z) > 1e-8) return false;
    var dot = a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw;
    var sign = dot < 0 ? -1.0 : 1.0;
    return Math.abs(a.qx - sign * b.qx) <= 1e-8 && Math.abs(a.qy - sign * b.qy) <= 1e-8
      && Math.abs(a.qz - sign * b.qz) <= 1e-8 && Math.abs(a.qw - sign * b.qw) <= 1e-8;
  }

  static function checkSize(text:String):Void {
    if (text == null || text.length > MAX_TEXT_BYTES
      || std.bytes.Bytes.ofString(text).length > MAX_TEXT_BYTES) throw "Tooling document exceeds size limit";
  }

  static function unique<T>(items:Array<T>, key:T->String, label:String):Void {
    var ids = new Map<String, Bool>();
    for (item in items) {
      var id = key(item);
      if (ids.exists(id)) throw 'Duplicate tooling $label ID: $id';
      ids.set(id, true);
    }
    items.sort((a, b) -> std.Comparison.compare(key(a), key(b)));
  }

  /**
   * `value` as tooling text: each tooling type as its record, object keys sorted and every field spelled, null included,
   * so field construction order is irrelevant (`CanonicalJson.write`). The tooling files are written in it.
   */
  public static function canonical(value:Null<Any>):String return CanonicalJson.write(record(value));

  /**
   * The identity of `value`: the canonical digest of its record (`CanonicalJson.digest`), which a null field and an
   * absent one share. Every tooling id and fingerprint taken from a value's content is this.
   */
  public static function digest(value:Null<Any>):String return CanonicalJson.digest(record(value));

  /** `value` as plain JSON data: each tooling type as its record, arrays and objects through their items. */
  public static function record(value:Null<Any>):Null<Any> {
    if ((value is materia.tooling.process.CastingProcessSpec.CompoundThicknessLimit))
      return record(materia.tooling.process.CastingProcessSpec.ProcessSpecs.thicknessRecord(cast(value,
        materia.tooling.process.CastingProcessSpec.CompoundThicknessLimit)));
    if ((value is materia.casting.CastingInput))
      return record(materia.casting.CastingInput.CastingInputs.record(cast(value, materia.casting.CastingInput)));
    if ((value is materia.casting.CastingInput.CastingTextInput))
      return record(materia.casting.CastingInput.CastingInputs.textRecord(cast(value,
        materia.casting.CastingInput.CastingTextInput)));
    if ((value is materia.tooling.casting.FormerConstruction.FormerBuild))
      return record(materia.tooling.casting.FormerConstruction.buildRecord(cast(value,
        materia.tooling.casting.FormerConstruction.FormerBuild)));
    if ((value is materia.casting.CastingRegion))
      return record(materia.casting.CastingRegion.CastingRegionCodec.record(cast(value,
        materia.casting.CastingRegion)));
    if ((value is materia.tooling.process.FillAnalysis.FillPocketGeometry))
      return record(materia.tooling.process.FillAnalysis.FillGeometryRecords.pocket(cast(value,
        materia.tooling.process.FillAnalysis.FillPocketGeometry)));
    if ((value is materia.tooling.process.FillAnalysis.FillOpeningGeometry))
      return record(materia.tooling.process.FillAnalysis.FillGeometryRecords.opening(cast(value,
        materia.tooling.process.FillAnalysis.FillOpeningGeometry)));
    if ((value is materia.casting.InsertManufacturing.InsertBlank))
      return record(materia.casting.InsertManufacturing.InsertManufacturingCodec.blankRecord(cast(value,
        materia.casting.InsertManufacturing.InsertBlank)));
    if ((value is materia.casting.InsertManufacturing.InsertInspection))
      return record(materia.casting.InsertManufacturing.InsertManufacturingCodec.inspectionRecord(cast(value,
        materia.casting.InsertManufacturing.InsertInspection)));
    if ((value is materia.casting.CastingInterfaceContext.InterfaceContextSource))
      return record(materia.casting.CastingInterfaceContext.CastingInterfaceContexts.sourceRecord(cast(value,
        materia.casting.CastingInterfaceContext.InterfaceContextSource)));
    if ((value is materia.casting.InterfaceRelationship.InterfaceMember))
      return record(materia.casting.InterfaceRelationship.InterfaceRelationships.memberRecord(cast(value,
        materia.casting.InterfaceRelationship.InterfaceMember)));
    if ((value is materia.casting.InterfaceRelationship.InterfaceRelationshipKind))
      return record(materia.casting.InterfaceRelationship.InterfaceRelationships.kindRecord(cast(value,
        materia.casting.InterfaceRelationship.InterfaceRelationshipKind)));
    if ((value is materia.casting.InterfaceRelationship.RelationshipTolerance))
      return record(materia.casting.InterfaceRelationship.InterfaceRelationships.toleranceRecord(cast(value,
        materia.casting.InterfaceRelationship.RelationshipTolerance)));
    if ((value is materia.casting.FoundationDatumScheme.DatumReference))
      return record(materia.casting.FoundationDatumScheme.FoundationDatums.referenceRecord(cast(value,
        materia.casting.FoundationDatumScheme.DatumReference)));
    if ((value is materia.casting.InterfaceRequirement.PrecisionGeometry))
      return record(materia.casting.InterfaceRequirement.InterfaceRequirements.geometryRecord(cast(value,
        materia.casting.InterfaceRequirement.PrecisionGeometry)));
    if ((value is materia.casting.InsertSpec.InsertBody))
      return record(materia.casting.InsertSpec.InsertBodyCodec.record(cast(value,
        materia.casting.InsertSpec.InsertBody)));
    if ((value is materia.casting.CastingFeature.CastingGeometrySolid))
      return record(materia.casting.CastingFeature.CastingGeometrySolids.record(cast(value,
        materia.casting.CastingFeature.CastingGeometrySolid)));
    if ((value is materia.casting.InsertAnchorage.InsertAnchorLock))
      return record(materia.casting.InsertAnchorage.InsertAnchorageCodec.lockingRecord(cast(value,
        materia.casting.InsertAnchorage.InsertAnchorLock)));
    if ((value is materia.casting.InsertAnchorage))
      return record(materia.casting.InsertAnchorage.InsertAnchorageCodec.record(cast(value,
        materia.casting.InsertAnchorage)));
    if ((value is materia.casting.InsertOrigin))
      return record(materia.casting.InsertOrigin.InsertOriginCodec.record(cast(value, materia.casting.InsertOrigin)));
    if ((value is CastingSolid)) return record(materia.casting.CastingSolid.CastingSolidCodec.record(cast(value,
      CastingSolid)));
    if (value == null || (value is String) || (value is Bool) || (value is Float)
      || (value is std.json.JsonValue)) return value;
    if ((value is std.json.JsonObject)) return std.json.JsonValue.Object(cast(value, std.json.JsonObject));
    if ((value is Array)) return [for (item in (cast value:Array<Any>)) record(item)];
    return std.json.JsonValue.Object(std.json.JsonObject.of([
      for (key in runtime.DynamicAccess.fields(value))
        new std.json.JsonField(key, CanonicalJson.toJsonValue(record(runtime.DynamicAccess.field(value, key))))
    ]));
  }

}
