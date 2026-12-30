import 'dart:ffi';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../domain/app_failure.dart';
import '../../domain/update_package.dart';

/// Discover the current installation, not just the CPU of the host device.
final class AppUpdatePlatform {
  const AppUpdatePlatform();
  static const _channel = MethodChannel('bilisail/app_update');
  static const _untrusted = AppFailure(
    AppFailureKind.permission,
    '发布者签名未通过系统信任检查，请到 Release 核对证书',
  );

  bool get supported =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isMacOS ||
      Platform.isLinux;

  Future<UpdateTarget?> target() async {
    final arch = switch (Abi.current()) {
      Abi.androidArm64 || Abi.windowsArm64 || Abi.macosArm64 => 'arm64',
      Abi.androidArm => 'armv7',
      Abi.windowsX64 || Abi.macosX64 || Abi.linuxX64 => 'x64',
      _ => null,
    };
    if (arch == null) return null;
    UpdateTarget single(UpdateFormat format) =>
        (arch: arch, formats: [format], saveOnly: false);
    if (Platform.isMacOS) return single(UpdateFormat.dmg);
    if (Platform.isLinux) {
      final env = Platform.environment;
      if (env.containsKey('FLATPAK_ID')) {
        return env['FLATPAK_ID'] == 'dev.bilisail.bilisail'
            ? single(UpdateFormat.flatpak)
            : null;
      }
      if (env['APPIMAGE'] case final String path when p.isAbsolute(path)) {
        return single(UpdateFormat.appImage);
      }
      if (Platform.resolvedExecutable == '/opt/bilisail/usr/bin/bilisail' &&
          await File('/var/lib/dpkg/info/bilisail.list').exists()) {
        return single(UpdateFormat.deb);
      }
      return (
        arch: arch,
        formats: [
          UpdateFormat.appImage,
          UpdateFormat.deb,
          UpdateFormat.flatpak,
        ],
        saveOnly: true,
      );
    }
    if (Platform.isAndroid || Platform.isWindows) {
      final kind = await _channel.invokeMethod<String>('installation');
      return switch (kind) {
        'apk' => single(UpdateFormat.apk),
        'exe' => single(UpdateFormat.exe),
        'msi' => single(UpdateFormat.msi),
        'msix' => single(UpdateFormat.msix),
        'unpackaged' => (
          arch: arch,
          formats: [UpdateFormat.exe, UpdateFormat.msi, UpdateFormat.msix],
          saveOnly: true,
        ),
        _ => null,
      };
    }
    return null;
  }

  Future<String?> handoff(UpdateAsset asset, String path, bool save) async {
    if (save) {
      final location = await getSaveLocation(
        suggestedName: asset.name,
        acceptedTypeGroups: [
          XTypeGroup(
            label: asset.format.extension,
            extensions: [asset.format.extension],
          ),
        ],
      );
      if (location == null) return null;
      if (!p.equals(location.path, path)) await File(path).copy(location.path);
      return switch (asset.format) {
        UpdateFormat.appImage => '已保存至 ${location.path}。请赋予执行权限后替换旧文件。',
        UpdateFormat.flatpak => '已保存至 ${location.path}。请使用系统软件中心更新。',
        _ => '已保存至 ${location.path}',
      };
    }
    final current = await target();
    if (current == null ||
        current.saveOnly ||
        current.arch != asset.target.arch ||
        !current.formats.contains(asset.format)) {
      throw const AppFailure(AppFailureKind.permission, '安装来源已改变，请重新检查更新');
    }
    switch (asset.format) {
      case UpdateFormat.apk:
        return _channel.invokeMethod<String>('install', path);
      case UpdateFormat.msix:
        // App Installer needs the native path, without a file URI round trip.
        try {
          if (await _channel.invokeMethod<bool>('openMsix', path) == true) {
            return '已打开应用安装程序，请按系统提示完成更新';
          }
        } on PlatformException catch (error) {
          if (error.code == 'untrusted') throw _untrusted;
          rethrow;
        }
      case UpdateFormat.exe:
      case UpdateFormat.msi:
        final trusted = await _channel.invokeMethod<bool>('verify', path);
        if (trusted != true) throw _untrusted;
        if (await launchUrl(
          Uri.file(path),
          mode: LaunchMode.externalApplication,
        )) {
          await ServicesBinding.instance.exitApplication(
            AppExitType.cancelable,
          );
          return '已打开安装程序，请按系统提示完成更新';
        }
      case UpdateFormat.dmg:
        final result = await Process.run('/usr/bin/open', [path]);
        if (result.exitCode == 0) return '请退出旧版，将 BiliSail 拖到“应用程序”文件夹并替换';
      case UpdateFormat.deb:
        if (await launchUrl(
          Uri.file(path),
          mode: LaunchMode.externalApplication,
        )) {
          return '请在系统软件安装器中确认更新';
        }
      case UpdateFormat.appImage:
      case UpdateFormat.flatpak:
        break;
    }
    throw const AppFailure(AppFailureKind.permission, '无法打开安装包，请另存后手动安装');
  }
}
