package app;

import app.HxonDocumentSession.HxonDocumentKind;
import materia.assembly.AssemblyDefinitionCodec;
import std.expression.Units;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/** Regression suite for `app.HxonDocumentSession` across `.part.hxon`, `.assembly.hxon`, and facility `.hxon`. */
class HxonDocumentSessionTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("HxonDocumentSessionTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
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

  static function pickTool(part:HxonPartProject, name:String):Void {
    check(part.beginSketch() && part.scene.sketchSetTool("tool:" + name), "pick " + name);
  }

  static function sketchClick(part:HxonPartProject, x:Float, y:Float, pixel:Float, ctrl:Bool = false):Void {
    check(part.scene.sketchPointer(0, x, y, pixel, false, ctrl) && part.scene.sketchPointer(2, x, y, pixel), "click");
  }

  static function drawProfile(part:HxonPartProject, tool:String, x:Float, y:Float, u:Float, v:Float,
      ctrl:Bool = false, pixel:Float = 0.1):Void {
    pickTool(part, tool);
    sketchClick(part, x, y, pixel, ctrl);
    sketchClick(part, u, v, pixel, ctrl);
  }

  static function publishSketch(part:HxonPartProject):Void {
    check(part.scene.applySelectedSketchEdit(), "publish sketch: " + part.sketchMessage);
  }

  static function pickProjectedEdge(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final source = part.current.source;
    check(part.beginSketch() && !scene.sketchSupportsTool("project-edge"), "no upstream solid for outline");
    part.cancelSketch();
    check(part.selectSketch("a2"), "choose downstream sketch");
    function pick(x:Float, y:Float):Void {
      pickTool(part, "project-edge");
      final tool = scene.sketchProjectionTool() ?? throw new Exception("Missing projection tool");
      tool.pick(x, y,
        v -> new app.PerspectiveCamera.PerspectiveScreenPoint((v.x + v.z * 0.5) * 10000, v.y * 10000, 1 - v.z));
      sketchClick(part, x / 10, y / 10, 0.1);
    }
    pick(-800, 0);
    check(scene.sketchToolName() == "project-edge" && !scene.sketchUndo(), "miss leaves picker active");
    pick(-570, 200);
    check(scene.sketchToolName() == "project-edge" && !scene.sketchUndo(), "perpendicular edge leaves draft intact");
    pick(-540, 0);
    check(scene.sketchToolName() == "select" && part.current.source == source, "project into draft only");
    near(scene.sketchDraftSolution()?.x("e0.a") ?? 0, -60, "projected X");
    check(scene.sketchUndo() && !part.applySketch().unwrap() && part.current.source == source,
      "undo leaves no selector");
    pick(-540, 0);
    check(scene.sketchUndo() && scene.sketchRedo(), "restore draft projection");
    pick(-540, 0);
    check(scene.sketchToolName() == "project-edge", "reject duplicate projection");
    publishSketch(part);
    final after = part.current.source;
    check(after.split("projectEdge #").length == 2 && after.contains('source = "b1" edge_geometry = "line"')
      && after.contains('edge_name = "E(') && !after.contains("ext.") && !after.contains("point #e0."),
      "write only a selector");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == after,
      "project edge is a single document edit");
    check(part.focusStep(2) && part.beginReferenceRepair("e0"), "choose projected edge " + part.sketchMessage);
    final replacement = part.featureDraft?.replacement ?? throw new Exception("Missing edge replacement");
    replacement.index = 3;
    check(part.previewFeature() && part.applyFeature().unwrap(), "replace projected edge " + part.sketchMessage);
    check(part.current.source != after && session.document.undo() && part.current.source == after,
      "undo projected edge replacement");
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "resize with picked projection");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen picked projection");
    near(scene.sketchDraftSolution()?.x("e0.a") ?? 0, -70, "picked edge follows body");
    part.cancelSketch();
  }

  @:access(app.EditorScene)
  static function timelineFaces(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final source = part.current.source;
    final original = scene.records()[0].meshSnapshot;
    check(scene.selectAtRay(-0.02, 0, 1, 0, 0, -1) == part.objectId && part.focusedStep?.id == "b1",
      "top face selects original body");
    final top = scene.pickedFace ?? throw new Exception("Missing top pick");
    check(top.name != null && scene.canCreateFaceSketch() && part.highlightedFaces.contains(top.index),
      "retain exact named face as sketch target");
    scene.prepareFrame();
    check(scene.presentation.sourceFaces.active.length == part.highlightedFaces.length && scene.items().length == 1,
      "display overlays belong to the same part");
    check(part.focusStep(4) && scene.pickedFace == null && !scene.canCreateFaceSketch(),
      "timeline focus invalidates stale face picks");
    final cut = part.highlightedFaces;
    check(cut.length > 0 && !cut.contains(top.index), "cut owns its wall only");
    check(part.focusStep(-1) && scene.selectedId == "scene" && part.highlightedFaces.length == 0,
      "deselect feature without leaving a whole-part tint");
    check(part.focusStep(4) && scene.selectTreeKey(part.objectId) && part.focusedStep == null
      && scene.selectedId == part.objectId, "hierarchy selects the whole object explicitly");
    check(part.focusStep(3) && part.highlightedFaces.join(",") == cut.join(","), "cutter shows its contribution");
    scene.prepareFrame();
    check(scene.selectAtRay(-0.046, 0, 0.006, 1, 0, 0) == part.objectId && part.focusedStep?.id == "b3",
      "a drilled wall selects its consuming cut");
    scene.selectAtRay(1, 1, 1, 0, 0, -1);
    scene.prepareFrame();
    check(part.focusedStep == null && scene.presentation.sourceFaces.active.length == 0,
      "empty viewport clears timeline and highlight");
    check(part.showStep(3) && part.highlightedFaces.length > 0, "rolled-back tool owns its own faces");
    scene.selectAtRay(-0.046, 0, 1, 0, 0, -1);
    check(part.focusedStep?.id == "b2" && part.showStep(4) && scene.selectedId == "scene",
      "rollback excludes future owners");
    check(part.focusStep(1) && part.highlightedFaces.contains(top.index) && scene.records()[0].meshSnapshot == original
      && part.current.source == source && !session.document.canUndo && !session.isDirty(),
      "selection only changes presentation");
    check(part.beginFeature(1) && part.highlightedFaces.length == 0, "trial mesh ignores committed face indices");
    part.cancelFeature();
    check(part.highlightedFaces.contains(top.index), "cancel restores highlight");
  }

  static function holeFeatures():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("hole-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source =
      'part "Plate" #aa { output = "b1"
      // offset mesh
      block "Base" #b1 { x = 40mm y = 30mm z = 10mm align = ["min", "min", "min"] }
    }';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function set(hole:PartHoleDraft, key:String, value:String):Void {
      final field = hole.fields.find(f -> f.key == key) ?? throw new Exception("Missing " + key);
      field.text = value;
    }
    for (style in ["plain", "blind", "counterbore", "countersink"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final scene = session.scene;
      final part = scene.part ?? throw new Exception("Missing part");
      final initial = scene.records()[0].meshSnapshot;
      check(!part.beginHole() && scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1) == part.objectId && part.beginHole(),
        "pick a point on the top face " + part.sketchMessage);
      final draft = part.featureDraft ?? throw new Exception("Missing trial");
      final hole = draft.hole ?? throw new Exception("Missing hole");
      check(draft.validSource != null && !session.document.canUndo && part.current.source == source,
        "unpublished through preview " + part.sketchMessage);
      final valid = scene.records()[0].meshSnapshot;
      set(hole, "x", "100");
      check(!part.previewFeature() && part.applyFeature().isErr() && scene.records()[0].meshSnapshot == valid,
        "a hole missing the stock retains the last valid preview");
      part.cancelFeature();
      check(!session.isDirty() && scene.records()[0].meshSnapshot == initial, "cancel hole");
      scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1);
      check(part.beginHole(), "restart hole");
      final next = part.featureDraft ?? throw new Exception("Missing new trial");
      final input = next.hole ?? throw new Exception("Missing hole parameters");
      input.style = style == "blind" ? "plain" : style;
      if (style == "blind") input.mode = "blind";
      set(input, "diameter", "0.4 cm");
      set(input, "recess_diameter", "8");
      next.queue(0);
      check(part.applyFeature().unwrap() && part.focusedStep?.kind == "hole" && part.highlightedFaces.length > 0,
        "apply " + style + " and select the authored hole");
      final model = part.current.partDocument ?? throw new Exception("Missing part model");
      final tool = model.holeByBlockId("b2") ?? throw new Exception("Missing tool");
      near(tool.x.value, 6, "face X", 0.001);
      near(tool.y.value, -3, "face Y", 0.001);
      final removed = switch style {
        case "blind": 20.0;
        case "counterbore": 64.0;
        case "countersink": 32.0 + 56.0 / 3;
        default: 40.0;
      };
      final expected = 12000 - Math.PI * removed;
      near(model.result().volume(), expected, "volume " + style);
      check(part.current.source.contains("// offset mesh") && session.document.undo() && !session.document.canUndo
        && part.current.source == source && session.document.redo(), "one undo restores source");
      session.save();
      session.open(path);
      final reopened = session.scene.part ?? throw new Exception("Missing reopened part");
      final saved = reopened.current.partDocument ?? throw new Exception("Missing saved model");
      near(saved.result().volume(), expected, "reopen " + style);
      check(reopened.beginFeature(1), "edit " + style);
      final edit = reopened.featureDraft?.hole ?? throw new Exception("Missing reopened input");
      set(edit, "diameter", "3 mm");
      check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
        "resize " + style + " " + reopened.sketchMessage);
      final updated = reopened.current.partDocument ?? throw new Exception("Missing edited model");
      check(updated.result().volume() > expected, "smaller bore removes less material");
      if (style == "plain") {
        check(reopened.edit("b2", "x", Units.lengthMm(100), reopened.revision).isErr(),
          "inspector rejects missed bore");
        check(reopened.edit("b1", "x", Units.lengthMm(50), reopened.revision).unwrap(), "resize supporting plate");
        final resized = reopened.current.partDocument ?? throw new Exception("Missing resized plate");
        near(resized.result().volume(), 15000 - 22.5 * Math.PI, "width edit retains bore diameter");
        session.scene.selectAtRay(0.031, 0.012, 1, 0, 0, -1);
        check(session.scene.pickedFace == null, "through hole follows the changed face centre");
        session.scene.selectAtRay(0.026, 0.012, 1, 0, 0, -1);
        check(session.scene.pickedFace != null, "previous location is solid again");
      }
    }
    final driven = source.replace('output = "b1"', 'output = "b2"').replace('// offset mesh',
      'param "Bore" #f1 { value = 4mm }').replace('    }',
      '    hole "Drill" #b2 { target = "b1" diameter = param.bore.value }
    }');
    Files.writeText(path, driven).unwrap();
    session.open(path);
    final part = session.scene.part ?? throw new Exception("Missing driven part");
    check(part.beginFeature(1), "edit a hole driven by a parameter");
    final drill = part.featureDraft?.hole ?? throw new Exception("Missing driven hole");
    check(drill.fields.find(f -> f.key == "diameter")?.editable == false, "formula stays read-only");
    drill.mode = "blind";
    drill.style = "counterbore";
    set(drill, "recess_depth", "6");
    check(!part.previewFeature(), "reject recess deeper than blind hole");
    set(drill, "recess_depth", "1.5");
    check(part.previewFeature() && part.applyFeature().unwrap()
      && part.current.source.contains("diameter = param.bore.value")
      && part.current.source.contains("recess_depth = 1.5mm"), "changing style preserves driving formula");
    trace("HXON hole creation and editing passed");
  }

  @:access(app.EditorScene)
  static function edgeSets():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("sets-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Block" #aa { output = "b1"
  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    for (kind in ["fillet", "chamfer"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = session.scene.part ?? throw new Exception("Missing part");
      check(!part.beginEdgeSet(kind, []) && !part.beginEdgeSet(kind, [0, 0]), "reject empty and duplicate selections");
      check(part.beginEdgeSet(kind, [0, 4]) && part.previewLength("2mm", false) && part.applyFeature().unwrap(),
        "finish two edges " + part.sketchMessage);
      final saved = part.current.source;
      final doc = part.current.partDocument ?? throw new Exception("Missing CAD");
      final loss = kind == "fillet" ? 10 * (4 - Math.PI) : 20.0;
      near(doc.result().volume(), 8000 - 2 * loss, "both edges finished");
      check(saved.contains("expected_count = 2") && saved.split("edge #").length == 3 && part.timeline.length == 2,
        "one set feature");
      final nativeCopy =
        cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(doc.document));
      defer nativeCopy.close();
      near(nativeCopy.result().volume(), doc.result().volume(), "native set round trip");
      check(cadkit.parametric.DocumentHxon.parse(saved.replace("expected_count = 2", "expected_count = 3")).isErr()
        && cadkit.parametric.DocumentHxon.parse(saved.replace("box.+x", "box.-x")).isErr(),
        "reject changed cardinality and duplicate names");
      check(session.document.undo() && part.current.source == source && session.document.redo(),
        "one undo for both edges");
      session.save();
      session.open(path);
      final reopened = session.scene.part ?? throw new Exception("Missing reopened set");
      check(reopened.focusStep(1) && reopened.referenceTargets().length == 2 && reopened.beginReferenceRepair("e1"),
        "individual picks");
      final input = reopened.featureDraft?.replacement ?? throw new Exception("Missing repair");
      input.index = 0;
      check(!reopened.previewFeature() && reopened.applyFeature().isErr(), "cannot repair onto the other member");
      input.index = 2;
      check(reopened.previewFeature() && reopened.applyFeature().unwrap() && reopened.current.source.contains("box.+y")
        && reopened.current.source.contains("box.-y") && session.document.undo() && reopened.current.source == saved,
        "replace only second member");
      check(reopened.beginFeature(1) && reopened.editEdges() && session.scene.partEdgeIndices.length == 2
        && reopened.applyFeature().isErr(), "edit edges on input solid");
      session.scene.showPartEdges(reopened.objectId, []);
      check(!reopened.previewEdges() && reopened.pickingEdges, "empty picks cannot apply");
      session.scene.showPartEdges(reopened.objectId, [4]);
      check(reopened.previewEdges() && reopened.applyFeature().unwrap(), "remove an edge " + reopened.sketchMessage);
      check(reopened.current.source.contains("edge #e1") && !reopened.current.source.contains("edge #e0"),
        "survivor keeps ID");
      near((reopened.current.partDocument ?? throw new Exception("Missing result")).result().volume(), 8000 - loss,
        "one remaining edge");
      check(reopened.beginFeature(1) && reopened.editEdges(), "add another edge");
      session.scene.showPartEdges(reopened.objectId, [4, 2]);
      check(reopened.previewEdges() && reopened.previewLength("1", false) && reopened.applyFeature().unwrap(),
        "change selection and size together " + reopened.sketchMessage);
      check(reopened.current.source.contains("expected_count = 2") && reopened.current.source.contains("edge #e1"),
        "keep first edge on addition");

      Files.writeText(path, saved.replace("hxon-b1:box.", "hxon-dead:box.")).unwrap();
      session.open(path);
      final damaged = session.scene.part ?? throw new Exception("Missing edge recovery");
      check(damaged.recovering && damaged.brokenPicks.length == 2, "identify both members of one set");
      check(damaged.beginReferenceRepair("e0"), "choose first member");
      session.scene.showPartEdges(damaged.objectId, [0]);
      check(damaged.previewReplacement() && damaged.brokenPicks.length == 1 && damaged.applyFeature().isErr(),
        "one broken member still blocks the entire feature");
      check(damaged.beginReferenceRepair("e1"), "choose second member");
      session.scene.showPartEdges(damaged.objectId, [4]);
      check(damaged.previewReplacement() && damaged.applyFeature().unwrap() && damaged.current.source == saved,
        "regenerate after replacing both members");
    }
  }

  static function faceFinishes():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("tray-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Tray" #aa { output = "b1"
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing blank");
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw new Exception("Missing trial");
    function volume(p:HxonPartProject):Float return (p.current.partDocument
      ?? throw new Exception("Missing CAD")).result().volume();
    check(!part.beginSolid("draft") && !part.beginSolid("shell"), "require a selected face");
    scene.selectAtRay(1, 0, 0.01, -1, 0, 0);
    check(part.beginSolid("draft") && part.featureDraft?.validSource != null,
      "draft picked wall " + part.sketchMessage);
    final draft = input(part);
    draft.choices[0].value = "[1, 0, 0]";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject pull normal to wall");
    draft.choices[0].value = "[0, 0, 1]";
    for (angle in ["0", "90deg", "-96"]) {
      draft.dimensions[0].text = angle;
      check(!part.previewFeature() && part.current.source == source, "invalid draft angle");
    }
    draft.dimensions[0].text = "8";
    check(part.previewFeature() && part.applyFeature().unwrap(), "commit draft " + part.sketchMessage);
    final tapered = part.current.source;
    check(tapered.contains('face_name = "hxon-b1:box.+x"'), "save named wall");
    near(volume(part), 48000 - 8000 * Math.tan(8 * Math.PI / 180), "tapered blank");
    scene.selectAtRay(0, 0, 1, 0, 0, -1);
    check(part.beginSolid("shell"), "shell draft " + part.sketchMessage);
    input(part).dimensions[0].text = "0";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject zero wall thickness");
    input(part).dimensions[0].text = "-2mm";
    check(part.previewFeature() && part.applyFeature().unwrap(), "shell tapered blank " + part.sketchMessage);
    final tray = part.current.source;
    check(tray.contains('face_name = "hxon-b1:box.+z"') && tray.contains('thickness = -2mm'),
      "persist opening and signed thickness");
    near(volume(part), 11602.185, "open tray");
    check(session.document.undo() && part.current.source == tapered && session.document.redo()
      && part.current.source == tray, "one undo for shell");
    session.save();
    session.open(path);
    final reopened = session.scene.part ?? throw new Exception("Missing tray");
    check(reopened.beginFeature(2), "edit signed shell " + reopened.sketchMessage);
    input(reopened).dimensions[0].text = "-1";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap() && volume(reopened) < 11602,
      "thin shell " + reopened.sketchMessage);
    check(reopened.beginReferenceRepair("b3"), "replace opening");
    session.scene.selectAtRay(0, 0, -1, 0, 0, 1);
    check(reopened.previewReplacement() && reopened.applyFeature().unwrap()
      && reopened.current.source.contains("hxon-b1:box.-z"),
      "open opposite side " + reopened.sketchMessage);
    check(session.document.undo() && session.document.undo() && reopened.current.source == tray, "restore tray");
    check(reopened.beginFeature(1), "edit historical draft");
    input(reopened).dimensions[0].text = "-4";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
      "reverse taper through shell " + reopened.sketchMessage);
    check(reopened.toggleStep("b3", reopened.revision).unwrap(), "suppress shell");
    near(volume(reopened), 48000 + 8000 * Math.tan(4 * Math.PI / 180), "expanded blank");
  }

  @:access(app.EditorScene)
  static function profileOperations(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("profiles-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source =
      Files.readText(root + "/core/cadkit/examples/transition.part.hxon").unwrap().split('  loft "Transition"')[0]
      + '  block "Seed" #b1 { x = 10mm y = 6mm z = 4mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function open(file:String):HxonPartProject {
      session.open(file);
      return session.scene.part ?? throw new Exception("Missing profiles");
    }
    function volume(p:HxonPartProject):Float
      return (p.current.partDocument ?? throw new Exception("Missing part")).result().volume();
    final part = open(path);
    check(part.beginSolid("loft"), "start loft");
    final loft = part.featureDraft?.solid ?? throw new Exception("Missing loft");
    final sections = loft.sections ?? throw new Exception("Missing sections");
    sections.add();
    sections.choose(0, "a3");
    check(sections.values[2] == "a1", "swap existing sections");
    sections.choose(0, "a1");
    loft.choices[0].value = "true";
    check(part.previewFeature() && part.applyFeature().unwrap(), "apply loft " + part.sketchMessage);
    final expected = Math.PI / 3 * (14 * (625 + 525 + 441) + 36 * (441 + 252 + 144));
    near(volume(part), expected, "ruled reducer volume");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "one loft transaction");
    session.save();
    final saved = open(path);
    check(saved.beginFeature(4), "edit saved loft");
    final edit = saved.featureDraft?.solid ?? throw new Exception("Missing saved loft");
    edit.sections?.remove(2);
    check(saved.previewFeature() && saved.applyFeature().unwrap(), "remove last section");
    near(volume(saved), Math.PI / 3 * 14 * 1591, "shortened reducer");
    check(session.document.undo(), "restore reducer");
    check(saved.edit("a3", "z", Units.lengthMm(60), saved.revision).unwrap(), "lengthen reducer");
    session.save();
    near(volume(open(path)), expected + Math.PI / 3 * 10 * 837, "reopen lengthened reducer");
    final ring = open(root + "/core/cadkit/examples/swept-ring.part.hxon");
    check(ring.beginFeature(2), "edit ring");
    final sweep = ring.featureDraft?.solid ?? throw new Exception("Missing sweep");
    sweep.choices[1].value = "a1";
    check(!ring.previewFeature() && ring.applyFeature().isErr(), "reject self sweep");
    ring.cancelFeature();
    check(ring.edit("a1", "width", Units.lengthMm(5), ring.revision).unwrap(), "resize ring");
    near(volume(ring), 2 * Math.PI * Math.PI * 26 * 25, "ring rebuild");
    check(session.document.undo(), "restore ring");
    Files.writeText(path,
      'part "Rod" #aa { output = "b1"
      sketch "Section" #a1 { profile = "circle" width = 2mm x = -20mm y = -10mm }
      block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
    }')
      .unwrap();
    final rod = open(path);
    session.scene.showPartEdges(rod.objectId, [0]);
    check(rod.beginSolid("sweep") && rod.previewFeature() && rod.applyFeature().unwrap(),
      "edge sweep " + rod.sketchMessage);
    check(rod.current.source.contains("edge_name"), "persist named path");
    session.save();
    final reopened = open(path);
    near(volume(reopened), 40 * Math.PI, "edge sweep reopened");
    check(reopened.edit("b1", "z", Units.lengthMm(14), reopened.revision).unwrap(), "lengthen path");
    near(volume(reopened), 56 * Math.PI, "named path rebuild");
  }

  @:access(app.EditorScene)
  @:access(app.HxonPartProject)
  static function recoverElbow(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("recover-elbow-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/tube-elbow.part.hxon").unwrap();
    final broken = source.replace("hxon-b1:side", "hxon-dead:side");
    Files.writeText(path, broken).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final part = session.scene.part ?? throw new Exception("Recovery scene missing");
    function blocked():Void {
      var refused = false;
      try session.save() catch (_:Exception) refused = true;
      check(refused && Files.readText(path).unwrap() == broken, "never save a support or partial repair");
    }
    function pick(id:String):Void {
      check(part.beginReferenceRepair(id), "open repair " + id + " " + part.sketchMessage);
      final input = part.featureDraft?.replacement ?? throw new Exception("Missing reference draft");
      final guide = input.repair.support.result();
      var index = -1;
      for (i in 0...guide.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = guide.subshape(CadKit.ShapeKind.Edge, i);
        defer edge.close();
        if (edge.curveKind() == CadKit.CurveKind.Circle
          && source.contains(edge.elementName(CadKit.ShapeKind.Edge, 0))) index = i;
      }
      check(index >= 0, "find the original arc");
      session.scene.showPartEdges(part.objectId, [index]);
      check(part.previewReplacement() && !part.pickingReference, "stage pick " + id + " " + part.sketchMessage);
    }
    check(part.recovering && !session.isDirty() && part.timeline.length == 7 && part.referenceTargets().length == 2,
      "open broken elbow on support");
    blocked();
    pick("b3");
    check(part.referenceTargets().length == 1 && part.applyFeature().isErr(), "partial preview in reverse order");
    blocked();
    part.cancelFeature();
    check(part.recovering && part.referenceTargets().length == 2 && !session.isDirty(), "cancel back to recovery");
    pick("b2");
    part.repickReference();
    check(part.pickingReference && part.applyFeature().isErr(), "repick clears the staged trial");
    part.cancelFeature();
    pick("b2");
    pick("b3");
    check(part.featureDraft?.validSource == source && part.current.source == broken,
      "complete preview stays unpublished");
    check(part.applyFeature().unwrap() && !part.recovering && part.current.source == source, "commit both picks");
    check(session.document.undo() && !session.document.canUndo && part.recovering && part.current.source == broken,
      "undo restores the recoverable original");
    check(session.document.redo() && !part.recovering && part.current.source == source, "redo complete repair");
    session.save();
    check(Files.readText(path).unwrap() == source, "save only after full rebuild");

    // A failed change to an already open model retains its output and the unpublished upstream dimension.
    final edited = broken.replace("30mm", "40mm");
    final before = part.current;
    check(part.publish("Change guide", edited).isErr() && part.current == before && part.referenceTargets().length == 2,
      "failed upstream edit preserves the last good model");
    pick("b2");
    pick("b3");
    check(part.applyFeature().unwrap() && part.current.source == source.replace("30mm", "40mm"),
      "keep the upstream edit");
    check(session.document.undo() && part.current.source == source && !part.recovering,
      "one undo restores the good model");
    session.open(path);
    check(session.scene.part?.recovering == false, "saved document opens normally");
  }

  static function openGuide(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("guide-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/bent-tube.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function open():HxonPartProject {
      session.open(path);
      return session.scene.part ?? throw new Exception("Missing tube");
    }
    function volume(part:HxonPartProject):Float
      return (part.current.partDocument ?? throw new Exception("Missing tube document")).result().volume();
    final part = open();
    check(part.timeline.length == 3 && part.canAddSolid("sweep") && !part.canAddSolid("loft"),
      "guide only available as a path");
    check(part.showStep(1) && Present.of(part.overlaySketch?.profileLines(0.01)).length == 3 && part.showStep(2),
      "wire history overlay");
    check(part.beginFeature(1) && part.activeSketch?.openPath == true, "edit path in shared sketcher");
    part.cancelFeature();
    check(part.beginFeature(2), "edit a sweep on an open guide");
    final sweep = part.featureDraft?.solid ?? throw new Exception("Missing sweep");
    check(sweep.choices[0].options.length == 1 && sweep.choices[1].value == "a2", "separate section and guide choices");
    part.cancelFeature();
    check(part.edit("45", "length", Units.lengthMm(70), part.revision).unwrap(), "extend outlet");
    near(volume(part), 20 * Math.PI * (110 + 15 * Math.PI), "edited guide length");
    check(session.document.undo() && part.current.source == source, "restore curved guide");
    check(part.beginPath("XY") && part.applySketch().isErr() && part.editingSketch, "empty path stays editable");
    drawProfile(part, "line", 0, 0, 30, 0, true);
    publishSketch(part);
    check(part.activeSketch?.openPath == true && part.activeSketch?.onOutput == false, "save path without a face");
    check(part.beginSolid("sweep"), "start sweep on new guide");
    final next = part.featureDraft?.solid ?? throw new Exception("Missing straight sweep");
    check(next.choices[1].value == "f1" && part.applyFeature().unwrap(),
      "prefer active open path " + part.sketchMessage);
    near(volume(part), 20 * Math.PI * 30, "straight tube");
    session.save();
    final reopened = open();
    near(volume(reopened), 20 * Math.PI * 30, "tube after reopen");
    check(reopened.beginFeature(3) && reopened.activeSketch?.openPath == true, "reopen guide in editor");
    reopened.cancelFeature();
  }

  static function tubeElbow(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("elbow-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/tube-elbow.part.hxon").unwrap();
    // Simulate losing the same named arc in both operations. A partial fix must not load as a valid elbow.
    var trial = source.replace("hxon-b1:side", "hxon-dead:side");
    check(cadkit.parametric.DocumentHxon.parse(trial).isErr(), "missing elbow guide");
    for (id in ["b2", "b3"]) {
      final repair = cadkit.parametric.HxonReferenceRepair.open(trial, id, id).unwrap();
      defer repair.close();
      final guide = repair.support.result();
      var index = -1;
      for (i in 0...guide.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = guide.subshape(CadKit.ShapeKind.Edge, i);
        defer edge.close();
        if (edge.curveKind() == CadKit.CurveKind.Circle
          && source.contains(edge.elementName(CadKit.ShapeKind.Edge, 0))) index = i;
      }
      check(index >= 0, "locate guide on rebuilt support");
      trial = repair.replace(index).unwrap();
      if (id == "b2") check(cadkit.parametric.DocumentHxon.parse(trial).isErr(), "still missing bore guide");
    }
    check(trial == source, "repair restores only the two lost references");
    Files.writeText(path, trial).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function open():HxonPartProject {
      session.open(path);
      return session.scene.part ?? throw new Exception("Missing elbow");
    }
    function verify(part:HxonPartProject, radius:Float, wall:Float):Void {
      final doc = part.current.partDocument ?? throw new Exception("Missing tube");
      final bore = 6 - wall;
      near(doc.result().volume(), Math.PI * (36 - bore * bore) * Math.PI * radius / 2, "hollow quarter bend");
    }
    final part = open();
    verify(part, 30, 1);
    check(part.beginFeature(4) && part.featureDraft?.solid?.pathLabel == "Bend guide #b1",
      "identify named edge producer");
    part.cancelFeature();
    check(part.edit("a3", "width", Units.lengthMm(2), part.revision).isErr(), "protect bore expression");
    check(part.edit("c1", "value", Units.lengthMm(40), part.revision).unwrap(), "change bend radius");
    verify(part, 40, 1);
    check(part.edit("c3", "value", Units.lengthMm(2), part.revision).unwrap(), "change wall");
    verify(part, 40, 2);
    check(session.document.undo(), "undo wall");
    verify(part, 40, 1);
    check(session.document.redo(), "redo wall");
    session.save();
    verify(open(), 40, 2);
  }

  static function solidPatterns(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("copies-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = 'part "Plate" #aa { output = "b1"
  block "Seed" #b1 { x = 10mm y = 6mm z = 4mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function model(p:HxonPartProject):cadkit.parametric.DocumentHxon
      return p.current.partDocument ?? throw new Exception("Missing patterned solid");
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw new Exception("Missing pattern");
    for (kind in ["linearPattern", "circularPattern", "mirror"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = session.scene.part ?? throw new Exception("Missing seed");
      check(part.beginSolid(kind) && part.featureDraft?.validSource != null,
        "preview " + kind + " " + part.sketchMessage);
      final draft = input(part);
      if (kind == "mirror") {
        draft.dimensions[0].text = "10mm";
      } else {
        for (bad in ["1", "2.5", "4mm"]) {
          draft.dimensions[0].text = bad;
          check(!part.previewFeature() && part.applyFeature().isErr(), "reject invalid count " + bad);
        }
        draft.dimensions[0].text = kind == "linearPattern" ? "3" : "4";
        draft.dimensions[1].text = "2cm";
        if (kind == "circularPattern") {
          draft.dimensions[3].text = "0";
          check(!part.previewFeature(), "reject overlapping endpoints");
          draft.dimensions[3].text = "360deg";
        }
      }
      check(part.previewFeature() && part.applyFeature().unwrap(), "apply " + kind + " " + part.sketchMessage);
      final shape = model(part).result();
      final count = kind == "mirror" ? 2 : kind == "linearPattern" ? 3 : 4;
      check(shape.subshapeCount(CadKit.ShapeKind.Solid) == count && part.timeline.length == 2,
        "one feature for all copies");
      near(shape.volume(), 240 * count, "combined volume");
      near(shape.bounds().get_max().get_x(), 25, "extent of " + kind);
      if (kind == "linearPattern") near(shape.bounds().get_min().get_x(), -25, "centered line");
      if (kind == "circularPattern") near(shape.bounds().get_max().get_y(), 25, "quarter turn rotates the section");
      final copy =
        cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(model(part).document));
      defer copy.close();
      near(copy.result().volume(), shape.volume(), "native round trip " + kind);
      final saved = part.current.source;
      check(session.document.undo() && part.current.source == source && session.document.redo(), "undo all copies");
      check(part.toggleStep("b2", part.revision).unwrap(), "suppress " + kind);
      near(model(part).result().volume(), 240, "suppression shows seed");
      check(session.document.undo() && part.current.source == saved, "restore pattern");
      session.save();
      session.open(path);
      final reopened = session.scene.part ?? throw new Exception("Missing pattern");
      check(reopened.beginFeature(1), "edit " + kind + " " + reopened.sketchMessage);
      final edit = input(reopened);
      switch kind {
        case "mirror":
          edit.choices[2].value = "copy";
        case "linearPattern":
          edit.choices[1].value = "[0, 1, 0]";
        case "circularPattern":
          edit.choices[2].value = "false";
          edit.dimensions[3].text = "180";
        default:
      }
      check(reopened.previewFeature() && reopened.applyFeature().unwrap(),
        "update " + kind + " " + reopened.sketchMessage);
      final updated = model(reopened).result();
      switch kind {
        case "mirror": near(updated.bounds().get_min().get_x(), 15, "copy only");
        case "linearPattern": near(updated.bounds().get_max().get_y(), 23, "line along Y");
        case "circularPattern": near(updated.bounds().get_max().get_y(), 20 * Math.sin(Math.PI / 3) + 3,
          "partial arc with fixed orientation");
        default:
      }
    }
    session.open(root + "/core/cadkit/examples/bolt-circle.part.hxon");
    final flange = session.scene.part ?? throw new Exception("Missing flange");
    near(model(flange).result().volume(), Math.PI * 8 * (36 * 36 - 6 * 9), "six patterned cuts");
    check(flange.beginFeature(2), "edit patterned tool");
    input(flange).dimensions[0].text = "8";
    check(flange.previewFeature() && flange.applyFeature().unwrap(), "change tool count");
    near(model(flange).result().volume(), Math.PI * 8 * (36 * 36 - 8 * 9), "eight patterned cuts");
    check(session.document.undo(), "undo patterned cut");
  }

  static function solidFeatures(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("turn-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/turning-blank.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final part = session.scene.part ?? throw new Exception("Missing blank");
    function volume(p:HxonPartProject):Float return (p.current.partDocument
      ?? throw new Exception("Missing solid")).result().volume();
    function input(p:HxonPartProject):PartSolidDraft return p.featureDraft?.solid
      ?? throw new Exception("Missing trial");
    check(part.beginSolid("boolean") && part.current.source == source, "start boolean");
    final cut = input(part);
    check(cut.choices[0].value == "b1" && cut.choices[1].value == "b2", "select target and tool");
    cut.choices[1].value = "b1";
    check(!part.previewFeature() && part.applyFeature().isErr(), "reject same solid");
    cut.choices[1].value = "b2";
    check(part.previewFeature() && part.applyFeature().unwrap(), "cut blank " + part.sketchMessage);
    near(volume(part), 37500 - 15 * 144 * Math.PI, "cut volume");
    for (mode in ["common", "fuse"]) {
      check(part.beginFeature(3), "edit boolean " + part.sketchMessage);
      final edit = input(part);
      check(edit.choices[0].options.length == 2, "exclude self and later steps");
      edit.choices[2].value = mode;
      check(part.previewFeature() && part.applyFeature().unwrap(), "switch boolean " + part.sketchMessage);
      near(volume(part), mode == "common" ? 15 * 144 * Math.PI : 37500 + 2 * 144 * Math.PI, "boolean " + mode);
    }
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && part.current.source == source, "undo boolean history");
    check(part.beginSolid("revolve") && part.featureDraft?.validSource != null,
      "preview full turn " + part.sketchMessage);
    final turn = input(part);
    for (bad in ["0", "361deg", "5mm"]) {
      turn.dimensions[0].text = bad;
      check(!part.previewFeature() && part.applyFeature().isErr(), "reject invalid turn " + bad);
    }
    turn.dimensions[0].text = "300";
    check(part.previewFeature() && part.featureDraft?.validSource?.contains("angle = 300deg") == true,
      "clean angle literal");
    turn.dimensions[0].text = "180deg";
    check(part.previewFeature() && part.applyFeature().unwrap(), "half turn " + part.sketchMessage);
    near(volume(part), 2250 * Math.PI, "half sleeve");
    final half = part.current.source;
    check(half.contains('source = "a1"') && half.contains('output = "b3"'), "stable profile and output");
    session.save();
    session.open(path);
    final reopened = session.scene.part ?? throw new Exception("Missing sleeve");
    check(reopened.beginFeature(3), "edit revolve");
    input(reopened).dimensions[0].text = "360";
    check(reopened.previewFeature() && reopened.applyFeature().unwrap(), "full sleeve " + reopened.sketchMessage);
    near(volume(reopened), 4500 * Math.PI, "full sleeve");
    check(reopened.beginFeature(3), "edit axis origin");
    input(reopened).dimensions[1].text = "0.5cm";
    check(reopened.previewFeature(), "offset axis " + reopened.sketchMessage);
    reopened.cancelFeature();
    near(volume(reopened), 4500 * Math.PI, "cancel offset");
    check(session.document.undo() && reopened.current.source == half, "one undo restores partial turn");
    final row = app.editor.PartInspector.rows(reopened).find(r -> r.id == "part.b3.angle")
      ?? throw new Exception("Missing turn angle");
    final commit = row.commit ?? throw new Exception("Missing angle edit");
    final context = new haxeon.ui.core.Command.CommandContext(session.document);
    check(!commit(context, Float(400), null).isApplied() && commit(context, Float(90), null).isApplied(),
      "inspector angle in degrees");
    near(volume(reopened), 1125 * Math.PI, "quarter sleeve");
    check(session.document.undo(), "undo angle");
    final computed = half.replace("angle = 180deg", "angle = 90deg * 2");
    check(computed != half, "literal half turn");
    Files.writeText(path, computed).unwrap();
    session.open(path);
    final driven = session.scene.part ?? throw new Exception("Missing driven sleeve");
    check(driven.beginFeature(3) && !input(driven).dimensions[0].editable, "protect angle formula");
    input(driven).dimensions[1].text = "2mm";
    check(driven.previewFeature() && driven.applyFeature().unwrap()
      && driven.current.source.contains("angle = 90deg * 2"),
      "retain angle expression when moving the axis");
    check(driven.beginSolid("boolean") && input(driven).choices[0].value == "b3", "use current output as target");
    input(driven).choices[1].value = "b1";
    check(!driven.previewFeature() && driven.applyFeature().isErr(), "reject an empty cut");
    driven.cancelFeature();
  }

  static function edgeFeatures():Void {
    final path =
      std.process.Environment.temporaryDirectory().join("edges-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = 'part "Block" #aa { output = "b1"
  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
}';
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    function volume(part:HxonPartProject):Float
      return (part.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    for (kind in ["fillet", "chamfer"]) {
      Files.writeText(path, source).unwrap();
      session.open(path);
      final part = session.scene.part ?? throw new Exception("Missing part");
      final original = session.scene.records()[0].meshSnapshot;
      check(!part.beginEdgeFeature(kind, 99) && !part.editingFeature, "reject stale edge");
      check(part.beginEdgeFeature(kind, 0) && part.current.source == source && session.isDirty()
        && !session.document.isDirty && !session.document.canUndo, "unpublished edge trial " + part.sketchMessage);
      part.cancelFeature();
      check(!part.editingFeature && !session.isDirty() && session.scene.records()[0].meshSnapshot == original,
        "cancel restores block");
      check(part.beginEdgeFeature(kind, 0) && part.previewLength("2mm", false),
        "preview " + kind + " " + part.sketchMessage);
      final good = session.scene.records()[0].meshSnapshot;
      check(!part.previewLength("-1", false) && part.applyFeature().isErr()
        && session.scene.records()[0].meshSnapshot == good, "invalid trial keeps good mesh");
      check(part.previewLength("2", false) && part.applyFeature().unwrap(), "commit " + kind);
      final result = volume(part);
      check(result < 8000 && part.current.source.contains('output = "b2"')
        && part.current.source.contains("expected_count = 1")
        && part.current.source.contains('edge_name = "E(hxon-b1:box.-x|hxon-b1:box.-y)"')
        && part.focusedStep?.kind == kind && part.highlightedFaces.length > 0, "persist selector and focus " + kind);
      check(session.document.undo() && part.current.source == source && !session.document.canUndo
        && session.document.redo(), "one undo restores block");
      check(part.beginReferenceRepair("b2"), "open original solid");
      final input = part.featureDraft?.replacement ?? throw new Exception("Missing replacement");
      input.index = 0;
      check(!part.previewFeature() && part.applyFeature().isErr(), "reject unchanged pick");
      input.index = 4;
      check(part.previewFeature() && part.applyFeature().unwrap(), "replace " + kind + " " + part.sketchMessage);
      check(part.current.source.contains('edge_name = "E(hxon-b1:box.+x|hxon-b1:box.-y)"'), "save new edge");
      session.save();
      session.open(path);
      final reopened = session.scene.part ?? throw new Exception("Missing reopened part");
      near(volume(reopened), result, "reopen " + kind);
      check(reopened.beginFeature(1) && reopened.previewLength("1", false) && reopened.applyFeature().unwrap()
        && volume(reopened) > result, "reduce " + kind + " after reopening");
    }
  }

  static function historicalEdits(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("feature-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/two-sketch-lug.part.hxon").unwrap()
      .replace('source = "a2" amount = 12mm', 'source = "a2" amount = 15mm - extrude.body.amount');
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final original = scene.records()[0].meshSnapshot;
    check(!part.beginFeature(3) && part.lengthDraft == null, "protect formula depth");
    check(part.beginFeature(1) && part.lengthDraft?.canReverse == true && !part.showStep(0)
      && !part.beginSketch() && part.toggleStep("a2", 0).isErr(), "historical edit locks competing operations");
    check(part.previewLength("1 cm", false), "preview depth");
    near(scene.records()[0].depth, 0.010, "historical preview mesh", 0.00001);
    final valid = scene.records()[0].meshSnapshot;
    check(!part.previewLength("15", false) && part.failedStep == "b2" && part.affected.contains("b3"),
      "identify downstream failed extrusion and affected cut");
    check(scene.records()[0].meshSnapshot == valid && part.current.source == source && part.applyFeature().isErr()
      && !session.document.canUndo, "failed regeneration retains last valid preview and history");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap() == source, "cannot save a trial");
    check(part.previewLength("11", false) && part.failedStep == null && part.affected.length == 0,
      "repair failed trial");
    part.cancelFeature();
    check(part.current.source == source && scene.records()[0].meshSnapshot == original && !session.isDirty()
      && !session.document.canUndo, "cancel restores original part");
    check(part.beginFeature(1), "begin a fresh extrusion trial");
    final draft = part.featureDraft ?? throw new Exception("Missing extrusion draft");
    final size = draft.length ?? throw new Exception("Missing depth");
    size.setInput("1", false);
    draft.queue(0);
    size.setInput("10", false);
    draft.queue(0.2);
    check(!draft.ready(0.3) && draft.ready(0.5) && part.applyFeature().unwrap()
      && part.historyStep == null && part.lengthDraft == null && part.revision == 1, "apply extrusion once");
    check(part.current.source == source.replace("amount = 12mm", "amount = 10mm")
      && session.document.undo() && !session.document.canUndo && part.current.source == source,
      "one undo restores depth and formula");
    check(part.beginFeature(0) && part.editingSketch && part.historyStep?.id == "a1" && !scene.records()[0].visible,
      "draft replaces historical profile");
    check(scene.sketchBeginDimensionEdit("41"), "edit historical dimension");
    for (key in ["7", "0", "Enter"]) scene.sketchKey(key);
    check(scene.applySelectedSketchEdit() && part.current.source.contains("70mm") && part.historyStep == null
      && scene.records()[0].visible,
      "commit sketch through common draft");
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final lug = session.scene.part ?? throw new Exception("Missing lug");
    check(lug.beginFeature(1) && lug.previewLength("12", true) && lug.applyFeature().unwrap()
      && lug.current.source.contains("reversed = true"), "reverse independent extrusion");
  }

  static function timelineDrag(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/face-sketch-lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part");
    final doc = part.current.partDocument ?? throw new Exception("Missing CAD");
    final source = part.current.source;
    final targets = doc.moveTargets("a2");
    check(targets[0] == null && targets[1] == null && targets[3] != null && targets[5] != null,
      "drag cannot jump over a consumer");
    check(part.moveStepTo("a2", 5, 0).isErr() && part.moveStepTo("a2", -1, 0).isErr()
      && !part.moveStepTo("a2", 2, 0).unwrap() && !session.document.canUndo && !session.isDirty(),
      "blocked and unchanged drops preserve history");
    check(part.moveStepTo("a2", 0, 0).unwrap() && part.focusedStep?.id == "a2"
      && part.timeline.map(step -> step.id).join(",") == "a2,a1,b1,b2,b3,f1", "drop earlier across two features");
    final moved = part.current.source;
    check(moved.indexOf("// Keep") < moved.indexOf('constrained "Outline"') && part.revision == 1
      && part.moveStepTo("a2", 2, 0).isErr(), "drag carries comments and rejects stale revision");
    check(session.document.undo() && !session.document.canUndo && part.current.source == source
      && session.document.redo() && part.current.source == moved, "one history operation for the entire drag");
    check(part.moveStepTo("a2", 2, part.revision).unwrap() && part.current.source == source,
      "drop later restores exact source");
    final linked = cadkit.parametric.DocumentHxon.parse(source.replace('source = "a2" amount = 12mm',
      'source = "a2" amount = extrude.body.amount')).unwrap();
    defer linked.close();
    check(linked.moveTargets("b1")[3] != null && linked.moveTargets("b2")[1] != null,
      "formula blocks long moves in both directions");
  }

  static function timelineEdits(root:String):Void {
    final path = std.process.Environment.temporaryDirectory().join("history-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/face-sketch-lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part");
    final source = part.current.source;
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final base = volume(part);
    check(part.toggleStep("a1", 0).isErr() && part.moveStep("b1", -1, 0).isErr()
      && part.moveStep("b3", 1, 0).isErr() && part.current.source == source && !session.document.canUndo,
      "block suppression and moves across dependencies atomically");
    check(part.showStep(1) && part.toggleStep("f1", 0).isErr() && part.moveStep("a2", -1, 0).isErr()
      && part.showStep(5), "preview locks history edits");
    check(part.moveStep("a2", -1, 0).unwrap() && part.timeline[1].id == "a2"
      && part.current.source.indexOf("// Keep") < part.current.source.indexOf('extrude "Body"'),
      "move independent sketch with comment");
    check(part.moveStep("a2", 1, 0).isErr(), "stale history edit");
    final moved = part.current.source;
    final linked = cadkit.parametric.DocumentHxon.parse(moved.replace('source = "a2" amount = 12mm',
      'source = "a2" amount = extrude.body.amount')).unwrap();
    defer linked.close();
    check(linked.swapSource("b1", "b2").isErr(), "formula dependency protects feature order");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == moved, "undo and redo reorder");
    check(part.toggleStep("f1", part.revision).unwrap() && !part.timeline[5].active
      && part.focusStep(5) && !part.selectSketch("f1"), "suppressed sketch remains selectable for restore");
    check(part.toggleStep("f1", part.revision).unwrap() && part.selectSketch("f1"), "restore sketch");
    check(part.extrudeSketch("pad", "5").unwrap() && part.toggleStep("f1", part.revision).isErr(),
      "generated pad tool consumes face sketch");
    final padded = part.current.source;
    check(part.toggleStep("b4", part.revision).unwrap() && !part.timeline[6].active
      && part.current.source.contains('output = "b4"') && part.current.source.contains("active = false"),
      "persist suppression");
    near(volume(part), base, "suppression shows supporting solid");
    final suppressed = part.current.source;
    check(session.document.undo() && part.current.source == padded && session.document.redo()
      && part.current.source == suppressed, "undo and redo suppression");
    session.save(path);
    defer Files.delete(path).unwrap();
    final reopened = new ProjectDocumentSession(null, false);
    defer reopened.dispose();
    reopened.open(path);
    final loaded = reopened.scene.part ?? throw new Exception("Missing saved part");
    check(!loaded.timeline[6].active && loaded.timeline[1].id == "a2" && !reopened.isDirty(), "reopen saved timeline");
    near(volume(loaded), base, "reopen base solid");
    check(loaded.toggleStep("b4", 0).unwrap() && loaded.timeline[6].active, "restore pad");
    near(volume(loaded), base + 45 * Math.PI, "restore pad volume");
  }

  static function partTimeline(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/face-sketch-lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part");
    final doc = part.current.partDocument ?? throw new Exception("Missing CAD");
    final source = part.current.source;
    final volume = doc.result().volume();
    check(part.timeline.map(step -> step.id).join(",") == "a1,b1,a2,b2,b3,f1", "authored timeline order");
    check(part.focusStep(1) && part.overlaySketch == null, "focus solid without sketch overlays");
    final rows = app.editor.PartInspector.rows(part);
    check(rows.length == 1 && rows[0].id == "part.b1.amount", "inspect focused extrusion");
    check(part.showStep(0) && part.rolledBack && part.activeSketch == null, "preview planar sketch");
    check(!part.focusStep(2) && !part.showStep(6) && part.shownIndex == 0,
      "reject future selection and invalid marker");
    check(part.showStep(1) && doc.document.displayedShape().volume() > volume, "solid before drilling");
    check(!part.beginSketch() && !part.beginFaceSketch(0) && !part.selectSketch("f1")
      && part.edit("b1", "amount", Units.lengthMm(16), part.revision).isErr(), "history is read only");
    for (index in 2...6) check(part.showStep(index), "step forward " + index);
    near(doc.document.displayedShape().volume(), volume, "restore explicit solid output after final sketch");
    check(!part.rolledBack && doc.document.rollbackIndex == -1 && part.current.source == source
      && part.revision == 0 && !session.isDirty() && !session.document.canUndo, "preview leaves document unchanged");
    check(part.focusStep(5) && part.activeSketch?.id == "f1" && part.beginSketch() && !part.showStep(0),
      "focused sketch opens and locks history during draft");
    part.cancelSketch();
    check(part.extrudeSketch("pad", "5").unwrap() && part.timeline.length == 7
      && part.timeline[6].kind == "pad" && part.timeline[6].nativeIndex == 7, "hide generated pad tool");
    check(part.showStep(4) && session.isDirty() && session.document.undo() && !part.rolledBack
      && part.timeline.length == 6 && session.document.redo() && part.shownIndex == 6,
      "undo and redo rebuild timeline");
  }

  static function faceExtrusions(root:String):Void {
    final fixture = root + "/core/cadkit/examples/face-sketch-lug.part.hxon";
    final path = std.process.Environment.temporaryDirectory().join("extrude-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final source = Files.readText(fixture).unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    for (operation in ["pad", "pocket"]) {
      final session = new ProjectDocumentSession(null, false);
      defer session.dispose();
      session.open(fixture);
      final part = session.scene.part ?? throw new Exception("Missing part");
      final initial = volume(part);
      final area = (operation == "pad" ? 1 : -1) * Math.PI * 9;
      check(part.extrudeSketch(operation, "3").isErr(), "reject a freestanding sketch");
      check(part.selectSketch("f1") && part.extrudeSketch(operation, "-1").isErr()
        && part.extrudeSketch(operation, "0").isErr() && !session.document.canUndo, "reject nonpositive depth");
      check(part.extrudeSketch(operation, "0.5 cm").unwrap(), "apply " + operation);
      final after = part.current.source;
      check(part.focusStep(6) && part.highlightedFaces.length > 0, "authored faces of " + operation);
      check(part.timeline.length == 7 && part.timeline[6].kind == operation, "one authored step for " + operation);
      check(after.contains('output = "b4"') && after.contains('operation = "$operation"')
        && after.contains("amount = 5mm"),
        "persist extrusion and explicit output");
      near(volume(part), initial + area * 5, "signed volume");
      check(part.beginFeature(5) && session.scene.records()[0].visible, "face sketch shows support");
      near(session.scene.records()[0].depth, 0.012, "face sketch hides following operation", 0.00001);
      part.cancelFeature();
      check(part.beginFeature(6) && part.lengthDraft?.canReverse == false && !part.previewLength("3", true)
        && part.previewLength("3", false), "face direction stays fixed for " + operation);
      near(volume(part), initial + area * 5, "trial leaves committed geometry intact");
      part.cancelFeature();
      check(part.extrudeSketch(operation, "2").isErr() && part.current.source == after, "protect downstream solid");
      check(session.document.undo() && part.current.source == source && session.document.redo()
        && part.current.source == after,
        "undo and redo operation and output together");
      check(part.edit("b4", "amount", Units.lengthMm(2), part.revision).unwrap(), "edit extrusion depth");
      near(volume(part), initial + area * 2, "edited depth");
      check(part.edit("d3", "length", Units.lengthMm(4), part.revision).unwrap(), "edit profile");
      near(volume(part), initial + area * 32 / 9, "updated profile");
      session.save(path);
      session.open(path);
      near(volume(session.scene.part ?? throw new Exception("Missing reopened part")), initial + area * 32 / 9,
        "reopen " + operation);
      final side = after.replace("[0, 0, 1]", "[-1, 0, 0]").replace('  output = "b4"', "");
      final vertical = cadkit.parametric.DocumentHxon.parse(side).unwrap();
      defer vertical.close();
      near(vertical.result().volume(), initial + area * 5, "side face " + operation);
      final changed = vertical.editField("b4", "amount", Units.lengthMm(3)).unwrap();
      defer changed.close();
      near(changed.result().volume(), initial + area * 3, "incremental depth");
      check(cadkit.parametric.DocumentHxon.parse(after.replace("point #d0 { x = 0mm", "point #d0 { x = 500mm")).isErr(),
        "reject a disconnected pad or a pocket missing the solid");
    }
  }

  static function referenceRepairs(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/stepped-plate.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing plate");
    scene.selectAtRay(0.015, 0, 1, 0, 0, -1);
    check(part.beginHole() && part.applyFeature().unwrap(), "drill boss");
    final before = part.current.source;
    for (cancel in [true, false]) {
      final result = part.edit("b2", "to", Units.lengthMm(9.5), part.revision);
      check(result.isErr() && part.failedStep == "b6" && part.current.source == before,
        "lost boss " + result + " " + part.failedStep);
      check(part.beginReferenceRepair("b6") && part.pickingReference, "open failed support " + part.sketchMessage);
      scene.selectAtRay(0, 0, 1, 0, 0, -1);
      check(part.previewReplacement() && !part.pickingReference && part.current.source == before,
        "preview new face " + part.sketchMessage);
      if (cancel) {
        part.cancelFeature();
        check(part.current.source == before && !part.editingFeature, "discard upstream edit and replacement");
      } else {
        part.repickReference();
        check(part.pickingReference && part.applyFeature().isErr(), "repick clears stale preview");
        scene.selectAtRay(0, 0, 1, 0, 0, -1);
        check(part.previewReplacement() && part.applyFeature().unwrap(), "apply repair");
      }
    }
    final after = part.current.source;
    check(after.contains('face_name = "hxon-b1:box.+z"') && after.contains("9.5mm"), "keep both edits " + after);
    check(session.document.undo() && part.current.source == before && session.document.redo()
      && part.current.source == after,
      "restore both edits together");
  }

  static function namedSupports(root:String):Void {
    final fixture = root + "/core/cadkit/examples/stepped-plate.part.hxon";
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    for (floor in [false, true]) {
      session.open(fixture);
      final scene = session.scene;
      final part = scene.part ?? throw new Exception("Missing stepped plate");
      final x = floor ? -0.015 : 0.0;
      final z = floor ? 6.0 : 10.0;
      final model = part.current.partDocument ?? throw new Exception("Missing stepped model");
      final initial = model.result().volume();
      scene.selectAtRay(x, 0, 1, 0, 0, -1);
      final pick = scene.pickedFace ?? throw new Exception("Missing stepped face");
      final name = pick.name ?? throw new Exception("Missing topology name");
      check(part.beginHole(), "pick the plate below the boss or the recess floor " + part.sketchMessage);
      check(part.applyFeature().unwrap(), "commit the through hole");
      final cut = part.current.partDocument ?? throw new Exception("Missing drilled plate");
      near(cut.result().volume(), initial - z * Math.PI * 6.25, "through hole starts at the selected level");
      check(part.current.source.contains('face_name = "$name"'), "save the picked identity");
      final tool = cut.holeByBlockId("b6") ?? throw new Exception("Missing drill");
      near(tool.x.value, 0, "offset uses the original face centre", 0.001);
      final roundTrip =
        cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(cut.document));
      defer roundTrip.close();
      near(roundTrip.result().volume(), cut.result().volume(), "named hole through the native document codec");
      check(session.document.undo() && !session.document.canUndo, "undo named hole");
      scene.selectAtRay(x, 0, 1, 0, 0, -1);
      check(scene.createFaceSketch(), "sketch on a stepped face " + part.sketchMessage);
      near((scene.sketchSpace() ?? throw new Exception("Missing draft plane")).plane.origin.z, z,
        "correct picked level");
      drawProfile(part, "circle", 0, 0, 2, 0, true);
      publishSketch(part);
      final saved = part.current.source;
      check(saved.contains('face_name = "$name"'), "sketch and hole use the same persistent reference");
      final shifted = saved.replace('block "Plate"',
        'block "Unrelated" #cc { x = 1mm y = 1mm z = 1mm }\n  block "Renamed"')
        .replace("radius = 6mm", "radius = 9mm")
        .replace("to = 18mm", "to = 25mm").replace("from = 6mm", "from = 4mm");
      final reopened = cadkit.parametric.DocumentHxon.parse(shifted).unwrap();
      defer reopened.close();
      final sketchStep = Present.of(reopened.featureByBlockId("f1"));
      final sketch = cast(sketchStep, cadkit.parametric.features.ConstrainedSketchFeature);
      near(sketch.workplane().origin.z, floor ? 4 : 10, "identity survives insertion, rename and height edits");
      near(sketch.workplane().origin.x, floor ? -15 : 0, "asymmetric trim cannot shift the sketch", 0.001);
      final next = reopened.editField("b4", "from", Units.lengthMm(5)).unwrap();
      defer next.close();
      final movedStep = Present.of(next.featureByBlockId("f1"));
      final moved = cast(movedStep, cadkit.parametric.features.ConstrainedSketchFeature);
      near(moved.workplane().origin.z, floor ? 5 : 10, "incremental recompute uses the staged support");
      final decoded = cadkit.parametric.DocumentCodec.decode(cadkit.parametric.DocumentCodec.encode(next.document));
      defer decoded.close();
      // The part's explicit output is the solid. Find the sketch by its tag.
      final restoredStep = decoded.featureByTag("hxon-f1") ?? throw new Exception("Missing decoded sketch");
      final restoredSketch = cast(restoredStep, cadkit.parametric.features.ConstrainedSketchFeature);
      near(restoredSketch.workplane().origin.z, floor ? 5 : 10, "sketch reference survives the document codec");
      check(cadkit.parametric.DocumentHxon.parse(saved.replace(name, "hxon-dead:box.+z")).isErr(),
        "missing identity never falls back to highest face");
      check(cadkit.parametric.DocumentHxon.parse(saved.replace("face_name =",
        'face_position = "max" face_name =')).isErr(),
        "reject competing face selectors");
      check(cadkit.parametric.DocumentHxon.parse(saved.replace("face_axis = [0, 0, 1]",
        "face_axis = [0, 0, -1]")).isErr(),
        "reject a reversed workplane");
      if (!floor) {
        final split = saved.replace('support = "b5"', 'support = "e2"').replace('constrained "Face sketch',
          'block "Slot" #e1 { x = 2mm y = 50mm z = 10mm }
  boolean "Split" #e2 { first = "b5" second = "e1" operation = "cut" }
  constrained "Face sketch');
        switch cadkit.parametric.DocumentHxon.parse(split) {
          case Err(message): check(message.contains("ambiguous"), "diagnose a split support " + message);
          case Ok(unexpected): unexpected.close();
            throw new Exception("A split face needs repair");
        }
      }
    }
    trace("Stepped and recessed HXON supports passed");
  }

  static function faceSketch(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    function plane():cadkit.modeling.Plane
      return (scene.sketchSpace() ?? throw new Exception("Missing workplane")).plane;
    final part = scene.part ?? throw new Exception("Missing part");
    final source = part.current.source;
    final doc = part.current.partDocument ?? throw new Exception("Missing CAD document");
    final shape = doc.result();
    var top = -1, side = -1, curved = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) curved = i;
      else if (face.faceNormal().get_z() > 0.99) top = i;
      else if (face.faceNormal().get_x() < -0.99) side = i;
    }
    check(top >= 0 && side >= 0 && curved >= 0, "test face indices");
    check(!part.beginFaceSketch(curved) && !part.editingSketch, "reject nonplanar support");
    check(part.beginFaceSketch(side) && part.creatingSketch, "start on vertical face");
    near(plane().origin.x, -60, "side origin follows body");
    near(plane().normal.x, -1, "side workplane points outwards");
    check(part.applySketch().isErr() && part.editingSketch, "empty sketch stays a draft");
    drawProfile(part, "circle", 0, 0, 2, 0, true);
    part.cancelSketch();
    check(part.current.source == source && part.activeSketch?.id == "a1" && !session.document.canUndo,
      "cancel removes unpublished sketch");
    check(part.beginFaceSketch(top) && !part.selectSketch("a1"), "lock target during creation");
    near(plane().origin.z, 12, "sketch on top");
    drawProfile(part, "circle", 0, 0, 3, 0, true);
    publishSketch(part);
    final after = part.current.source;
    check(after.contains('support = "b3"') && after.contains("face_axis") && part.activeSketch?.id == "f1",
      "persist face query and select new sketch");
    final attached = part.activeSketch ?? throw new Exception("Missing attached sketch");
    final lines = attached.profileLines(0.01);
    check(lines.length == 1 && lines[0].length > 8 && attached.profileLines(0.01) == lines,
      "display and reuse the saved circle outline");
    check(session.document.undo() && part.current.source == source && part.activeSketch?.id == "a1"
      && session.document.redo() && part.current.source == after && part.activeSketch?.id == "f1",
      "undo and redo creation");
    check(part.edit("b1", "amount", Units.lengthMm(16), part.revision).unwrap(), "increase body height");
    check(part.beginSketch(), "reopen attached profile");
    near(plane().origin.z, 16, "workplane follows resized support");
    part.cancelSketch();
    check(HxonDocumentSession.openPart(after.replace('support = "b3"', 'support = "f1"')).isErr(),
      "reject support cycle");
    check(HxonDocumentSession.openPart(after.replace("face_axis", 'plane = "XY" face_axis')).isErr(),
      "reject competing plane definitions");
  }

  static function pickProjectedFace(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final source = part.current.source;
    check(part.beginSketch() && !scene.sketchSupportsTool("project-face"), "outline has no solid to project");
    part.cancelSketch();
    check(part.selectSketch("a2"), "select drill sketch");
    function pick(x:Float, action:String):Void {
      pickTool(part, action);
      final tool = scene.sketchProjectionTool() ?? throw new Exception("Missing projection tool");
      tool.pick(x, 0,
        v -> new app.PerspectiveCamera.PerspectiveScreenPoint((v.x + v.z * 0.5) * 10000, v.y * 10000, 1 - v.z));
      sketchClick(part, x / 10, 0, 0.1);
    }
    pick(30, "project-face");
    check(scene.sketchProjectionTool()?.hovered == -1 && !scene.sketchUndo(), "see through the pin hole");
    pick(-570, "project-face");
    check(scene.sketchToolName() == "project-face" && !scene.sketchUndo(), "edge-on face leaves draft unchanged");
    pick(-300, "project-face");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    check(editor.selection.entities().length == 5 && part.current.source == source,
      "select outer profile and inner loop");
    check(scene.sketchUndo() && editor.peek().entities().length == 1 && !scene.sketchUndo(), "undo whole boundary");
    check(scene.sketchRedo() && editor.peek().entities().length == 6, "redo whole boundary");
    pick(-300, "project-face");
    check(scene.sketchToolName() == "project-face" && scene.sketchUndo(), "duplicate outline adds no history");
    pick(-540, "project-edge");
    pick(-300, "project-face");
    check(editor.selection.entities().length == 4 && editor.peek().entities().length == 6,
      "reuse the existing top edge");
    publishSketch(part);
    final after = part.current.source;
    check(after.split("projectEdge #").length == 6 && after.split('edge_geometry = "circle"').length == 3
      && after.contains('edge_name = "E(') && !after.contains("ext."),
      "five persistent selectors including the arc and the hole");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == after,
      "publish as one document edit");
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "resize upstream solid");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen projected outline");
    final pose = scene.sketchDraftSolution() ?? throw new Exception("Missing outline solution");
    final sketch = scene.sketchDraftSnapshot() ?? throw new Exception("Missing projected outline");
    check(sketch.points().filter(p -> p.id.startsWith("e") && Math.abs(pose.x(p.id) + 70) < 0.01).length == 4,
      "both adjoining edges follow the extended end");
    part.cancelSketch();
  }

  static function projectedEdges(root:String):Void {
    final path = root + "/core/cadkit/examples/projected-edge-lug.part.hxon";
    final source = Files.readText(path).unwrap();
    final doc = cadkit.parametric.DocumentHxon.parse(source).unwrap();
    defer doc.close();
    final thicker = doc.editField("b1", "amount", Units.lengthMm(16)).unwrap();
    defer thicker.close();
    check(!thicker.lastEditWasIncremental, "reselect projected edges on solid parameter changes");
    check(HxonDocumentSession.openPart(source.replace("[0, 1, 0]", "[1, 1, 1]")).isErr(), "missing projected edge");
    check(HxonDocumentSession.openPart(source.replace("[1, 0, 1]", "[1, 0, 0]")).isErr(), "ambiguous projected edge");
    check(HxonDocumentSession.openPart(source.replace('source = "b1"', 'source = "b2"')).isErr(), "cyclic projection");
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing projected edge lug");
    check(part.selectSketch("a2") && part.beginSketch(), "edit downstream sketch");
    near(scene.sketchDraftSolution()?.x("50") ?? 0, -46, "original inset");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing sketch editor");
    editor.selection.selectEntity("e1");
    check(editor.toggleConstruction() && part.applySketch().isErr() && part.current.source == source,
      "projected geometry is read-only");
    part.cancelSketch();
    check(part.edit("41", "length", Units.lengthMm(70), part.revision).unwrap(), "extend upstream solid");
    check(part.selectSketch("a2") && scene.sketchBeginDimensionEdit("51"), "edit inset from projected endpoint");
    near(scene.sketchDraftSolution()?.x("e1.a") ?? 0, -70, "projection follows upstream edge");
    near(scene.sketchDraftSolution()?.x("50") ?? 0, -56, "preserve inset");
    for (key in ["1", "6", "Enter"]) check(scene.sketchKey(key), "type inset");
    check(part.applySketch().unwrap() && part.current.source == source.replace("60mm", "70mm").replace("14mm", "16mm"),
      "only edit the authored dimensions");
    check(part.selectSketch("a2") && part.beginSketch(), "reopen projected sketch");
    near(scene.sketchDraftSolution()?.x("50") ?? 0, -54, "updated inset");
    part.cancelSketch();
  }

  static function patternsAndSplit(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    check(part.beginSketch() && scene.sketchKey("b"), "split shortcut");
    sketchClick(part, -30, -20, 0.05);
    sketchClick(part, 20, 0, 0.05);
    drawProfile(part, "circle", -48, 8, -46, 8, true);
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    pickTool(part, "linear-pattern");
    sketchClick(part, -48, 8, 0.05, true);
    check(scene.sketchKey("4"), "type linear total");
    check(scene.sketchPointer(1, -38, 8, 0.05, false, true), "move linear preview");
    final rowPreview = scene.sketchPreview()?.pattern ?? throw new Exception("Missing linear preview");
    check(rowPreview.copies.length == 3 && editor.peek().patterns().length == 0, "preview before creating");
    near(rowPreview.copies[2].x(-48, 8), -18, "last preview position");
    sketchClick(part, -38, 8, 0.05, true);
    check(editor.selection.entities().length == 3, "linear total includes original");
    check(scene.sketchUndo() && scene.sketchRedo(), "one linear undo step");
    drawProfile(part, "circle", 13, 0, 15, 0, true);
    editor.selection.selectEntity("circle4");
    pickTool(part, "circular-pattern");
    sketchClick(part, 0, 0, 0.05);
    check(scene.sketchKey("3"), "type circular total");
    final polarPreview = scene.sketchPreview()?.pattern ?? throw new Exception("Missing circular preview");
    near(polarPreview.copies[0].y(13, 0), 13 * Math.sin(2 * Math.PI / 3), "live circular preview");
    check(scene.sketchKey("Enter") && scene.sketchPreview()?.pattern == null, "confirm circular total");
    check(editor.selection.entities().length == 2, "circular total includes original");
    publishSketch(part);
    final expected = initial - 7 * Math.PI * 4 * 12;
    near(volume(part), expected, "seven patterned holes and unchanged split outline");
    check(session.document.undo() && part.current.source == original && session.document.redo(),
      "one pattern transaction");
    final path = std.process.Environment.temporaryDirectory().join("patterns-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing patterns");
    near(volume(loaded), expected, "reopen patterns");
    check(loaded.beginSketch(), "inspect patterns");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final rows = sketch.constraints();
    final rotations = rows.filter(c -> c.kind == "rotated" && c.third == "14");
    final shifts = rows.filter(c -> c.kind == "translated");
    check(shifts.length == 3 && rotations.length == 2, "persist pattern links and pivot");
    check(rows.find(c -> c.kind == "collinear" && c.first == "21") != null
      && rows.find(c -> c.kind == "equal" && c.first == "24") != null, "split halves stay linked");
    final pitch = rows.find(c -> c.kind == "horizontalDistance") ?? throw new Exception("Missing pitch");
    check(session.scene.sketchCommand("dimension", pitch.id + "=9"), "change reopened pattern spacing");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing solution");
    for (shift in shifts)
      near(pose.x(shift.first) - pose.x(shift.second ?? throw new Exception("Missing original")), 9, "live step");
    near(pose.y(rotations[0].first), 13 * Math.sin(2 * Math.PI / 3), "rotated center");
    publishSketch(loaded);
    near(volume(loaded), expected, "spacing edit preserves holes");
    final linear = sketch.patterns().find(p -> p.first(sketch).kind == "translated")
      ?? throw new Exception("Missing linear pattern");
    final circular = sketch.patterns().find(p -> p.first(sketch).kind == "rotated")
      ?? throw new Exception("Missing circular pattern");
    check(loaded.beginSketch(), "resize reopened patterns");
    final current = session.scene;
    final revision = current.sketchRevision();
    current.previewPattern(linear.id, "dimension", pitch.id, "7");
    final pitchGhost = current.sketchPreview()?.pattern ?? throw new Exception("Missing pitch preview");
    near(pitchGhost.copies[0].x(-48, 8), -41, "preview step edit");
    current.previewPattern(linear.id, "pattern-count", linear.id, "3");
    check(Present.of(current.sketchPreview()?.pattern?.removed).exists(linear.members[3]) == true, "mark removed copy");
    current.previewPattern(circular.id, "pattern-angle", circular.id, "90");
    final angleGhost = current.sketchPreview()?.pattern ?? throw new Exception("Missing angle preview");
    near(angleGhost.copies[0].y(13, 0), 13, "preview angle");
    current.previewPattern(circular.id, "pattern-angle", circular.id, null);
    check(current.sketchRevision() == revision && current.sketchPreview()?.pattern == null
      && current.sketchEditor()?.canUndo() == false, "blur drops preview without editing or history");
    check(current.sketchCommand("pattern-count", linear.id + "=3"), "remove one instance");
    check(current.sketchCommand("pattern-count", circular.id + "=4"), "grow circular pattern");
    check(current.sketchUndo() && current.sketchRedo(), "resize is one draft history entry");
    publishSketch(loaded);
    near(volume(loaded), expected, "replace one linear hole with one polar hole");
    session.save();
    session.open(path);
    final resized = session.scene.part ?? throw new Exception("Missing resized part");
    check(resized.beginSketch(), "reopen resized patterns");
    final draft = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing resized sketch");
    final row = draft.patterns().find(p -> p.id == linear.id) ?? throw new Exception("Lost linear id");
    final ring = draft.patterns().find(p -> p.id == circular.id) ?? throw new Exception("Lost circular id");
    check(row.count == 3 && row.members.join(",") == linear.members.slice(0, 3).join(",")
      && ring.count == 4 && ring.members.slice(0, 3).join(",") == circular.members.join(","),
      "keep surviving member IDs");
    near(ring.first(draft).value, Math.PI / 2, "full turn redistributed", 1e-7);
    check(session.scene.sketchCommand("pattern-angle", ring.id + "=85"), "edit step in degrees");
    check(session.scene.sketchCommand("pattern-count", row.id + "=4"), "grow linear pattern");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "regrown linear hole");
    check(resized.beginSketch(), "inspect changed angle");
    final result = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing edited pattern");
    near(ring.first(result).value, 85 * Math.PI / 180, "persist polar step", 1e-7);
    drawProfile(resized, "guide", 1, 0, 1, 4, true, 0.05);
    final pick = session.scene.sketchEditor() ?? throw new Exception("Missing editor");
    pick.selection.selectPoint("p0");
    check(session.scene.sketchCommand("pattern-center", ring.id), "rebind pivot to a guide endpoint");
    publishSketch(resized);
    near(volume(resized), expected - Math.PI * 4 * 12, "pivot edit keeps circular holes");
    check(resized.beginSketch(), "reopen changed pivot");
    final moved = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing pivot edit");
    final anchor = ring.first(moved).third ?? throw new Exception("Missing pivot");
    check(anchor != "14" && moved.constraints().filter(c -> c.kind == "rotated" && c.third == anchor).length == 3,
      "persist a single remapped center for every copy");
    final host = session.scene;
    final active = host.sketchEditor() ?? throw new Exception("Missing pattern editor");
    final instance = moved.entities().find(e -> e.id == ring.members[1]) ?? throw new Exception("Missing copy");
    final before = host.sketchDraftSolution() ?? throw new Exception("Missing pattern solution");
    pickTool(resized, "select");
    sketchClick(resized, before.x(instance.first) + 2, before.y(instance.first), 0.02);
    check(active.selection.entities().length == 1 && active.selection.hasEntity(instance.id),
      "picking a copy keeps the individual selection");
    check(host.sketchOverlay(0.1).filter(e -> ring.members.contains(e.entityId) && (e.selected || e.hovered)).length
      == 4,
      "all related curves highlighted");
    check(host.sketchCommand("pattern-select", ring.id) && active.selection.entities().length == 4,
      "select complete ring");
    final radius = moved.constraints().find(c -> c.kind == "radius" && c.first == ring.members[0])
      ?? throw new Exception("Missing seed radius");
    check(host.sketchCommand("dimension", radius.id + "=1.5"), "resize repeated holes before releasing them");
    final linked = host.sketchDraftSolution() ?? throw new Exception("Missing linked solution");
    final previous = resized.current.source;
    check(host.sketchCommand("pattern-dissolve", ring.id) && host.sketchUndo()
      && active.peek().patterns().length == 2 && host.sketchRedo(), "one undoable dissolve");
    check(host.sketchCommand("pattern-delete", row.id) && host.sketchUndo()
      && active.peek().patterns().length == 1 && host.sketchRedo(), "one undoable deletion");
    publishSketch(resized);
    final detached = resized.current.source;
    check(session.document.undo() && resized.current.source == previous && session.document.redo()
      && resized.current.source == detached, "exact history for both pattern operations");
    session.save();
    session.open(path);
    final released = session.scene.part ?? throw new Exception("Missing released pattern");
    near(volume(released), initial - Math.PI * (4 + 4 * 1.5 * 1.5) * 12, "one seed and four independent holes");
    check(released.beginSketch(), "reopen released copies");
    final free = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing independent geometry");
    final freePose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing independent solution");
    check(free.patterns().length == 0 && free.entities().find(e -> e.id == row.members[0]) != null
      && free.entities().filter(e -> e.construction).length == 1 && free.points().find(p -> p.id == anchor) != null,
      "keep the seed and separate pivot guide, remove the owned vector");
    for (id in ring.members) {
      final circle = free.entities().find(e -> e.id == id) ?? throw new Exception("Lost member");
      near(freePose.x(circle.first), linked.x(circle.first), "preserve solved x", 1e-5);
      near(freePose.y(circle.first), linked.y(circle.first), "preserve solved y", 1e-5);
      near(freePose.radius(id), 1.5, "preserve solved radius", 1e-5);
    }
    check(session.scene.sketchCommand("dimension", radius.id + "=2"), "resize independent seed");
    final changed = session.scene.sketchDraftSolution() ?? throw new Exception("Missing independent resize");
    near(changed.radius(instance.id), 1.5, "detached hole stays independent");
    released.cancelSketch();
  }

  static function chamferMirrorOffset(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("offset-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    final guides =
      '
    point #70 { x = -44mm y = -4mm }
    point #71 { x = -36mm y = -4mm }
    point #72 { x = -36mm y = 4mm }
    point #73 { x = -44mm y = 4mm }
    line #80 { start = "70" end = "71" construction = true }
    line #81 { start = "71" end = "72" construction = true }
    line #82 { start = "72" end = "73" construction = true }
    line #83 { start = "73" end = "70" construction = true }
    point #74 { x = -50mm y = 7mm }
    point #75 { x = -12mm y = 7mm }
    line #84 { start = "74" end = "75" construction = true }
    fixed #85 { point = "74" }
    fixed #86 { point = "75" }
    ';
    final source = lug.replace("circle #25", guides + "circle #25");
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && scene.sketchKey("k"), "chamfer shortcut");
    sketchClick(part, -60, -20, 0.05);
    drawProfile(part, "circle", -18, 12, -16, 12);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(scene.sketchKey("m"), "mirror shortcut");
    sketchClick(part, -19, 7, 0.05);
    check(scene.sketchKey("i"), "offset shortcut");
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -40, 6, 0.05);
    check(editor.selection.entities().length == 8, "offset produces four lines and four corners");
    check(scene.sketchUndo() && scene.sketchRedo(), "undo and redo offset");
    publishSketch(part);
    // 10x10 chamfer, two radius-2 holes and an 8x8 square expanded by 2 with round corners.
    final expected = initial - (50 + 8 * Math.PI + 64 + 64 + 4 * Math.PI) * 12;
    near(volume(part), expected, "offset measures from selected chain despite closer guide");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "one exact edit");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    near(volume(loaded), expected, "reopen chamfer, mirror and offset");
    check(loaded.beginSketch(), "inspect reopened sketch");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final constraints = sketch.constraints();
    check(constraints.filter(c -> c.kind == "distance").length == 3
      && constraints.find(c -> c.kind == "symmetric" && c.third == "84") != null
      && constraints.find(c -> c.kind == "equal") != null, "chamfer distances and live mirror relationships");
    loaded.cancelSketch();
  }

  static function modifySketch(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    final path =
      std.process.Environment.temporaryDirectory().join("modify-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    final lug = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    final extra =
      '
    // Repère — these IDs and comments must survive
    point #70 { x = -40mm y = 5mm }
    point #71 { x = -30mm y = 5mm }
    point #72 { x = -35mm y = -5mm }
    point #73 { x = -35mm y = 10mm }
    point #74 { x = -25mm y = -5mm }
    point #75 { x = -25mm y = 10mm }
    point #76 { x = -15mm y = 0mm }
    point #77 { x = 15mm y = 0mm }
    line #80 { start = "70" end = "71" construction = true }
    line #81 { start = "72" end = "73" construction = true }
    line #82 { start = "74" end = "75" construction = true }
    line #83 { start = "76" end = "77" construction = true }
    circle #84 { center = "14" radius = 12mm // keep inside
      construction = true }';
    final source = lug.replace('circle #25', extra + '\n    circle #25');
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing modify fixture");
    check(part.beginSketch() && scene.sketchKey("t"), "trim shortcut");
    sketchClick(part, -39, 5, 0.05);
    check(scene.sketchKey("e"), "extend shortcut");
    sketchClick(part, -30, 5, 0.05);
    check(scene.sketchKey("t"), "trim circle");
    sketchClick(part, 0, 12, 0.05);
    check(scene.sketchUndo() && scene.sketchRedo() && part.current.source == source, "modify stays local");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.indexOf("arc #84") >= 0 && edited.indexOf("// keep inside") >= 0
      && edited.indexOf("Repère —") >= 0 && edited.indexOf("point #70") < 0 && edited.indexOf("point #71") < 0,
      "trim retains IDs and comments, drops obsolete points");
    check(session.document.undo() && part.current.source == source && session.document.redo()
      && part.current.source == edited, "one exact modify edit");
    session.save();
    session.open(path);
    final reopened = session.scene.part ?? throw new Exception("Missing reopened sketch");
    check(reopened.beginSketch(), "reopen trim and extend");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing sketch");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing pose");
    final edge = sketch.entities().find(e -> e.id == "80") ?? throw new Exception("Missing trimmed edge");
    near(pose.x(edge.first), -35, "trim to crossing");
    near(pose.x(edge.second ?? throw new Exception("Missing end")), -25, "extend to crossing");
    check(sketch.entities().find(e -> e.id == "84" && e.kind == "arc" && e.construction) != null
      && sketch.constraints().filter(c -> c.kind == "pointOn").length == 4, "reopen cut bindings");
    reopened.cancelSketch();
    final formula = source.replace("radius = 12mm", "radius = 6mm * 2");
    Files.writeText(path, formula).unwrap();
    session.open(path);
    final guarded = session.scene.part ?? throw new Exception("Missing formula circle");
    pickTool(guarded, "trim");
    sketchClick(guarded, 0, 12, 0.05);
    check(guarded.applySketch().isErr() && guarded.current.source == formula && guarded.editingSketch
      && !session.document.canUndo, "do not replace a computed circle radius");
    guarded.cancelSketch();
  }

  static function defineAndFillet(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final original = part.current.source;
    drawProfile(part, "circle", -35, -5, -33, -5);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("circle0");
    check(scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "paste free hole");
    check(editor.diagnostic()?.degreesOfFreedom == 2 && scene.sketchCommand("fully-define")
      && editor.diagnostic()?.degreesOfFreedom == 0, "define free center despite unrelated redundancies");
    check(scene.sketchUndo() && editor.diagnostic()?.degreesOfFreedom == 2 && scene.sketchRedo(),
      "fully define is one draft edit");
    check(!scene.sketchCommand("fully-define"), "fully defined is a no-op");
    publishSketch(part);
    check(part.beginSketch() && scene.sketchEditor()?.diagnostic()?.degreesOfFreedom == 0, "reopen fully defined");
    check(scene.sketchKey("f"), "fillet shortcut");
    sketchClick(part, -60, -20, 0.05);
    publishSketch(part);
    final expected = initial - (8 * Math.PI + 100 * (1 - Math.PI / 4)) * 12;
    near(volume(part), expected, "fillet removes corner");
    final edited = part.current.source;
    check(edited.indexOf('distance "Reach" #41') >= 0 && edited.indexOf("point #11") >= 0,
      "preserve dimensioned virtual corner");
    check(session.document.undo() && session.document.undo() && part.current.source == original
      && session.document.redo() && session.document.redo(), "history restores source");
    final path =
      std.process.Environment.temporaryDirectory().join("fillet-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing fillet part");
    check(loaded.beginSketch(), "reopen fillet");
    final saved = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing fillet");
    check(saved.constraints().filter(c -> c.kind == "tangent").length == 2, "both tangencies survive");
    near(volume(loaded), expected, "reopened fillet");
    loaded.cancelSketch();
  }

  static function drivingDimensions(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final original = part.current.source;
    drawProfile(part, "line", -40, 4, -30, 8);
    pickTool(part, "select");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    editor.selection.selectEntity("line0");
    check(scene.sketchCommand("construction"), "make open line construction");
    pickTool(part, "dimension");
    editor.selection.clear();
    sketchClick(part, -40, 4, 0.05);
    sketchClick(part, -30, 8, 0.05);
    check(scene.sketchKey("m") && scene.sketchKey("Enter"), "place horizontal distance");
    final id = editor.selection.constraints()[0];
    check(scene.sketchBeginDimensionEdit(id) && scene.sketchKey("1") && scene.sketchKey("2")
      && scene.sketchKey("Enter"),
      "existing redundancy elsewhere does not turn a driving dimension into a measurement");
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("horizontalDistance") >= 0 && after.indexOf("length = 12mm") >= 0
      && after.indexOf("reference = true") < 0, "persist driving horizontal distance");
    check(session.document.undo() && part.current.source == original && session.document.redo(), "driving history");
    final width = part.current.sceneTree().find(node -> node.kind == "horizontalDistance")
      ?? throw new Exception("Missing width");
    check(part.editDimension("a1", width.id, "-12", part.revision).unwrap()
      && part.current.source.indexOf("length = -12mm") >= 0 && session.document.undo(), "signed driving distance");
    pickTool(part, "select");
    final select = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    select.selectEntity("d2");
    check(scene.sketchCommand("copy") && scene.sketchCommand("paste"), "paste construction with dimension");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction copy");
    final sketch = scene.sketchDraftSnapshot() ?? throw new Exception("Missing pasted line");
    check(sketch.entities().filter(e -> e.construction).length == 2
      && sketch.constraints().filter(c -> c.kind == "horizontalDistance" && !c.reference).length == 2,
      "copied construction and remapped dimensions");
    part.cancelSketch();
    final before = part.current.source;
    pickTool(part, "select");
    final toggle = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    toggle.selectEntity("d2");
    check(scene.sketchKey("x") && part.applySketch().isErr() && part.current.source == before, "reject open contour");
    check(scene.sketchUndo() && !part.applySketch().unwrap(), "undo rejected toggle without a project edit");

    pickTool(part, "arc");
    sketchClick(part, -35, -8, 0.05);
    sketchClick(part, -32, -8, 0.05);
    sketchClick(part, -35, -5, 0.05);
    pickTool(part, "select");
    final arcPick = (scene.sketchEditor() ?? throw new Exception("Missing arc editor")).selection;
    arcPick.selectEntity("arc0");
    check(scene.sketchKey("x") && scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "copy construction arc");
    publishSketch(part);
    check(part.beginSketch(), "reopen construction arcs");
    final arcs = scene.sketchDraftSnapshot() ?? throw new Exception("Missing arcs");
    check(arcs.entities().filter(e -> e.kind == "arc" && e.construction).length == 2,
      "pasted arcs remain construction");
    part.cancelSketch();
  }

  static function dimensionsAndClipboard(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing lug");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final source = part.current.source;
    check(part.beginSketch() && scene.sketchKey("d"), "dimension shortcut");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing dimension editor");
    function measure(kind:String, points:Array<String>, entities:Array<String>, mode:Int):Void {
      editor.selection.clear();
      for (id in points) editor.selection.selectPoint(id, true);
      for (id in entities) editor.selection.selectEntity(id, true);
      for (_ in 0...mode) check(scene.sketchKey("m"), "cycle dimension");
      check(scene.sketchKey("Enter"), "place dimension");
      final id = editor.selection.constraints()[0];
      final item = editor.peek().constraints().find(c -> c.id == id) ?? throw new Exception("Missing " + kind);
      check(item.kind == kind && item.reference && !scene.sketchBeginDimensionEdit(id), "measured " + kind);
    }
    measure("horizontalDistance", ["11", "13"], [], 1);
    measure("verticalDistance", ["11", "13"], [], 2);
    measure("lineDistance", ["14"], ["22"], 0);
    measure("diameter", [], ["25"], 1);
    measure("arcLength", [], ["24"], 2);
    measure("angle", [], ["21", "22"], 0);
    publishSketch(part);
    final measured = part.current.source;
    check(measured.indexOf("reference = true") >= 0 && session.document.undo() && part.current.source == source
      && session.document.redo() && part.current.source == measured, "reference history");
    drawProfile(part, "circle", -30, -5, -28, -5);
    pickTool(part, "select");
    final select = (scene.sketchEditor() ?? throw new Exception("Missing clipboard editor")).selection;
    select.selectEntity("circle0");
    check(scene.sketchKey("ctrl+c") && scene.sketchKey("ctrl+v"), "copy and paste a circle");
    check(scene.sketchUndo() && scene.sketchRedo(), "paste is a local edit");
    select.selectEntity("25");
    check(scene.sketchKey("x"), "toggle existing circle");
    publishSketch(part);
    near(volume(part), initial + Math.PI * (64 - 8) * 12, "construction circle and two holes");
    final edited = part.current.source;
    check(edited.indexOf("construction = true") >= 0, "insert optional construction flag");
    final path = std.process.Environment.temporaryDirectory().join("clipboard-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen clipboard sketch");
    final reopened = session.scene;
    final sketch = reopened.sketchDraftSnapshot() ?? throw new Exception("Missing clipboard sketch");
    final refs = sketch.constraints().filter(c -> c.reference);
    check(refs.length == 6 && !reopened.sketchKey("ctrl+v"), "reference flags survive and clipboard is draft-local");
    for (c in refs) check(!reopened.sketchBeginDimensionEdit(c.id) && !reopened.sketchCommand("dimension", c.id + "=4"),
      "reference remains read-only");
    final copies = sketch.entities().filter(e -> e.kind == "circle" && e.id != "25");
    check(copies.length == 2 && copies[0].first != copies[1].first, "independent circle identities");
    for (circle in copies) check(sketch.constraints().find(c -> c.kind == "radius" && c.first == circle.id) != null,
      "remap each radius");
    final pose = reopened.sketchDraftSolution() ?? throw new Exception("Missing pasted pose");
    near(pose.x(copies[1].first), -25, "clipboard offset");
    near(pose.y(copies[1].first), 0, "clipboard offset y");
    check(sketch.constraints().find(c -> c.kind == "fixed" && c.first == copies[1].first) == null,
      "paste omits fixed anchors");
    final current = reopened.sketchEditor() ?? throw new Exception("Missing editor");
    current.selection.selectEntity("25");
    check(reopened.sketchCommand("construction"), "restore original contour");
    publishSketch(loaded);
    near(volume(loaded), initial - Math.PI * 8 * 12, "restore pin cut");
    final diameter = refs.find(c -> c.kind == "diameter") ?? throw new Exception("Missing diameter");
    check(!reopened.sketchBeginDimensionEdit(diameter.id) && !loaded.editingSketch
      && loaded.editDimension("a1", diameter.id, "18", loaded.revision).isErr(),
      "reject measured edits outside the draft");
    check(loaded.editDimension("a1", "42", "9", loaded.revision).unwrap() && loaded.beginSketch(),
      "change driving radius");
    final updated = reopened.sketchDraftSolution() ?? throw new Exception("Missing updated pose");
    near(updated.measured(diameter.id), 18, "diameter follows radius");
    loaded.cancelSketch();
  }

  static function tangentChain(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    pickTool(part, "line");
    sketchClick(part, -40, 0, 0.05);
    scene.sketchPointer(1, -30, 0, 0.05);
    check(scene.sketchKey("Tab") && scene.sketchKey("0") && scene.sketchKey("Enter"), "type horizontal angle");
    check(scene.sketchKey("a") && scene.sketchToolName() == "line", "switch to tangent segment within chain");
    sketchClick(part, -25, 5, 0.05);
    check(scene.sketchKey("l"), "resume straight segments");
    sketchClick(part, -40, 0, 0.05);
    publishSketch(part);
    final path = std.process.Environment.temporaryDirectory().join("tangent-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing curve");
    check(loaded.beginSketch(), "reopen tangent chain");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing tangent chain");
    final angle = sketch.constraints().find(c -> c.kind == "angle") ?? throw new Exception("Missing angle");
    check(sketch.entities().find(e -> e.id == angle.first && e.construction) != null
      && sketch.constraints().find(c -> c.kind == "tangent" && c.first == angle.second) != null,
      "angle axis and tangent share the correct references");
    loaded.cancelSketch();

    // Off-axis pointer positions trigger horizontal inference. Warm starts used to
    // place this free arc differently from a fresh solve of the same source.
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final free = session.scene.part ?? throw new Exception("Missing second part");
    drawProfile(free, "line", -38.112, -4.58, -25.16, -4.388, false, 0.3);
    check(session.scene.sketchKey("a"), "tangent shortcut after inference");
    sketchClick(free, -23.043, 7.179, 0.3);
    check(session.scene.sketchKey("l"), "return to straight edge");
    sketchClick(free, -38.112, -4.58, 0.3);
    publishSketch(free);
    check(free.current.source.indexOf("tangent #") >= 0, "persist inferred tangent cut");
  }

  static function arcDraft(root:String, clockwise:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("arcs-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    final sign = clockwise ? -1 : 1;
    check(part.beginSketch() && scene.sketchKey("a") && scene.sketchToolName() == "arc", "arc shortcut");
    sketchClick(part, -30, 0, 0.05);
    scene.sketchPointer(1, -24, 0, 0.05);
    check(scene.sketchKey("5") && scene.sketchKey("Enter"), "set arc radius");
    scene.sketchPointer(1, -30, sign * 6, 0.05);
    check(scene.sketchKey("9") && scene.sketchKey("0") && scene.sketchKey("Enter"), "set arc sweep");
    drawProfile(part, "line", -30, sign * 5, -25, 0, false, 0.05);
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("clockwise = " + clockwise) >= 0 && after.indexOf("angle = " + sign * 90 + "deg") >= 0,
      "direction and signed angular quantity");
    near(volume(part), initial - (Math.PI / 4 - 0.5) * 25 * 12, "circular segment cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "arc history");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing arc part");
    check(loaded.current.source == after && loaded.beginSketch(), "reopened arc");
    final sketch = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing arc draft");
    final arc = sketch.entities().find(e -> e.kind == "arc" && e.id != "24") ?? throw new Exception("Missing arc");
    check(arc.clockwise == clockwise, "arc orientation");
    final sweep = sketch.constraints().find(c -> c.kind == "angle") ?? throw new Exception("Missing sweep");
    near(sweep.value, sign * Math.PI / 2, "signed radians", 1e-8);
    check(session.scene.sketchBeginDimensionEdit(sweep.id), "open sweep from label");
    if (clockwise) check(session.scene.sketchKey("-"), "negative sweep");
    check(session.scene.sketchKey("6") && session.scene.sketchKey("0") && session.scene.sketchKey("Enter"),
      "change sweep");
    publishSketch(loaded);
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "edited sweep");
    check(loaded.editDimension("a1", sweep.id, "" + sign * 90, loaded.revision).unwrap(), "restore sweep in degrees");
    near(volume(loaded), initial - (Math.PI / 4 - 0.5) * 25 * 12, "restored sweep");
    final row = app.editor.PartInspector.rows(loaded).find(r -> r.id == "part." + sweep.id + ".angle")
      ?? throw new Exception("Missing sweep inspector");
    final commit = row.commit ?? throw new Exception("Missing edit");
    final context = new haxeon.ui.core.Command.CommandContext(session.document);
    check(commit(context, Float(sign * 60), null).isApplied(), "inspector edits degrees");
    near(volume(loaded), initial - (Math.PI / 3 - Math.sin(Math.PI / 3)) * 25 * 6, "inspector sweep");
    check(session.document.undo(), "undo inspector edit");
    Files.writeText(path, after.replace("angle = " + sign * 90 + "deg", "angle = " + sign * 45 + "deg * 2")).unwrap();
    session.open(path);
    check(!session.scene.sketchBeginDimensionEdit(sweep.id), "protect computed angle");
  }

  static function geometricConstraints(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing lug");
    drawProfile(part, "guide", -40, 0, -30, 0, true);
    drawProfile(part, "guide", -20, 0, -10, 0, true);
    drawProfile(part, "guide", -30, -10, -30, 10, true);
    pickTool(part, "select");
    final pick = (scene.sketchEditor() ?? throw new Exception("Missing editor")).selection;
    function constrain(kind:String, points:Array<String>, entities:Array<String>):Void {
      pick.clear();
      for (id in points) pick.selectPoint(id, true);
      for (id in entities) pick.selectEntity(id, true);
      check(scene.sketchCommand("constrain", kind), kind + " " + scene.sketchMessage());
    }
    constrain("collinear", [], ["line0", "line1"]);
    constrain("concentric", [], ["24", "25"]);
    constrain("symmetric", ["p0", "p2"], ["line2"]);
    constrain("symmetric", ["p0", "p2", "p1"], []);
    publishSketch(part);
    final path = std.process.Environment.temporaryDirectory().join("relations-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing guide part");
    check(loaded.beginSketch(), "reopen relations");
    final relations = (session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing guides")).constraints();
    check(relations.find(c -> c.kind == "collinear" && c.first == "d6" && c.second == "d7") != null
      && relations.find(c -> c.kind == "concentric" && c.first == "24" && c.second == "25") != null
      && relations.find(c -> c.kind == "symmetric" && c.third == "d8") != null
      && relations.find(c -> c.kind == "pointSymmetric" && c.third == "d1") != null, "preserve all relation targets");
    loaded.cancelSketch();
  }

  static function lineChain(root:String):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("chain-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final source = Files.readText(root + "/core/cadkit/examples/lug.part.hxon").unwrap();
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final initial = volume(part);
    check(part.beginSketch() && scene.sketchKey("l"), "line shortcut");
    final editor = scene.sketchEditor() ?? throw new Exception("Missing editor");
    check(!scene.sketchKey("u") && !scene.sketchKey("ctrl+v") && !scene.sketchSetTool("tool:spline")
      && !scene.sketchSupportsCommand("constrain", "unknown") && !scene.sketchCommand("construction")
      && scene.sketchToolName() == "line", "unsupported inputs leave the line active");
    sketchClick(part, -40, -5, 0.05);
    scene.sketchPointer(1, -32, -5, 0.05);
    check(editor.hud.fields().length == 2 && scene.sketchKey("1") && scene.sketchKey("0") && scene.sketchKey("Enter"),
      "type the first edge length");
    sketchClick(part, -30, 5, 0.05);
    check(part.applySketch().isErr() && part.sketchMessage != "" && part.editingSketch && part.current.source == source
      && !session.document.canUndo, "open chain cannot publish");
    sketchClick(part, -40, 5, 0.05);
    check(part.sketchMessage == "", "changing the chain clears the previous failure");
    sketchClick(part, -40, -5, 0.05);
    pickTool(part, "select");
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line2", true);
    check(scene.sketchCommand("constrain", "parallel"), "parallel opposite edges");
    final free = editor.diagnostic()?.degreesOfFreedom ?? 0;
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line3", true);
    check(scene.sketchCommand("constrain", "perpendicular"), "perpendicular closing edge " + scene.sketchMessage());
    check((editor.diagnostic()?.degreesOfFreedom ?? free) < free, "constraint removes freedom");
    check(scene.sketchAnnotations(0.1).find(a -> a.constraintId == "perpendicular0") != null, "perpendicular symbol");
    check(scene.sketchUndo() && scene.sketchRedo(), "local constraint history");
    editor.selection.clear();
    editor.selection.selectEntity("line0");
    editor.selection.selectEntity("line1", true);
    check(scene.sketchCommand("constrain", "equal"), "equal sides");
    publishSketch(part);
    final result = part.current.source;
    check(result.indexOf('length = 10mm') >= 0 && result.indexOf('parallel #') >= 0
      && result.indexOf('perpendicular #') >= 0 && result.indexOf('equal #') >= 0
      && result.indexOf('start = "d3" end = "d0"') >= 0, "mapped closing edge and relationships");
    near(volume(part), initial - 1200, "square cut");
    check(session.document.undo() && part.current.source == source && session.document.redo(), "chain project history");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened chain");
    check(loaded.current.source == result && loaded.beginSketch(), "reopened chain source");
    near(volume(loaded), initial - 1200, "reopened square");
    final restored = session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing chain");
    check(restored.constraints().find(c -> c.kind == "perpendicular" && c.first == "d4" && c.second == "d7") != null
      && restored.constraints().find(c -> c.kind == "equal" && c.first == "d4" && c.second == "d5") != null,
      "reopened constraints reference the same lines");
    loaded.cancelSketch();

    // Coincident points retain distinct identities. A tangent guide does not cut the solid.
    drawProfile(loaded, "guide", -8, 8, 8, 8, true);
    drawProfile(loaded, "guide", 8, 8, 12, 12, true);
    pickTool(loaded, "select");
    final selected = (session.scene.sketchEditor() ?? throw new Exception("Missing guide editor")).selection;
    selected.selectPoint("p1");
    selected.selectPoint("p2", true);
    check(session.scene.sketchCommand("constrain", "coincident"), "join independent guide endpoints");
    selected.selectEntity("line0");
    selected.selectEntity("25", true);
    check(session.scene.sketchCommand("constrain", "tangent"), "tangent guide");
    publishSketch(loaded);
    session.save();
    session.open(path);
    final guides = session.scene.part ?? throw new Exception("Missing guides");
    check(guides.beginSketch(), "reopen guides");
    final relations = (session.scene.sketchDraftSnapshot() ?? throw new Exception("Missing guide draft")).constraints();
    check(relations.find(c -> c.kind == "coincident" && c.first != c.second) != null
      && relations.find(c -> c.kind == "tangent" && c.second == "25") != null, "reopened guide relationships");
    near(volume(guides), initial - 1200, "guides preserve volume");
    guides.cancelSketch();
  }

  static function mixedSketch(root:String, cm:Bool):Void {
    final path =
      std.process.Environment.temporaryDirectory().join("mixed-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final fixture = Files.readText(root + "/core/cadkit/examples/two-sketch-lug.part.hxon").unwrap();
    final source = cm ? fixture.replace("#aa03 {", '#aa03 { length_unit = "cm"') : fixture;
    Files.writeText(path, source).unwrap();
    defer Files.delete(path).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(path);
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part");
    final k = cm ? 0.1 : 1.0;
    final pixel = k * 0.1;
    function volume(host:HxonPartProject):Float
      return (host.current.partDocument ?? throw new Exception("Missing CAD")).result().volume() / (k * k * k);
    final expected = volume(part) + (400 - Math.PI * 9) * 12;
    drawProfile(part, "circle", -25 * k, 0, -22 * k, 0, false, pixel);
    pickTool(part, "contour");
    sketchClick(part, -25 * k, 3 * k, pixel);
    check(part.applySketch().isErr() && scene.sketchKey("Enter"), "require removal confirmation");
    check(!part.applySketch().unwrap() && part.current.source == source && !session.document.canUndo, "net zero draft");

    drawProfile(part, "guide", -40 * k, -8 * k, -30 * k, 0, false, pixel);
    drawProfile(part, "circle", -30 * k, 0, -26 * k, 0, false, pixel);
    pickTool(part, "move");
    scene.sketchPointer(0, -35 * k, -4 * k, pixel, true);
    scene.sketchPointer(1, -32 * k, 0, pixel);
    scene.sketchPointer(2, -32 * k, 0, pixel);
    function type(id:String, keys:Array<String>):Void {
      check(scene.sketchBeginDimensionEdit(id), "open " + id);
      for (key in keys) check(scene.sketchKey(key), "type " + key);
    }
    type("41", cm ? ["7", "Enter"] : ["7", "0", "Enter"]);
    type("radius0", cm ? ["0", ".", "3", "Enter"] : ["3", "Enter"]);
    check(part.current.source == source && !session.document.canUndo, "mixed draft isolated");
    publishSketch(part);
    final edited = part.current.source;
    check(edited.indexOf('center = "d1"') >= 0 && edited.indexOf("length = 70mm") >= 0, "mapped reference and reach");
    near(volume(part), expected, "mixed volume");
    check(session.document.undo() && part.current.source == source && !session.document.canUndo, "one exact undo");
    check(session.document.redo() && part.current.source == edited, "exact redo");
    session.save();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing reopened part");
    check(loaded.current.source == edited && loaded.beginSketch(), "reopen mixed draft");
    final pose = session.scene.sketchDraftSolution() ?? throw new Exception("Missing pose");
    near(pose.x("d1"), -27 * k, "attached center x");
    near(pose.y("d1"), 4 * k, "attached center y");
    near(pose.x("11"), -70 * k, "reach");
    near(volume(loaded), expected, "reopened volume");
    loaded.cancelSketch();
  }

  static function sketchMoves(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final scene = session.scene;
    final part = scene.part ?? throw new Exception("Missing part host");
    function pose():cadkit.sketch.SolvedSketch return scene.sketchDraftSolution()
      ?? throw new Exception("Missing pose");
    function start(x:Float, y:Float, shift:Bool):Void {
      pickTool(part, "move");
      scene.sketchPointer(0, x, y, 0.1, shift);
    }
    final original = part.current.source;
    start(-60, -20, false);
    scene.sketchPointer(2, -54, -16, 0.1);
    check(!part.applySketch().unwrap() && part.current.source == original && !session.document.canUndo,
      "driving reach remains locked");
    drawProfile(part, "guide", -40, -8, -30, 0);
    publishSketch(part);
    drawProfile(part, "circle", -30, 0, -26, 0);
    publishSketch(part);
    final before = part.current.source;
    start(-30, 0, false);
    check(scene.sketchMessage().indexOf("Shift") >= 0, "fixed anchor requires explicit gesture");
    start(-30, 0, true);
    scene.sketchPointer(1, -27, 4, 0.1);
    near(pose().x("d1"), -27, "shared center previews");
    check(part.current.source == before, "preview leaves source intact");
    scene.sketchKey("Escape");
    near(pose().x("d1"), -30, "cancel restores solution");
    start(-35, -4, true);
    scene.sketchPointer(1, -33, -2, 0.1);
    scene.sketchPointer(2, -32, 0, 0.1);
    near(pose().x("d0"), -37, "first guide endpoint");
    near(pose().y("d1"), 4, "circle center follows guide");
    publishSketch(part);
    final after = part.current.source;
    check(after.indexOf("x = -56mm") >= 0 && after.indexOf('center = "d1"') >= 0, "untouched seeds and identity");
    check(session.document.undo() && part.current.source == before, "one undo for full drag");
    check(session.document.redo() && part.current.source == after, "redo exact drag");
    check(session.document.undo() && session.document.undo() && session.document.undo(), "reset moves");
    drawProfile(part, "guide", -40, -20, -35, 0);
    publishSketch(part);
    start(-40, -20, false);
    scene.sketchPointer(1, -35, -15, 0.1);
    near(pose().y("d0"), -20, "on-curve target stays constrained");
    near(pose().x("d0"), -35, "slide along line");
    scene.sketchPointer(2, -35, -15, 0.1);
    publishSketch(part);
    check(part.current.source.indexOf("pointOn #") >= 0, "persist slide");
    final path =
      std.process.Environment.temporaryDirectory().join("drag-" + std.time.Clock.unixTime() + ".part.hxon").toString();
    final protectedSource = original.replace("    point #10", '    point #d1 { x = -30mm - 5mm y = 0mm }\n'
      + '    line #d2 { start = "11" end = "d1" construction = true }\n'
      + '    fixed #d3 { point = "d1" }\n    point #10');
    Files.writeText(path, protectedSource).unwrap();
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Missing formula part");
    check(loaded.current.inspectorRow("d1", "x")?.isFormula == true, "fixture has a formula coordinate");
    pickTool(loaded, "move");
    loaded.scene.sketchPointer(0, -35, 0, 0.1, true);
    loaded.scene.sketchPointer(2, -32, 4, 0.1);
    check(loaded.applySketch().isErr() && loaded.sketchMessage.indexOf("expression") >= 0
      && loaded.current.source == protectedSource && !session.document.canUndo, "formula move stays atomic");
    loaded.cancelSketch();
    check(!session.isDirty(), "discard blocked move");
  }

  static function sketchRelationships(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part host");
    final scene = session.scene;
    function volume():Float return (part.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    function draw(tool:String, x:Float, y:Float, u:Float, v:Float, ctrl:Bool = false):Void {
      drawProfile(part, tool, x, y, u, v, ctrl);
      publishSketch(part);
    }
    function pick(x:Float, y:Float):Void {
      pickTool(part, "contour");
      sketchClick(part, x, y, 0.1);
    }
    function confirm():Void {
      check(scene.sketchKey("Enter"), "confirm removal: " + scene.sketchMessage());
      publishSketch(part);
    }
    final initial = volume();
    final original = part.current.source;
    draw("guide", -59.9, -20, -35, 0);
    final guided = part.current.source;
    check(guided.indexOf('start = "11" end = "d0" construction = true') >= 0, "reuse solved endpoint");
    near(volume(), initial, "construction does not change solid");
    draw("circle", -35.02, 0.01, -31, 0);
    final drilled = part.current.source;
    check(drilled.indexOf('center = "d0"') >= 0, "share guide point");
    near(volume(), initial - Math.PI * 16 * 12, "snapped drill");
    pick(-35, 4);
    check(scene.sketchRemoval()?.points?.length == 0 && scene.sketchRemoval()?.constraints?.length == 1
      && part.current.source == drilled, "preview protects shared point: " + scene.sketchMessage());
    confirm();
    near(volume(), initial, "delete circle");
    check(part.current.source == guided && session.document.undo() && part.current.source == drilled, "undo deletion");
    pick(-47.5, -10);
    confirm();
    check(part.current.source.indexOf("construction = true") < 0 && part.current.source.indexOf("point #d0") >= 0,
      "keep circle center");
    near(volume(), initial - Math.PI * 16 * 12, "guide removed");
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && part.current.source == original, "restore original");
    draw("guide", -30.1, -20, -40, 20);
    check(part.current.source.indexOf("midpoint #") >= 0 && part.current.source.indexOf("pointOn #") >= 0,
      "persist both snap constraints");
    check(part.editDimension("a1", "41", "70", part.revision).unwrap(), "move guide reference");
    check(part.beginSketch(), "inspect moved guide");
    final moved = scene.sketchDraftSolution() ?? throw new Exception("Missing guide pose");
    near(moved.x("d0"), -35, "midpoint follows changed reach");
    near(moved.y("d1"), 20, "opposite point remains on edge");
    part.cancelSketch();
    check(session.document.undo(), "restore guide references");
    draw("guide", -35, 0, -21, 3);
    final paired = part.current.source;
    pick(-32.5, -10);
    check(scene.sketchRemoval() == null && scene.sketchMessage().indexOf("midpoint") >= 0
      && part.current.source == paired,
      "refuse dependent deletion: " + scene.sketchMessage());
    part.cancelSketch();
    check(session.document.undo() && session.document.undo() && part.current.source == original, "no rejected history");
    draw("guide", -59.9, -20, -35, 0, true);
    check(part.current.source.indexOf('start = "d0"') >= 0, "Ctrl bypasses snapping");
    check(session.document.undo(), "undo free guide");
    draw("guide", -39, 6, -29, 13);
    final diagonal = part.current.source;
    draw("rectangle", -39.1, 6, -29, 13);
    check(part.current.source.indexOf("Width ") < 0 && part.current.source.indexOf("Height ") < 0,
      "opposite anchors drive rectangle");
    near(volume(), initial - 70 * 12, "guide drives corners");
    pick(-34, 6);
    check(scene.sketchRemoval()?.points?.length == 2, "keep diagonal guide points");
    confirm();
    check(part.current.source == diagonal, "delete anchored box");
    pick(-34, 9.5);
    confirm();
    check(part.current.source == original, "delete diagonal");
    draw("rectangle", -39, 6, -29, 13);
    pick(-34, 6);
    check(scene.sketchRemoval()?.edges?.length == 4 && scene.sketchRemoval()?.points?.length == 4,
      "pick complete rectangle: " + scene.sketchMessage());
    confirm();
    check(part.current.source == original, "delete rectangle and dimensions");
    pick(8, 0);
    confirm();
    pick(-30, -20);
    check(scene.sketchMessage().indexOf("at least one") >= 0, "protect last profile");
  }

  static function sketchProfiles(root:String):Void {
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    session.open(root + "/core/cadkit/examples/two-sketch-lug.part.hxon");
    final part = session.scene.part ?? throw new Exception("Missing part host");
    function active():PartSketch return part.activeSketch ?? throw new Exception("No selected sketch");
    function volume():Float return (part.current.partDocument ?? throw new Exception("Missing CAD")).result().volume();
    final source = part.current.source;
    final initial = volume();
    final outline = active();
    check(part.sketches().length == 2 && outline.id == "a1", "list constrained sketches");
    final scene = session.scene;
    pickTool(part, "rectangle");
    final paint = new std.reactive.Derived(() -> scene.sketchOverlay(0.02).length);
    defer paint.dispose();
    check(paint.value == 5, "solved outline can be cached during tracked paint");
    sketchClick(part, -38, -7, 0.1);
    scene.sketchPointer(1, -31, 4, 0.1);
    check((scene.sketchPreview()?.lines?.length ?? 0) > 0 && part.current.source == source,
      "preview without publishing");
    check(!part.selectSketch("a2"), "protect unfinished draft");
    part.cancelSketch();
    check(part.selectSketch("a2") && !part.selectSketch("b1") && active().id == "a2", "select drill sketch");
    check(!session.isDirty() && !session.document.canUndo, "cancel discards partial gesture");
    drawProfile(part, "circle", -30, 0, -27, 0);
    publishSketch(part);
    check(part.revision == 1 && active().id == "a2", "circle submission");
    near(volume(), initial - Math.PI * 9 * 12, "second profile cuts the body");
    final drilled = part.current.source;
    check(drilled.indexOf("// Keep the drill pattern") >= 0
      && part.current.sceneNode("a2")?.childIds?.length == 8, "one independent dimensioned circle");
    check(session.document.undo() && part.current.source == source && !session.isDirty(), "undo full circle");
    check(session.document.redo() && part.current.source == drilled && active().id == "a2", "stable IDs on replay");
    check(part.selectSketch("a1"), "return to outline");
    drawProfile(part, "rectangle", -39, 6, -29, 13);
    publishSketch(part);
    check(part.revision == 4 && active().id == "a1", "rectangle submission");
    near(volume(), initial - (Math.PI * 9 + 70) * 12, "rectangle cut");
    final both = part.current.source;
    final width = part.current.sceneTree().find(node -> node.label.startsWith("Width "))
      ?? throw new Exception("Missing width dimension");
    check(part.editDimension("a1", width.id, "12", part.revision).unwrap(), "edit new driving dimension");
    near(volume(), initial - (Math.PI * 9 + 84) * 12, "regenerated rectangle");
    check(session.document.undo() && part.current.source == both, "restore rectangle");
    pickTool(part, "circle");
    sketchClick(part, -20, 0, 0.1);
    check(scene.sketchKey("Escape") && part.current.source == both, "cancel drawing");
    drawProfile(part, "rectangle", -20, 0, -20, 8);
    check(!part.applySketch().unwrap() && part.current.source == both && session.document.canRedo, "reject zero width");
    final path = std.process.Environment.temporaryDirectory().join("profiles-" + std.time.Clock.unixTime()
      + ".part.hxon").toString();
    session.save(path);
    defer Files.delete(path).unwrap();
    session.open(path);
    final loaded = session.scene.part ?? throw new Exception("Failed to reopen");
    check(loaded.current.source == both && loaded.selectSketch("a2")
      && loaded.activeSketch?.annotations(0.1)?.length == 2, "reopen multi-sketch part");
    Files.writeText(path, source.replace("#aa03 {", '#aa03 { length_unit = "cm"')).unwrap();
    session.open(path);
    final cm = session.scene.part ?? throw new Exception("Missing cm part");
    drawProfile(cm, "circle", -3, 0, -2.7, 0, false, 0.01);
    publishSketch(cm);
    check(cm.revision == 1, "centimetre profile");
    final model = cm.current.partDocument ?? throw new Exception("Missing cm CAD");
    near(model.result().volume() * 1000, initial - Math.PI * 9 * 12, "circle respects part units");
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
    sketchProfiles(root);
    sketchRelationships(root);
    modifySketch(root);
    defineAndFillet(root);
    chamferMirrorOffset(root);
    pickProjectedEdge(root);
    partTimeline(root);
    timelineEdits(root);
    timelineDrag(root);
    historicalEdits(root);
    timelineFaces(root);
    edgeFeatures();
    edgeSets();
    solidFeatures(root);
    profileOperations(root);
    tubeElbow(root);
    openGuide(root);
    recoverElbow(root);
    solidPatterns(root);
    faceFinishes();
    holeFeatures();
    faceExtrusions(root);
    faceSketch(root);
    namedSupports(root);
    referenceRepairs(root);
    pickProjectedFace(root);
    projectedEdges(root);
    patternsAndSplit(root);
    dimensionsAndClipboard(root);
    drivingDimensions(root);
    geometricConstraints(root);
    arcDraft(root, false);
    arcDraft(root, true);
    tangentChain(root);
    lineChain(root);
    mixedSketch(root, false);
    mixedSketch(root, true);
    sketchMoves(root);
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
