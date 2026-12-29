package materia.machine.component;

import materia.machine.catalog.CatalogIndex;
import std.collections.ReadonlyArray;

/** Supported editable inputs for a single machine part. */
enum ComponentParameterType {
  Scalar;
  Length;
  Angle;
  Count;
  Bool;
  Text;
  Choice(options:ReadonlyArray<String>);
  CatalogDesignation(index:CatalogIndex);
  Optional(inner:ComponentParameterType);
}
