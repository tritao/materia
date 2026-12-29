package materia.machine.pressbrake.planning;

import materia.machine.pressbrake.ToolContactPrism;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Exact sections remain attached to a typed installed tooling owner. */
class PressToolContact {
  final sections:Array<ToolContactPrism>;
  public function new(public final owner:PressCollisionOwner, prisms:Array<ToolContactPrism>) {
    switch owner {
      case Punch(_, _), Die(_, _):
      case _:
        throw SheetDiagnosis("press.contact-owner", "Contact sections need a punch or die owner");
    }
    sections = prisms.copy();
  }
  public function prisms():ReadonlyArray<ToolContactPrism> return sections;
}
