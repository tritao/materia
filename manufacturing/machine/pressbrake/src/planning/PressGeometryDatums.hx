package materia.machine.pressbrake.planning;

/** Member identities, not copied dimensions. Bed owns left/right, ram tool-mount,
 * side frame throat, and fingers/tool segments contact connectors.
 */
typedef PressGeometryDatums = {
  final bed:String;
  final ram:String;
  final throat:String;
  final fingers:Array<String>;
  final ramJoint:String;
  final depthJoint:String;
  final gaugeXJoint:String;
  final gaugeRJoint:Null<String>;
  /** The measured switch at the ram's top and each finger's registration switch, in `fingers` order. */
  final topSwitch:String;
  final fingerSwitches:Array<String>;
  final tools:Array<PressToolDatum>;
}
