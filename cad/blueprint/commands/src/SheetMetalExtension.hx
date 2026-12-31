package materia.cad.blueprint.commands;

import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.cad.parametric.PartHxonExtension;
import materia.cad.sheetmetal.SheetHxon;
import materia.component.extensions.ExtensionManifest;

/** Contributes the sheet metal `.part.hxon` blocks to an `ExtensionCatalog`. */
class SheetMetalExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.cad.sheetmetal";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Sheet metal");

  public function partExtensions():Array<PartHxonExtension> return SheetHxon.extensions();
}
