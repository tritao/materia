package materia.building.ui;

import materia.building.commands.AecSceneRender;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;

/**
 * Extracts pure-data `ShadedMeshItem`s for unopened architectural `.hxon` building plans and
 * `.site.hxon` masterplans so the editor's `DocumentThumbnails` can render headless PBR previews.
 */
class AecThumbnailProvider {
  public static function meshItemsForPath(path:String):Null<Array<ShadedMeshItem>> {
    final lower = path.toLowerCase();
    if (!lower.endsWith(".hxon")) return null;
    if (lower.endsWith(".part.hxon") || lower.endsWith(".assembly.hxon") || lower.endsWith(".project.hxon")
      || lower.endsWith(".drawing.hxon") || lower.endsWith(".job.hxon") || lower.endsWith(".lock.hxon")
      || lower.endsWith(".policy.hxon") || lower.endsWith(".bend.hxon") || lower.endsWith(".print.hxon")
      || lower.endsWith(".mission.hxon") || lower.endsWith(".wirecut.hxon")) {
      return null;
    }
    return switch AecSceneRender.itemsForPath(path, false, false) {
      case Ok(items) if (items.length > 0): items;
      default: null;
    };
  }
}
