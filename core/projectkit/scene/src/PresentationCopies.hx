package projectkit.scene;

import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Copies of presentation records, through the wire format they are saved in, for an edit that must not touch the original. */
class PresentationCopies {
  public static function presentation(value:AssemblyPresentation):AssemblyPresentation
    return switch JsonWire.decode<AssemblyPresentation>(JsonWire.encode(value)) {
      case Ok(copy): copy;
      case Err(error): throw new WireFailure(error);
    };

  public static function explodeOffset(value:ExplodeOffset):ExplodeOffset
    return switch JsonWire.decode<ExplodeOffset>(JsonWire.encode(value)) {
      case Ok(copy): copy;
      case Err(error): throw new WireFailure(error);
    };

  public static function procedure(value:Procedure):Procedure
    return switch JsonWire.decode<Procedure>(JsonWire.encode(value)) {
      case Ok(copy): copy;
      case Err(error): throw new WireFailure(error);
    };

  public static function view(value:PresentationView):PresentationView
    return switch JsonWire.decode<PresentationView>(JsonWire.encode(value)) {
      case Ok(copy): copy;
      case Err(error): throw new WireFailure(error);
    };
}
