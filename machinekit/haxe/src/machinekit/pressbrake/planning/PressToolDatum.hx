package machinekit.pressbrake.planning;

/** Representative installed contact members for one homogeneous tooling station. */
typedef PressToolDatum = {
	final station:String;
	final punch:String;
	final die:String;
	/** Every installed row member, in placement order; analytic tool collision owns these bodies. */
	final punches:Array<String>;
	final dies:Array<String>;
}
