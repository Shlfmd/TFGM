"use strict";

// Run the client's native builder generation. It's important that we run
// this *before* BlueMap starts loading packs or else all of our effort is
// for naught.
StartupEvents.postInit(() => {
  if (!Platform.isLoaded("bluemap") || Platform.isClientEnvironment()) return;

  const Paths = Java.loadClass("dev.latvian.mods.kubejs.KubeJSPaths");
  const AssetGenerator = Java.loadClass(
    "dev.latvian.mods.kubejs.generator.AssetJsonGenerator",
  );
  const RegistryInfo = Java.loadClass(
    "dev.latvian.mods.kubejs.registry.RegistryInfo",
  );
  const HashMap = Java.loadClass("java.util.HashMap");
  const FileHelper = Java.loadClass(
    "de.bluecolored.bluemap.core.util.FileHelper",
  );
  const FileUtils = Java.loadClass("org.apache.commons.io.FileUtils");
  const MoreFiles = Java.loadClass("com.google.common.io.MoreFiles");
  const NativePlatform = Java.loadClass("dev.architectury.platform.Platform");
  const output = NativePlatform.getGameFolder()["resolve(java.lang.String)"](
    "config/bluemap/packs/TFGM_generated",
  );
  const assets = output["resolve(java.lang.String)"]("assets");
  const resources = new HashMap();
  const generator = new AssetGenerator(resources);
  RegistryInfo.ALL_BUILDERS.forEach((builder) =>
    builder.generateAssetJsons(generator),
  );

  // This directory is generated, not user-managed; remove stale models on startup.
  FileUtils.deleteDirectory(output.toFile());
  FileHelper.createDirectories(output);
  resources.forEach((id, data) => {
    const target = assets["resolve(java.lang.String)"](
      `${id.getNamespace()}/${id.getPath()}`,
    );
    const stream = FileHelper.createFilepartOutputStream(target);
    try {
      stream.write(data.data().get());
    } finally {
      stream.close();
    }
  });

  function copyAssets(root) {
    // Path implements Iterable; select the single-root Traverser overload.
    MoreFiles.fileTraverser()
      ["breadthFirst(java.lang.Object)"](root)
      .forEach((source) => {
        if (MoreFiles.isDirectory().apply(source)) return;
        const target = assets["resolve(java.lang.String)"](
          String(root.relativize(source)),
        );
        FileHelper.createDirectories(target.getParent());
        MoreFiles.asByteSource(source).copyTo(MoreFiles.asByteSink(target));
      });
  }

  // Static assets override generated assets, matching KubeJS's resource pack.
  copyAssets(Paths.ASSETS);
  const cache = Paths.LOCAL_CACHE["resolve(java.lang.String)"]("bluemap-rnr");
  // Architectury returns Forge's virtual JAR root; extract its physical archive.
  const rnrJar = NativePlatform.getMod("rnr")
    .getFilePath()
    .getFileSystem()
    .getPrimaryPath();
  FileUtils.deleteDirectory(cache.toFile());
  try {
    FileHelper.extractZipFile(rnrJar, cache);
    copyAssets(cache["resolve(java.lang.String)"]("afc_compat_assets/assets"));
  } finally {
    FileUtils.deleteDirectory(cache.toFile());
  }
  JsonIO.write("config/bluemap/packs/TFGM_generated/pack.mcmeta", {
    pack: {
      pack_format: 15,
      description: "Native TFGM block resources for BlueMap",
    },
  });
  console.info("Exported native KubeJS and RNR resources for BlueMap");
});
