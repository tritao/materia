package machinekit.assembly;

import cadkit.modeling.AssemblyModel;
import cadkit.modeling.Part;
import cadkit.threads.Threads;
import machinekit.component.ComponentDetail;
import machinekit.component.MassProperties;
import machinekit.component.MassProperties.MassSource;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.units.LengthUnit;

/**
 * Builds Materia scene artifacts from MachineKit assemblies. Occurrences whose components share a
 * designation share one geometry part, so a scene definition may stand for several occurrences;
 * `shareDefinitions` keeps the connectors of all of them on it.
 */
class AssemblyPreview {
	/** Scene of `assembly` in millimetres, with its joints and initial pose.
   * Planning consumers can omit inspector face annotations and use bounds meshes
   * for members with authored collision solids; exact collision geometry,
   * named assembly mates and mass properties are still exported normally.
   */
	public static function scene(assembly:MachineAssembly, assemblyId:String, inspectionGeometry:Bool = true, ?detailFor:String->ComponentDetail):SceneArtifactData {
		assembly.validate();
		var model = new AssemblyModel("mm");
		assembly.addTo(model, "");
		var parts:Array<SceneArtifactPart> = [];
    var machineMotion = movingBelts(assembly);
    var contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [];
    for (entry in assembly.components()) {
      var surface = entry.component.simulationContact();
      if (surface != null) contacts.push({occurrence: entry.id, surface: surface});
    }
    if (contacts.length > 0) machineMotion.contacts = contacts;
		var definitionByOccurrence = new Map<String, String>();
		var definition = model.definition(assemblyId);
		var definitions:Map<String, AssemblyComponentDefinition> = [for (item in definition.definitions) item.id => item];
		var definitionByDesignation = new Map<String, Array<String>>();
		for (entry in assembly.components()) {
      var detail=detailFor==null ? ComponentDetail.Preview : detailFor(entry.id);
      var prepared:{part:Part,mass:MassProperties} = null;
      try {
      if (!inspectionGeometry) prepared=entry.component.geometryWithMass(detail);
			var collision = machinekit.component.CollisionHullFacet.of(entry.component);
			var mass:MassProperties = prepared==null ? entry.component.massProperties(detail) : prepared.mass;
			var inertia = mass.inertia;
			var inertiaKey:Null<Array<Float>> = inertia == null ? null :
				[inertia.xx, inertia.xy, inertia.xz, inertia.yy, inertia.yz, inertia.zz];
			var declared = switch mass.source { case Declared: true; case Computed(_): false; };
			var massKey = haxe.Json.stringify({mass: mass.mass,
				centre: [mass.centreOfMass.x, mass.centreOfMass.y, mass.centreOfMass.z],
				inertia: inertiaKey, declared: declared});
			var designationKey = entry.component.designation + "|" + entry.component.materialId + "|" + Std.string(detail) + "|" + massKey +
				(collision == null ? "" : haxe.Json.stringify(collision.hulls));
			var candidates = definitionByDesignation.get(designationKey);
			var component = definitions.get(entry.id);
			if (component == null) throw 'Preview has no definition for "${entry.id}"';
			var definitionId:Null<String> = null;
			if (candidates != null) for (candidate in candidates) {
				var owner = definitions.get(candidate);
				if (owner == null) throw 'Preview lost shared definition "$candidate"';
				var compatible = true;
				for (connector in component.connectors) for (existing in owner.connectors)
					if (connector.name == existing.name && !sameFrame(connector.frame, existing.frame)) compatible = false;
				if (compatible) {definitionId = candidate; break;}
			}
			if (definitionId == null) {
				definitionId = entry.id;
				if (candidates == null) {candidates = []; definitionByDesignation.set(designationKey, candidates);}
				candidates.push(definitionId);
        var renderPart=prepared==null ? entry.component.geometry(detail) : prepared.part;
        prepared=null; // part() consumes this owned build, including on failure.
				var rendered = part(definitionId, entry.component.designation,
					renderPart, entry.component.materialId, null,
					mass, inspectionGeometry, !inspectionGeometry && collision!=null ? collision.hulls : null);
        if (Std.isOfType(entry.component, machinekit.transmission.TimingBelt)) {
          var belt:machinekit.transmission.TimingBelt = cast entry.component;
          var moving = [for (value in machineMotion.belts) if (value.occurrence == entry.id) value];
          displayBelt(rendered, belt, moving.length == 0 ? belt.wraps()[0].side :
            moving[0].wraps[moving[0].driverWrap].side);
        }
        parts.push(rendered);
			}
			definitionByOccurrence.set(entry.id, definitionId);
			// Accumulate connector names while choosing candidates: a later occurrence must also agree with
			// connectors contributed by an earlier sharer, not just those of the original component.
			var owner = definitions.get(definitionId);
			if (owner != null && owner != component) for (connector in component.connectors)
				if (owner.connectors.filter(existing -> existing.name == connector.name).length == 0)
					owner.connectors.push(connector);
      } catch (error:Dynamic) {if (prepared!=null) prepared.part.close();throw error;}
      if (prepared!=null) prepared.part.close();
		}
		var state = model.initialState(assemblyId).record();
		preserveOwnership(definition, assembly.derived().definition);
		shareDefinitions(definition, definitionByOccurrence);
		var cell = ControllerWiring.of(assembly, definition);
		var result:SceneArtifactData = {lengthUnit: "mm", metresPerUnit: LengthUnit.metresPerUnit("mm"), parts: parts,
			assemblyDefinition: definition, assemblyState: state, machineMotion: machineMotion};
		if (cell != null) {
			result.controllers = cell.controllers;
			result.signals = cell.signals;
		}
		return result;
	}

  static function displayBelt(part:SceneArtifactPart, belt:machinekit.transmission.TimingBelt, side:Int):Void {
    var mesh = machinekit.transmission.TimingBeltMesh.build(belt, 0.0, side);
    var vertices = haxe.io.Bytes.alloc(mesh.positions.length * 8), normals = haxe.io.Bytes.alloc(mesh.normals.length * 8);
    var indices = haxe.io.Bytes.alloc(mesh.indices.length * 4);
    for (i in 0...mesh.positions.length) vertices.setDouble(i * 8, mesh.positions[i]);
    for (i in 0...mesh.normals.length) normals.setDouble(i * 8, mesh.normals[i]);
    for (i in 0...mesh.indices.length) indices.setInt32(i * 4, mesh.indices[i]);
    part.vertexCount = Std.int(mesh.positions.length / 3); part.indexCount = mesh.indices.length;
    part.vertices = vertices; part.normals = normals; part.indices = indices;
    part.faceRanges = []; part.faceDescriptors = null; part.edgeSegments = null; part.edgeIds = null;
    part.threads = new Array<materia.project.ThreadRenderData>();
  }

	static function movingBelts(assembly:MachineAssembly):materia.project.SceneArtifact.SceneArtifactMachineMotion {
		var flat = assembly.derived();
		var belts:Array<materia.project.SceneArtifact.SceneArtifactBeltVisual> = [];
		for (path in flat.beltPaths) {
			if (!flat.hasMember(path.belt) || !Std.isOfType(flat.member(path.belt), machinekit.transmission.TimingBelt)) continue;
			var belt:machinekit.transmission.TimingBelt = cast flat.member(path.belt);
			var wraps = belt.wraps(), driver = -1, driverJoint = "";
			for (i in 0...path.wraps.length) for (motor in flat.motors)
				for (joint in flat.definition.joints)
					if (joint.id == motor.joint && joint.child == path.wraps[i].instanceId) { driver = i; driverJoint = motor.joint; }
			if (driver < 0) continue;
			belts.push({occurrence: path.belt, pitch: belt.pitch, width: belt.width, thickness: belt.thickness,
				driverJoint: driverJoint, driverWrap: driver,
				driverSign: machinekit.transmission.BeltStretch.axisSign(assembly.definition(),
					new cadkit.modeling.AssemblyState(assembly.definition()), path.belt, driverJoint, path.wraps[driver].instanceId),
				wraps: [for (i in 0...path.wraps.length) {occurrence: path.wraps[i].instanceId,
					connector: path.wraps[i].connectorName, radius: wraps[i].radius, side: wraps[i].side}]});
		}
		return {belts: belts};
	}

	/** Preserve include scopes and component metadata from the flattened export. */
	public static function preserveOwnership(definition:AssemblyDefinition, source:AssemblyDefinition):Void {
		for (occurrence in definition.occurrences) for (original in source.occurrences)
			if (original.id == occurrence.id) {
				occurrence.includePath = original.includePath;
				for (entry in source.definitions) if (entry.id == original.definition)
					for (target in definition.definitions) if (target.id == occurrence.definition) {
						target.robotFlangeConnector = entry.robotFlangeConnector;
						if (entry.collisionHulls != null) target.collisionHulls = [for (hull in entry.collisionHulls) hull.copy()];
					}
			}
		for (joint in definition.joints) for (original in source.joints)
			if (original.id == joint.id) joint.includePath = original.includePath;
	}

	/**
	 * Points every occurrence at its shared definition (`definitionByOccurrence`; an occurrence missing
	 * from it keeps its own) and drops the definitions nothing points at any more. A kept definition
	 * takes the connectors of every occurrence that shares it; two occurrences may name the same
	 * connector only with the same frame, since the scene holds one frame per name.
	 */
	public static function shareDefinitions(definition:AssemblyDefinition, definitionByOccurrence:Map<String, String>):Void {
		function sharedId(id:String):String {
			var shared = definitionByOccurrence.get(id);
			return shared == null ? id : shared;
		}
		var kept = new Map<String, AssemblyComponentDefinition>();
		for (component in definition.definitions) if (sharedId(component.id) == component.id) kept.set(component.id, component);
		for (component in definition.definitions) {
			var owner = kept.get(sharedId(component.id));
			if (owner == null) throw 'Shared definition "${sharedId(component.id)}" is not in the assembly';
			if (owner == component) continue;
			for (connector in component.connectors) {
				var existing = [for (candidate in owner.connectors) if (candidate.name == connector.name) candidate];
				if (existing.length == 0) owner.connectors.push(connector);
				else if (!sameFrame(existing[0].frame, connector.frame))
					throw 'Occurrences sharing "${owner.id}" give connector "${connector.name}" different frames';
			}
		}
		definition.definitions = [for (component in definition.definitions) if (kept.exists(component.id)) component];
		for (occurrence in definition.occurrences) occurrence.definition = sharedId(occurrence.id);
	}

	/**
	 * One scene part: tessellated mesh, material colour and mass properties. Closes `part`. The mesh
	 * deviates from the solid by a small fraction of its size, or by at most `deflection` (in the part's
	 * units) when given, for a mesh that is measured against rather than only looked at.
	 */
	public static function part(id:String, name:String, part:Part, materialId:String,
			?deflection:Float, ?massProperties:MassProperties, inspectionGeometry:Bool = true, ?proxyHulls:Array<Array<Float>>):SceneArtifactPart {
		var material = MaterialLibrary.require(materialId);
		var color = material.visual.baseColor;
		try {
      var computed=!inspectionGeometry && massProperties!=null && massProperties.inertia!=null && switch massProperties.source {case Computed(_): true;case _: false;};
      var density=material.physical.density*1e-9;
      var known:MassProperties=cast massProperties;
      var physical = computed ? new cadkit.PhysicalProperties(known.mass/density,0,known.centreOfMass,
        known.inertia.scaled(1/density)) : part.massProperties();
			// Semantic thread packets refer to actual tessellated face ranges.
      var threads=Threads.renderData(part.shape);
      var proxy = proxyHulls==null || (threads!=null && threads.length>0) ? null : boundsMesh(proxyHulls);
      var mesh:cadkit.Mesh = proxy==null ? (deflection == null ? part.shape.tessellateRelative() : part.shape.tessellate(deflection)) : null;
			var mass = massProperties == null ? physical.volume * 1e-9 * material.physical.density : massProperties.mass;
			var centre = massProperties == null ? physical.centerOfMass : massProperties.centreOfMass;
			// A declared mass without its own tensor uses the CAD shape's distribution, scaled to
			// that mass. Explicit component inertia is already in kg mm².
			var tensor = massProperties == null || massProperties.inertia == null
				? physical.inertia.scaled(mass / physical.volume * Math.pow(LengthUnit.metresPerUnit("mm"), 2))
				: massProperties.inertia.scaled(Math.pow(LengthUnit.metresPerUnit("mm"), 2));
			var result:SceneArtifactPart = {
				id: id, name: name, red: color[0], green: color[1], blue: color[2],
				appearance: MaterialLibrary.appearance(materialId), materialId: materialId,
				materialDensity: material.physical.density, materialSpec: material.physical.spec,
				vertexCount: proxy==null ? mesh.vertexCount : 8, indexCount: proxy==null ? mesh.indexCount : 36,
				volume: physical.volume,
				centerOfMass: [centre.x, centre.y, centre.z], inertia: [physical.inertia.xx, physical.inertia.xy,
					physical.inertia.xz, physical.inertia.xy, physical.inertia.yy, physical.inertia.yz,
					physical.inertia.xz, physical.inertia.yz, physical.inertia.zz],
				physicalMassKg: mass,
				physicalMassDeclared: massProperties != null && switch massProperties.source {
					case Declared: true;
					case Computed(_): false;
				},
				physicalInertiaKgM2: [tensor.xx, tensor.xy, tensor.xz, tensor.xy, tensor.yy, tensor.yz,
					tensor.xz, tensor.yz, tensor.zz],
				vertices: proxy==null ? mesh.vertices : proxy.vertices, normals: proxy==null ? mesh.normals : proxy.normals, indices: proxy==null ? mesh.indices : proxy.indices,
				edgeSegments: proxy==null ? mesh.edgeSegments : null, edgeIds: proxy==null ? mesh.edgeIds : null,
				faceDescriptors: inspectionGeometry ? cadkit.parametric.GeometricConnectors.describeFaces(part.shape) : null,
				threads: threads,
				faceRanges: proxy!=null ? [] : [for (range in mesh.faceRanges) {
					faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
				}]
			};
			part.close();
			return result;
		} catch (error:Dynamic) {
			part.close();
			throw error;
		}
	}

  /** An enclosing render mesh for planning-only artifacts. Collision consumers
   * still use the authored definition's exact solids when refinement is needed.
   */
  static function boundsMesh(hulls:Array<Array<Float>>):{vertices:haxe.io.Bytes,normals:haxe.io.Bytes,indices:haxe.io.Bytes} {
    var low=[Math.POSITIVE_INFINITY,Math.POSITIVE_INFINITY,Math.POSITIVE_INFINITY];
    var high=[Math.NEGATIVE_INFINITY,Math.NEGATIVE_INFINITY,Math.NEGATIVE_INFINITY];
    for (hull in hulls) for (i in 0...hull.length) {
      var value=hull[i],axis=i%3;
      if (!Math.isFinite(value)) throw "Planning mesh needs finite authored solids";
      low[axis]=Math.min(low[axis],value);high[axis]=Math.max(high[axis],value);
    }
    for (i in 0...3) if (!Math.isFinite(low[i]) || high[i]<=low[i]) throw "Planning mesh needs nonempty volumetric bounds";
    var vertices=haxe.io.Bytes.alloc(8*24),normals=haxe.io.Bytes.alloc(8*24),indices=haxe.io.Bytes.alloc(36*4);
    for (i in 0...8) for (axis in 0...3) {
      var upper=(i & (1<<axis))!=0;
      vertices.setDouble((i*3+axis)*8,upper ? high[axis] : low[axis]);
      normals.setDouble((i*3+axis)*8,(upper ? 1 : -1)/Math.sqrt(3));
    }
    var faces=[0,2,3,0,3,1,4,5,7,4,7,6,0,1,5,0,5,4,2,6,7,2,7,3,0,4,6,0,6,2,1,3,7,1,7,5];
    for (i in 0...faces.length) indices.setInt32(i*4,faces[i]);
    return {vertices:vertices,normals:normals,indices:indices};
  }

	static function sameFrame(a:materia.assembly.AssemblyRecord.AssemblyFrame, b:materia.assembly.AssemblyRecord.AssemblyFrame):Bool {
		var tolerance = 1e-9;
		return Math.abs(a.x - b.x) <= tolerance && Math.abs(a.y - b.y) <= tolerance && Math.abs(a.z - b.z) <= tolerance &&
			Math.abs(a.qx - b.qx) <= tolerance && Math.abs(a.qy - b.qy) <= tolerance && Math.abs(a.qz - b.qz) <= tolerance &&
			Math.abs(a.qw - b.qw) <= tolerance;
	}
}
