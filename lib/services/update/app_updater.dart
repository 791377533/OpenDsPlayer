import 'dart:io';

import 'package:dio/dio.dart';
import 'package:ds_player/common/constants.dart';
import 'package:ds_player/services/player/kernel_plugin.dart'
    show KernelPluginManager;
import 'package:ds_player/services/plugin_center.dart' show PluginCenter;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// 应用内自动更新（2026-12-06 用户需求）。
///
/// 数据源是本仓 GitHub Releases 的 latest 接口，不发自建版本服务：
/// - 版本号取 tag（v1.0.2.001），与 [Constants.releaseVersion] 做语义比较；
/// - Android 找 `DsPlayer-<ver>-arm64.apk`，下载到 app cache 后复用插件市场
///   已有的 FileProvider 安装通道（无静默安装，系统页点一次确认）；
/// - Windows 安装包是 7z 便携包、无法在运行中自替换，跳浏览器下载。
///
/// 网络错误一律静默：启动时检查不该打断正常使用，手动检查时由调用方提示。
abstract final class AppUpdater {
  static const String _repo = '791377533/OpenDsPlayer';
  static const String _api =
      'https://api.github.com/repos/$_repo/releases/latest';

  static final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 15),
    headers: const {
      'accept': 'application/vnd.github+json',
      'user-agent': 'DsPlayer-AppUpdater',
    },
  ));

  static bool _checking = false;
  static bool _promptedThisSession = false;
  static String? _lastError;

  /// 查一次最新版本；无更新 / 网络异常 / 找不到匹配平台资产时返回 null。
  static Future<AppRelease?> check() async {
    if (_checking) return null;
    _checking = true;
    _lastError = null;
    try {
      final res = await _dio.get<dynamic>(_api);
      final data = res.data;
      if (data is! Map) return null;
      final tag = data['tag_name']?.toString().trim() ?? '';
      final remote = tag.startsWith('v') ? tag.substring(1) : tag;
      if (remote.isEmpty) return null;
      // 仅当远端比当前发布版新才提示；同版重发不打扰用户。
      if (PluginCenter.compareVersions(remote, Constants.releaseVersion) <= 0) {
        return null;
      }
      final want = Platform.isAndroid
          ? 'DsPlayer-$remote-arm64.apk'
          : 'DsPlayer-$remote-windows-x64.7z';
      String? url;
      int? size;
      final assets = data['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is! Map || a['name'] != want) continue;
          url = a['browser_download_url']?.toString();
          final s = a['size'];
          size = s is int ? s : int.tryParse(s?.toString() ?? '');
          break;
        }
      }
      if (url == null || url.isEmpty) return null;
      return AppRelease(
        version: remote,
        url: url,
        sizeBytes: size,
        isApk: Platform.isAndroid,
        notes: data['body']?.toString().trim() ?? '',
      );
    } catch (e) {
      _lastError = e.toString();
      return null;
    } finally {
      _checking = false;
    }
  }

  /// 启动后静默检查一次，发现新版本弹窗；网络失败完全无感。
  static Future<void> checkOnStartup() async {
    await Future.delayed(const Duration(seconds: 10));
    if (_promptedThisSession || Get.context == null) return;
    final rel = await check();
    if (rel == null || Get.context == null) return;
    _promptedThisSession = true;
    await promptRelease(rel);
  }

  /// 手动「检查更新」入口：无论有无结果都给明确反馈。
  static Future<void> checkManually() async {
    SmartDialog.showLoading(msg: '检查更新中…');
    final rel = await check();
    SmartDialog.dismiss();
    if (rel == null) {
      final err = _lastError;
      SmartDialog.showToast(
        err == null ? '已是最新版本' : '检查失败：$err',
      );
      return;
    }
    await promptRelease(rel);
  }

  /// 展示更新对话框并执行下载/安装（或 Windows 跳下载页）。
  static Future<void> promptRelease(AppRelease rel) async {
    final ctx = Get.context;
    if (ctx == null) return;
    final size = rel.sizeBytes == null
        ? ''
        : '（${(rel.sizeBytes! / 1024 / 1024).toStringAsFixed(1)} MB）';
    // fork GetX 无 Get.dialog，与项目其它确认框一致走 showDialog + Get.back
    final ok = await showDialog<bool>(
      context: ctx,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text('发现新版本 v${rel.version}'),
        content: Text(
          '当前版本 v${Constants.releaseVersion}\n'
          '安装包大小 $size\n\n'
          '${rel.isApk ? '下载完成后会拉起系统安装器，按提示确认即可覆盖安装（数据保留）。' : 'Windows 为便携压缩包，将在浏览器中打开下载页。'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Get.back(result: true),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    if (!rel.isApk) {
      final url = Uri.parse(
        'https://github.com/$_repo/releases/tag/v${rel.version}',
      );
      try {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } catch (_) {
        SmartDialog.showToast('打开失败，请到 GitHub Releases 手动下载');
      }
      return;
    }

    SmartDialog.showLoading(msg: '正在下载更新包…');
    final err = await _downloadApk(rel);
    SmartDialog.dismiss();
    if (err != null) {
      SmartDialog.showToast(err);
      return;
    }
    final file = File('${(await getTemporaryDirectory()).path}/'
        'dsplayer-update-${rel.version}.apk');
    if (!await file.exists()) {
      SmartDialog.showToast('更新包丢失，请重试');
      return;
    }
    if (!await KernelPluginManager.canInstallUnknownApps()) {
      final opened = await KernelPluginManager.openUnknownAppSettings();
      SmartDialog.showToast(
        opened
            ? '请先允许本应用安装未知应用，再点检查更新重试'
            : '请在系统设置中允许本应用安装 APK',
      );
      return;
    }
    final installErr = await KernelPluginManager.installApkFromCache(file.path);
    if (installErr != null) {
      SmartDialog.showToast(installErr);
    }
  }

  /// APK 落 app cache（FileProvider 只共享该目录）；.part 中转防半截包。
  static Future<String?> _downloadApk(AppRelease rel) async {
    try {
      final tmp = await getTemporaryDirectory();
      final file = File('${tmp.path}/dsplayer-update-${rel.version}.apk');
      // 已完整下载过就直接复用，弱网重进不必再拉一遍
      if (await file.exists() &&
          (rel.sizeBytes == null || await file.length() == rel.sizeBytes)) {
        return null;
      }
      final part = File('${file.path}.part');
      if (await part.exists()) await part.delete();
      final res = await _dio.get<List<int>>(
        rel.url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 180),
          followRedirects: true,
        ),
        onReceiveProgress: (received, total) {
          if (total <= 0) return;
          final pct = (received * 100 / total).round();
          if (pct % 20 == 0 && pct != 0 && pct != 100) {
            SmartDialog.showLoading(msg: '正在下载更新包 $pct%');
          }
        },
      );
      final bytes = res.data;
      if (bytes == null || bytes.isEmpty) return '下载失败，请重试';
      await part.writeAsBytes(bytes, flush: true);
      if (rel.sizeBytes != null && bytes.length != rel.sizeBytes) {
        await part.delete();
        return '更新包不完整，请重试';
      }
      await part.rename(file.path);
      return null;
    } catch (e) {
      return '下载失败：$e';
    }
  }

}

/// 一次更新检查的结果。
class AppRelease {
  const AppRelease({
    required this.version,
    required this.url,
    required this.sizeBytes,
    required this.isApk,
    required this.notes,
  });

  /// 不含 v 前缀，例如 1.0.2.001
  final String version;
  final String url;
  final int? sizeBytes;
  final bool isApk;
  final String notes;
}
