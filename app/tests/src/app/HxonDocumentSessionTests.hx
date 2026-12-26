package app;

import app.HxonDocumentSession.HxonDocumentKind;
import materia.assembly.AssemblyDefinitionCodec;
import std.expression.Units;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/** Regression suite for `app.HxonDocumentSession` across `.part.hxon`, `.assembly.hxon`, and facility `.hxon`. */
class HxonDocumentSessionTests {
  public static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("HxonDocumentSessionTests failed: " + message);
  }

  public static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance) {
      throw new Exception('HxonDocumentSessionTests failed ($message): expected $expected, got $actual');
    }
  }

  static function repoRoot():String {
    var cursor = Files.workingDirectory().toString();
    while (true) {
      if (Files.metadata(cursor + "/core/cadkit/examples/mounting-plate.part.hxon").isOk()) return cursor;
      final parent = Path.of(cursor).parent();
      if (parent == null || parent.toString() == cursor) {
        throw new Exception("Could not locate Materia repository root for HXON example fixtures");
      }
      cursor = parent.toString();
    }
  }

  public static function countOccurrences(text:String, needle:String):Int {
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

  static function testMountingPlatePartSession(root:String):Void {
    final path = root + "/core/cadkit/examples/mounting-plate.part.hxon";
    final session = HxonDocumentSession.openPath(path).unwrap();
    try {
      check(session.kind == HxonDocumentKind.Part, "openPath dispatches .part.hxon to Part");
      check(session.path == path, "session records opened path");
      check(!session.dirty, "freshly opened part session is clean");
      check(!session.canUndo && !session.canRedo, "fresh part session has empty undo/redo stack");
      check(session.partDocument != null && session.assemblyDocument == null && session.facilityDocument == null,
        "only partDocument accessor is populated");

      final initialSource = session.source;
      final partDoc = session.partDocument;
      check(partDoc != null, "partDocument present");
      if (partDoc == null) return;
      final initialVolume = partDoc.result().volume();
      check(initialVolume > 0.0, "mounting-plate compiles positive OCCT solid volume");

      // 1. Scene tree structure
      final tree = session.sceneTree();
      check(tree.length == 17, 'mounting-plate scene tree has 17 blocks, got ${tree.length}');
      check(tree[0].id == "a001" && tree[0].kind == "part" && tree[0].label == "Mounting Plate"
        && tree[0].parentId == null && tree[0].depth == 0,
        "root scene node matches part Mounting Plate");
      final auxBossNode = session.sceneNode("0401");
      check(auxBossNode != null && auxBossNode.parentId == "0202" && auxBossNode.path == "cylinder.aux_boss"
        && auxBossNode.depth == 2,
        "Aux Boss scene node reflects Stand Boss body parent and 2-segment path");

      // 2. Inspector rows + formula awareness + "jump to driving field"
      final sketchRows = session.inspectorRows("0301");
      check(sketchRows.length > 0, "Plate Outline sketch exposes inspector rows");
      final widthRow = session.inspectorRow("0301", "width");
      check(widthRow != null && widthRow.isSet && widthRow.isFormula && !widthRow.isEditableLiteral,
        "sketch.width is marked as a set non-editable formula");
      if (widthRow != null) {
        check(widthRow.rawExpression == "param.plate_width.value", "rawExpression preserves source formula");
        check(widthRow.displayValue == "120mm", 'displayValue formats canonical length, got ${widthRow.displayValue}');
        check(widthRow.drivingTargets.length == 1
          && widthRow.drivingTargets[0].blockId == "0101"
          && widthRow.drivingTargets[0].blockKind == "param"
          && widthRow.drivingTargets[0].blockLabel == "Plate Width"
          && widthRow.drivingTargets[0].fieldName == "value",
          "jump-to-driving-field resolves sketch.width -> param #0101.value");
      }

      final bossRadiusRow = session.inspectorRow("0106", "value");
      check(bossRadiusRow != null && bossRadiusRow.isSet && !bossRadiusRow.isFormula
        && bossRadiusRow.isEditableLiteral && bossRadiusRow.displayValue == "16mm"
        && bossRadiusRow.drivingTargets.length == 0,
        "param Boss Radius value is an editable literal with no driving targets");

      final unsetDescRow = session.inspectorRow("0106", "description");
      check(unsetDescRow != null && !unsetDescRow.isSet && !unsetDescRow.required
        && unsetDescRow.rawExpression == null && unsetDescRow.evaluatedValue == null,
        "unset optional description field is exposed with isSet=false");

      // Direct drag on a formula field is rejected cleanly
      check(session.beginDrag("0401", "radius").isErr(), "beginDrag rejects formula field on Aux Boss");

      // 3. 60 Hz interactive drag preview -> cancelDrag restores exact pre-drag state & volume
      session.beginDrag("0106", "value").unwrap();
      check(session.isDragging, "session reports isDragging=true after beginDrag");
      session.updateDrag(Units.lengthMm(18.0)).unwrap();
      final step1Part = session.partDocument;
      check(step1Part != null && step1Part.lastEditWasIncremental && step1Part.lastRecomputedFeatureCount == 3,
        "drag step 1 recomputes ONLY 3 dirty features incrementally");
      check(session.source == initialSource, "committed source remains unchanged during drag preview");
      check(!session.canUndo, "drag preview does not pollute undo history");
      session.updateDrag(Units.lengthMm(22.0)).unwrap();
      final step2Part = session.partDocument;
      check(step2Part != null && step2Part.lastEditWasIncremental && step2Part.lastRecomputedFeatureCount == 3,
        "drag step 2 recomputes ONLY 3 dirty features incrementally");
      final preview22Volume = step2Part == null ? 0.0 : step2Part.result().volume();
      check(preview22Volume > initialVolume + 1000.0, "drag preview updates live OCCT solid volume");
      final previewRow = session.inspectorRow("0106", "value");
      check(previewRow != null && previewRow.displayValue == "22mm",
        "inspector row reflects live dragged preview value");

      // Cancel drag -> exact restoration
      session.cancelDrag().unwrap();
      check(!session.isDragging && !session.dirty && !session.canUndo,
        "cancelDrag clears dragging state without dirtying or pushing undo");
      check(session.source == initialSource, "cancelDrag preserves exact pre-drag source");
      final afterCancelPart = session.partDocument;
      check(afterCancelPart != null, "partDocument valid after cancelDrag");
      if (afterCancelPart != null) {
        near(afterCancelPart.result().volume(), initialVolume, "cancelDrag restores exact pre-drag OCCT volume");
      }

      // 4. 60 Hz interactive drag preview -> commitDrag produces ONE undo entry & preserves comments/formulas
      session.beginDrag("0106", "value").unwrap();
      session.updateDrag(Units.lengthMm(18.0)).unwrap();
      session.updateDrag(Units.lengthMm(20.0)).unwrap();
      session.updateDrag(Units.lengthMm(22.0)).unwrap();
      check(session.undoCount == 0, "multi-step drag pushes zero undo entries before commitDrag");
      session.commitDrag().unwrap();
      check(!session.isDragging && session.dirty && session.undoCount == 1,
        "commitDrag produces exactly ONE undo entry and marks session dirty");
      final expectedAfterDrag = initialSource.replace("value = 16mm // offset stand boss radius",
        "value = 22mm // offset stand boss radius");
      check(session.source == expectedAfterDrag,
        "commitDrag preserves inline comments, formatting, and untouched formulas byte-for-byte");
      final committedPart = session.partDocument;
      check(committedPart != null, "partDocument valid after commitDrag");
      if (committedPart != null) {
        near(committedPart.result().volume(), preview22Volume,
          "committed OCCT volume matches final drag preview volume");
      }

      // 5. setFieldExpression on an unset optional field (`description` on #0106)
      session.setFieldExpression("0106", "description", '"Offset stand-off boss radius"').unwrap();
      check(session.undoCount == 2, "setFieldExpression pushes second undo entry");
      check(session.source.contains('description = "Offset stand-off boss radius"')
        && session.source.contains("// primary X span")
        && session.source.contains("radius = param.boss_radius.value"),
        "setFieldExpression inserts unset optional field while preserving comments and formulas");
      final setDescRow = session.inspectorRow("0106", "description");
      check(setDescRow != null && setDescRow.isSet && setDescRow.displayValue == "Offset stand-off boss radius",
        "inspector row now reports description as set");

      // 6. renameBlock (`param "Plate Thickness"` #0103 -> "Base Height") & moveBlock (#0402 -> root #a001)
      session.renameBlock("0103", "Base Height").unwrap();
      check(!session.source.contains("param.plate_thickness"), "renameBlock rewrites all plate_thickness refs");
      check(countOccurrences(session.source, "param.base_height.value") == 2,
        "both references rewrite cleanly to param.base_height.value");
      final extrudeTargets = session.drivingTargets("0302", "amount");
      check(extrudeTargets.length == 1 && extrudeTargets[0].blockId == "0103"
        && extrudeTargets[0].blockLabel == "Base Height",
        "jump-to-driving-field reflects renamed param label");

      session.moveBlock("0402", "a001").unwrap();
      final movedFilletNode = session.sceneNode("0402");
      check(movedFilletNode != null && movedFilletNode.parentId == "a001",
        "moveBlock reparents Boss Top Fillet to root part");
      final movedPart = session.partDocument;
      check(movedPart != null && movedPart.bodyOfBlockId("0402") == null,
        "DocumentHxon reflects moved fillet outside Stand Boss body");
      if (movedPart != null) {
        near(movedPart.result().volume(), preview22Volume, "rename + move preserve exact OCCT solid volume");
      }

      // Deleting a referenced param is rejected cleanly without mutating state
      final sourceBeforeReject = session.source;
      check(session.deleteBlock("0101").isErr(), "deleteBlock rejects deleting referenced param Plate Width");
      check(session.source == sourceBeforeReject, "rejected deleteBlock leaves source intact");

      // 7. Full undo / redo round-trip verifying exact source and OCCT solid volume at every step
      final finalSource = session.source;
      check(session.undoCount == 4, 'expected 4 undo entries, got ${session.undoCount}');
      check(session.undo().unwrap(), "undo 1 (moveBlock)");
      final undoneMoveNode = session.sceneNode("0402");
      check(undoneMoveNode != null && undoneMoveNode.parentId == "0202",
        "undo restores Boss Top Fillet under Stand Boss");
      check(session.undo().unwrap(), "undo 2 (renameBlock)");
      check(session.source.contains("param.plate_thickness.value"), "undo restores Plate Thickness references");
      check(session.undo().unwrap(), "undo 3 (setFieldExpression)");
      check(session.source == expectedAfterDrag, "undo restores post-drag source byte-for-byte");
      check(session.undo().unwrap(), "undo 4 (commitDrag)");
      check(session.source == initialSource && !session.dirty && !session.canUndo,
        "undoing all edits restores initial source byte-for-byte and clears dirty");
      final fullyUndonePart = session.partDocument;
      check(fullyUndonePart != null, "partDocument valid after full undo");
      if (fullyUndonePart != null) {
        near(fullyUndonePart.result().volume(), initialVolume,
          "full undo restores exact initial OCCT solid volume");
      }

      // Redo all 4 operations back to final state
      check(session.redoCount == 4, "redo stack holds 4 entries");
      while (session.canRedo) check(session.redo().unwrap(), "redo step succeeds");
      check(session.source == finalSource && session.dirty && !session.canRedo,
        "full redo restores exact final source byte-for-byte");
      final redonePart = session.partDocument;
      check(redonePart != null, "partDocument valid after full redo");
      if (redonePart != null) {
        near(redonePart.result().volume(), preview22Volume, "full redo restores exact final OCCT solid volume");
      }
    } catch (error:Exception) {
      session.dispose();
      throw error;
    }
    session.dispose();
    // dispose() must be idempotent
    session.dispose();
    check(session.isDisposed && session.partDocument == null, "disposed session releases DocumentHxon cleanly");
    check(session.editField("0106", "value", Units.lengthMm(10.0)).isErr(),
      "disposed session rejects further edits");
  }

  static function testBracketAssemblySession(root:String):Void {
    final path = root + "/core/projectkit/examples/bracket-assembly.assembly.hxon";
    final session = HxonDocumentSession.openPath(path).unwrap();
    try {
      check(session.kind == HxonDocumentKind.Assembly, "openPath dispatches .assembly.hxon to Assembly");
      check(!session.dirty && session.assemblyDocument != null, "assembly session opens cleanly");

      final initialSource = session.source;
      final initialAsm = session.assemblyDocument;
      check(initialAsm != null, "assemblyDocument present");
      if (initialAsm == null) return;
      final initialDef = initialAsm.definition;
      final initialState = initialAsm.state;

      // 1. Scene tree & formula-aware inspector rows
      final tree = session.sceneTree();
      check(tree.length == 27, 'bracket-assembly scene tree has 27 blocks, got ${tree.length}');
      final slideDefaultRow = session.inspectorRow("0701", "default_value");
      check(slideDefaultRow != null && slideDefaultRow.isSet && slideDefaultRow.isFormula
        && !slideDefaultRow.isEditableLiteral && slideDefaultRow.rawExpression == "param.rail_span.value / 2"
        && slideDefaultRow.displayValue == "60mm",
        "joint Slide X default_value is a formula evaluating to 60mm");
      if (slideDefaultRow != null) {
        check(slideDefaultRow.drivingTargets.length == 1
          && slideDefaultRow.drivingTargets[0].blockId == "0101"
          && slideDefaultRow.drivingTargets[0].blockLabel == "Rail Span"
          && slideDefaultRow.drivingTargets[0].fieldName == "value",
          "jump-to-driving-field resolves joint.slide_x.default_value -> param #0101.value");
      }

      final pivotLowerRow = session.inspectorRow("0702", "lower");
      check(pivotLowerRow != null && pivotLowerRow.isFormula && pivotLowerRow.drivingTargets.length == 1
        && pivotLowerRow.drivingTargets[0].blockId == "0102",
        "negated formula -param.arm_swing.value is detected as formula pointing to #0102");

      // 2. Drag preview -> cancel -> drag preview -> commit on Rail Span (#0101)
      session.beginDrag("0101", "value").unwrap();
      session.updateDrag(Units.lengthMm(180.0)).unwrap();
      check(session.source == initialSource && !session.canUndo,
        "assembly drag preview leaves source & undo untouched");
      final previewAsm = session.assemblyDocument;
      check(previewAsm != null, "preview assemblyDocument available");
      if (previewAsm != null) {
        near(previewAsm.definition.joints[0].defaultValue, 90.0, "preview slide_x default = 180/2 = 90mm");
      }
      session.cancelDrag().unwrap();
      final cancelledAsm = session.assemblyDocument;
      check(cancelledAsm != null && AssemblyDefinitionCodec.same(cancelledAsm.definition, initialDef),
        "cancelDrag restores exact pre-drag AssemblyDefinition");

      session.beginDrag("0101", "value").unwrap();
      session.updateDrag(Units.lengthMm(160.0)).unwrap();
      session.updateDrag(Units.lengthMm(200.0)).unwrap();
      session.commitDrag().unwrap();
      check(session.undoCount == 1 && session.dirty, "commitDrag pushes ONE undo entry");
      final afterDragAsm = session.assemblyDocument;
      check(afterDragAsm != null, "assemblyDocument valid after commitDrag");
      if (afterDragAsm == null) return;
      final afterDragDef = afterDragAsm.definition;
      near(afterDragDef.joints[0].defaultValue, 100.0, "committed slide_x default = 200/2 = 100mm");
      near(afterDragAsm.state.jointCoordinates[0].value, 50.0, "committed state slide_x = 200/4 = 50mm");

      // 3. setFieldExpression on unset optional field (`visible = false` on Aux Sensor #0504)
      final visibleBefore = session.inspectorRow("0504", "visible");
      check(visibleBefore != null && !visibleBefore.isSet, "Aux Sensor visible starts unset");
      session.setFieldExpression("0504", "visible", "false").unwrap();
      final hiddenAsm = session.assemblyDocument;
      check(hiddenAsm != null, "assemblyDocument valid after setFieldExpression");
      if (hiddenAsm != null) {
        var foundHidden = false;
        for (occ in hiddenAsm.definition.occurrences) {
          if (occ.id == "aux_sensor") foundHidden = occ.visible == false;
        }
        check(foundHidden, "setFieldExpression visible=false compiles onto occurrence");
      }

      // 4. renameBlock (#0101 -> "Stage Travel"), moveBlock (#0504 -> group "Motion Stage" #0402), deleteBlock (#0601 mate)
      session.renameBlock("0101", "Stage Travel").unwrap();
      check(countOccurrences(session.source, "param.stage_travel.value") == 5,
        "renameBlock rewrites all 5 rail_span references to stage_travel");
      session.moveBlock("0504", "0402").unwrap();
      final movedNode = session.sceneNode("0504");
      check(movedNode != null && movedNode.parentId == "0402", "moveBlock reparents Aux Sensor to Motion Stage");

      // Deleting a referenced param must fail cleanly; deleting unreferenced mate #0601 must succeed
      check(session.deleteBlock("0101").isErr(), "deleteBlock rejects deleting referenced Stage Travel param");
      session.deleteBlock("0601").unwrap();
      final noMateAsm = session.assemblyDocument;
      check(noMateAsm != null && (noMateAsm.definition.mates == null || noMateAsm.definition.mates.length == 0),
        "deleteBlock removes unreferenced mate Sensor Seat cleanly");
      final finalSource = session.source;
      final finalDef = noMateAsm == null ? initialDef : noMateAsm.definition;

      // 5. Undo all 5 edits -> verify exact AssemblyDefinition + AssemblyStateRecord parity -> Redo all 5
      check(session.undoCount == 5, 'expected 5 undo entries, got ${session.undoCount}');
      while (session.canUndo) check(session.undo().unwrap(), "assembly undo step succeeds");
      check(session.source == initialSource && !session.dirty, "full undo restores exact initial assembly source");
      final restoredAsm = session.assemblyDocument;
      check(restoredAsm != null, "assemblyDocument valid after full undo");
      if (restoredAsm != null) {
        check(AssemblyDefinitionCodec.same(restoredAsm.definition, initialDef),
          "full undo restores exact AssemblyDefinition parity");
        near(restoredAsm.state.jointCoordinates[0].value, initialState.jointCoordinates[0].value,
          "full undo restores exact AssemblyStateRecord parity");
      }

      while (session.canRedo) check(session.redo().unwrap(), "assembly redo step succeeds");
      check(session.source == finalSource && session.dirty, "full redo restores exact final assembly source");
      final redoneAsm = session.assemblyDocument;
      check(redoneAsm != null && AssemblyDefinitionCodec.same(redoneAsm.definition, finalDef),
        "full redo restores exact final AssemblyDefinition parity");
    } catch (error:Exception) {
      session.dispose();
      throw error;
    }
    session.dispose();
  }

  static function testStudioFacilitySession(root:String):Void {
    final path = root + "/aec/bimkit/examples/studio.hxon";
    final session = HxonDocumentSession.openPath(path).unwrap();
    try {
      check(session.kind == HxonDocumentKind.Facility, "openPath dispatches studio.hxon by header to Facility");
      check(!session.dirty && session.facilityDocument != null, "facility session opens cleanly");

      final initialSource = session.source;
      final initialFac = session.facilityDocument;
      check(initialFac != null, "facilityDocument present");
      if (initialFac == null) return;
      final initialGround = initialFac.elementByBlockId("0301");
      check(initialGround != null && initialFac.model.containedElements(initialGround.id).length == 9,
        "studio ground storey starts with 9 contained elements");

      // 1. Scene tree & multi-hop formula inspector rows
      final tree = session.sceneTree();
      check(tree.length == 24, 'studio.hxon scene tree has 24 blocks, got ${tree.length}');
      final win2Along = session.inspectorRow("0602", "along");
      check(win2Along != null && win2Along.isFormula
        && win2Along.rawExpression == "wall.north_exterior_wall.length - 2.4m"
        && win2Along.displayValue == "3600mm",
        "North Window 02 along formula evaluates to 3600mm");
      if (win2Along != null) {
        check(win2Along.drivingTargets.length == 1
          && win2Along.drivingTargets[0].blockId == "0501"
          && win2Along.drivingTargets[0].blockLabel == "North Exterior Wall"
          && win2Along.drivingTargets[0].fieldName == "length",
          "jump-to-driving-field resolves window #0602.along -> wall #0501.length");
      }

      final win2Sill = session.inspectorRow("0602", "sill");
      check(win2Sill != null && win2Sill.isFormula && win2Sill.drivingTargets.length == 1
        && win2Sill.drivingTargets[0].blockId == "0601" && win2Sill.drivingTargets[0].fieldName == "sill",
        "jump-to-driving-field resolves window #0602.sill -> window #0601.sill");

      // 2. Drag preview on North Exterior Wall length (#0501) -> commit
      session.beginDrag("0501", "length").unwrap();
      session.updateDrag(Units.lengthMm(6500.0)).unwrap();
      session.updateDrag(Units.lengthMm(7000.0)).unwrap();
      check(session.source == initialSource && session.undoCount == 0,
        "facility drag preview does not modify committed source or undo history");
      session.commitDrag().unwrap();
      check(session.undoCount == 1 && session.dirty, "facility commitDrag pushes ONE undo entry");
      check(session.source.contains("length = 7m // primary building span"),
        "facility commitDrag preserves metres suffix and inline comment");

      // 3. setFieldExpression on unset optional field (`load_bearing = true` on #0501)
      final lbBefore = session.inspectorRow("0501", "load_bearing");
      check(lbBefore != null && !lbBefore.isSet, "wall load_bearing starts unset");
      session.setFieldExpression("0501", "load_bearing", "true").unwrap();
      final lbAfter = session.inspectorRow("0501", "load_bearing");
      check(lbAfter != null && lbAfter.isSet && lbAfter.displayValue == "true",
        "setFieldExpression sets load_bearing on North Exterior Wall");

      // 4. renameBlock (#0501 -> "North Main Wall"), moveBlock (Lobby Door #0603 -> South Exterior Wall #0502),
      //    deleteBlock (Workshop space #0402)
      session.renameBlock("0501", "North Main Wall").unwrap();
      check(countOccurrences(session.source, "wall.north_main_wall.length") == 7,
        "renameBlock rewrites all 7 wall.north_exterior_wall references");
      session.moveBlock("0603", "0502").unwrap();
      check(session.sceneNode("0603")?.parentId == "0502",
        "moveBlock rehosts Lobby Door onto South Exterior Wall");

      check(session.deleteBlock("0501").isErr(), "deleteBlock rejects deleting referenced North Main Wall");
      session.deleteBlock("0402").unwrap();
      final afterDeleteFac = session.facilityDocument;
      check(afterDeleteFac != null, "facilityDocument valid after deleting Workshop space");
      if (afterDeleteFac != null) {
        final groundAfter = afterDeleteFac.elementByBlockId("0301");
        check(groundAfter != null && afterDeleteFac.model.containedElements(groundAfter.id).length == 8,
          "deleting Workshop space reduces ground storey containment from 9 to 8");
      }

      // 5. Undo all 5 edits -> verify exact source & BIM containment parity -> Redo all 5
      final finalSource = session.source;
      check(session.undoCount == 5, 'expected 5 undo entries, got ${session.undoCount}');
      while (session.canUndo) check(session.undo().unwrap(), "facility undo step succeeds");
      check(session.source == initialSource && !session.dirty, "full undo restores exact studio.hxon source");
      final restoredFac = session.facilityDocument;
      check(restoredFac != null, "facilityDocument valid after full undo");
      if (restoredFac != null) {
        final groundRestored = restoredFac.elementByBlockId("0301");
        check(groundRestored != null && restoredFac.model.containedElements(groundRestored.id).length == 9,
          "full undo restores all 9 ground storey elements");
      }

      while (session.canRedo) check(session.redo().unwrap(), "facility redo step succeeds");
      check(session.source == finalSource && session.dirty, "full redo restores exact final facility source");
    } catch (error:Exception) {
      session.dispose();
      throw error;
    }
    session.dispose();
  }

  static function testDirectEditAndOpenSourceDispatch():Void {
    // Verify openSource dispatches by root block header without a file path, plus editField, removeField,
    // insertBlock, and markSaved.
    final partSource =
      '
part "Mini Block" #c001 {
  length_unit = "mm"
  param "Width" #c010 { value = 40mm }
  block "Base" #c020 { x = param.width.value y = 20mm z = 10mm }
}
';
    final session = HxonDocumentSession.openSource(partSource).unwrap();
    {
      defer session.dispose();
      check(session.kind == HxonDocumentKind.Part && session.path == null,
        "openSource dispatches part without file path");
      session.editField("c010", "value", Units.lengthMm(50.0)).unwrap();
      check(session.dirty && session.undoCount == 1, "editField marks dirty and records undo");
      final p = session.partDocument;
      check(p != null, "partDocument present");
      if (p != null) near(p.result().volume(), 50.0 * 20.0 * 10.0, "50x20x10 block volume = 10000 mm^3");
      session.markSaved("/tmp/mini-block.part.hxon");
      check(!session.dirty && session.path == "/tmp/mini-block.part.hxon", "markSaved clears dirty and updates path");

      // Insert an unused param block, set & remove an optional field, then delete the inserted block
      session.insertBlock("c001", 'param "Spare" #c011 { value = 5mm }').unwrap();
      check(session.sceneNode("c011") != null, "insertBlock adds Spare param to scene tree");
      session.setFieldExpression("c011", "description", '"Temporary spare parameter"').unwrap();
      check(session.inspectorRow("c011", "description")?.isSet == true, "setFieldExpression sets Spare.description");
      session.removeField("c011", "description").unwrap();
      check(session.inspectorRow("c011", "description")?.isSet == false, "removeField clears Spare.description");
      session.deleteBlock("c011").unwrap();
      check(session.sceneNode("c011") == null, "deleteBlock removes unreferenced Spare param");

      // Direct editField on a formula field fails cleanly
      check(session.editField("c020", "x", Units.lengthMm(60.0)).isErr(),
        "editField rejects editing a formula field directly");
    }
    // Unsupported root kind fails cleanly
    check(HxonDocumentSession.openSource('unknown "Oops" #d001 {}').isErr(),
      "openSource rejects unknown root block kind");
  }

  static function testLug(root:String):Void {
    final session = HxonDocumentSession.openPath(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    defer session.dispose();
    final source = session.source;
    final row = session.inspectorRow("41", "length");
    check(row != null && row.isEditableLiteral, "reach is a driving dimension");
    session.editField("41", "length", Units.lengthMm(75)).unwrap();
    final part = session.partDocument ?? throw new Exception("Missing edited lug");
    near(part.result().bounds().get_min().get_x(), -75, "edited reach");
    check(session.editField("41", "length", Units.lengthMm(-5)).isErr(), "reject negative reach");
    check(session.undoCount == 1 && session.source == source.replace("60mm", "75mm"), "atomic rejected edit");
    check(session.undo().unwrap() && session.source == source && !session.dirty, "restore original lug");
    check(session.redo().unwrap() && session.source == source.replace("60mm", "75mm"), "redo reach");
  }

  static function testSketchInput(root:String):Void {
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap()
      .replace("#aa03 {", '#aa03 { length_unit = "cm"');
    final session = HxonDocumentSession.openPart(source).unwrap();
    defer session.dispose();
    final initial = session.revision;
    check(session.editSketchDimension("b1", "41", "7", initial).isErr(), "reject foreign dimension");
    check(session.editSketchDimension("a1", "41", "x = 7", initial).isErr(), "never discard an assignment");
    session.editSketchDimension("a1", "41", "7.5", initial).unwrap();
    check(session.source == source.replace("60mm", "75mm"), "bare input uses part units");
    check(session.editSketchDimension("a1", "42", "9 mm", initial).isErr(), "reject stale draft");
    session.editSketchDimension("a1", "42", "9 mm", session.revision).unwrap();
    check(session.source == source.replace("60mm", "75mm").replace("8mm", "9mm"), "explicit units override display");
    check(session.undoCount == 2 && session.undo().unwrap() && session.undo().unwrap()
      && session.source == source, "one history entry per accepted dimension");
    final formula = HxonDocumentSession.openPart(source.replace("60mm", "30mm + 30mm")).unwrap();
    defer formula.dispose();
    check(formula.editSketchDimension("a1", "41", "8", formula.revision).isErr()
      && !formula.dirty && !formula.canUndo, "dimension input preserves formulas");
    final named = HxonDocumentSession.openPart(source, "/parts/lug.part.hxon").unwrap();
    defer named.dispose();
    final refusal = switch named.sketchDimensionValue("a1", "41", "reach = 8", named.revision) {
      case Err(problem): problem;
      case Ok(_): "";
    };
    check(refusal.contains("lug.part.hxon") && named.drivenDimensionProblem().contains("lug.part.hxon"),
      'dimension messages name the file to edit: $refusal');
  }

  static function dimensionDrafts(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("dimensions-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap()
      .replace("#aa03 {", '#aa03 { length_unit = "cm" // keep this comment');
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing cm part");
    function type(id:String, keys:Array<String>):Void {
      check(scene.sketchBeginDimensionEdit(id), "open shared dimension " + id);
      for (key in keys) check(scene.sketchKey(key), "type " + key);
    }
    type("41", ["7", ".", "5", "Enter"]);
    check(part.editingSketch && session.isDirty() && !session.document.canUndo, "only draft has history");
    near(scene.sketchDraftSolution()?.x("11") ?? 0, -7.5, "solved reach preview");
    check(part.current.source == source && part.edit("41", "length", Units.lengthMm(85), 0).isErr(),
      "isolate draft from inspector");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap() == source, "save cannot lose the draft");
    type("42", ["0", "Enter"]);
    check(scene.sketchDimensionError() != "" && part.applySketch().isErr(), "invalid input keeps editor open");
    check(scene.sketchKey("Escape") && scene.sketchEditingDimension() == null, "escape only cancels typing");
    part.cancelSketch();
    check(!session.isDirty() && scene.sketchEditor() == null && part.current.source == source, "discard entire draft");
    type("41", ["7", ".", "5", "Enter"]);
    type("42", ["0", ".", "9", "Enter"]);
    check(scene.sketchUndo() && scene.sketchRedo() && !session.document.canUndo, "undo and redo locally");
    check(scene.canApplySelectedSketchEdit() && scene.applySelectedSketchEdit(), "apply both dimensions");
    final after = source.replace("60mm", "75mm").replace("8mm", "9mm");
    check(part.current.source == after && scene.sketchEditor() == null, "preserve units, comment and seeds");
    check(session.document.undo() && part.current.source == source && !session.document.canUndo, "one project undo");
    check(session.document.redo() && part.current.source == after, "redo both dimensions");
    type("41", ["8", "Enter"]);
    check(scene.sketchUndo() && !part.applySketch().unwrap() && part.current.source == after, "no-op apply");
    type("41", ["8", "Enter"]);
    part.current.editField("41", "length", Units.lengthMm(77)).unwrap();
    check(part.applySketch().isErr() && part.editingSketch, "reject stale source and retain draft");
    part.cancelSketch();
    Files.writeText(path, source.replace("60mm", "30mm + 30mm")).unwrap();
    session.open(path);
    check(!session.scene.sketchBeginDimensionEdit("41") && !session.isDirty(), "formula cannot open for typing");
    final dependent = source.replace("amount = 12mm", "amount = 75mm - distance.reach.length");
    Files.writeText(path, dependent).unwrap();
    session.open(path);
    final driven = session.scene.part ?? throw new Exception("Missing dependent part");
    final mesh = session.scene.records()[0].meshSnapshot;
    check(session.scene.sketchBeginDimensionEdit("41"), "open dependent reach");
    for (key in ["7", ".", "5", "Enter"]) session.scene.sketchKey(key);
    check(!session.scene.applySelectedSketchEdit() && driven.editingSketch && driven.sketchMessage != ""
      && driven.current.source == dependent && session.scene.records()[0].meshSnapshot == mesh
      && !session.document.canUndo,
      "failed zero-depth extrusion keeps draft, source and mesh");
    check(driven.sketchMessage.indexOf("unwrap()") < 0 && session.scene.sketchUndo()
      && session.scene.sketchBeginDimensionEdit("41"), "failed Apply keeps an editable draft with a clean diagnostic");
    for (key in ["7", "Enter"]) session.scene.sketchKey(key);
    check(session.scene.applySelectedSketchEdit() && driven.current.source == dependent.replace("60mm", "70mm"),
      "correct the draft and preserve the dependent formula");
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final multi = session.scene.part ?? throw new Exception("Missing two-sketch part");
    check(session.scene.sketchBeginDimensionEdit("41") && !multi.selectSketch("a2"), "protect target while editing");
    check(session.scene.cancelSelectedSketchEdit(), "shared cancel command");
    check(multi.selectSketch("a2") && !session.scene.sketchBeginDimensionEdit("41"), "reject foreign dimension");
  }

  static function desktopPart(root:String):Void {
    final file = root + "/core/cadkit/examples/lug.part.hxon";
    final path =
      std.process.Environment.temporaryDirectory().join("lug-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final controller = new SceneDocumentController(session, (_, _, done) -> done(file, null),
      () -> {}, () -> {}, () -> {});
    controller.requestOpen();
    check(!controller.needsTrustConfirmation() && controller.error == null, "open a data-only HXON part");
    final part = session.scene.part ?? throw new Exception("Missing part host");
    final source = part.current.source;
    final initial = session.scene.records()[0];
    near(initial.width, 0.080, "initial viewport metres", 0.00001);
    check(!session.isDirty() && !session.scene.canMoveObject(initial.id), "source owns part placement");
    final dims = part.activeSketch ?? throw new Exception("Missing dimensions");
    check(dims.annotations(0.1).length == 2 && session.scene.sketchBeginDimensionEdit("41"), "reach annotation");
    for (key in ["7", "5", "Enter"]) check(session.scene.sketchKey(key), "dimension key " + key);
    check(part.current.source == source && session.scene.records()[0].meshSnapshot == initial.meshSnapshot,
      "typing leaves published source and viewport mesh untouched");
    check(part.applySketch().unwrap(), "apply reach");
    final edited = source.replace("60mm", "75mm");
    check(part.current.source == edited && session.isDirty(), "viewport edit publishes source");
    final changed = session.scene.records()[0];
    near(changed.width, 0.095, "regenerated viewport metres", 0.00001);
    check(initial.meshSnapshot != changed.meshSnapshot, "mesh invalidated");
    check(part.editDimension("a1", "41", "71", 0).isErr(), "reject stale handle");
    check(part.edit("41", "length", Units.lengthMm(-3), part.revision).isErr(), "reject invalid geometry");
    check(session.scene.records()[0].meshSnapshot == changed.meshSnapshot && part.current.source == edited,
      "failure leaves source and mesh intact");
    check(session.document.undo() && !session.isDirty() && part.current.source == source, "undo to opening");
    check(session.document.redo() && part.current.source == edited, "redo to edited");
    final rows = app.editor.PartInspector.rows(part);
    check(rows.length == 3, "driving dimensions and extrusion");
    final amount = rows.find(row -> row.id == "part.b1.amount") ?? throw new Exception("Missing extrusion");
    final commit = amount.commit ?? throw new Exception("Missing inspector commit");
    final context = new haxeon.ui.core.Command.CommandContext(session.document);
    check(commit(context, Float(16), null).isApplied(), "inspector commit");
    near(session.scene.records()[0].depth, 0.016, "inspector regeneration", 0.00001);
    check(!commit(context, Float(17), null).isApplied(), "stale inspector row rejected");
    check(session.document.undo() && part.current.source == edited, "inspector shares project history");
    var refused = false;
    try session.save(path + ".json") catch (_:Exception) refused = true;
    check(refused && session.path == file && session.isDirty(), "refuse lossy save");
    check(!session.scene.canCreate() && !session.scene.duplicateSelected()
      && !session.scene.deleteSelected(), "source-owned geometry");
    session.save(path);
    defer Files.delete(path).unwrap();
    check(!session.isDirty() && Files.readText(path).unwrap() == edited, "save exact HXON");
    session.open(path);
    check(part.current.isDisposed && Present.of(session.scene.part?.current).source == edited, "release and reopen");
    near(session.scene.records()[0].width, 0.095, "reopened geometry", 0.00001);
    final reopened = session.scene;
    Files.writeText(path, "part {").unwrap();
    controller.requestOpenPath(path);
    check(controller.error != null && !controller.needsTrustConfirmation()
      && session.scene == reopened && Present.of(reopened.part?.current).source == edited,
      "bad part keeps live document");
    session.newDocument();
    check(session.scene.part == null, "normal scene restored");
  }

  public static function pickTool(part:HxonPartProject, name:String):Void {
    check(part.beginSketch() && part.scene.sketchSetTool("tool:" + name), "pick " + name);
  }

  public static function sketchClick(part:HxonPartProject, x:Float, y:Float, pixel:Float, ctrl:Bool = false):Void {
    check(part.scene.sketchPointer(0, x, y, pixel, false, ctrl) && part.scene.sketchPointer(2, x, y, pixel), "click");
  }

  public static function drawProfile(part:HxonPartProject, tool:String, x:Float, y:Float, u:Float, v:Float,
      ctrl:Bool = false, pixel:Float = 0.1):Void {
    pickTool(part, tool);
    sketchClick(part, x, y, pixel, ctrl);
    sketchClick(part, u, v, pixel, ctrl);
  }

  public static function publishSketch(part:HxonPartProject):Void {
    check(part.scene.applySelectedSketchEdit(), "publish sketch: " + part.sketchMessage);
  }

  /** A two-storey building with a roof option, a wall option, and the option that combines both. */
  static function variantFiles(directory:Path):{base:String, roof:String, wall:String, both:String} {
    final files = {
      base: directory.join("house.hxon").toString(),
      roof: directory.join("roof.hxon").toString(),
      wall: directory.join("wall.hxon").toString(),
      both: directory.join("both.hxon").toString()
    };
    Files.writeText(files.base, Files.readText(repoRoot() + "/aec/archkit/examples/stack.hxon").unwrap()).unwrap();
    Files.writeText(files.roof, 'variant "High roof" { base = "house.hxon" set "c1" { height = 3400mm } }').unwrap();
    Files.writeText(files.wall,
      'variant "Thick walls" { base = "house.hxon" set "e11" { thickness = 150mm } }').unwrap();
    Files.writeText(files.both,
      'variant "Both" {
  base = "house.hxon"
  overlays = ["roof.hxon", "wall.hxon"]
  // The number on the drawings.
  set "a1" { number = "2.01" }
}
')
      .unwrap();
    return files;
  }

  static function upperHeight(session:ProjectDocumentSession):Float {
    final editing = session.architecture;
    return editing == null ? 0 : editing.plan.levels[1].height;
  }

  static function buildingVariant():Void {
    scoped var temp = TempDir.create().unwrap();
    final files = variantFiles(temp.path);
    final below = [for (path in [files.base, files.roof, files.wall]) path => Files.readText(path).unwrap()];
    function untouched():Bool return [for (path => text in below) if (Files.readText(path).unwrap() != text) path]
      .length == 0;
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final controller = new SceneDocumentController(session, (_, _, done) -> done(files.both, null),
      () -> {}, () -> {}, () -> {});
    controller.requestOpen();
    check(controller.error == null, "open a variant from the file dialog: " + controller.error);
    final editing = session.architecture ?? throw new Exception("Missing building");
    check(session.path == files.both && !session.isDirty(), "the variant is the open document");
    check(session.variant?.summary() == "Stack + High roof + Thick walls + Both", "the whole stack is known");
    check(editing.plan.levels[1].height == 3400 && session.scene.records().length > 0,
      "the composed building is shown");
    check(editing.plan.binding.document.byId("e11")?.field("thickness")?.text() == "150mm", "with every option in it");

    // An edit of something a lower file wrote belongs to the open variant.
    editing.create(editing.plan.setLength("c1", "height", 3500));
    check(session.isDirty(), "edit the composed building");
    session.save();
    final saved = Files.readText(files.both).unwrap();
    check(untouched(), "saving leaves the files below alone");
    check(saved.contains("3500mm") && saved.contains("number on the drawings") && !saved.contains("Building"),
      "saving states only the changes, and keeps the comments: " + saved);
    check(!session.isDirty() && session.variant?.active?.path == files.both, "still a variant after saving");
    editing.create(editing.plan.setLength("c1", "height", 3400));
    session.save();
    check(session.document.undo() && editing.plan.levels[1].height == 3500, "saving keeps the history");
    session.save();

    // Writes that would lose a file below, or that this file cannot state, are refused.
    function refused(action:Void->Void):String {
      try action() catch (failure:Exception) return failure.message;
      return "";
    }
    check(refused(() -> session.save(files.base)).contains("would lose that document") && untouched(),
      "never save over the base");
    check(refused(() -> session.save(files.roof)).contains("would lose that document") && untouched(),
      "never save over an overlay");
    check(refused(() -> session.save(repoRoot() + "/build/elsewhere.hxon")).contains("beside the files"),
      "a variant stays beside its base");
    final title = editing.accepted;
    editing.input(editing.accepted.replace("Stack · Both", "Renamed"));
    editing.submit();
    check(editing.accepted == title && editing.draftError.contains("house.hxon"),
      "the title belongs to the base: " + editing.draftError);
    editing.input(title);

    // Unsaved work survives a reload of the editor's code, still as a variant.
    editing.create(editing.plan.setLength("c1", "height", 3600));
    final live = session.liveState();
    Files.writeText(files.wall, "changed on disk").unwrap();
    final reloaded = new ProjectDocumentSession(null, false);
    defer reloaded.dispose();
    reloaded.restoreLiveState(live);
    Files.writeText(files.wall, below.get(files.wall) ?? "").unwrap();
    check(reloaded.isDirty() && reloaded.variant?.summary() == session.variant?.summary(), "reload keeps the stack");
    final copy = temp.path.join("tall.hxon").toString();
    reloaded.save(copy);
    check(reloaded.path == copy && Files.readText(copy).unwrap().contains("3600mm")
      && Files.readText(files.both).unwrap() == saved && untouched(), "save as another variant");

    // An example is a complete copy without a file.
    session.openExample(files.both);
    check(session.variant == null && session.path == null && upperHeight(session) == 3500,
      "an example copy is a complete building");

    // Problems name the file they are from.
    final open = session.architecture;
    Files.writeText(files.wall,
      'variant "Thick walls" { base = "house.hxon" set "e11" { thickness = "thin" } }').unwrap();
    controller.requestOpenPath(files.both);
    check(controller.error?.contains("wall.hxon") == true && session.architecture == open,
      "name the variant behind a bad value: " + controller.error);
    controller.dismissError();
    Files.delete(files.base).unwrap();
    controller.requestOpenPath(files.both);
    check(controller.error?.contains("house.hxon") == true && session.architecture == open,
      "name a missing base: " + controller.error);
  }

  /** Which file opens when several are given together. */
  static function documentSets():Void {
    function tops(files:Array<{path:String, text:Null<String>}>):String {
      final set = new DocumentSet();
      for (file in files) set.add(file.path, file.text);
      return set.tops().join(" ");
    }
    final house = {path: "/files/house.hxon", text: 'Building "House" #1 {}'};
    final roof = {path: "/files/z-roof.hxon", text: 'variant "Roof" { base = "house.hxon" }'};
    final walls = {path: "/files/a-walls.hxon", text: 'variant "Walls" { base = "house.hxon" }'};
    final workshop = {
      path: "/files/workshop.hxon",
      text: 'variant "Workshop" { base = "house.hxon" overlays = ["z-roof.hxon", "a-walls.hxon"] }'
    };
    check(tops([house]) == house.path, "one file opens");
    check(tops([house, roof, workshop, walls]) == workshop.path
      && tops([workshop, walls, roof, house]) == workshop.path,
      "the variant that combines the others opens, in any order");
    check(tops([roof, workshop]) == workshop.path, "the missing files are named when it opens");
    check(tops([house, roof, walls]) == walls.path + " " + roof.path, "two options both stay available");
    final nested = {path: "/files/roof/cabin.hxon", text: 'variant "Cabin" { base = "house.hxon" }'};
    check(tops([house, nested]) == house.path + " " + nested.path, "a base is looked up beside its variant");
    final project = {
      path: "/files/studio.project.hxon",
      text: 'project "Studio" { version = 1 root = "r" document "House" #r { source = "house.hxon" kind = "building" } }'
    };
    check(tops([house, roof, walls, workshop, project]) == project.path + " " + workshop.path,
      "a project comes first: " + tops([house, roof, walls, workshop, project]));
    final broken = {path: "/files/broken.hxon", text: "variant {"};
    check(tops([broken]) == broken.path, "a broken file opens, to say what is wrong");
    check(tops([
      {path: "/files/a.hxon", text: 'variant "A" { base = "b.hxon" }'},
      {path: "/files/b.hxon", text: 'variant "B" { base = "a.hxon" }'}
    ]) == "/files/a.hxon /files/b.hxon", "files that use each other still open");
    check(tops([{path: "/files/x.mtrg", text: null}, house]) == house.path + " /files/x.mtrg",
      "artifacts name no files");
  }

  static function linkedVariant():Void {
    scoped var temp = TempDir.create().unwrap();
    final files = variantFiles(temp.path);
    final project = DesignProject.create(temp.path.join("Studio.project.hxon"), Existing(Path.of(files.both)));
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.openLinked(project);
    check(upperHeight(session) == 3400 && session.variant?.layers?.length == 4,
      "a project document can be a variant");
    check(session.path == files.both && session.variant?.active?.path == files.both, "saving goes to the linked file");
  }

  static function partVariant(root:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final base = temp.path.join("lug.part.hxon").toString(), long = temp.path.join("long.part.hxon").toString();
    final lug = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    Files.writeText(base, lug).unwrap();
    Files.writeText(long, 'variant "Long" { base = "lug.part.hxon" set "41" { length = 75mm } }').unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(long);
    near(session.scene.records()[0].width, 0.095, "the composed part is shown", 0.00001);
    final part = session.scene.part ?? throw new Exception("Missing part");
    part.edit("41", "length", Units.lengthMm(80), part.revision).unwrap();
    session.save();
    check(Files.readText(base).unwrap() == lug && Files.readText(long).unwrap().contains("80mm")
      && Files.readText(long).unwrap().contains("variant"), "a part variant takes its own edits");

    // The document session behind tools does the same without a scene.
    final tool = HxonDocumentSession.openPath(long).unwrap();
    defer tool.dispose();
    check(tool.kind == HxonDocumentKind.Part && tool.variant?.summary() == "Pivot lug + Long",
      "open the composed part");
    tool.editField("41", "length", Units.lengthMm(70)).unwrap();
    tool.save().unwrap();
    check(!tool.dirty && Files.readText(base).unwrap() == lug && Files.readText(long).unwrap().contains("70mm"),
      "write back to the variant");
    Files.writeText(long, 'variant "Long" { base = "lug.part.hxon" set "zz" { length = 75mm } }').unwrap();
    switch HxonDocumentSession.openPath(long) {
      case Ok(opened):
        opened.dispose();
        check(false, "an unknown block must be refused");
      case Err(reason): check(reason.contains("long.part.hxon") && reason.contains("zz"), "name the file: " + reason);
    }
  }

  public static function run():Void {
    final root = repoRoot();
    buildingVariant();
    documentSets();
    linkedVariant();
    partVariant(root);
    HxonSketchSessionTests.sketchProfiles(root);
    HxonSketchSessionTests.sketchRelationships(root);
    HxonSketchSessionTests.modifySketch(root);
    HxonSketchSessionTests.defineAndFillet(root);
    HxonSketchSessionTests.chamferMirrorOffset(root);
    HxonPartFeatureSessionTests.pickProjectedEdge(root);
    HxonPartFeatureSessionTests.partTimeline(root);
    HxonPartFeatureSessionTests.timelineEdits(root);
    HxonPartFeatureSessionTests.timelineDrag(root);
    HxonPartFeatureSessionTests.historicalEdits(root);
    HxonPartFeatureSessionTests.timelineFaces(root);
    HxonPartFeatureSessionTests.edgeFeatures();
    HxonPartFeatureSessionTests.edgeSets();
    HxonPartFeatureSessionTests.solidFeatures(root);
    HxonPartFeatureSessionTests.profileOperations(root);
    HxonPartFeatureSessionTests.tubeElbow(root);
    HxonPartFeatureSessionTests.openGuide(root);
    HxonPartFeatureSessionTests.recoverElbow(root);
    HxonPartFeatureSessionTests.solidPatterns(root);
    HxonPartFeatureSessionTests.faceFinishes();
    HxonPartFeatureSessionTests.holeFeatures();
    HxonPartFeatureSessionTests.faceExtrusions(root);
    HxonPartFeatureSessionTests.faceSketch(root);
    HxonPartFeatureSessionTests.namedSupports(root);
    HxonPartFeatureSessionTests.referenceRepairs(root);
    HxonPartFeatureSessionTests.pickProjectedFace(root);
    HxonPartFeatureSessionTests.projectedEdges(root);
    HxonSketchSessionTests.patternsAndSplit(root);
    HxonSketchSessionTests.dimensionsAndClipboard(root);
    HxonSketchSessionTests.drivingDimensions(root);
    HxonSketchSessionTests.geometricConstraints(root);
    HxonSketchSessionTests.arcDraft(root, false);
    HxonSketchSessionTests.arcDraft(root, true);
    HxonSketchSessionTests.tangentChain(root);
    HxonSketchSessionTests.lineChain(root);
    HxonSketchSessionTests.mixedSketch(root, false);
    HxonSketchSessionTests.mixedSketch(root, true);
    HxonSketchSessionTests.sketchMoves(root);
    dimensionDrafts(root);
    desktopPart(root);
    testLug(root);
    testSketchInput(root);
    testMountingPlatePartSession(root);
    testBracketAssemblySession(root);
    testStudioFacilitySession(root);
    testDirectEditAndOpenSourceDispatch();
  }

  public static function main():Int {
    run();
    return 0;
  }
}
