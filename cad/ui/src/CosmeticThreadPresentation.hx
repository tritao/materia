package materia.cad.ui;

import NativeKitScene;
import materia.cad.scene.CadGeometryData;
import materia.cad.scene.CadGeometryData.CadDetailGeometry;
import materia.cad.scene.CosmeticDetailMesh;
import materia.cad.scene.CosmeticDetailTexture;
import materia.cad.scene.CosmeticThreadMesh;
import materia.cad.scene.CosmeticThreadTexture;
import materia.cad.scene.LiveDisplayMesh;
import materia.cad.threads.DetailTexture;
import materia.project.Appearance;
import materia.project.CanonicalJson;
import materia.project.LiveDisplay;
import materia.project.SurfaceDetailRenderData.SurfaceDetailKinds;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Image as SceneImage;
import nativekit.scene.ImageData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Sampler;
import nativekit.scene.SamplerData;
import nativekit.scene.Scene;
import nativekit.scene.SceneView;
import nativekit.scene.Texture;
import nativekit.scene.TextureData;
import nativekit.scene.Transform;

/** Scene item snapshot describing an object that carries cosmetic threads or surface details. */
typedef CosmeticThreadItem = {
  final id:String;
  final red:Float;
  final green:Float;
  final blue:Float;
  final appearance:Null<Appearance>;
  final kind:String;
  final geometry:CadGeometryData;
  final parentNode:NodeId;
}

/** Untyped source entry passed to `CosmeticThreadPresentation.itemIfDetailed`. */
typedef CosmeticThreadSource = {
  final id:String;
  final red:Float;
  final green:Float;
  final blue:Float;
  final appearance:Null<Appearance>;
  final kind:String;
  final geometry:Null<GeometryData>;
  final parentNode:NodeId;
}

/** Minimal scene host contract required by `CosmeticThreadPresentation`. */
interface CosmeticThreadHost {
  @:borrowed public function scene():Scene;
  public function contentRevision():Int;
  public function items():Array<CosmeticThreadItem>;
  public function materialFor(item:CosmeticThreadItem):MaterialData;
  public function isVisible(id:String):Bool;
  public function mapNode(node:NodeId, id:String):Void;
  public function unmapNode(node:NodeId):Void;
  public function publishContent():Void;
  public function publishRuntimeNodes(nodes:Array<NodeId>):Void;
}

private class ThreadTextures {
  public var references:Int = 0;

  public function new(public final color:Texture, public final normal:Texture, public final colorImage:SceneImage,
      public final normalImage:SceneImage) {}
}

/** One face's overlay mesh, shared by every object that shows the same base mesh. */
private class SharedOverlay {
  public var references:Int = 0;

  public function new(public final geometry:Geometry) {}
}

/** A display's picture: its source, and the image the source rewrites. */
private typedef LiveDisplay = {
  var source:LiveDisplaySource;
  var image:SceneImage;
  var texture:Texture;
  /** Names the display and its driver in a message. */
  var label:String;
}

private typedef ThreadNode = {
  var node:NodeId;
  var geometry:Geometry;
  /** The key of `geometry` among its base mesh's shared overlays, or null when this node owns it (a display). */
  var overlayKey:Null<String>;
  var material:Material;
  /** The shared texture pair, or null for a display (which owns its picture). */
  var textureKey:Null<String>;
  var faceIndex:Int;
  var live:Null<LiveDisplay>;
}

private typedef ThreadGroup = {
  var source:GeometryData;
  var parent:String;
  var appearance:String;
  var nodes:Array<ThreadNode>;
}

/**
 * Runtime children derived from the base mesh: cosmetic threads, and the knurling and scales of surface details. They share its
 * pose, appearance and highlight state, and are shown or hidden together.
 */
class CosmeticThreadPresentation {
  final groups:Map<String, ThreadGroup> = [];
  final textures:Map<String, ThreadTextures> = [];
  /**
   * Overlay geometry by base mesh, then by the thread or detail on it. Occurrences of a part share its base mesh, and an
   * overlay is in that mesh's coordinates, so one geometry serves them all and the renderer draws them as instances.
   */
  final overlays:Map<GeometryData, Map<String, SharedOverlay>> = Map();
  var sampler:Null<Sampler>;
  var ensuredContentRevision:Int = -1;

  /** Wrap `source` as a cosmetic-thread/detail item when it carries CAD threads or surface details. */
  public static function itemIfDetailed(source:CosmeticThreadSource):Null<CosmeticThreadItem> {
    final cad = source.geometry as? CadGeometryData;
    if (cad == null || (cad.threads.length == 0 && cad.details.length == 0)) return null;
    return {
      id: source.id,
      red: source.red,
      green: source.green,
      blue: source.blue,
      appearance: source.appearance,
      kind: source.kind,
      geometry: cad,
      parentNode: source.parentNode
    };
  }

  public function new() {}

  public function dispose(host:CosmeticThreadHost):Void {
    final ids = [for (id in groups.keys()) id];
    for (id in ids) remove(host, id);
    // Only an overlay whose node could not be created is still here.
    for (shared in overlays) {
      for (overlay in shared) overlay.geometry.dispose();
    }
    overlays.clear();
    if (sampler != null) {
      sampler.dispose();
      sampler = null;
    }
  }

  /** Native owners are rebuilt only when the base geometry or appearance changes. */
  public function ensure(host:CosmeticThreadHost):Void {
    if (ensuredContentRevision == host.contentRevision()) return;
    final seen:Map<String, Bool> = [];
    var changed = false;
    final targetScene = host.scene();
    for (item in host.items()) {
      final cad = item.geometry;
      if (cad.threads.length == 0 && cad.details.length == 0) continue;
      seen.set(item.id, true);
      final parent = item.parentNode;
      final parentKey = std.Int64.toStr(parent.stableValue());
      final appearance = CanonicalJson.write({
        red: item.red,
        green: item.green,
        blue: item.blue,
        appearance: item.appearance
      });
      final old = groups.get(item.id);
      if (old != null && old.source == cad && old.parent == parentKey && old.appearance == appearance) continue;
      if (old != null) remove(host, item.id);
      final nodes:Array<ThreadNode> = [];
      try {
        for (index => thread in cad.threads) {
          final overlayKey = 'thread:$index';
          final geometry = acquireOverlay(host, cad, overlayKey, () -> CosmeticThreadMesh.build(cad, thread));
          if (geometry == null) continue;
          final key =
            '${thread.source.spec.profile}|${thread.source.spec.majorDiameter}|${thread.source.spec.pitch}|${thread.source.spec.starts}';
          final spec = thread.source.spec;
          final pair = acquire(host,
            key,
            () -> CosmeticThreadTexture.image(spec, false),
            () -> CosmeticThreadTexture.image(spec, true));
          final material = targetScene.createMaterial();
          targetScene.setMaterialData(material,
            host.materialFor(item).setBaseColorTexture(pair.color, sampler).setNormalTexture(pair.normal));
          final transaction = targetScene.beginTransaction();
          defer transaction.dispose();
          final node = transaction.createNode();
          transaction.setName(node, "Thread " + thread.source.faceName);
          transaction.setParent(node, parent);
          transaction.setVisibility(node, false);
          transaction.setTransform(node, Transform.identity());
          transaction.setGeometry(node, geometry);
          transaction.setMaterial(node, material);
          transaction.commit();
          host.mapNode(node, item.id);
          nodes.push({
            node: node,
            geometry: geometry,
            overlayKey: overlayKey,
            material: material,
            textureKey: key,
            faceIndex: thread.source.faceIndex,
            live: null
          });
        }
        // Knurling and scales: the same overlay, with texture coordinates made from the face's own axis.
        for (index => detail in cad.details) {
          if (detail.source.kind == SurfaceDetailKinds.DISPLAY) {
            final display = displayNode(host, item.id, parent, detail);
            if (display != null) nodes.push(display);
            continue;
          }
          final overlayKey = 'detail:$index';
          final geometry = acquireOverlay(host, cad, overlayKey, () -> CosmeticDetailMesh.build(cad, detail));
          if (geometry == null) continue;
          final key = CosmeticDetailTexture.key(detail);
          final pair = acquire(host,
            key,
            () -> CosmeticDetailTexture.image(detail, false),
            () -> CosmeticDetailTexture.image(detail, true));
          final material = targetScene.createMaterial();
          targetScene.setMaterialData(material,
            host.materialFor(item).setBaseColorTexture(pair.color, sampler).setNormalTexture(pair.normal));
          final transaction = targetScene.beginTransaction();
          defer transaction.dispose();
          final node = transaction.createNode();
          transaction.setName(node, "Detail " + detail.source.faceName);
          transaction.setParent(node, parent);
          transaction.setVisibility(node, false);
          transaction.setTransform(node, Transform.identity());
          transaction.setGeometry(node, geometry);
          transaction.setMaterial(node, material);
          transaction.commit();
          host.mapNode(node, item.id);
          nodes.push({
            node: node,
            geometry: geometry,
            overlayKey: overlayKey,
            material: material,
            textureKey: key,
            faceIndex: detail.source.faceIndex,
            live: null
          });
        }
        groups.set(item.id, {source: cad, parent: parentKey, appearance: appearance, nodes: nodes});
        changed = true;
      } catch (error:Exception) {
        groups.set(item.id, {source: cad, parent: parentKey, appearance: appearance, nodes: nodes});
        remove(host, item.id);
        throw 'Cosmetic threads on ${item.id}: $error';
      }
    }
    final obsolete = [for (id in groups.keys()) if (!seen.exists(id)) id];
    for (id in obsolete) {
      remove(host, id);
      changed = true;
    }
    if (changed) host.publishContent();
    ensuredContentRevision = host.contentRevision();
  }

  /**
   * A display's quad with a dark glass material that glows with its picture; null when no live source is known for it. The
   * picture is also its base-colour texture (the base colour is black, so it adds nothing), which is what a hover or selection
   * highlight keeps drawing.
   */
  function displayNode(host:CosmeticThreadHost, id:String, parent:NodeId, detail:CadDetailGeometry):Null<ThreadNode> {
    final bindings:Map<String, String> = [];
    for (binding in detail.source.bindings) bindings.set(binding.signal, binding.joint);
    final driver = detail.source.source;
    final face = detail.source.faceName;
    var source:Null<LiveDisplaySource> = null;
    try source = LiveDisplays.create(LiveDisplayConfig(driver, detail.source.profile, bindings,
      detail.source.channel)) catch (error:Exception) {
        notice('start:$driver:$id:$face',
          'the live display "$face" on $id stays blank: its driver "$driver" could not start: ${error.message}');
        return null;
      }
    if (source == null) {
      notice('missing:$driver',
        'no driver "$driver" for the live display "$face" on $id in this editor; it stays blank');
      return null;
    }
    ensureSampler(host);
    final targetScene = host.scene();
    final image = targetScene.createImage();
    targetScene.setImageData(image, black(source));
    final texture = targetScene.createTexture();
    targetScene.setTextureData(texture, TextureData(image));
    final geometry = targetScene.createGeometry();
    targetScene.setGeometryData(geometry, LiveDisplayMesh.build(detail));
    final material = targetScene.createMaterial();
    targetScene.setMaterialData(material, displayMaterial(texture));
    final transaction = targetScene.beginTransaction();
    defer transaction.dispose();
    final node = transaction.createNode();
    transaction.setName(node, "Display " + detail.source.faceName);
    transaction.setParent(node, parent);
    transaction.setVisibility(node, false);
    transaction.setTransform(node, Transform.identity());
    transaction.setGeometry(node, geometry);
    transaction.setMaterial(node, material);
    transaction.commit();
    host.mapNode(node, id);
    return {
      node: node,
      geometry: geometry,
      overlayKey: null,
      material: material,
      textureKey: null,
      faceIndex: detail.source.faceIndex,
      live: {
        source: source,
        image: image,
        texture: texture,
        label: '"$face" on $id (driver "$driver")'
      }
    };
  }

  /** Dark glass that glows with `texture`; it is also the base-colour texture (see `displayNode`). */
  function displayMaterial(texture:Texture):MaterialData {
    return MaterialData().setBaseColor(0.0, 0.0, 0.0).setRoughness(0.25).setMetallic(0.0).setEmissive(2.0,
      2.0, 2.0).setEmissiveTexture(texture).setBaseColorTexture(texture,
      sampler);
  }

  static function picture(source:LiveDisplaySource, rgba:std.bytes.Bytes):ImageData {
    final chain = DetailTexture.mipChain(rgba, source.width(), source.height(), false);
    return ImageData(chain.width, chain.height).setMipCount(chain.mips).setPixels(chain.pixels);
  }

  static function black(source:LiveDisplaySource):ImageData {
    final empty = std.bytes.Bytes.alloc(source.width() * source.height() * 4);
    for (i in 0...source.width() * source.height()) empty.set(i * 4 + 3, 255);
    return picture(source, empty);
  }

  final jogs:Array<LiveJog> = [];
  /** Problems already told, by what they are about: displays are made anew on edits and drawn every frame. */
  final noticed:Map<String, Bool> = [];
  final notices:Array<String> = [];

  /** Tells a problem with a live display once. */
  function notice(key:String, text:String):Void {
    if (noticed.exists(key)) return;
    noticed.set(key, true);
    notices.push(text);
    println('materia: $text');
  }

  /** What went wrong with the live displays since it was last taken; each problem is told once. */
  public function takeNotices():Array<String> {
    return notices.splice(0, notices.length);
  }

  public function hasLiveDisplays():Bool {
    for (group in groups) {
      for (entry in group.nodes) {
        if (entry.live != null) return true;
      }
    }
    return false;
  }

  /** The moves the live displays' devices asked of the model since they were last taken. */
  public function takeJogs():Array<LiveJog> {
    return jogs.splice(0, jogs.length);
  }

  /**
   * Lets every display's source draw its next picture; true when any picture changed. A display whose source throws keeps
   * its last picture, and the others go on.
   */
  public function advance(host:CosmeticThreadHost, nowMs:Int, controls:LiveInputs):Bool {
    var changed = false;
    final targetScene = host.scene();
    for (group in groups) {
      for (entry in group.nodes) {
        final live = entry.live;
        if (live == null) continue;
        var next:Null<ImageData> = null;
        try {
          final rgba = live.source.advance(nowMs, controls);
          for (jog in live.source.takeJogs()) jogs.push(jog);
          if (rgba != null) next = picture(live.source, rgba);
        } catch (error:Exception) {
          notice('advance:${live.label}',
            'the live display ${live.label} failed and keeps its last picture: ${error.message}');
          continue;
        }
        if (next == null) continue;
        // The picture is the image's new content. Publishing the node is how the editor tells the renderer a scene resource changed: it
        // refreshes the presentation snapshot the viewport draws from and marks the scene visually changed.
        targetScene.setImageData(live.image, next);
        host.publishRuntimeNodes([entry.node]);
        changed = true;
      }
    }
    return changed;
  }

  /** The overlay that textures face `faceIndex` of object `id` (a thread or a surface detail), or null when that face has none. */
  public function faceNode(id:String, faceIndex:Int):Null<NodeId> {
    final group = groups.get(id);
    if (group == null) return null;
    for (entry in group.nodes) {
      if (entry.faceIndex == faceIndex) return entry.node;
    }
    return null;
  }

  public function nodesFor(id:String):Array<NodeId> {
    final group = groups.get(id);
    return group == null ? [] : [for (entry in group.nodes) entry.node];
  }

  /** Called after an atomic edit has retired this object's nodes. */
  public function release(host:CosmeticThreadHost, id:String):Void {
    ensuredContentRevision = -1;
    remove(host, id);
  }

  public function show(host:CosmeticThreadHost, view:SceneView, visible:Bool):Void {
    for (id => group in groups) {
      final shown = visible && host.isVisible(id);
      for (entry in group.nodes) view.setVisibility(entry.node, shown);
    }
  }

  /** The shared geometry of one overlay of `source`, built for its first user; null when the overlay has no triangles. */
  function acquireOverlay(host:CosmeticThreadHost, source:GeometryData, key:String,
      build:() -> GeometryData):Null<Geometry> {
    var shared = overlays.get(source);
    var overlay = shared?.get(key);
    if (overlay == null) {
      final data = build();
      if (data.triangleCount() == 0) return null;
      final targetScene = host.scene();
      final geometry = targetScene.createGeometry();
      try targetScene.setGeometryData(geometry, data) catch (error:Exception) {
        geometry.dispose();
        throw error;
      }
      overlay = SharedOverlay(geometry);
      if (shared == null) {
        shared = Map();
        overlays.set(source, shared);
      }
      shared.set(key, overlay);
    }
    overlay.references++;
    return overlay.geometry;
  }

  /** Gives back one use of a shared overlay; the last user, whose node is already gone, disposes its geometry. */
  function releaseOverlay(source:GeometryData, key:String):Void {
    final shared = overlays.get(source);
    final overlay = shared?.get(key);
    if (shared == null || overlay == null) return;
    overlay.references--;
    if (overlay.references > 0) return;
    overlay.geometry.dispose();
    shared.remove(key);
    if (!shared.keys().hasNext()) overlays.remove(source);
  }

  /** Creates the repeating sampler every overlay's textures share, for the first one that needs it. */
  function ensureSampler(host:CosmeticThreadHost):Void {
    if (sampler != null) return;
    final targetScene = host.scene();
    final created = targetScene.createSampler();
    targetScene.setSamplerData(created, SamplerData().setWrap(NksceneSamplerWrap.Repeat,
      NksceneSamplerWrap.Repeat).setFilters(NksceneSamplerFilter.Linear, NksceneSamplerFilter.Linear));
    sampler = created;
  }

  function acquire(host:CosmeticThreadHost, key:String, color:() -> ImageData, normal:() -> ImageData):ThreadTextures {
    var pair = textures.get(key);
    if (pair == null) {
      ensureSampler(host);
      final targetScene = host.scene();
      final colorImage = targetScene.createImage();
      final normalImage = targetScene.createImage();
      targetScene.setImageData(colorImage, color());
      targetScene.setImageData(normalImage, normal());
      final colorTexture = targetScene.createTexture();
      final normalTexture = targetScene.createTexture();
      targetScene.setTextureData(colorTexture, TextureData(colorImage));
      targetScene.setTextureData(normalTexture, TextureData(normalImage));
      pair = ThreadTextures(colorTexture, normalTexture, colorImage, normalImage);
      textures.set(key, pair);
    }
    pair.references++;
    return pair;
  }

  function remove(host:CosmeticThreadHost, id:String):Void {
    final group = groups.get(id);
    if (group == null) return;
    final targetScene = host.scene();
    final snapshot = targetScene.snapshot();
    final transaction = targetScene.beginTransaction();
    defer transaction.dispose();
    for (entry in group.nodes) {
      if (snapshot.findNode(entry.node) != null) transaction.destroyNode(entry.node);
      host.unmapNode(entry.node);
    }
    snapshot.dispose();
    transaction.commit();
    for (entry in group.nodes) {
      final overlayKey = entry.overlayKey;
      if (overlayKey == null) entry.geometry.dispose();
      else releaseOverlay(group.source, overlayKey);
      entry.material.dispose();
      final live = entry.live;
      if (live != null) {
        live.source.release();
        live.texture.dispose();
        live.image.dispose();
        continue;
      }
      final textureKey = entry.textureKey;
      if (textureKey == null) continue;
      final pair = textures.get(textureKey);
      if (pair == null) continue;
      pair.references--;
      if (pair.references == 0) {
        pair.color.dispose();
        pair.normal.dispose();
        pair.colorImage.dispose();
        pair.normalImage.dispose();
        textures.remove(textureKey);
      }
    }
    groups.remove(id);
  }
}
