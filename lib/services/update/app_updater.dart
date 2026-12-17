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

/// 应用内自动更新（2026-12-06 用户需求，2026-12-17 加 gh-proxy 加速 + 进度条）。
///
/// 数据源是本仓 GitHub Releases 的 latest 接口，不发自建版本服务：
/// - 版本号取 tag（v1.0.2.001），与 [Constants.releaseVersion] 做语义比较；
/// - **国内直连 api.github.com / github.com 常不可达**：所有 GitHub 请求先走
///   `https://gh-proxy.com/` 前缀加速，失败再回落直连（[_getWithFallback]）；
/// - Android 找 `DsPlayer-<ver>-arm64.apk`，下载到 app cache 后复用插件市场
///   已有的 FileProvider 安装通道（无静默安装，系统页点一次确认）；
/// - Windows 便携 7z 无法在运行中自替换：下载到「下载」目录并给出进度条，
///   完成后尝试打开文件所在位置，用户自行解压覆盖。
///
/// 网络错误一律静默：启动时检查不该打断正常使用，手动检查时由调用方提示。
abstract final class AppUpdater {
  static const String _repo = '791377533/OpenDsPlayer';
  static const String _api =
      'https://api.github.com/repos/$_repo/releases/latest';

  /// GitHub 下载加速前缀（用户明确要求：直连更新不了）。
  static const String _proxy = 'https://gh-proxy.com/';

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

  /// 给 GitHub URL 套加速前缀；已是其它域名原样返回。
  static String _accelerated(String url) {
    if (url.startsWith('https://github.com/') ||
        url.startsWith('https://api.github.com/') ||
        url.startsWith('https://objects.githubusercontent.com/') ||
        url.startsWith('https://raw.githubusercontent.com/')) {
      return '$_proxy$url';
    }
    return url;
  }

  /// 同内容多个候选 URL 依次尝试，首个成功即返回 data；全失败抛最后一个异常。
  static Future<dynamic> _getWithFallback(
    List<String> urls, {
    Options? options,
    ProgressCallback? onProgress,
  }) async {
    Object? lastErr;
    for (final url in urls) {
      try {
        return (await _dio.get<dynamic>(
          url,
          options: options,
          onReceiveProgress: onProgress,
        )).data;
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? '所有更新源均不可达';
  }

  /// 查一次最新版本；无更新 / 网络异常 / 找不到匹配平台资产时返回 null。
  static Future<AppRelease?> check() async {
    if (_checking) return null;
    _checking = true;
    _lastError = null;
    try {
      // 加速优先，直连兜底
      final data = await _getWithFallback([_accelerated(_api), _api]);
      if (data is! Map) return null;
      final tag = data['tag_name']?.toString().trim() ?? '';
      final remote = tag.startsWith('v') ? tag.substring(1) : tag;
      if (remote.isEmpty) return null;
      // 仅当远端比当前发布版新才提示；同版重发不打扰用户。
      if (PluginCenter.compareVersions(remote, Constants.releaseVersion) <= 0) {
        return null;
      }
      final assetName = Platform.isAndroid
          ? 'DsPlayer-$remote-arm64.apk'
          : 'DsPlayer-$remote-windows-x64.7z';
      String? url;
      int? size;
      final assets = data['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is! Map || a['name'] != assetName) continue;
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
        assetName: assetName,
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

  /// 展示更新对话框并执行下载/安装（或 Windows 下载到「下载」目录）。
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
          '${rel.isApk ? '下载完成后会拉起系统安装器，按提示确认即可覆盖安装（数据保留）。' : '便携压缩包下载到「下载」目录，完成后可解压覆盖旧版。'}',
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
    if (ok != true || Get.context == null) return;

    // 统一进度弹层：数字百分比 + 线性进度条
    final progress = ValueNotifier<double>(0);
    BuildContext? dialogCtx;
    final dialogFuture = showDialog<void>(
      context: Get.context!,
      barrierDismissible: false,
      builder: (c) {
        dialogCtx = c;
        return _UpdateProgressDialog(
          progress: progress,
          version: rel.version,
          isApk: rel.isApk,
        );
      },
    );
    String? err;
    try {
      err = rel.isApk
          ? await _downloadFile(rel, progress, toCache: true)
          : await _downloadFile(rel, progress, toCache: false);
    } finally {
      final dc = dialogCtx;
      if (dc != null && dc.mounted) {
        Navigator.of(dc, rootNavigator: true).pop();
      }
      await dialogFuture;
    }
    if (err != null) {
      SmartDialog.showToast(err);
      return;
    }

    final outDir = rel.isApk
        ? await getTemporaryDirectory()
        : (await getDownloadsDirectory() ?? await getTemporaryDirectory());
    final file = File(
        '${outDir.path}${Platform.pathSeparator}${rel.assetName}');
    if (!file.existsSync()) {
      SmartDialog.showToast('更新包丢失，请重试');
      return;
    }

    if (rel.isApk) {
      if (!await KernelPluginManager.canInstallUnknownApps()) {
        final opened = await KernelPluginManager.openUnknownAppSettings();
        SmartDialog.showToast(
          opened
              ? '请先允许本应用安装未知应用，再点检查更新重试'
              : '请在系统设置中允许本应用安装 APK',
        );
        return;
      }
      final installErr =
          await KernelPluginManager.installApkFromCache(file.path);
      if (installErr != null) SmartDialog.showToast(installErr);
      return;
    }

    // Windows：打开所在文件夹；失败则给出路径，用户自行解压覆盖
    SmartDialog.showToast('已下载到：${file.path}');
    try {
      await launchUrl(Uri.file(outDir.path),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      SmartDialog.showToast('请手动打开：${file.path}');
    }
  }

  /// 下载安装包/压缩包，进度写入 [progress]（0~1）。.part 中转防半截包。
  /// 加速地址优先、直连兜底；体积校验防止 gh-proxy 返回错误页。
  static Future<String?> _downloadFile(
    AppRelease rel,
    ValueNotifier<double> progress, {
    required bool toCache,
  }) async {
    try {
      final dir = toCache
          ? await getTemporaryDirectory()
          : (await getDownloadsDirectory() ?? await getTemporaryDirectory());
      final file = File(
          '${dir.path}${Platform.pathSeparator}${rel.assetName}');
      // 已完整下载过就直接复用，弱网重进不必再拉一遍
      if (file.existsSync() &&
          (rel.sizeBytes == null || file.lengthSync() == rel.sizeBytes)) {
        progress.value = 1;
        return null;
      }
      final part = File('${file.path}.part');
      if (part.existsSync()) part.deleteSync();

      final opts = Options(
        responseType: ResponseType.bytes,
        receiveTimeout: const Duration(seconds: 300),
        followRedirects: true,
      );
      void onProgress(int received, int total) {
        final denom = total > 0
            ? total
            : (rel.sizeBytes != null && rel.sizeBytes! > 0
                ? rel.sizeBytes!
                : -1);
        if (denom > 0) progress.value = (received / denom).clamp(0.0, 1.0);
      }

      final bytes = await _getWithFallback(
        [_accelerated(rel.url), rel.url],
        options: opts,
        onProgress: onProgress,
      ) as List<int>?;
      if (bytes == null || bytes.isEmpty) return '下载失败，请重试';
      progress.value = 1;
      await part.writeAsBytes(bytes, flush: true);
      if (rel.sizeBytes != null && bytes.length != rel.sizeBytes) {
        part.deleteSync();
        return '更新包不完整（${bytes.length}/${rel.sizeBytes}），请重试';
      }
      await part.rename(file.path);
      return null;
    } catch (e) {
      return '下载失败：$e';
    }
  }
}

/// 更新下载进度弹层：线性进度条 + 数字百分比。
class _UpdateProgressDialog extends StatelessWidget {
  const _UpdateProgressDialog({
    required this.progress,
    required this.version,
    required this.isApk,
  });

  final ValueNotifier<double> progress;
  final String version;
  final bool isApk;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('正在下载 v$version'),
      content: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (_, v, _) {
          final pct = (v * 100).round().clamp(0, 100);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: v > 0 ? v : null, minHeight: 8),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isApk ? '下载安装包…' : '下载便携压缩包…',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  Text(
                    '$pct%',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 一次更新检查的结果。
class AppRelease {
  const AppRelease({
    required this.version,
    required this.url,
    required this.assetName,
    required this.sizeBytes,
    required this.isApk,
    required this.notes,
  });

  /// 不含 v 前缀，例如 1.0.2.001
  final String version;
  final String url;

  /// 资产文件名（下载落盘用），如 DsPlayer-x-arm64.apk
  final String assetName;
  final int? sizeBytes;
  final bool isApk;
  final String notes;
}