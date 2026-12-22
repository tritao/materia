import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinitionCodec;
import materia.hxd.AssemblyHxd;
import materia.hxd.AssemblyHxdSchema;
import materia.hxd.MateriaUnits;
import materia.project.SceneArtifact;
import std.bytes.Bytes;
import std.document.StructureEdit;

class AssemblyHxdTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("AssemblyHxdTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('AssemblyHxdTests failed ($message): expected $expected, got $actual');
  }

  static function bracketSource():String return Embed.text("../../examples/bracket-assembly.assembly.hxd");

  static function sharedUnitContexts():Void {
    // Verify MateriaUnits cadContext (mm base) and siContext (m base) cover all canonical suffixes
    final cad = MateriaUnits.cadContext();
    final si = MateriaUnits.siContext();
    for (suffix in [
      "mm", "m", "cm", "in", "ft", "deg", "rad", "ms", "s", "Hz", "m_s", "rad_s", "m_s2", "Nm_rad", "Nms_rad", "Pa",
      "bar", "N", "Nm", "kg"
    ]) {
      check(cad.units.exists(suffix), 'cadContext registers $suffix');
      check(si.units.exists(suffix), 'siContext registers $suffix');
    }
    final cadM = cad.units.get("m");
    final cadIn = cad.units.get("in");
    final siMm = si.units.get("mm");
    final siBar = si.units.get("bar");
    check(cadM != null && cadIn != null && siMm != null && siBar != null, "unit descriptors present");
    if (cadM != null && cadIn != null && siMm != null && siBar != null) {
      near(cadM.factor, 1000.0, "cadContext m -> 1000mm");
      near(cadIn.factor, 25.4, "cadContext in -> 25.4mm");
      near(siMm.factor, 0.001, "siContext mm -> 0.001m");
      near(siBar.factor, 1e5, "siContext bar -> 1e5 Pa");
    }
    check(AssemblyHxdSchema.slug("2nd Axis - Primary!") == "_2nd_axis_primary",
      "MateriaUnits slug normalizes leading digits and punctuation");
  }

  static function compileAndRoundTrip():Void {
    final doc = AssemblyHxd.parse(bracketSource()).unwrap();
    final def = doc.definition;
    final state = doc.state;

    check(def.schemaVersion == AssemblyDefinitionCodec.VERSION, "definition version matches v13");
    check(def.id == "Bracket Assembly", "assembly id matches root label");
    check(def.lengthUnit == "mm", "assembly length unit is mm");
    check(def.definitions.length == 4, "4 component definitions compiled");
    check(def.occurrences.length == 4, "4 occurrences compiled across both groups");
    check(def.joints.length == 2, "2 kinematic joints compiled");
    check(def.mates != null && def.mates.length == 1, "1 placement mate compiled");

    // Verify metadata
    check(doc.metadata.author == "Materia", "assembly author metadata preserved");
    final baseMeta = doc.metadata.components.get("base_plate");
    check(baseMeta != null && baseMeta.partSource == "mounting-plate.part.hxd" && baseMeta.material == "aluminium",
      "component part_source and material metadata preserved");

    // Verify connector frames (formula z = param.plate_thickness.value = 12mm, 90deg rz quaternion)
    final baseDef = def.definitions[0];
    near(baseDef.connectors[0].frame.z, 12.0, "base rail_origin z follows plate_thickness");
    near(baseDef.connectors[1].frame.x, 120.0, "base aux_mount x follows rail_span");
    final armDef = def.definitions[2];
    final tipFrame = armDef.connectors[1].frame;
    near(tipFrame.x, 80.0, "arm tip_flange x");
    near(tipFrame.qz, Math.sin(Math.PI / 4), "arm tip_flange rz=90deg qz");
    near(tipFrame.qw, Math.cos(Math.PI / 4), "arm tip_flange rz=90deg qw");

    // Verify joints and dimensional conversions
    final slide = def.joints[0];
    check(slide.id == "slide_x" && slide.type == AssemblyJointType.Prismatic && slide.role == AssemblyJointRole.Tree,
      "slide_x is prismatic tree joint");
    near(slide.defaultValue, 60.0, "slide_x default = rail_span / 2 = 60mm");
    final slideLower = slide.limits.lower;
    final slideUpper = slide.limits.upper;
    check(slideLower != null && slideUpper != null, "slide_x bounds populated");
    if (slideLower != null && slideUpper != null) {
      near(slideLower, 0.0, "slide_x lower 0mm");
      near(slideUpper, 120.0, "slide_x upper 120mm");
    }
    final slideVel = slide.limits.velocity;
    final slideEffort = slide.limits.effort;
    check(slideVel != null && slideEffort != null, "slide_x velocity/effort populated");
    if (slideVel != null && slideEffort != null) {
      near(slideVel, 250.0, "0.25 m/s -> 250 mm/s in mm assembly");
      near(slideEffort, 180.0, "180 N force ceiling");
    }

    final pivot = def.joints[1];
    check(pivot.id == "arm_pivot" && pivot.type == AssemblyJointType.Revolute, "arm_pivot is revolute joint");
    final pivotLower = pivot.limits.lower;
    final pivotUpper = pivot.limits.upper;
    final pivotVel = pivot.limits.velocity;
    final pivotEffort = pivot.limits.effort;
    if (pivotLower != null && pivotUpper != null && pivotVel != null && pivotEffort != null) {
      near(pivotLower, -Math.PI / 2, "arm_pivot lower -90deg in rad");
      near(pivotUpper, Math.PI / 2, "arm_pivot upper +90deg in rad");
      near(pivotVel, Math.PI, "180deg/s -> pi rad/s");
      near(pivotEffort, 12.0, "12 Nm torque ceiling");
    }

    // Verify mate
    final mates = def.mates;
    check(mates != null && mates[0].kind == AssemblyMateKind.Planar && mates[0].value == 0.0,
      "sensor_seat planar mate compiled");

    // Verify saved state record
    check(state.schemaVersion == AssemblyDefinitionCodec.VERSION && state.definition == def.id,
      "state header matches definition");
    check(state.jointCoordinates.length == 2, "2 joint coordinates in state");
    near(state.jointCoordinates[0].value, 30.0, "slide_x state coordinate = rail_span / 4 = 30mm");
    near(state.jointCoordinates[1].value, Math.PI / 6, "arm_pivot state coordinate = 30deg in rad");

    // Verify lossless round-trip through AssemblyDefinitionCodec AND SceneArtifact (.mtrg)
    final encodedDef = AssemblyDefinitionCodec.encode(def);
    final decodedDef = AssemblyDefinitionCodec.decode(encodedDef);
    check(AssemblyDefinitionCodec.same(def, decodedDef), "AssemblyDefinitionCodec round-trip is identical");
    final encodedState = AssemblyDefinitionCodec.encodeState(def, state);
    final decodedState = AssemblyDefinitionCodec.decodeState(decodedDef, encodedState);
    check(decodedState.jointCoordinates.length == 2, "AssemblyDefinitionCodec state round-trip preserves coordinates");

    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final parts = [for (comp in def.definitions) {
      id: comp.id,
      name: comp.id,
      red: 0.6,
      green: 0.6,
      blue: 0.65,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    }];
    final artifactBytes = SceneArtifact.encode({
      lengthUnit: def.lengthUnit,
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: def,
      assemblyState: state
    });
    final reopened = SceneArtifact.decode(artifactBytes);
    final reopenedDef = reopened.assemblyDefinition;
    final reopenedState = reopened.assemblyState;
    check(reopenedDef != null && reopenedState != null,
      "SceneArtifact (.mtrg) round-trip preserves compiled assembly definition and state");
    if (reopenedDef != null && reopenedState != null) {
      check(AssemblyDefinitionCodec.same(def, reopenedDef),
        "SceneArtifact decoded AssemblyDefinition equals HXD compiled definition");
      near(reopenedState.jointCoordinates[0].value, 30.0,
        "SceneArtifact decoded AssemblyStateRecord preserves joint coordinates");
    }
  }

  static function losslessEditsAndSetField():Void {
    final original = bracketSource();
    final doc = AssemblyHxd.parse(original).unwrap();

    // 1. Lossless edit via Binding.edit / editField on Rail Span (#0101): 120mm -> 200mm
    final stretched = doc.editField("0101", "value", MateriaUnits.lengthMm(200.0)).unwrap();
    final expectedSource = original.replace("value = 120mm // primary carriage travel",
      "value = 200mm // primary carriage travel");
    check(stretched.source == expectedSource,
      "Binding.edit preserves inline comments, formatting, and untouched formulas byte-for-byte");

    // Verify every dependent formula updated automatically
    final slide = stretched.definition.joints[0];
    near(slide.defaultValue, 100.0, "slide_x default recomputes to 200mm / 2 = 100mm");
    if (slide.limits.upper != null) near(slide.limits.upper, 200.0, "slide_x upper recomputes to 200mm");
    near(stretched.definition.definitions[0].connectors[1].frame.x, 200.0,
      "base aux_mount x recomputes to 200mm");
    near(stretched.state.jointCoordinates[0].value, 50.0,
      "state slide_x coordinate recomputes to 200mm / 4 = 50mm");

    // 2. Direct edit of a formula field is rejected cleanly, preserving snapshot
    final rejected = doc.editField("0701", "default_value", MateriaUnits.lengthMm(50.0));
    check(rejected.isErr(), "Binding.edit rejects editing a formula field directly");
    check(doc.source == original, "failed edit leaves original source untouched");

    // 3. Lossless insertion of unset optional field via Document.setField (visible = false on Aux Sensor #0504)
    final hidden = stretched.setField("0504", "visible", "false").unwrap();
    check(hidden.source.contains("// primary carriage travel")
      && hidden.source.contains("default_value = param.rail_span.value / 2")
      && hidden.source.contains("visible = false"),
      "Document.setField inserts unset optional field while preserving comments and formulas");
    var foundAux = false;
    for (occ in hidden.definition.occurrences) {
      if (occ.id == "aux_sensor") {
        foundAux = true;
        check(occ.visible == false, "setField visible=false compiles onto AssemblyComponentOccurrence");
      }
    }
    check(foundAux, "aux_sensor occurrence present after setField");
  }

  static function structuralRenameAndMove():Void {
    final doc = AssemblyHxd.parse(bracketSource()).unwrap();

    // 1. StructureTransaction.Rename: rename `param "Rail Span"` (#0101) -> "Stage Travel"
    //    All 5 references to `param.rail_span.value` must rewrite to `param.stage_travel.value`!
    final refsBefore = countOccurrences(doc.source, "param.rail_span.value");
    check(refsBefore == 5, 'expected 5 references to param.rail_span.value, got $refsBefore');
    final renamed = doc.renameBlock("0101", "Stage Travel").unwrap();
    check(!renamed.source.contains("param.rail_span"), "Rename rewrites all old param.rail_span references");
    check(countOccurrences(renamed.source, "param.stage_travel.value") == refsBefore,
      "all 5 formula references rewrite cleanly to param.stage_travel.value");
    check(renamed.source.contains("// primary carriage travel"), "Rename preserves inline comments");
    near(renamed.definition.joints[0].defaultValue, 60.0, "renamed assembly recompiles with identical values");

    // 2. StructureTransaction.Move: reparent `occurrence "Aux Sensor"` (#0504)
    //    from `group "Frame"` (#0401, path="frame") to `group "Motion Stage"` (#0402, path="motion")!
    final moved = renamed.moveBlock("0504", "0402").unwrap();
    var auxGroup:Null<String> = null;
    for (occ in moved.definition.occurrences) {
      if (occ.id == "aux_sensor") auxGroup = occ.groupPath;
    }
    check(auxGroup == "motion", 'StructureTransaction.Move updates occurrence groupPath to "motion", got $auxGroup');
    check(moved.source.contains("// primary carriage travel"), "Move preserves comments");

    // Verify moved assembly still passes AssemblyDefinitionCodec validation
    AssemblyDefinitionCodec.validate(moved.definition);
    AssemblyDefinitionCodec.validateState(moved.definition, moved.state);

    // 3. Move back via explicit StructureEdit.Move to root assembly (clears groupPath)
    final auxBlock = moved.blockById("0504");
    final rootBlock = moved.blockById("a001");
    check(auxBlock != null && rootBlock != null, "aux_sensor and root blocks exist");
    if (auxBlock != null && rootBlock != null) {
      final ungrouped = moved.restructure([StructureEdit.Move(auxBlock, rootBlock)]).unwrap();
      var ungroupedPath:Null<String> = "unexpected";
      for (occ in ungrouped.definition.occurrences) {
        if (occ.id == "aux_sensor") ungroupedPath = occ.groupPath;
      }
      check(ungroupedPath == null, "moving occurrence to root clears inherited groupPath");
    }
  }

  static function unitScalingAndDimensionValidation():Void {
    // Verify length_unit = "m" scales mm/cm/m expressions to metres cleanly AND validates dimension mismatches
    final metreSource =
      '
assembly "Metre Stage" #b001 {
  length_unit = "m"
  component "Base" #b010 {
    connector "Base Mount" #b011 { name = "mount" z = 50mm }
  }
  component "Slider" #b020 {
    connector "Slider Mount" #b021 { name = "mount" }
  }
  occurrence "Base Occ" #b030 { id = "base" component = "Base" grounded = true }
  occurrence "Slider Occ" #b031 { id = "slider" component = "Slider" z = 5cm }
  joint "Axis Z" #b040 {
    id = "axis_z"
    type = "prismatic"
    parent = "base"
    parent_connector = "mount"
    child = "slider"
    child_connector = "mount"
    axis = [0, 0, 1]
    lower = 0mm
    upper = 250mm
    velocity = 500mm_s
    effort = 100N
  }
}
';
    final doc = AssemblyHxd.parse(metreSource).unwrap();
    check(doc.definition.lengthUnit == "m", "length_unit = m preserved");
    near(doc.definition.definitions[0].connectors[0].frame.z, 0.05, "50mm scales to 0.05m");
    near(doc.definition.occurrences[1].initialPose.z, 0.05, "5cm scales to 0.05m");
    final joint = doc.definition.joints[0];
    final jointUpper = joint.limits.upper;
    final jointVel = joint.limits.velocity;
    if (jointUpper != null && jointVel != null) {
      near(jointUpper, 0.25, "250mm upper scales to 0.25m");
      near(jointVel, 0.5, "500mm_s scales to 0.5m/s");
    }

    // Putting an angle on a prismatic joint must fail cleanly
    final badUnitSource = metreSource.replace("upper = 250mm", "upper = 90deg");
    check(AssemblyHxd.parse(badUnitSource).isErr(), "prismatic joint rejects angle upper bound");
  }

  static function countOccurrences(text:String, needle:String):Int {
    var count = 0;
    var index = 0;
    while (true) {
      final found = text.indexOf(needle, index);
      if (found < 0) break;
      count++;
      index = found + needle.length;
    }
    return count;
  }

  public static function run():Void {
    sharedUnitContexts();
    compileAndRoundTrip();
    losslessEditsAndSetField();
    structuralRenameAndMove();
    unitScalingAndDimensionValidation();
  }
}
