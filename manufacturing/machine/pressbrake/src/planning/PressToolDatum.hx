package materia.machine.pressbrake.planning;

/** One installed tooling station's contact-datum members in the press assembly. */
typedef PressToolDatum = {
  final station:String;
  final punch:String;
  final die:String;
  /** Every installed row member, in placement order; analytic tool collision owns these bodies. */
  final punches:Array<String>;
  final dies:Array<String>;
}
