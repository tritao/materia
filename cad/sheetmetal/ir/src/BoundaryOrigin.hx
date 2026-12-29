package materia.cad.sheetmetal.ir;

/** Boundary purpose derived from authoring operations, independent of opaque edge identities. */
@:wire enum BoundaryOrigin {
  @:id(1) Authored;
  @:id(2) Cut(owner:String);
  @:id(3) Relief(owner:String);
}
