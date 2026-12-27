package app.bim;

import bimkit.core.CabinetRun;
import bimkit.core.Storey;
import bimkit.core.Wall;
import cabinetrykit.BaseCabinets;
import cabinetrykit.BaseCabinets.CabinetPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.encoding.Url;

/**
 * Names one generated panel in one accepted revision. The generator reuses its component IDs after an edit, so an ID from
 * an earlier revision matches nothing: read the selection again instead. Never save it.
 */
struct CabinetPanelId implements Equatable {
  /** `ArchitectureSession.generation` and `revision` when the panel was read. */
  public final generation:Int;
  public final revision:Int;
  public final storey:String;
  public final host:String;
  /** The generator's own ID, unique within the host wall. */
  public final component:String;

  /** The scene object that `ArchitectureGeometry` draws for this panel. */
  public function sceneId():String return "hxon:" + host + ":derived:" + component;
}

/** One placed panel and the cut row it comes from. */
struct CabinetPanel {
  public final id:CabinetPanelId;
  public final part:CabinetPart;
  /** The panel's centre in building millimetres, with X along the host wall and Z up. */
  public final world:AssemblyFrame;
}

/** The panels of one wall-hosted run, derived again from the building for each revision. It owns no edits. */
class CabinetRunView {
  /** The run on its host wall. Panels cut alike share one definition. */
  public final assembly:AssemblyDefinition;
  public final panels:Array<CabinetPanel>;

  public function new(storey:Storey, wall:Wall, run:CabinetRun, generation:Int, revision:Int) {
    final parts = BaseCabinets.parts(wall, storey);
    final blanks:Array<AssemblyComponentDefinition> = [];
    for (part in parts) {
      final blank = segment(part.blank());
      if (!blanks.exists(known -> known.id == blank)) blanks.push({id: blank, connectors: []});
    }
    assembly = {schemaVersion: AssemblyDefinitionCodec.VERSION, id: segment(run.id), lengthUnit: "mm", definitions: [],
      joints: [],
      occurrences: [{id: segment(wall.id), definition: "run", assembly: "run", initialPose: hostFrame(storey, wall)}],
      assemblies: [{id: "run", definitions: blanks, joints: [],
      occurrences: [for (part in parts) {
        final c = part.component;
        {
          id: segment(c.id), definition: segment(part.blank()),
          initialPose: AssemblyFrames.translation(c.along + c.width / 2, c.offset, c.base + c.height / 2)
        };
      }]}]};
    final placed = new Map<String, AssemblyFrame>();
    for (occurrence in AssemblyDefinitionFlattener.flattenView(assembly).occurrences)
      placed.set(occurrence.id, occurrence.initialPose);
    panels = [for (part in parts) {
      final component = part.component.id, path = segment(wall.id) + "/" + segment(component);
      new CabinetPanel(new CabinetPanelId(generation, revision, storey.id, wall.id, component), part,
        placed.get(path) ?? throw new Exception('Cabinet panel $path has no place'));
    }];
  }

  /** The panel that a scene selection names, or null when it names something else. */
  public function selected(sceneId:String):Null<CabinetPanel> return panels.find(panel -> panel.id.sceneId()
    == sceneId);

  /** How many panels of the run are cut from the same blank as `part`, itself included. */
  public function identical(part:CabinetPart):Int return panels.count(panel -> panel.part.blank() == part.blank());

  /** Generator IDs contain slashes, which separate occurrences in ProjectKit paths. `Url.decodeComponent` reverses it. */
  static function segment(id:String):String return Url.encodeComponent(id);

  /** A wall's trimmed baseline: X runs along it and Y along its left normal, as `WallComponent` measures them. */
  static function hostFrame(storey:Storey, wall:Wall):AssemblyFrame return wall.vertical
    ? AssemblyFrames.fromRotationMatrix(wall.x, wall.bottom(), storey.elevation, [0, -1, 0, 1, 0, 0, 0, 0, 1])
    : AssemblyFrames.translation(wall.left(), wall.y, storey.elevation);
}
