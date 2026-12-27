package nativekit.scene;

import NativeKitScene;
import nativekit.scene.Image as SceneImage;

/** Owns one mutable NativeKit scene and its explicitly created resources. */
class Scene implements std.Disposable {
  final owner:Ownednkscene_scene;
  final resources:Array<() -> Void> = [];
  var disposed:Bool = false;

  private function new(owner:Ownednkscene_scene) {
    this.owner = owner;
  }

  public static function create():Scene {
    var made = NativeKitScene.nkscene_scene_create();
    check(made.status, "scene.create");
    return new Scene(made.out_scene);
  }

  public function nativeHandle():nkscene_scene {
    ensureLive();
    return owner.borrow();
  }

  public function beginTransaction():Transaction {
    ensureLive();
    var made = NativeKitScene.nkscene_transaction_begin(owner.borrow());
    check(made.status, "scene.beginTransaction");
    return new Transaction(this, made.out_transaction);
  }

  public function snapshot():SceneSnapshot {
    ensureLive();
    var made = NativeKitScene.nkscene_scene_snapshot(owner.borrow());
    check(made.status, "scene.snapshot");
    return new SceneSnapshot(made.out_snapshot);
  }

  public function createGeometry():Geometry {
    ensureLive();
    var made = NativeKitScene.nkscene_geometry_create(owner.borrow());
    check(made.status, "scene.createGeometry");
    return new Geometry(this, made.out_geometry);
  }

  /** Creates geometry resources from one batch and publishes them together. */
  public function createGeometryBatch(data:Array<GeometryData>):Array<Geometry> {
    ensureLive();
    if (data.length == 0) return [];
    var values:Array<nkscene_geometry_data> = [];
    for (item in data) values.push(item.nativeValue());
    var made = NativeKitScene.nkscene_geometry_create_batch(owner.borrow(), values);
    check(made.status, "scene.createGeometryBatch");
    var first = made.out_first_geometry.get_value();
    var result:Array<Geometry> = [];
    for (index in 0...data.length) {
      var id = new nkscene_geometry_id();
      id.set_value(std.Int64.add(first, std.Int64.ofInt(index)));
      result.push(new Geometry(this, id));
    }
    return result;
  }

  public function createMaterial():Material {
    ensureLive();
    var made = NativeKitScene.nkscene_material_create(owner.borrow());
    check(made.status, "scene.createMaterial");
    return new Material(this, made.out_material);
  }

  /** Creates material resources from one batch and publishes them together. */
  public function createMaterialBatch(data:Array<MaterialData>):Array<Material> {
    ensureLive();
    if (data.length == 0) return [];
    var values:Array<nkscene_material_data> = [];
    for (item in data) values.push(item.nativeValue());
    var made = NativeKitScene.nkscene_material_create_batch(owner.borrow(), values);
    check(made.status, "scene.createMaterialBatch");
    var first = made.out_first_material.get_value();
    var result:Array<Material> = [];
    for (index in 0...data.length) {
      var id = new nkscene_material_id();
      id.set_value(std.Int64.add(first, std.Int64.ofInt(index)));
      result.push(new Material(this, id));
    }
    return result;
  }

  public function createImage():SceneImage {
    ensureLive();
    var made = NativeKitScene.nkscene_image_create(owner.borrow());
    check(made.status, "scene.createImage");
    return new SceneImage(this, made.out_image);
  }

  public function createTexture():Texture {
    ensureLive();
    var made = NativeKitScene.nkscene_texture_create(owner.borrow());
    check(made.status, "scene.createTexture");
    return new Texture(this, made.out_texture);
  }

  public function createSampler():Sampler {
    ensureLive();
    var made = NativeKitScene.nkscene_sampler_create(owner.borrow());
    check(made.status, "scene.createSampler");
    return new Sampler(this, made.out_sampler);
  }

  public function createCamera():Camera {
    ensureLive();
    var made = NativeKitScene.nkscene_camera_create(owner.borrow());
    check(made.status, "scene.createCamera");
    return new Camera(this, made.out_camera);
  }

  public function createLight():Light {
    ensureLive();
    var made = NativeKitScene.nkscene_light_create(owner.borrow());
    check(made.status, "scene.createLight");
    return new Light(this, made.out_light);
  }

  public function setGeometryData(geometry:Geometry, data:GeometryData):Void {
    ensureLive();
    check(NativeKitScene.nkscene_geometry_set_data(owner.borrow(), geometry.id(), data.nativeValue()),
      "scene.setGeometryData");
  }

  public function setMaterialData(material:Material, data:MaterialData):Void {
    ensureLive();
    check(NativeKitScene.nkscene_material_set_data(owner.borrow(), material.id(), data.nativeValue()),
      "scene.setMaterialData");
  }

  public function setImageData(image:SceneImage, data:ImageData):Void image.setData(data);

  public function setTextureData(texture:Texture, data:TextureData):Void texture.setData(data);

  public function setSamplerData(sampler:Sampler, data:SamplerData):Void sampler.setData(data);

  public function setCameraData(camera:Camera, data:CameraData):Void camera.setData(data);

  public function setLightData(light:Light, data:LightData):Void light.setData(data);

  /** Disposes child resources before releasing the scene handle. */
  public function dispose():Void {
    if (disposed) return;
    for (index in 0...resources.length) resources[resources.length - 1 - index]();
    owner.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  @:allow(nativekit.scene.Transaction, nativekit.scene.Geometry, nativekit.scene.Material, nativekit.scene.Image,
    nativekit.scene.Texture, nativekit.scene.Sampler, nativekit.scene.Camera,
    nativekit.scene.Light) function ensureLive():Void {
    if (disposed) throw "Scene has been disposed";
  }

  @:allow(nativekit.scene.Geometry,
    nativekit.scene.Material, nativekit.scene.Image, nativekit.scene.Texture, nativekit.scene.Sampler,
    nativekit.scene.Camera, nativekit.scene.Light) function registerResource(release:() -> Void):Void {
    ensureLive();
    resources.push(release);
  }

  @:allow(nativekit.scene.Camera) @:allow(nativekit.scene.Image) @:allow(nativekit.scene.Light) @:allow(nativekit.scene.Sampler) @:allow(nativekit.scene.Texture) static function check(status:Int,
      operation:String):Void {
    if (status != NativeKitSceneConstants.NKS_OK) throw '$operation failed with NativeKit scene status $status';
  }
}
