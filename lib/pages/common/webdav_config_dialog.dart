/// WebDAV 同步配置对话框（收藏页 / Python 爬虫源页共用，2026-12-22）。
///
/// 两页共用同一份 WebDAV 服务器地址 / 账号 / 密码，但各自使用独立的
/// 远端文件名与同步水位，因此「同步 py 源」绝不会动收藏和历史。
/// 点击云同步图标 = 立即同步；长按云同步图标 = 打开本弹窗修改配置。
library;

import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// 弹窗结果：null=取消；[cleared]=点了「清除配置」；否则为待保存的配置。
class WebDavConfigResult {
  const WebDavConfigResult({
    required this.url,
    required this.user,
    required this.password,
    required this.path,
    required this.autoSync,
  });

  final String url;
  final String user;
  final String password;
  final String path;
  final bool autoSync;
}

/// 打开 WebDAV 配置弹窗；调用方负责把返回值写入所属 scope 的 Pref 并同步。
/// [onClearConfig] 由调用方传入（清掉所有 WebDAV 配置与两端水位）。
Future<WebDavConfigResult?> showWebDavConfigDialog(
  BuildContext context, {
  required String defaultRemotePath,
  required String scopeLabel,
  String? remotePath,
  bool autoSync = false,
  DateTime? lastSyncAt,
  required VoidCallback onClearConfig,
}) async {
  final urlC = TextEditingController(text: Pref.webdavUrl);
  final userC = TextEditingController(text: Pref.webdavUser);
  final passC = TextEditingController(text: Pref.webdavPassword);
  final pathC = TextEditingController(
    text: (remotePath ?? '').trim().isEmpty
        ? defaultRemotePath
        : remotePath!.trim(),
  );
  var auto = autoSync;
  final last = lastSyncAt;
  final lastText = last == null ? '' : last.toString().substring(0, 16);
  final configured =
      Pref.webdavUrl.trim().isNotEmpty && Pref.webdavUser.trim().isNotEmpty;

  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('WebDAV 同步设置'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: urlC,
                decoration: const InputDecoration(
                  labelText: '服务器地址',
                  hintText: 'https://dav.jianguoyun.com/dav/',
                ),
              ),
              TextField(
                controller: userC,
                decoration: const InputDecoration(labelText: '账号'),
              ),
              TextField(
                controller: passC,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '密码 / 应用专用密码',
                ),
              ),
              TextField(
                controller: pathC,
                decoration: InputDecoration(
                  labelText: '远端文件名（$scopeLabel）',
                  hintText: defaultRemotePath,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '打开本页时自动同步（$scopeLabel）',
                  style: const TextStyle(fontSize: 13),
                ),
                value: auto,
                onChanged: (v) => setState(() => auto = v),
              ),
              Text(
                last == null
                    ? '手机和电脑填同一份配置，点同步即可双向合并$scopeLabel'
                          '（新增/删除都会同步）。'
                    : '上次同步：$lastText\n两端填同一份配置，点同步即可双向合并$scopeLabel。',
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          if (configured)
            TextButton(
              onPressed: () {
                onClearConfig();
                Navigator.pop(ctx, false);
              },
              child: const Text('清除配置'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存并同步'),
          ),
        ],
      ),
    ),
  );

  // dispose 后不能再读 text，先取值
  final result = WebDavConfigResult(
    url: urlC.text.trim(),
    user: userC.text.trim(),
    password: passC.text,
    path: pathC.text.trim(),
    autoSync: auto,
  );
  urlC.dispose();
  userC.dispose();
  passC.dispose();
  pathC.dispose();

  return saved == true ? result : null;
}
