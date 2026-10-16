package machinekit.assembly;

import haxe.Json;
import machinekit.assembly.PlanningFasteningEvidence.PlanningFasteningPolicy;
import machinekit.assembly.PlanningFasteningEvidence.PlanningFasteningReceipt;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningEvidence.FasteningTorqueSource;
import robotkit.manipulation.FasteningRetentionEvidence;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import processkit.screwdriving.ScrewStartBinding;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;

/** Installed connections require tool withdrawal; isolated drive-stop references
 * must declare their narrower scope explicitly.
 */
enum abstract AssemblyFasteningScope(String) from String to String {
  var Installed = "installed";
  var DriveStop = "drive-stop";
}

typedef AssemblyRetentionPolicy = {
  var toolId:String;
  var minimumClearanceM:Float;
}

typedef AssemblyCheck = {
	var id:String;
	var kind:String;
	var subject:String;
	@:optional var positionToleranceMm:Float;
	@:optional var angleToleranceRad:Float;
	/** Unset while supplier/joint acceptance criteria are unknown. Planning remains possible. */
	@:optional var fasteningPolicy:FasteningConfig;
	@:optional var fasteningTorqueSource:FasteningTorqueSource;
	@:optional var fasteningScope:AssemblyFasteningScope;
	@:optional var fasteningRetention:AssemblyRetentionPolicy;
	/** When set, require measured start geometry within this qualified lead-in. */
	@:optional var fasteningLeadInM:Float;
	/** Explicit planning/controller acceptance; it cannot qualify physical retention. */
	@:optional var planningFastening:PlanningFasteningPolicy;
}

typedef AssemblyOperation = {
	var id:String;
	var label:String;
	var skill:String;
	var executor:String;
	var requires:Array<String>;
	var parts:Array<String>;
	var tools:Array<String>;
	var checks:Array<AssemblyCheck>;
	var recovery:String;
	@:optional var pick:{part:String, connector:String};
	@:optional var place:{part:String, connector:String};
	@:optional var approachMm:Float;
}

typedef AssemblyRecipeData = {
	var version:Int;
	var product:String;
	var lengthUnit:String;
	var parts:Array<String>;
	var tools:Array<String>;
	var connections:Array<String>;
	var operations:Array<AssemblyOperation>;
}

typedef AssemblyEvidence = {
	var checkId:String;
	var passed:Bool;
	@:optional var positionErrorMm:Float;
	@:optional var angleErrorRad:Float;
	@:optional var fasteningAcquisitions:Array<FasteningAcquisition>;
	@:optional var fasteningRetentionAcquisitions:Array<FasteningRetentionAcquisition>;
	@:optional var fasteningStart:ScrewStartObservation;
	@:optional var planningFastening:PlanningFasteningReceipt;
}

/** Product operation graph. Evidence is an external observation, never inferred from a move. */
class AssemblyRecipe {
	public static inline final VERSION:Int = 4;
	public final data:AssemblyRecipeData;

	public function new(data:AssemblyRecipeData) {
		this.data = data;
		validate();
	}

	public function encode():String return Json.stringify(data, null, "\t");
	public static function decode(text:String):AssemblyRecipe {
		var root:Dynamic = Json.parse(text);
		if (Reflect.field(root, "version") != VERSION) throw "Unsupported assembly recipe version";
		return new AssemblyRecipe({version: VERSION, product: string(root, "product"), lengthUnit: string(root, "lengthUnit"),
			parts: strings(root, "parts"), tools: strings(root, "tools"), connections: strings(root, "connections"),
			operations: [for (op in array(root, "operations")) {
				id: string(op, "id"), label: string(op, "label"), skill: string(op, "skill"), executor: string(op, "executor"),
				requires: strings(op, "requires"), parts: strings(op, "parts"), tools: strings(op, "tools"), recovery: string(op, "recovery"),
				pick: frame(op, "pick"), place: frame(op, "place"), approachMm: number(op, "approachMm"),
				checks: [for (check in array(op, "checks")) {id: string(check, "id"), kind: string(check, "kind"),
					subject: string(check, "subject"), positionToleranceMm: number(check, "positionToleranceMm"),
					angleToleranceRad: number(check, "angleToleranceRad"),fasteningPolicy:fasteningPolicy(check),fasteningTorqueSource:torqueSource(check),
					fasteningScope:fasteningScope(check),fasteningRetention:retentionPolicy(check),fasteningLeadInM:number(check,"fasteningLeadInM"),planningFastening:planningPolicy(check)}]
			}]});
	}
	static function planningPolicy(check:Dynamic):Null<PlanningFasteningPolicy> {
		var p=Reflect.field(check,"planningFastening");if (p==null) return null;
		var program=Reflect.field(p,"program");if (program==null) throw "Planning fastening needs its program";
		var source=Reflect.field(program,"targetTorqueSource");
		if (source!=null && !Std.isOfType(source,String)) throw "Planning torque reference needs a string";
		return {fastening:string(p,"fastening"),member:string(p,"member"),maximumSeconds:requiredNumber(p,"maximumSeconds"),
			program:{targetTorqueSource:source,runDownSpeed:requiredNumber(program,"runDownSpeed"),finalSpeed:requiredNumber(program,"finalSpeed"),
				targetTorque:requiredNumber(program,"targetTorque"),minimumAngle:requiredNumber(program,"minimumAngle"),
				maximumAngle:requiredNumber(program,"maximumAngle"),runDownTorqueLimit:requiredNumber(program,"runDownTorqueLimit"),
				finalTorqueLimit:requiredNumber(program,"finalTorqueLimit"),maximumRunDownAngle:requiredNumber(program,"maximumRunDownAngle"),
				minimumStroke:requiredNumber(program,"minimumStroke"),maximumStroke:requiredNumber(program,"maximumStroke")}};
	}
	static function fasteningScope(check:Dynamic):Null<AssemblyFasteningScope> {
		var scope=Reflect.field(check,"fasteningScope");
		if (scope==null) return null;
		if (!Std.isOfType(scope,String)) throw "Fastening scope needs a string";
		return cast scope;
	}
	static function retentionPolicy(check:Dynamic):Null<AssemblyRetentionPolicy> {
		var policy=Reflect.field(check,"fasteningRetention");
		return policy==null ? null : {toolId:string(policy,"toolId"),minimumClearanceM:requiredNumber(policy,"minimumClearanceM")};
	}
	static function torqueSource(check:Dynamic):Null<FasteningTorqueSource> {
		var source=Reflect.field(check,"fasteningTorqueSource");
		if (source == null) return null;
		if (!Std.isOfType(source,String)) throw "Fastening torque source needs a string";
		return FasteningEvidence.parseTorqueSource(source);
	}
	static function fasteningPolicy(check:Dynamic):Null<FasteningConfig> {
		var p=Reflect.field(check,"fasteningPolicy");
		if (p == null) return null;
		return {pitchM:requiredNumber(p,"pitchM"),advanceM:requiredNumber(p,"advanceM"),depthToleranceM:requiredNumber(p,"depthToleranceM"),
			leadToleranceM:requiredNumber(p,"leadToleranceM"),driveSpeedRadps:requiredNumber(p,"driveSpeedRadps"),
			targetTorqueNm:requiredNumber(p,"targetTorqueNm"),torqueToleranceNm:requiredNumber(p,"torqueToleranceNm"),
			maximumTorqueNm:requiredNumber(p,"maximumTorqueNm"),maximumRundownTorqueNm:requiredNumber(p,"maximumRundownTorqueNm"),
			minimumClampN:requiredNumber(p,"minimumClampN"),maximumClampN:requiredNumber(p,"maximumClampN"),stableSeconds:requiredNumber(p,"stableSeconds"),timeoutSeconds:requiredNumber(p,"timeoutSeconds"),
			maximumSampleAgeSeconds:requiredNumber(p,"maximumSampleAgeSeconds"),restAngularSpeedRadps:requiredNumber(p,"restAngularSpeedRadps"),
			restAxialSpeedMps:requiredNumber(p,"restAxialSpeedMps"),reverseToleranceRad:requiredNumber(p,"reverseToleranceRad")};
	}

	static function requiredNumber(object:Dynamic,field:String):Float {
		var value=number(object,field);
		if (value == null) throw 'Missing fastening policy field "$field"';
		return cast value;
	}

	static function string(object:Dynamic, field:String):String {
		var value = Reflect.field(object, field);
		if (!Std.isOfType(value, String)) throw 'Recipe field "$field" needs a string';
		return value;
	}
	static function array(object:Dynamic, field:String):Array<Dynamic> {
		var value = Reflect.field(object, field);
		if (!Std.isOfType(value, Array)) throw 'Recipe field "$field" needs an array';
		return value;
	}
	static function strings(object:Dynamic, field:String):Array<String> {
		var result:Array<String> = [];
		for (item in array(object, field)) {
			if (!Std.isOfType(item, String)) throw 'Recipe field "$field" needs strings';
			result.push(item);
		}
		return result;
	}
	static function number(object:Dynamic, field:String):Null<Float> {
		var value = Reflect.field(object, field);
		if (value == null) return null;
		if (!Std.isOfType(value, Float) && !Std.isOfType(value, Int)) throw 'Recipe field "$field" needs a number';
		return value;
	}
	static function frame(object:Dynamic, field:String):Null<{part:String, connector:String}> {
		var value = Reflect.field(object, field);
		return value == null ? null : {part: string(value, "part"), connector: string(value, "connector")};
	}

	public function operation(id:String):AssemblyOperation {
		for (op in data.operations) if (op.id == id) return op;
		throw 'Unknown assembly operation "$id"';
	}

	/** Live collection and persisted replay bind the same nominal policy. */
	public static function boundFasteningPolicy(check:AssemblyCheck,start:Null<ScrewStartObservation>,
		first:Null<FasteningAcquisition>):FasteningPolicy {
		if (check.kind!="fastener" || check.fasteningPolicy==null)
			throw "Fastening needs authored joint acceptance limits";
		var nominal=new FasteningPolicy(check.fasteningPolicy),lead=check.fasteningLeadInM;
		if (lead==null) {
			if (start!=null) throw "Measured fastening start needs a recipe-qualified lead-in";
			return nominal;
		}
		return ScrewStartBinding.policy(nominal,lead,start,first);
	}

	public function ordered():Array<AssemblyOperation> {
		var result:Array<AssemblyOperation> = [], done = new Map<String, Bool>();
		while (result.length < data.operations.length) {
			var progress = false;
			for (op in data.operations) if (!done.exists(op.id)) {
				var ready = true;
				for (id in op.requires) if (!done.exists(id)) ready = false;
				if (ready) {result.push(op); done.set(op.id, true); progress = true;}
			}
			if (!progress) throw "Assembly recipe contains a dependency cycle";
		}
		return result;
	}

	public function validate():Void {
		if (data == null || data.version != VERSION || data.lengthUnit != "mm" || data.product == null || data.product.length == 0)
			throw "Assembly recipe needs version 4, a product and millimetre units";
		unique(data.parts, "part"); unique(data.tools, "tool"); unique(data.connections, "connection");
		if (data.operations == null || data.operations.length == 0) throw "Assembly recipe needs operations";
		unique([for (op in data.operations) op.id], "operation");
		var ids = [for (op in data.operations) op.id];
		for (op in data.operations) {
			if (op.label == null || op.label.length == 0 || op.skill == null || op.skill.length == 0 ||
				op.recovery == null || op.recovery.length == 0 || ["robot", "operator", "test-station"].indexOf(op.executor) < 0)
				throw 'Operation "${op.id}" needs a label, skill, executor and recovery';
			unique(op.requires, "prerequisite"); unique(op.parts, "operation part"); unique(op.tools, "operation tool");
			for (id in op.requires) if (id == op.id || ids.indexOf(id) < 0) throw 'Invalid prerequisite "$id" in ${op.id}';
			for (id in op.parts) if (data.parts.indexOf(id) < 0) throw 'Unknown part "$id" in ${op.id}';
			for (id in op.tools) if (data.tools.indexOf(id) < 0) throw 'Unknown tool "$id" in ${op.id}';
			if (op.skill == "pick-align-place" && (op.pick == null || op.place == null || !positive(op.approachMm)))
				throw 'Placement "${op.id}" needs pick/place frames and an approach distance';
			for (frame in [op.pick, op.place]) if (frame != null && (data.parts.indexOf(frame.part) < 0 ||
				frame.connector == null || frame.connector.length == 0)) throw 'Invalid frame in ${op.id}';
			if (op.checks == null || op.checks.length == 0) throw 'Operation "${op.id}" needs acceptance checks';
			unique([for (check in op.checks) check.id], "check");
			for (check in op.checks) {
				if (["pose", "fastener", "connection", "inspection"].indexOf(check.kind) < 0)
					throw 'Unknown check kind "${check.kind}"';
				if (check.subject == null || (check.kind == "connection" ? data.connections : data.parts).indexOf(check.subject) < 0)
					throw 'Unknown check subject "${check.subject}"';
				if (check.kind == "pose" && (!positive(check.positionToleranceMm) || !positive(check.angleToleranceRad)))
					throw 'Pose check "${check.id}" needs finite positive tolerances';
				if (check.kind == "fastener" && op.parts.indexOf(check.subject) < 0)
					throw 'Fastener "${check.subject}" is missing from operation parts';
				if (check.kind=="fastener") {
					if (check.fasteningScope!=AssemblyFasteningScope.Installed && check.fasteningScope!=AssemblyFasteningScope.DriveStop)
						throw "Fastener checks need an explicit installed or drive-stop scope";
				} else if (check.fasteningScope!=null || check.fasteningRetention!=null)
					throw "Fastening scope and withdrawal policy belong to a fastener check";
				if (check.planningFastening!=null) {
					if (check.kind!="fastener" || data.parts.indexOf(check.planningFastening.member)<0 || check.planningFastening.member==check.subject)
						throw "Planning fastening needs a fastener check and named recipe member";
					PlanningFasteningEvidence.validatePolicy(check.planningFastening);
				}
				var retention=check.fasteningRetention;
				if (retention!=null && (check.fasteningScope!=AssemblyFasteningScope.Installed ||
					retention.toolId==null || StringTools.trim(retention.toolId).length==0 || retention.toolId=="unspecified" ||
					!positive(retention.minimumClearanceM)))
					throw "Installed fastening withdrawal needs an identified tool and positive measured clearance";
				if (check.fasteningPolicy != null || check.fasteningTorqueSource != null) {
					if (check.kind != "fastener" || check.fasteningPolicy == null || check.fasteningTorqueSource == null)
						throw "Fastening qualification needs a policy and explicit torque source on a fastener check";
					FasteningEvidence.parseTorqueSource(check.fasteningTorqueSource);
					new FasteningPolicy(check.fasteningPolicy);
				}
				if (check.fasteningLeadInM!=null && (check.kind!="fastener" || !positive(check.fasteningLeadInM) ||
					check.fasteningPolicy==null || check.fasteningTorqueSource==null))
					throw "Measured fastening start needs a qualified positive lead-in and joint policy";
			}
		}
		ordered();
	}

	static function positive(value:Null<Float>):Bool return value != null && Math.isFinite(value) && value > 0;
	static function unique(values:Array<String>, kind:String):Void {
		if (values == null) throw 'Missing $kind list';
		var seen = new Map<String, Bool>();
		for (value in values) {
			if (value == null || value.length == 0 || seen.exists(value)) throw 'Invalid or duplicate $kind "$value"';
			seen.set(value, true);
		}
	}
}

/** One execution has one evidence domain; a walkthrough can never become a physical completion. */
class AssemblyRun {
	public static inline final REPORT_VERSION:Int = 6;
	/** A detached view; editing it cannot change this execution's acceptance rules. */
	public var recipe(get,never):AssemblyRecipe;
	final boundRecipe:AssemblyRecipe;
	public final recipeSha256:String;
	public final mode:String;
	/** Rework invalidates in-flight captures as well as recorded completions. */
	public var generation(default,null):Int = 0;
	final records:Map<String, Array<AssemblyEvidence>> = [];

	public function new(recipe:AssemblyRecipe, mode:String) {
		if (["walkthrough", "planning", "simulation", "physical"].indexOf(mode) < 0) throw 'Unknown assembly run mode "$mode"';
		if (recipe == null) throw "Assembly run needs a validated recipe";
		// Decode validates the entire graph and detaches all nested collections.
		// Subsequent authoring edits belong to a new execution, never this one.
		boundRecipe = AssemblyRecipe.decode(recipe.encode());
		recipeSha256 = haxe.crypto.Sha256.encode(boundRecipe.encode());
		this.mode = mode;
	}
	function get_recipe():AssemblyRecipe return AssemblyRecipe.decode(boundRecipe.encode());

	public function ready():Array<AssemblyOperation> return [for (op in recipe.data.operations)
		if (!records.exists(op.id) && prerequisitesMet(op)) op];

	function prerequisitesMet(op:AssemblyOperation):Bool {
		for (id in op.requires) if (!records.exists(id)) return false;
		return true;
	}

	/** Validate the whole result before recording anything; failed checks leave the operation pending. */
	public function complete(id:String, source:String, evidence:Array<AssemblyEvidence>):Void {
		var op = boundRecipe.operation(id);
		if (source != mode) throw "Evidence domain does not match this assembly run";
		if (records.exists(id)) throw 'Operation "$id" is already complete';
		if (!prerequisitesMet(op)) throw 'Prerequisites for "$id" are incomplete';
		if (evidence == null || evidence.length != op.checks.length) throw 'Incomplete evidence for "$id"';
		var seen = new Map<String, Bool>();
		for (record in evidence) {
			if (record == null || record.checkId == null || seen.exists(record.checkId) || record.passed != true)
				throw 'Failed or duplicate evidence for "$id"';
			seen.set(record.checkId, true);
			var checks = [for (check in op.checks) if (check.id == record.checkId) check];
			if (checks.length != 1) throw 'Unknown check "${record.checkId}"';
			var check = checks[0];
			if (record.planningFastening!=null && (mode!="planning" || check.kind!="fastener"))
				throw "Planning process receipts belong only to planning fastener checks";
			if (mode=="planning" && (record.fasteningStart!=null || record.fasteningAcquisitions!=null || record.fasteningRetentionAcquisitions!=null))
				throw "Planning process receipts cannot stand in for acquired qualification traces";
			if (record.fasteningStart!=null && (check.kind!="fastener" || mode=="walkthrough"))
				throw "Measured fastening start belongs to an acquired fastener check";
			if (check.kind == "pose" && (!within(record.positionErrorMm, check.positionToleranceMm) ||
				!within(record.angleErrorRad, check.angleToleranceRad))) throw 'Pose acceptance failed for "$id"';
			if (record.fasteningRetentionAcquisitions!=null &&
				(check.kind!="fastener" || check.fasteningScope!=AssemblyFasteningScope.Installed))
				throw "Withdrawal evidence belongs to an installed-fastener check";
			if (check.kind=="fastener" && mode=="planning") {
				if (check.planningFastening==null) throw 'Fastener "${check.subject}" needs an authored planning process policy';
				PlanningFasteningEvidence.validate(check.subject,check.planningFastening,record.planningFastening,generation);
			} else if (check.kind == "fastener" && mode != "walkthrough") {
				if (check.fasteningPolicy == null) throw 'Fastener "${check.subject}" needs authored joint acceptance limits';
				if (check.fasteningTorqueSource == null) throw 'Fastener "${check.subject}" needs qualified torque provenance';
				var acquisitions=record.fasteningAcquisitions;
				var policy=AssemblyRecipe.boundFasteningPolicy(check,record.fasteningStart,
					acquisitions==null || acquisitions.length==0 ? null : acquisitions[0]);
				var drive=FasteningEvidence.replay(policy,check.subject,
					check.fasteningTorqueSource,mode,record.fasteningAcquisitions);
				if (check.fasteningScope==AssemblyFasteningScope.Installed) {
					var retention=check.fasteningRetention;
					if (retention==null) throw 'Installed fastener "${check.subject}" needs qualified withdrawal acceptance';
					FasteningRetentionEvidence.replay(drive,retention.toolId,retention.minimumClearanceM,record.fasteningRetentionAcquisitions);
				}
			}
		}
		records.set(id, [for (record in evidence) {checkId: record.checkId, passed: record.passed,
			positionErrorMm: record.positionErrorMm, angleErrorRad: record.angleErrorRad,
			planningFastening:record.planningFastening==null ? null : PlanningFasteningEvidence.copy(record.planningFastening),
			fasteningStart:record.fasteningStart==null ? null : ScrewStartBinding.copy(record.fasteningStart),
			fasteningAcquisitions:record.fasteningAcquisitions == null ? null :
				[for (sample in record.fasteningAcquisitions) FasteningEvidence.copy(sample)],
			fasteningRetentionAcquisitions:record.fasteningRetentionAcquisitions==null ? null :
				[for (sample in record.fasteningRetentionAcquisitions) FasteningRetentionEvidence.copy(sample)]}]);
	}

	static function within(value:Null<Float>, limit:Null<Float>):Bool
		return value != null && limit != null && Math.isFinite(value) && value >= 0 && value <= limit;

	public function finished():Bool return [for (id in records.keys()) id].length == boundRecipe.data.operations.length;

	/** Rework invalidates every dependent acceptance record, including testing and final acceptance. */
	public function invalidate(id:String):Array<String> {
		boundRecipe.operation(id);
		generation++;
		var affected = new Map<String, Bool>(); affected.set(id, true);
		var changed = true;
		while (changed) {
			changed = false;
			for (op in boundRecipe.data.operations) if (!affected.exists(op.id)) for (prior in op.requires)
				if (affected.exists(prior)) {affected.set(op.id, true); changed = true; break;}
		}
		var removed:Array<String> = [];
		for (op in boundRecipe.ordered()) if (affected.exists(op.id) && records.exists(op.id)) {
			records.remove(op.id); removed.push(op.id);
		}
		return removed;
	}
	public function completed():Array<String> return [for (op in boundRecipe.ordered()) if (records.exists(op.id)) op.id];
	public function report():String return Json.stringify({version: REPORT_VERSION, product: boundRecipe.data.product, mode: mode, recipeSha256:recipeSha256,
		finished: finished(), completed: completed(), evidence: [for (id in completed()) {operationId: id, checks: records.get(id)}]}, null, "\t");
}
