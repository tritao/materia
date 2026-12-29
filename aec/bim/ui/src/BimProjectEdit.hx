package materia.bim.ui;

/** Callback that records one BIM mutation in the owning project history. */
typedef BimProjectEdit = (label:String, change:() -> Void, undo:() -> Void) -> Void;
