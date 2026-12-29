package materia.arch;

import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingOpeningInput.WindowInput;
import materia.bim.core.Assembly;
import materia.bim.core.Storey;

internal typedef MaterialLinks = Map<String, {definition:materia.material.MaterialDef,
  ref:materia.material.MaterialRef}>;

/** A door that a space places on one of its faces, in the coordinates of the boundary wall that hosts it. */
internal typedef HostedDoor = {door:DoorInput, along:Int, inside:Int};

/** A window that a space places on one of its faces, in the coordinates of the boundary wall that hosts it. */
internal typedef HostedWindow = {window:WindowInput, along:Int, inside:Int};

/** Inputs that every step of one construction pass shares. */
internal typedef BuildContext = {
  final input:BuildingInput;
  final document:std.document.Document;
  final assemblies:Map<String, Assembly>;
  final links:MaterialLinks;
  final reuse:Null<SpaceProjection>;
  final solver:Null<OpeningConstraints>;
  final systems:Map<String, SteelSystem>;
  final framing:Null<FramingExtension>;
}

/** Inputs that the boundary walls of one level share. Hosted openings are keyed by boundary index. */
internal typedef LevelWallContext = {
  final level:Layout;
  final labels:Map<String, String>;
  final simple:Bool;
  final hostedDoors:Map<Int, Array<HostedDoor>>;
  final hostedWindows:Map<Int, Array<HostedWindow>>;
  final used:Array<String>;
}

/** Resolved elements that make up a building. */
internal typedef BuildingParts = {
  final storeys:Array<Storey>;
  final columns:Array<materia.bim.core.Column>;
  final beams:Array<materia.bim.core.Beam.BeamSpec>;
  final roofs:Array<materia.bim.core.Roof.RoofSpec>;
  final stairs:Array<materia.bim.core.Stair.StairSpec>;
  final strip:Null<materia.bim.core.StripFoundation.StripSpec>;
  final mat:Null<materia.bim.core.RaftFoundation.RaftSpec>;
}
