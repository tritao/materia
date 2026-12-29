package materia.machine.catalog;

import std.collections.ReadonlyArray;

/** How the listed dimensions relate to the cited source. */
enum DimensionKind {
  Nominal;
  Minimum;
  Maximum;
  Mixed;
  Unverified;
}

/** Scope of the generated geometry and interfaces. */
enum Conformance {
  ExactInterface;
  NominalEnvelope;
  GenericApproximation;
}

/** Provenance and limits of one catalog entry. A null edition means it has not been verified. */
typedef CatalogMetadata = {
  final source:String;
  final standard:Null<String>;
  final standardEdition:Null<String>;
  final dimensionKind:DimensionKind;
  final conformance:Conformance;
  /** Additional sources when one row combines independent standard and product tables. */
  @:optional final sources:ReadonlyArray<String>;
  /** Fields checked against `source` and optional `sources` when the row remains partial. */
  @:optional final verifiedFields:ReadonlyArray<String>;
}
