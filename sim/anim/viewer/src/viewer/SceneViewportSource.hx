package viewer;

import nativekit.scene.SceneSnapshot;

/** What a `SceneViewport` shows: a scene that says when it changed and hands out snapshots to render. */
interface SceneViewportSource {
  /** Changes whenever the scene looks different, so the viewport knows to render again. */
  function revision():Int;

  /** The scene to render, valid until the next call; the source disposes the one it handed out before. */
  function snapshot():SceneSnapshot;

  /** World-space `[minX, minY, minZ, maxX, maxY, maxZ]` of what is visible, used to fit the depth range; null if empty. */
  function bounds():Null<Array<Float>>;
}
