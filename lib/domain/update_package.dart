enum UpdateFormat {
  exe('windows', 'exe', '退出并安装'),
  msi('windows', 'msi', '退出并安装'),
  msix('windows', 'msix', '打开应用安装程序'),
  apk('android', 'apk', '安装更新'),
  dmg('macos', 'dmg', '打开安装镜像'),
  appImage('linux', 'AppImage', '另存为'),
  deb('linux', 'deb', '打开软件安装器'),
  flatpak('linux', 'flatpak', '另存为');

  const UpdateFormat(this.platform, this.extension, this.action);
  final String platform;
  final String extension;
  final String action;
}

/// Unknown desktop installations can export a package, but never run it.
typedef UpdateTarget = ({
  String arch,
  List<UpdateFormat> formats,
  bool saveOnly,
});

final class UpdateAsset {
  const UpdateAsset({
    required this.id,
    required this.releaseId,
    required this.name,
    required this.url,
    required this.size,
    required this.digest,
    required this.format,
    required this.target,
  });

  final int id, releaseId, size;
  final String name, digest;
  final Uri url;
  final UpdateFormat format;
  final UpdateTarget target;

  bool get saveOnly =>
      target.saveOnly ||
      format == UpdateFormat.appImage ||
      format == UpdateFormat.flatpak;
  String get label =>
      '${format.extension.toUpperCase()} · ${target.arch} · ${(size / 1048576).toStringAsFixed(1)} MiB';
}
