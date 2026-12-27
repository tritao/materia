import animkit.scene.SkinnedModel;
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import haxeon.animation.ClipPlayer;
import nativekit.scene.Scene;

class AnimKitTests {
  static function main():Void {
    final path = soldierPath();
    final asset = AnimationAsset.load(path);
    if (asset.warnings.length != 0) throw 'Unexpected import warnings: ${asset.warnings.join("; ")}';
    if (asset.primitives.length != 2 || !asset.primitives[0].skinned
      || !asset.primitives[0].hasTexcoords) {
      throw "Soldier meshes did not import as skinned, textured primitives";
    }
    if (asset.materials.length != 1 || asset.materials[0].baseColorImage != 0
      || asset.imageCount != 1) {
      throw "Soldier material did not keep its colormap texture";
    }
    if (asset.imageWidth(0) <= 0 || asset.readImage(0).length
      != asset.imageWidth(0) * asset.imageHeight(0) * 4) {
      throw "Soldier colormap did not decode to RGBA8";
    }
    final walk = asset.clipIndex("walk");
    final idle = asset.clipIndex("idle");
    if (walk < 0 || idle < 0 || asset.clipDurations[walk] <= 0.0) throw "Soldier clips are missing";
    if (asset.readIndices(0).length
      != asset.primitives[0].indexCount * 4) {
      throw "Index buffer size does not match the primitive";
    }

    final instance = AnimationInstance(asset);
    final rest = instance.bounds();
    // Kenney's soldier stands on the ground about 0.84 m tall, Z up.
    if (Math.abs(rest[2]) > 0.01 || rest[5] < 0.7 || rest[5] > 1.0) throw 'Unexpected rest bounds $rest';
    final restPositions = instance.readPositions(0);

    final player = ClipPlayer(instance);
    player.play(walk, 0.0);
    player.advance(asset.clipDurations[walk] * 0.25);
    final walking = instance.readPositions(0);
    if (walking.compare(restPositions) == 0) throw "Walking did not deform the mesh";
    player.play(idle, 0.2);
    player.advance(0.1);
    if (player.currentClip() != idle) throw "Crossfade did not switch the current clip";
    if (instance.readJointMatrices().length
      != asset.jointNames.length * 64) {
      throw "Joint matrix buffer has the wrong size";
    }

    // A clip started in the middle of a crossfade continues from the blend it was in: the pose
    // must not snap to the current clip alone.
    player.restart(walk);
    player.advance(asset.clipDurations[walk] * 0.25);
    player.play(idle, 0.4);
    player.advance(0.2);
    final blended = instance.readJointMatrices();
    final settled = ClipPlayer(instance);
    settled.restart(idle);
    settled.advance(0.2);
    final idleOnly = instance.readJointMatrices();
    if (matrixGap(blended, idleOnly)
      < 1e-3) {
      throw "The mid-fade blend is indistinguishable from the current clip, so the test proves nothing";
    }
    player.restart(walk);
    player.advance(asset.clipDurations[walk] * 0.25);
    player.play(idle, 0.4);
    player.advance(0.2);
    player.play(walk, 0.4);
    player.advance(0.0);
    final continued = instance.readJointMatrices();
    if (matrixGap(blended,
      continued) > 1e-3) {
      throw 'Starting a clip mid-fade snapped the pose by ${matrixGap(blended, continued)}';
    }

    // An overlay mixes a clip over the playing one at the weight it is given: none is the clip alone, all is the
    // overlay alone, and half is a pose of neither.
    final overlay = ClipPlayer(instance);
    overlay.restart(idle);
    overlay.advance(0.3);
    final plain = instance.readJointMatrices();
    overlay.setOverlay(walk, 0.0);
    overlay.advance(0.0);
    if (matrixGap(plain, instance.readJointMatrices()) > 1e-4) throw "An overlay at no weight changed the pose";
    overlay.setOverlay(walk, 1.0);
    overlay.advance(0.0);
    final onlyOverlay = instance.readJointMatrices();
    final walkAlone = ClipPlayer(instance);
    walkAlone.restart(walk);
    walkAlone.advance(0.0);
    if (matrixGap(onlyOverlay,
      instance.readJointMatrices()) > 1e-4) {
      throw "An overlay at full weight is not the overlay clip alone";
    }
    overlay.setOverlay(walk, 0.5);
    overlay.advance(0.0);
    final halfway = instance.readJointMatrices();
    if (matrixGap(halfway, plain) < 1e-3 || matrixGap(halfway,
      onlyOverlay) < 1e-3) {
      throw "An overlay at half weight is not between the two poses";
    }
    // Held at a time, the overlay is the clip at that time however long it has been playing.
    overlay.setOverlay(walk, 1.0, asset.clipDurations[walk] * 0.4);
    overlay.advance(1.7);
    final held = instance.readJointMatrices();
    final reference = ClipPlayer(instance);
    reference.restart(walk);
    reference.advance(asset.clipDurations[walk] * 0.4);
    if (matrixGap(held, instance.readJointMatrices()) > 1e-4) throw "A held overlay did not stay at its time";
    overlay.setOverlay(-1, 1.0);
    overlay.advance(0.0);
    if (overlay.overlayAmount() != 0.0) throw "Removing the overlay left a weight";
    // Evaluating the pose alone moves the joints but leaves the deformed geometry as the last full evaluation had it.
    final before = instance.readPositions(0);
    final matricesBefore = instance.readJointMatrices();
    overlay.restart(walk);
    overlay.advance(asset.clipDurations[walk] * 0.3);
    final skinned = instance.readPositions(0);
    overlay.pose(asset.clipDurations[walk] * 0.2);
    if (matrixGap(instance.readJointMatrices(),
      matricesBefore) < 1e-3) {
      throw "Evaluating a pose did not move the joints";
    }
    if (instance.readPositions(0).compare(skinned) != 0
      || skinned.compare(before) == 0) {
      throw "Evaluating a pose alone skinned the geometry, or the test moved nothing";
    }
    overlay.advance(0.0);
    if (instance.readPositions(0).compare(skinned) == 0) throw "A full evaluation after a pose did not skin";
    // Taking the overlay out and putting it back keeps its clock: it does not start over.
    overlay.setOverlay(walk, 1.0);
    overlay.advance(0.2);
    final later = instance.readJointMatrices();
    overlay.setOverlay(-1, 0.0);
    overlay.setOverlay(walk, 1.0);
    overlay.advance(0.0);
    if (matrixGap(later, instance.readJointMatrices()) > 1e-4) throw "Putting the overlay back restarted its clip";

    final scene = Scene.create();
    final model = SkinnedModel(scene, instance, null, "Soldier");
    if (model.primitiveNodes.length != 2) throw "Scene model did not create one node per primitive";
    // Instances keep posing after the asset is released; building models
    // reads the asset's static streams and images, so it happens first.
    asset.dispose();
    player.advance(0.5);
    model.update();
    scene.dispose();
    instance.dispose();

    var missing = false;
    try {
      AnimationAsset.load(path + ".missing");
    } catch (_:Exception) {
      missing = true;
    }
    if (!missing) throw "Loading a missing file did not fail";
    println("animkit haxe tests: ok");
  }

  static function matrixGap(a:std.bytes.Bytes, b:std.bytes.Bytes):Float {
    var worst = 0.0;
    for (index in 0...(a.length / 4).toInt()) {
      worst = Math.max(worst,
        Math.abs(a.getFloat(index * 4) - b.getFloat(index * 4)));
    }
    return worst;
  }

  static function soldierPath():String {
    final configured = std.process.Environment.variable("ANIMKIT_ASSET_DIR");
    final roots = configured != null ? [configured] : ["sim/animkit/assets", "../assets", "assets"];
    for (root in roots) {
      final candidate = root + "/kenney/character-soldier.glb";
      if (std.fs.Files.metadata(candidate).isOk()) return candidate;
    }
    throw "Cannot find sim/animkit/assets/kenney/character-soldier.glb; set ANIMKIT_ASSET_DIR";
  }
}
