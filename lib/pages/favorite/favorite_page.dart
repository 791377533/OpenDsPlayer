import 'dart:async' show unawaited;

import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/shell/shell_page.dart' show ShellController;
import 'package:ds_player/services/follow_update_service.dart';
import 'package:ds_player/services/webdav_sync_service.dart';
import 'package:ds_player/pages/common/scope_args.dart';
import 'package:ds_player/pages/common/list_search.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:ds_player/common/widgets/vod_card.dart'
    show VodCardLayout, vodCardLayoutFromPref;
import 'package:ds_player/common/widgets/vod_grid.dart';
import 'package:ds_player/pages/shared/vod_layout_sheet.dart';
import 'package:ds_player/pages/shared/vod_entry.dart';
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class FavoritePage extends StatefulWidget {
  const FavoritePage({super.key});

  @override
  State<FavoritePage> createState() => _FavoritePageState();
}

class _FavoritePageState extends State<FavoritePage>
    with ScopeArgsMixin, WidgetsBindingObserver {
  final FavoriteService service = Get.find<FavoriteService>();
  final FollowUpdateService follow = Get.find<FollowUpdateService>();
  final WebDavSyncService webdav = Get.find<WebDavSyncService>();
  Worker? _shellWorker;

  /// 页内搜索（2026-12-18）：顶栏放大镜展开输入框，按片名过滤本页列表。
  final TextEditingController _searchController = TextEditingController();
  final RxString _searchQuery = ''.obs;
  bool _searchOpen = false;

  @override
  String get scopeFullRoute => Routes.favorite;

  @override
  void initState() {
    super.initState();
    parseScopeArgs();
    WidgetsBinding.instance.addObserver(this);
    // 每次进入收藏页都跑一轮追更检测（打开即检测）；已开启自动同步且
    // 已配置 WebDAV 时顺带静默同步一次（失败不打扰用户）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runCheck();
      _autoSyncOnce();
    });
    // 收藏作为常驻 tab 不会重新 initState：切回该 tab 时同样检测 + 同步。
    if (Get.isRegistered<ShellController>()) {
      final shell = Get.find<ShellController>();
      _shellWorker = ever(shell.index, (i) {
        if (mounted && i == shell.favoriteTabIndex) {
          _runCheck();
          _autoSyncOnce();
        }
      });
    }
    UiActions.bindScope('fav', {
      'fav.layout': _pickLayout,
      'fav.view_all': viewAll,
      'fav.clear': _confirmClear,
      'fav.check_updates': () => unawaited(_runCheck()),
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shellWorker?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// 顶栏放大镜：展开/收起页内搜索框；收起时清空关键字。
  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchController.clear();
        _searchQuery.value = '';
      }
    });
  }

  /// AppBar bottom 的页内搜索栏：1.36 放大镜风格 + 清除按钮。
  PreferredSizeWidget _buildSearchBar() {
    return PreferredSize(
      preferredSize: const Size.fromHeight(52),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: TextField(
          controller: _searchController,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '搜索我的收藏（片名）',
            prefixIcon: const UiIcon(
              'search',
              size: 16,
              fallback: Icons.search,
            ),
            suffixIcon: IconButton(
              tooltip: '清除',
              icon: const UiIcon('close', size: 16, fallback: Icons.close),
              onPressed: () {
                _searchController.clear();
                _searchQuery.value = '';
              },
            ),
            isDense: true,
            border: const OutlineInputBorder(),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
          ),
          onChanged: (v) => _searchQuery.value = v,
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _runCheck();
  }

  Future<void> _runCheck({bool force = false}) => follow.checkAll(force: force);

  /// 自动同步：仅在设置里开启且已配置时执行，失败静默（手动按钮可重试）
  Future<void> _autoSyncOnce() async {
    if (!Pref.webdavAutoSync || !webdav.configured || webdav.syncing.value) {
      return;
    }
    try {
      await webdav.sync();
      if (mounted) unawaited(_runCheck(force: true));
    } catch (_) {
      // 静默：自动同步失败不弹 toast，避免每次打开收藏都被打扰
    }
  }

  /// 点击「WebDAV 同步」：未配置先弹设置，已配置直接双向同步
  Future<void> _doSync() async {
    if (webdav.syncing.value) return;
    if (!webdav.configured) {
      await _showWebDavConfig();
      return;
    }
    try {
      final result = await webdav.sync();
      SmartDialog.showToast(result.summary);
      await _runCheck(force: true);
    } on FormatException catch (e) {
      SmartDialog.showToast('同步失败：${e.message}');
    } catch (e) {
      SmartDialog.showToast('同步失败：$e');
    }
  }

  /// WebDAV 配置对话框：手机和电脑填同一地址 / 账号 / 远端文件名即可互通。
  /// 长按同步按钮可再次打开修改；「清除配置」会同时清掉同步水位。
  Future<void> _showWebDavConfig() async {
    final urlC = TextEditingController(text: Pref.webdavUrl);
    final userC = TextEditingController(text: Pref.webdavUser);
    final passC = TextEditingController(text: Pref.webdavPassword);
    final pathC = TextEditingController(
      text: Pref.webdavPath.trim().isEmpty
          ? WebDavSyncService.defaultPath
          : Pref.webdavPath,
    );
    var auto = Pref.webdavAutoSync;
    final last = webdav.lastSyncAt;
    final lastText = last == null ? '' : last.toString().substring(0, 16);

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
                  decoration: const InputDecoration(
                    labelText: '远端文件名',
                    hintText: WebDavSyncService.defaultPath,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '打开收藏时自动同步',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: auto,
                  onChanged: (v) => setState(() => auto = v),
                ),
                Text(
                  last == null
                      ? '手机和电脑填同一份配置，点同步即可双向合并收藏（新增/删除都会同步）。'
                      : '上次同步：$lastText\n两端填同一份配置，点同步即可双向合并收藏。',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          actions: [
            if (webdav.configured)
              TextButton(
                onPressed: () {
                  webdav.clearConfig();
                  Navigator.pop(ctx, false);
                  SmartDialog.showToast('已清除 WebDAV 配置');
                },
                child: const Text('清除配置'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('保存并同步'),
            ),
          ],
        ),
      ),
    );

    // dispose 后不能再读 text，先取值
    final url = urlC.text.trim();
    final user = userC.text.trim();
    final pass = passC.text;
    final path = pathC.text.trim();
    urlC.dispose();
    userC.dispose();
    passC.dispose();
    pathC.dispose();

    if (saved != true) {
      // 「清除配置」后 Obx 不依赖 configured，需要手动重建刷新图标
      if (mounted) setState(() {});
      return;
    }
    Pref.webdavUrl = url;
    Pref.webdavUser = user;
    Pref.webdavPassword = pass;
    Pref.webdavPath = path;
    Pref.webdavAutoSync = auto;
    if (mounted) setState(() {});
    if (url.isEmpty || user.isEmpty) {
      SmartDialog.showToast('请填写服务器地址和账号');
      return;
    }
    await _doSync();
  }

  /// 清空全部收藏（确认框 → service.clear）
  Future<void> _confirmClear() async {
    if (await confirmAction(
      context,
      content: '确定清空全部收藏？',
      confirmText: '清空',
    )) {
      await service.clear();
    }
  }

  /// 布局以 State 字段驱动（setState 必然刷新）；Pref 仅做持久化
  /// 页内布局 Rx：Obx 消费依赖读取，切布局自动重建（不再 forceAppUpdate）
  final Rx<VodCardLayout> _layout = vodCardLayoutFromPref(Pref.favCardLayout)
      .obs;

  /// 追更角标布局（2026-12-01 用户实截二次修正）：
  /// - 「新 N 集」只在新集数 > 0 时显示，放卡片**右上角**，蓝字白底；
  /// - 「当前源可播至 N 集 / 看到第 N 集」放卡片**图片下方右侧**
  ///   （外层 Column 的独立一行），不再叠在图片上遮住原卡文字；
  /// - 有更新时卡片本体仍换主色底 + 描边，与无更新项区分。
  Widget _decorateFollowCard(
    BuildContext context,
    Widget card,
    FollowInfo? info, {
    required bool isGrid,
  }) {
    if (info == null) return card;
    final cs = Theme.of(context).colorScheme;
    final updated = info.hasUpdate;
    final playableLabel = info.playable > 0
        ? '当前源可播至 ${info.playable} 集'
        : null;
    // 0 也要显示：用户明确要看到「看到哪一集」，未观看即第 0 集。
    final watchedLabel = '看到第 ${info.watched} 集';
    final newLabel = updated ? '新 ${info.newCount} 集' : null;

    Widget metaTag(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: updated ? cs.primary.withValues(alpha: 0.92) : Colors.black54,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10,
          height: 1.2,
          color: updated ? cs.onPrimary : Colors.white,
        ),
      ),
    );

    final decoratedCard = DecoratedBox(
      decoration: BoxDecoration(
        color: updated ? cs.primaryContainer.withValues(alpha: 0.55) : null,
        borderRadius: BorderRadius.circular(14),
        border: updated ? Border.all(color: cs.primary, width: 2) : null,
      ),
      child: Stack(
        children: [
          card,
          if (newLabel != null)
            Positioned(
              top: 6,
              right: 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: const [
                      BoxShadow(color: Color(0x33000000), blurRadius: 4),
                    ],
                  ),
                  child: Text(
                    newLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1677FF),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    // 竖排右对齐，窄网格卡片下不互相挤压/省略
    final meta = Padding(
      padding: const EdgeInsets.only(top: 3, right: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (playableLabel != null) metaTag(playableLabel),
          const SizedBox(height: 2),
          metaTag(watchedLabel),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Column(
        // 网格卡片内部用 Expanded 撑满单元，外层必须用 max + 有界高度，
        // 否则 mainAxisSize.min 给松散约束 ⇒ 图片 Expanded 塌成 0（实截）
        mainAxisSize: isGrid ? MainAxisSize.max : MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isGrid) Expanded(child: decoratedCard) else decoratedCard,
          meta,
        ],
      ),
    );
  }

  Future<void> _pickLayout() async {
    final picked = await showVodLayoutPicker<VodCardLayout>(
      context,
      current: _layout.value,
    );
    if (picked == null || picked == _layout.value) return;
    _layout.value = picked;
    Pref.setFavCardLayout(picked.name);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Text(scopeFiltered ? '我的收藏 · $scopeLabel' : '我的收藏'),
        bottom: _searchOpen ? _buildSearchBar() : scopeBar(context),
        actions: [
          IconButton(
            tooltip: _searchOpen ? '关闭搜索' : '搜索收藏',
            icon: UiIcon(
              _searchOpen ? 'close' : 'search',
              size: 20,
              fallback: _searchOpen ? Icons.close : Icons.search,
            ),
            onPressed: _toggleSearch,
          ),
          Obx(
            () => TextButton(
              onPressed: follow.checking.value
                  ? null
                  : () => unawaited(_runCheck(force: true)),
              child: Text(
                follow.checking.value ? '检测中' : '点击更新',
                style: const TextStyle(
                  color: Color(0xFFE53935),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          // WebDAV 同步：点一下双向同步（未配置则弹设置），长按改设置
          GestureDetector(
            onLongPress: () => unawaited(_showWebDavConfig()),
            child: Obx(
              () => IconButton(
                tooltip: webdav.configured
                    ? 'WebDAV 同步（长按修改设置）'
                    : 'WebDAV 同步设置',
                icon: webdav.syncing.value
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        webdav.configured
                            ? Icons.cloud_outlined
                            : Icons.cloud_off_outlined,
                        size: 20,
                      ),
                onPressed: webdav.syncing.value
                    ? null
                    : () => unawaited(_doSync()),
              ),
            ),
          ),
          IconButton(
            tooltip: '布局',
            icon: const UiIcon(
              'grid_view',
              size: 20,
              fallback: Icons.grid_view_outlined,
            ),
            onPressed: _pickLayout,
          ),
          // 清空按钮仅全量态显示：过滤态下语义歧义（清全部还是清范围）
          // 且易误删范围外收藏——隐藏是最不破坏现状的裁决。
          // ⚠️ 必须先读 Rx 再判 scopeFiltered：&& 短路会让过滤态的 Obx
          // 零依赖 → GetX improper use 红条盖 AppBar（2026-10-03 实锤）
          Obx(
            () {
              // ignore: invalid_use_of_protected_member
              final hasItems = service.favorites.value.isNotEmpty;
              if (scopeFiltered || !hasItems) return const SizedBox.shrink();
              return IconButton(
                tooltip: '清空收藏',
                icon: const UiIcon(
                  'delete',
                  size: 20,
                  fallback: Icons.delete_outline,
                ),
                onPressed: _confirmClear,
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Obx(() {
          // 必须经 .value 读取：RxMap 的 entries/isNotEmpty 等 MapMixin 成员
          // 不经 value getter 拦截，Obx 不注册依赖——删除后 refresh() 无人
          // 接收，列表不刷新（「删两次才生效」实锤根因）
          // 有更新（当前源可播 > 看到）置顶，再按待看集数降序，最后按收藏时间。
          final scoped =
              filterByScope(
                // ignore: invalid_use_of_protected_member
                service.favorites.value.entries.toList(),
              )..sort((a, b) {
                final ia = follow.info(a.key);
                final ib = follow.info(b.key);
                final ua = (ia?.hasUpdate ?? false) ? 1 : 0;
                final ub = (ib?.hasUpdate ?? false) ? 1 : 0;
                if (ua != ub) return ub - ua;
                final na = ia?.newCount ?? 0;
                final nb = ib?.newCount ?? 0;
                if (na != nb) return nb - na;
                return ((b.value['time'] as int?) ?? 0).compareTo(
                  (a.value['time'] as int?) ?? 0,
                );
              });
          // 页内搜索：读取 _searchQuery 注册依赖，输入即时过滤片名
          final entries = filterEntriesByQuery(scoped, _searchQuery.value);
          if (entries.isEmpty) {
            final query = _searchQuery.value.trim();
            if (query.isNotEmpty) {
              return EmptyState('未找到匹配「$query」的收藏');
            }
            // 过滤态空态差异化（§五）：范围内无收藏是预期行为，小说/漫画源
            // 的收藏走书架体系，追加引导文案
            if (scopeFiltered) {
              return EmptyState(
                scopeHasNovelOrComic ? '该范围内暂无收藏\n小说/漫画的收藏可在书架查看' : '该范围内暂无收藏',
              );
            }
            return const EmptyState('暂无收藏');
          }
          final layout = _layout.value;
          final width = MediaQuery.sizeOf(context).width;
          final isGrid =
              layout == VodCardLayout.grid ||
              layout == VodCardLayout.posterLarge ||
              layout == VodCardLayout.still;

          Widget entryCard(Map item, String entryKey) {
            final site = SiteController.to.byKey(
              (item['site'] is Map ? item['site']['key']?.toString() : null) ??
                  '',
            );
            final time = DateTime.fromMillisecondsSinceEpoch(
              item['time'] as int? ?? 0,
            );
            final sourceName = site?.name ?? '源已删除';
            final vod = T4Vod(
              vodId: item['vodId']?.toString() ?? '',
              vodName: item['vodName']?.toString() ?? '',
              vodPic: item['vodPic']?.toString() ?? '',
              vodRemarks: item['vodRemarks']?.toString() ?? '',
            );
            void open() {
              if (site == null) {
                SmartDialog.showToast('原源已删除，无法打开');
                return;
              }
              // 搜索页/收藏页现状丢弃 action 信号：传空闭包保持现状
              // （docs/t4/FOLDER-DESIGN.md §3.2）。folder 分支是防御性代码
              // （收藏只可能来自详情页，folder 到不了详情），openVod 统一后无害
              openVod(context, site, vod, onAction: (_) {});
            }

            final subtitle =
                '$sourceName${vod.vodRemarks.isNotEmpty ? ' · ${vod.vodRemarks}' : ''}'
                ' · ${time.month}/${time.day}';
            // 长按删除（与历史页统一）：走卡片内建通道（OK 长按/触摸长按
            // 同源，2026-10-07 焦点审计——外层裸 GD 的长按遥控不可达）
            final card = isGrid
                ? vodGridCardOf(
                    layout,
                    vod,
                    onTap: (_) => open(),
                    subtitle: sourceName,
                    onLongPress: () => service.remove(entryKey),
                  )
                : vodListCardOf(
                    layout,
                    vod,
                    onTap: (_) => open(),
                    subtitle: subtitle,
                    onLongPress: () => service.remove(entryKey),
                  );
            return _decorateFollowCard(
              context,
              card,
              follow.info(entryKey),
              isGrid: isGrid,
            );
          }

          // 卡片按剧集身份复用（entryKey=siteKey:vodId）：追更检测完成后
          // 列表按 hasUpdate 重排，无 key 时 element 按位置复用，T4Image
          // 的异步加载状态会挂到另一部剧上 → 剧名与封面错位（电脑端串图）
          return isGrid
              ? GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: vodLayoutDelegate(
                    layout,
                    width,
                    padding: const EdgeInsets.all(8),
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) => KeyedSubtree(
                    key: ValueKey(entries[i].key),
                    child: entryCard(entries[i].value, entries[i].key),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) => KeyedSubtree(
                    key: ValueKey(entries[i].key),
                    child: entryCard(entries[i].value, entries[i].key),
                  ),
                );
        }),
      ),
    );
  }
}
