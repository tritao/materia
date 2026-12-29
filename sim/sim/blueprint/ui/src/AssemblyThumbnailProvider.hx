package materia.sim.blueprint.ui;

import materia.component.commands.BlueprintCommandHandler;
import materia.extensions.MateriaExtensions;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;

/**
 * Evaluates and tessellates unopened ADR-006 `.assembly.hxon` documents into `ShadedMeshItem`s
 * so the editor's `DocumentThumbnails` can render headless PBR previews off the UI thread.
 */
class AssemblyThumbnailProvider {
  public static function meshItemsForPath(path:String):Null<Array<ShadedMeshItem>> {
    if (!path.toLowerCase().endsWith(".assembly.hxon")) return null;
    final handler = BlueprintCommandHandler(MateriaExtensions.createBuiltin());
    return switch handler.shadedItemsForPath(path) {
      case Ok(items) if (items.length > 0): items;
      default: null;
    };
  }
}
