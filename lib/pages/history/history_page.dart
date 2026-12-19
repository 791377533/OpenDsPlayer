import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/common/widgets/confirm.dart';
import 'package:ds_player/pages/common/scope_args.dart';
import 'package:ds_player/pages/common/list_search.dart';
import 'package:ds_player/common/widgets/states.dart';
import 'package:ds_player/common/widgets/ui_icon.dart';
import 'package:ds_player/common/widgets/vod_grid.dart';
import 'package:ds_player/pages/shared/vod_layout_sheet.dart';
import 'package:ds_player/utils/duration_utils.dart';
import 'package:ds_player/common/widgets/vod_card.dart'
    show VodCardLayout, vodCardLayoutFromPref;
import 'package:ds_player/pages/detail/detail_controller.dart' show DetailArgs;
import 'package:ds_player/router/app_pages.dart';
import 'package:ds_player/services/history_service.dart';
import 'package:ds_player/services/site/site_service.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> with ScopeArgsMixin {
  final HistoryService service = Get.find<HistoryService>();

  /// 页内搜索（2026-12-18）：顶栏放大镜展开输入框，按片名过滤本页列表。
  final TextEditingController _searchController = TextEditingController();
  final RxString _searchQuery = ''.obs;
  bool _searchOpen = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  String get scopeFullRoute => Routes.history;

  @override
  void initState() {
    super.initState();
    parseScopeArgs();
    UiActions.bindScope('history', {
      'history.layout': _pickLayout,
      'history.view_all': viewAll,
      'history.clear': _confirmClear,
    });
  }

  /// 清空全部历史（确认框 → service.clear，同收藏页）
  Future<void> _confirmClear() async {
    if (await confirmAction(
      context,
      content: '确定清空全部观看历史？',
      confirmText: '清空',
    )) {
      await service.clear();
    }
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
            hintText: '搜索观看历史（片名）',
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

  /// 布局以 State 字段驱动（setState 必然刷新）；Pref 仅做持久化。
  /// 依赖「build 内读 Pref + setState」的组合在 Obx 页面上实测不即时刷新
  /// 页内布局 Rx：Obx 消费依赖读取，切布局自动重建（不再 forceAppUpdate）
  final Rx<VodCardLayout> _layout = vodCardLayoutFromPref(
    Pref.historyCardLayout,
  ).obs;

  Future<void> _pickLayout() async {
    final picked = await showVodLayoutPicker<VodCardLayout>(
      context,
      current: _layout.value,
    );
    if (picked == null || picked == _layout.value) return;
    _layout.value = picked;
    Pref.setHistoryCardLayout(picked.name);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Text(scopeFiltered ? '观看历史 · $scopeLabel' : '观看历史'),
        bottom: _searchOpen ? _buildSearchBar() : scopeBar(context),
        actions: [
          IconButton(
            tooltip: _searchOpen ? '关闭搜索' : '搜索历史',
            icon: UiIcon(
              _searchOpen ? 'close' : 'search',
              size: 20,
              fallback: _searchOpen ? Icons.close : Icons.search,
            ),
            onPressed: _toggleSearch,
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
          // 清空按钮仅全量态显示（语义同收藏页裁决）。
          // ⚠️ 必须先读 Rx 再判 scopeFiltered：&& 短路会让过滤态的 Obx
          // 零依赖 → GetX improper use 红条盖 AppBar（2026-10-03 实锤）
          Obx(
            () {
              // ignore: invalid_use_of_protected_member
              final hasItems = service.histories.value.isNotEmpty;
              if (scopeFiltered || !hasItems) return const SizedBox.shrink();
              return IconButton(
                tooltip: '清空历史',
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
          // 页内搜索：读取 _searchQuery 注册依赖，输入即时过滤片名
          final query = _searchQuery.value;
          final scoped = filterByScope(service.sortedEntries);
          final entries = filterEntriesByQuery(scoped, query);
          if (entries.isEmpty) {
            // 页内搜索无结果：与「暂无记录」区分，提示用户换个关键字
            if (query.trim().isNotEmpty) {
              return EmptyState('未找到匹配「${query.trim()}」的观看记录');
            }
            // 过滤态空态差异化（同收藏页；历史含阅读进度，小说 tab 天然覆盖）
            if (scopeFiltered) {
              return EmptyState(
                scopeHasNovelOrComic
                    ? '该范围内暂无观看记录\n小说/漫画内容的历史与阅读进度在书架'
                    : '该范围内暂无观看记录',
              );
            }
            return const EmptyState('暂无观看记录');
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
            final eps = item['episodeIndex'] as int? ?? 0;
            final position = item['position'] as int? ?? 0;
            final duration = item['duration'] as int? ?? 0;
            final time = DateTime.fromMillisecondsSinceEpoch(
              item['time'] as int? ?? 0,
            );
            final progress = duration > 0
                ? (position / duration).clamp(0.0, 1.0)
                : 0.0;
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
              Get.toNamed(
                Routes.detail,
                arguments: DetailArgs(siteKey: site.key, vod: vod),
              );
            }

            // 进度呈现（Q2 裁决）：列表类 = 卡下细进度条；网格类 = 封面左上
            // 角进度胶囊。删除交互（Q3 裁决）：统一长按删除（OK 长按/触摸
            // 长按同源，2026-10-07 焦点审计——外层裸 GD 的长按遥控不可达）
            final card = isGrid
                ? Stack(
                    children: [
                      vodGridCardOf(
                        layout,
                        vod,
                        onTap: (_) => open(),
                        subtitle: '$sourceName · 第${eps + 1}集',
                        onLongPress: () => service.remove(entryKey),
                      ),
                      Positioned(
                        left: 4,
                        top: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'EP${eps + 1}'
                            '${progress > 0 ? ' · ${(progress * 100).round()}%' : ''}',
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    // ListView 无界高度里必须 min，否则撑满视口把进度条
                    // 推到每屏底部
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      vodListCardOf(
                        layout,
                        vod,
                        onTap: (_) => open(),
                        subtitle:
                            '$sourceName · 第${eps + 1}集 · ${DurationUtils.formatClock(Duration(seconds: position))}'
                            ' · ${time.month}/${time.day}',
                        onLongPress: () => service.remove(entryKey),
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          color: cs.primary,
                          backgroundColor: cs.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  );
            return card;
          }

          // 卡片按剧集身份复用（entryKey=siteKey:vodId）：记录更新/删除后
          // 列表重排，无 key 时 element 按位置复用，T4Image 异步加载状态
          // 挂到别的剧上会导致封面与剧名错位（电脑端串图）
          Widget list = isGrid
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
          return list;
        }),
      ),
    );
  }
}
