package materia.machine.standard;

import materia.cad.standards.IsoFastenerCatalog;
import materia.cad.standards.IsoFastenerCatalog.FlatWasherRow;
import materia.cad.standards.IsoFastenerCatalog.HexBoltRow;
import materia.cad.standards.IsoFastenerCatalog.HexFlangeBoltRow;
import materia.cad.standards.IsoFastenerCatalog.HexNutRow;
import materia.cad.standards.IsoFastenerCatalog.SocketHeadCapScrewRow;

/** MachineKit records of the metric fasteners in `IsoFastenerCatalog`, whose rows keep their order. */
class FastenerCatalog {
  public static function builtIn():IsoFastenerCatalog return IsoFastenerCatalog.builtIn();

  public static function screw(row:SocketHeadCapScrewRow):MetricScrewSpec return {
    size: row.header.labels[0], diameter: IsoFastenerCatalog.mm(row.diameter), pitch: IsoFastenerCatalog.mm(row.pitch),
    headDiameter: IsoFastenerCatalog.mm(row.headDiameter),
    headHeight: IsoFastenerCatalog.mm(row.headHeight), socketSize: IsoFastenerCatalog.mm(row.socketSize),
    socketDepth: IsoFastenerCatalog.mm(row.socketDepth),
    threadLength: IsoFastenerCatalog.mm(row.threadLength), tapDrill: IsoFastenerCatalog.mm(row.tapDrill),
    clearanceFine: IsoFastenerCatalog.mm(row.clearanceFine),
    clearanceMedium: IsoFastenerCatalog.mm(row.clearanceMedium),
    clearanceCoarse: IsoFastenerCatalog.mm(row.clearanceCoarse),
    counterboreDiameter: IsoFastenerCatalog.mm(row.counterboreDiameter),
    counterboreDepth: IsoFastenerCatalog.mm(row.counterboreDepth)
  };

  public static function hexBolt(row:HexBoltRow):HexBoltSpec return {
    size: row.header.labels[0], diameter: IsoFastenerCatalog.mm(row.diameter), pitch: IsoFastenerCatalog.mm(row.pitch),
    acrossFlats: IsoFastenerCatalog.mm(row.acrossFlats),
    headHeight: IsoFastenerCatalog.mm(row.headHeight), tapDrill: IsoFastenerCatalog.mm(row.tapDrill),
    clearanceFine: IsoFastenerCatalog.mm(row.clearanceFine),
    clearanceMedium: IsoFastenerCatalog.mm(row.clearanceMedium),
    clearanceCoarse: IsoFastenerCatalog.mm(row.clearanceCoarse)
  };

  public static function hexFlangeBolt(row:HexFlangeBoltRow):HexFlangeBoltSpec return {
    size: row.header.labels[0], diameter: IsoFastenerCatalog.mm(row.diameter), pitch: IsoFastenerCatalog.mm(row.pitch),
    acrossFlats: IsoFastenerCatalog.mm(row.acrossFlats),
    headHeight: IsoFastenerCatalog.mm(row.headHeight), flangeDiameter: IsoFastenerCatalog.mm(row.flangeDiameter),
    flangeThickness: IsoFastenerCatalog.mm(row.flangeThickness),
    bearingInnerDiameter: IsoFastenerCatalog.mm(row.bearingInnerDiameter),
    bearingOuterDiameter: IsoFastenerCatalog.mm(row.bearingOuterDiameter),
    threadLength: IsoFastenerCatalog.mm(row.threadLength)
  };

  public static function hexNut(row:HexNutRow):HexNutSpec return {
    size: row.header.labels[0], diameter: IsoFastenerCatalog.mm(row.diameter),
    acrossFlats: IsoFastenerCatalog.mm(row.acrossFlats), height: IsoFastenerCatalog.mm(row.height)
  };

  public static function flatWasher(row:FlatWasherRow):FlatWasherSpec return {
    size: row.header.labels[0], innerDiameter: IsoFastenerCatalog.mm(row.innerDiameter),
    outerDiameter: IsoFastenerCatalog.mm(row.outerDiameter),
    thickness: IsoFastenerCatalog.mm(row.thickness)
  };
}
