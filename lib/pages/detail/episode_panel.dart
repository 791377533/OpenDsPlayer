import 'package:ds_player/pages/common/focus/tv_slider.dart';
import 'package:ds_player/common/t4_image.dart';
import 'package:ds_player/models/t4/t4.dart';
import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:ds_player/common/widgets/app_sheet.dart';
import 'package:ds_player/common/widgets/pill_button.dart';
import 'package:ds_player/pages/detail/binge_mode.dart' show bingeSubtitle;
import 'package:ds_player/utils/app_background.dart';
import 'package:ds_player/utils/app_colors.dart';
import 'package:ds_player/utils/vod_name_text.dart';
import 'package:ds_player/utils/wide_layout.dart';
import 'package:ds_player/pages/detail/detail_controller.dart';
import 'package:ds_player/services/automation/ui_actions.dart';
import 'package:ds_player/utils/platform_utils.dart';
import 'package:ds_player/utils/storage_pref.dart';
// material_ui fork 的 Theme 是独立 InheritedWidget：这里若 import
// flutter/material，Theme.of 拿不到主题 → 回落 M3 默认紫（选集格紫色的根因）
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

/// 选集面板（docs/ui/UI-DESIGN.md §一.4）：
/// 线路胶囊 + 长剧集 50/组分页 + 正/倒序 + 定位当前集。
class EpisodeGrid extends StatefulWidget {
  const EpisodeGrid({
    super.key,
    required this.episodes,
    required this.currentIndex,
    required this.onSelected,
    this.lines,
    this.currentLine,
    this.onLineChanged,
    this.orderReversed = false,
    this.onToggleOrder,
    this.cachedIndices = const <int>{},
  });

  final List<T4Episode> episodes;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final List<T4PlayLine>? lines;
  final int? currentLine;
  final ValueChanged<int>? onLineChanged;

  /// 已缓存未播的集索引（短剧预载命中），选集格标绿
  final Set<int> cachedIndices;

  /// 选集列表「显示」顺序（宿主 controller 持有）：仅翻本列表排版，
  /// 不影响播放方向。playPrev / playNext / 自动连播恒按集号由小到大，
  /// 列表倒了播放仍递增（2026-12-01 用户拍板）。
  final bool orderReversed;
  final VoidCallback? onToggleOrder;

  @override
  State<EpisodeGrid> createState() => _EpisodeGridState();
}

/// 选集分页大小（弹层/详情两形态共用，P3-3 上提）
const int kEpisodePageSize = 50;

/// 把「123 跳集」输入的集数（1-based 显示值）解析为 0-based 索引。
/// 空/非数字/超出 1..total 一律判非法返回 null（纯函数，单测锚定）。
int? parseEpisodeJumpInput(String raw, int total) {
  final n = int.tryParse(raw.trim());
  if (n == null || n < 1 || n > total) return null;
  return n - 1;
}

/// 跨 State 生命周期的 123 跳集信号。
///
/// 2026-12-08 真机复现：手机输入集数时键盘弹起 → 竖屏详情页 LayoutBuilder
/// 高度跌破 320 → 布局分支切换 → EpisodeBoard 被 dispose 重建。弹窗 await
/// 回来时旧 State 已 mounted=false，跳集被 mounted 保护吞掉，表现「弹窗
/// 消失但选集页不动」。播放器内选集面板无此布局切换，故一直正常。
/// 信号放在全局，新 State 首帧即可消费，走的仍是「定位当前」同一条 _pinTo。
class EpisodeJumpController extends GetxController {
  static EpisodeJumpController get to =>
      Get.isRegistered<EpisodeJumpController>()
          ? Get.find()
          : Get.put(EpisodeJumpController());

  final _serial = 0.obs;
  int get serial => _serial.value;

  /// 目标索引 + 校验字段：避免跨剧集/跨线路残留信号误跳
  int index = -1;
  int total = -1;
  int? lineKey;
  DateTime issuedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 信号有效期：只覆盖「键盘弹起→页面重建→弹窗提交」这几秒
  bool get isFresh => DateTime.now().difference(issuedAt).inSeconds <= 10;

  /// 一次性消费：消费后清除，避免下次进详情页首帧误跳到上次目标
  bool _consumed = true;

  void request({
    required int idx,
    required int total,
    int? lineKey,
  }) {
    index = idx;
    this.total = total;
    this.lineKey = lineKey;
    issuedAt = DateTime.now();
    _consumed = false;
    _serial.value++;
  }

  /// 取出并消费信号；剧集总数/线路不符或已过期时忽略且不清除。
  int? take({required int total, required int? lineKey}) {
    if (_consumed || !isFresh) return null;
    if (this.total != total || this.lineKey != lineKey) return null;
    if (index < 0 || index >= total) return null;
    _consumed = true;
    return index;
  }
}

/// 「123」跳集弹窗：输入集数后返回 0-based 索引，取消/非法返回 null。
/// fork getx 无通用 dialog，走 showDialog + Navigator.pop。
Future<int?> showEpisodeJumpDialog(
  BuildContext context,
  int total, {
  int? lineKey,
}) {
  final ctrl = TextEditingController();
  // 防重复提交：手机键盘「完成」触发 onSubmitted 后又点「定位」会二次 pop，
  // 第二次 Navigator.of 拿到已失效 context → release 下 `navigator!` 抛
  // "Null check operator used on a null value"（2026-12-08 真机日志实锤）。
  var submitted = false;
  // 必须用 dialog 自身的 context pop：外部 context（尤其 rootNavigator）
  // 可能不在 dialog 所在的 Navigator 栈上，导致「定位」点了没反应、弹窗不消失。
  // 用 maybeOf 而非 of：context 在退出动画期失效时静默返回，不再抛空检查。
  void submit(BuildContext dialogContext) {
    if (submitted) return;
    final idx = parseEpisodeJumpInput(ctrl.text, total);
    if (idx == null) return;
    submitted = true;
    // 同步写跨 State 信号： keyboard 弹起重建页面的情况下，await 回来的
    // 旧 State 已 mounted=false，只有新 State 能通过这条信号完成跳集。
    EpisodeJumpController.to.request(
      idx: idx,
      total: total,
      lineKey: lineKey,
    );
    Navigator.maybeOf(dialogContext)?.pop(idx);
  }

  // 勿 dispose ctrl：showDialog future 在 pop 即完成（不等退出动画），
  // 动画期 TextField 仍持引用，拆树 removeListener 撞 disposed 断言（同浏览器页）
  return showDialog<int>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('跳转到集数'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => submit(dialogContext),
        decoration: InputDecoration(
          hintText: '输入 1-$total 之间的集数',
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.maybeOf(dialogContext)?.pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => submit(dialogContext),
          child: const Text('定位'),
        ),
      ],
    ),
  );
}

/// 选集工具行（弹层 EpisodeGrid / 详情 EpisodeBoard 两形态共用，P3-3 上提）：
/// 分页 chips + 定位当前集 + 123 跳集 + 正/倒序 + 布局设置入口。差异由参数
/// 注入——弹层 chips 高 32、按钮默认规格；详情 chips 高 28、按钮 zero-padding
/// 紧凑规格（紧凑态还原 Board 原视觉，非紧凑态还原 Grid 原视觉）。
Widget episodeToolbar(
  BuildContext context, {
  required int groupCount,
  required int pageGroup,
  required int total,
  required ValueChanged<int> onPageChanged,
  required bool orderReversed,
  required VoidCallback? onToggleOrder,
  required int columns,
  required double chipsHeight,
  bool compactButtons = false,
  int? currentLine,
  VoidCallback? onLocateCurrent,
  ValueChanged<int>? onJumpToEpisode,
}) {
  final groups = List<int>.generate(groupCount, (i) => i);
  final btnPadding = compactButtons ? EdgeInsets.zero : null;
  final btnConstraints = compactButtons
      ? const BoxConstraints(minWidth: 36, minHeight: 32)
      : null;
  return Row(
    children: [
      if (groupCount > 1)
        Expanded(
          child: SizedBox(
            height: chipsHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => Center(
                child: PillButton(
                  '${i * kEpisodePageSize + 1}-'
                  '${((i + 1) * kEpisodePageSize).clamp(0, total)}',
                  selected: pageGroup == i,
                  onTap: () => onPageChanged(i),
                ),
              ),
            ),
          ),
        )
      else
        const Spacer(),
      // 定位当前集 / 123 跳集（红色文字按钮，2026-12-08 用户需求）
      // 放在 chips 之后、排序之前；紧凑态（详情页）沿用零 padding 规格。
      // 2026-12-08 二次反馈：「定位当前」简化为「定位」，两钮之间留空隙避免挨太近。
      if (onLocateCurrent != null)
        TextButton(
          onPressed: onLocateCurrent,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.danger,
            padding: btnPadding,
            minimumSize: btnConstraints == null ? null : const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('定位', style: TextStyle(fontSize: 12)),
        ),
      if (onLocateCurrent != null && onJumpToEpisode != null)
        const SizedBox(width: 10),
      if (onJumpToEpisode != null)
        TextButton(
          onPressed: () async {
            // 详情页 400ms 缓存 ticker 会让外层的 Obx 频繁重建，传进来的
            // context 可能在弹窗展示期失效；material_ui 的 showDialog 在构造
            // route 时还会读它的 Theme/MediaQuery/Directionality，失效即抛
            // "Null check operator used on a null value" 并中断后续跳集回调。
            // 统一取根 Navigator 的 context（生命周期稳定、主题齐全）。
            final idx = await showEpisodeJumpDialog(
              Get.context ?? context,
              total,
              lineKey: currentLine,
            );
            if (idx != null) onJumpToEpisode(idx);
          },
          style: TextButton.styleFrom(
            foregroundColor: AppColors.danger,
            padding: btnPadding,
            minimumSize: btnConstraints == null ? null : const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('123', style: TextStyle(fontSize: 12)),
        ),
      IconButton(
        tooltip: orderReversed ? '切回正序显示' : '切为倒序显示',
        padding: btnPadding,
        constraints: btnConstraints,
        icon: Icon(
          orderReversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: 18,
        ),
        onPressed: onToggleOrder,
      ),
      // 布局设置弹窗入口（列数档位 + 按钮高度滑块，2026-09-17 需求）
      IconButton(
        tooltip: '布局：每行 $columns 个（点击设置）',
        padding: btnPadding,
        constraints: btnConstraints,
        icon: Icon(
          columns == 1 ? Icons.view_list_outlined : Icons.grid_view_outlined,
          size: 18,
        ),
        onPressed: () => showEpisodeLayoutPicker(context),
      ),
    ],
  );
}

/// 当前分页组内的集索引切片（正/倒序）
List<int> episodeSliceIndices(
  int total,
  int pageGroup,
  int pageSize,
  bool reversed,
) {
  final start = pageGroup * pageSize;
  var slice = List<int>.generate(
    (start + pageSize).clamp(0, total) - start,
    (i) => start + i,
  );
  if (reversed) {
    slice = slice.reversed.toList();
  }
  return slice;
}

/// 父组件重建时分页组是否跟随播放集（纯函数，单测锚定）。
///
/// 返回 null = 保持当前分组不变；非 null = 新分组。
/// 关键：只有「当前播放集真的变了」才跟随。父级 Obx 会因 400ms 缓存进度
/// ticker 每秒重建多次 EpisodeBoard，若每次都用 currentIndex 覆盖 _pageGroup，
/// 123 跳集刚设好的目标分组会被立刻冲回去（弹窗消失但选集页没变化）。
/// 剧集列表缩短导致目标组越界时也返回钳制值，避免 episodeSliceIndices 抛错。
int? pageGroupAfterUpdate({
  required int currentIndex,
  required int oldCurrentIndex,
  required int currentPageGroup,
  required int groupCount,
}) {
  var group = currentIndex != oldCurrentIndex
      ? currentIndex ~/ kEpisodePageSize
      : currentPageGroup;
  if (group >= groupCount) group = groupCount - 1;
  if (group < 0) group = 0;
  return group == currentPageGroup ? null : group;
}

/// 短剧预载「已缓存未播」标记：标准绿底 + 粉红文字/粉红角标，
/// 底色整块铺满，深/浅主题下都能一眼看到
const _cachedGreen = Color(0xFF4CAF50);
const _cachedInk = Color(0xFFFF4081);

/// 选集格（EpisodeGrid/EpisodeSliverView 共用）
Widget buildEpisodeTile(
  BuildContext context,
  ColorScheme cs, {
  required String name,
  required bool selected,
  required VoidCallback onTap,
  bool autofocus = false,
  bool cached = false,
  bool highlighted = false,
}) {
  // 已缓存未播：标准绿整块底色 + 粉红字 + 右上角粉红点，与「已播/选中」蓝主色区分；
  // 选中态仍优先用主色，避免当前集与待播缓存混淆。
  final tileColor = selected
      ? cs.primary
      : cached
          ? _cachedGreen
          : Colors.grey.withValues(alpha: 0.18);
  // TV 焦点接入（详情/弹层两形态共用此函数，一处覆盖）：焦点视觉 + OK
  // 选集；触摸形态无键盘源零影响
  return DsFocusable(
    onActivate: onTap,
    autofocus: autofocus,
    borderRadius: 7,
    child: Material(
      color: tileColor,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // 定位/跳转目标：主色描边高亮，与「当前播放」填充态区分
            if (highlighted && !selected)
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: cs.primary, width: 2),
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                ),
              ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: selected
                        ? cs.onPrimary
                        : cached
                            ? _cachedInk
                            : AppColors.text2,
                    fontWeight:
                        cached && !selected ? FontWeight.w700 : null,
                  ),
                ),
              ),
            ),
            // 已缓存未播：右上角小粉红点，与绿底形成反差
            if (cached && !selected)
              Positioned(
                right: 3,
                top: 3,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: const BoxDecoration(
                    color: _cachedInk,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// 选集布局控制器（详情面板 EpisodeBoard 与播放器弹层 EpisodeGrid 共用，
/// 2026-09-17 需求）：列数 + 按钮高度，写值即持久化并通知所有消费视图
class EpisodeLayoutController extends GetxController {
  static EpisodeLayoutController get to =>
      Get.isRegistered<EpisodeLayoutController>()
          ? Get.find()
          : Get.put(EpisodeLayoutController());

  /// 每行列数（1=单列列表形态）
  final columns = Pref.episodeColumns.obs;

  /// 选集按钮高度（逻辑像素 28-72）
  final tileHeight = Pref.episodeTileHeight.obs;

  void setColumns(int v) {
    // TV/横屏档放宽 12 列（原型 03 epgrid 12 列；宽屏选集格多列一屏多行）
    columns.value = v.clamp(1, isLandscapeUiForm ? 12 : 6);
    Pref.setEpisodeColumns(v);
  }

  void setTileHeight(double v) {
    tileHeight.value = v.clamp(28.0, 72.0);
    Pref.setEpisodeTileHeight(v);
  }
}

/// 选集布局设置弹窗（交互对齐点播/搜索的布局底部面板）：布局档单选 +
/// 按钮高度连续滑块，两处选集面板共用同一设置，改动即时生效
Future<void> showEpisodeLayoutPicker(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return showAppSheetBox<void>(
    context,
    backgroundColor: AppBackground.sheetColor(cs.brightness),
    // 横屏档多一列「每行 12 个」+ 滑块，默认半高弹窗装不下（tv34 溢出 80px）
    builder: (context) => AppBackground.glassSheet(
      context,
      const _EpisodeLayoutSheet(),
    ),
  );
}

/// 弹窗主体（State 化为了注册 UiActions：layout.1~6 档位自动化直驱）
class _EpisodeLayoutSheet extends StatefulWidget {
  const _EpisodeLayoutSheet();

  @override
  State<_EpisodeLayoutSheet> createState() => _EpisodeLayoutSheetState();
}

class _EpisodeLayoutSheetState extends State<_EpisodeLayoutSheet> {
  static List<(int, String)> get _entries => [
    const (1, '列表布局'),
    const (2, '每行 2 个'),
    const (3, '每行 3 个'),
    const (4, '每行 4 个'),
    const (5, '每行 5 个'),
    const (6, '每行 6 个'),
    // TV/横屏档（原型 03 epgrid 12 列）——竖屏不出现此档
    if (isLandscapeUiForm) const (12, '每行 12 个'),
  ];

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('episode_layout', {
      for (final (value, _) in _entries)
        'layout.$value': () => _pick(value),
      // 按钮高度步进（±4px，clamp 28~72）：与滑块 onChanged 同一条
      // setTileHeight 通路，自动化验证「改高度实时生效」用
      'height.up': () => EpisodeLayoutController.to
          .setTileHeight(EpisodeLayoutController.to.tileHeight.value + 4),
      'height.down': () => EpisodeLayoutController.to
          .setTileHeight(EpisodeLayoutController.to.tileHeight.value - 4),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_layout');
    super.dispose();
  }

  void _pick(int value) {
    EpisodeLayoutController.to.setColumns(value);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ctl = EpisodeLayoutController.to;
    final cs = Theme.of(context).colorScheme;
    Widget? check(bool selected) =>
        selected ? Icon(Icons.check, size: 18, color: cs.primary) : null;
    Color iconColor(bool selected) => selected ? cs.primary : AppColors.text2;
    return SafeArea(
      // 限高滚动壳：档位行数随形态增长，矮视口不溢出
      child: sheetScrollBody(
        context,
        Obx(
          () => Column(
            mainAxisSize: MainAxisSize.min,
          children: [
            for (final (value, label) in _entries)
              ListTile(
                leading: Icon(
                  value == 1
                      ? Icons.view_list_outlined
                      : Icons.grid_view_outlined,
                  size: 22,
                  color: iconColor(value == ctl.columns.value),
                ),
                title: Text(label, style: const TextStyle(fontSize: 14)),
                trailing: check(value == ctl.columns.value),
                onTap: () => _pick(value),
              ),
            // 按钮高度连续滑块（28-72，实时生效不关弹窗）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Text('按钮高度',
                      style:
                          TextStyle(fontSize: 14, color: AppColors.text1)),
                  Expanded(
                    child: TvSlider(
                      value: ctl.tileHeight.value,
                      min: 28,
                      max: 72,
                      divisions: 22,
                      label: '${ctl.tileHeight.value.round()}',
                      onChanged: ctl.setTileHeight,
                    ),
                  ),
                  SizedBox(
                    width: 32,
                    child: Text('${ctl.tileHeight.value.round()}',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                            fontSize: 13, color: AppColors.text2)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _EpisodeGridState extends State<EpisodeGrid> {
  int _pageGroup = 0;

  /// 定位/跳转的目标集索引（0-based）；高亮描边，翻页或切集后清除
  int? _jumpTarget;

  /// 用户手动翻页/定位/123 跳集后置位：钉住目标分组，不再被连播的
  /// currentIndex 变化拉回播放集所在组（2026-12-08 手机详情页实锤：
  /// 输入 9 点定位后刚跳到 1-50，下一集自动播放立刻把页面拉回 4151-4198）。
  /// 点集数、换线路才解除。
  bool _manualPinned = false;

  int get _groupCount => (widget.episodes.length / kEpisodePageSize).ceil();

  void _pinTo(int idx) {
    if (!mounted) return;
    if (idx < 0 || idx >= widget.episodes.length) return;
    setState(() {
      _pageGroup = idx ~/ kEpisodePageSize;
      _jumpTarget = idx;
      _manualPinned = true;
    });
  }

  /// 定位到当前播放集（所在分组 + 高亮）；预览非播放线路时 currentIndex=-1 忽略
  /// 消费 123 跳集信号：新 State 首帧也能拿到目标，走「定位当前」同一条 _pinTo。
  /// 键盘弹起重建页面后，弹窗 await 回来的旧 State 已失效，只有此路可达。
  void _consumeJumpSignal() {
    final jump = EpisodeJumpController.to;
    final serial = jump.serial; // Obx 依赖：信号写入时触发重建
    if (serial == 0) return;
    final idx = jump.take(
      total: widget.episodes.length,
      lineKey: widget.currentLine,
    );
    if (idx == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pinTo(idx);
    });
  }

  void _locateCurrent() => _pinTo(widget.currentIndex);

  /// 123 跳集：定位到输入集所在分组并高亮
  void _jumpToEpisode(int idx) => _pinTo(idx);

  void _onPageChanged(int i) {
    setState(() {
      _pageGroup = i;
      _jumpTarget = null;
      _manualPinned = true;
    });
  }

  void _onSelected(int i) {
    _manualPinned = false;
    _jumpTarget = null;
    widget.onSelected(i);
  }

  @override
  void didUpdateWidget(EpisodeGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换线路/换数据源后钉住语义失效，恢复跟随播放集。
    if (oldWidget.episodes != widget.episodes ||
        oldWidget.currentLine != widget.currentLine) {
      _manualPinned = false;
      _jumpTarget = null;
    }
    // 用户主动跳过的分组优先于播放集变化；否则连播/缓存 ticker 会把
    // 刚跳到的目标组冲掉，表现「弹窗消失但选集页没变化」。
    if (_manualPinned) return;
    final nextGroup = pageGroupAfterUpdate(
      currentIndex: widget.currentIndex,
      oldCurrentIndex: oldWidget.currentIndex,
      currentPageGroup: _pageGroup,
      groupCount: _groupCount,
    );
    if (nextGroup != null) _pageGroup = nextGroup;
    if (widget.currentIndex != oldWidget.currentIndex) _jumpTarget = null;
  }

  @override
  void initState() {
    super.initState();
    _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
    UiActions.bindScope('episode_grid', {
      'episode.layout': () => showEpisodeLayoutPicker(context),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_grid');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ctl = EpisodeLayoutController.to;

    // 当前组内的索引
    final slice = episodeSliceIndices(
      widget.episodes.length,
      _pageGroup,
      kEpisodePageSize,
      widget.orderReversed,
    );

    // 防御性 Material：选集可能出现在无 Material 祖先的上下文。
    // Obx 内同步读布局控制器（列数/按钮高度，布局弹窗改动实时刷新）——
    // 高度值必须在此同步段读出（LayoutBuilder builder 在布局阶段执行，
    // 其内读 Rx 不注册 Obx 依赖，滑块改动就不会实时重建，实锤）
    return Material(
      type: MaterialType.transparency,
      child: Obx(() {
      _consumeJumpSignal();
      // 渲染侧按当前形态收紧（横屏设过 12 后切回竖屏，Pref 里仍是 12，
      // 竖屏网格会被挤爆——set 时 clamp 不够，取值时再夹一道）
      final columns = ctl.columns.value.clamp(1, isLandscapeUiForm ? 12 : 6);
      final tileHeight = ctl.tileHeight.value;
      return Column(
      // 线路 Wrap 是 shrink-wrap 的，Column 默认 center 会把它整体居中
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 线路胶囊（多线路时）
        if (widget.lines != null && widget.lines!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.start,
              children: [
                for (var i = 0; i < widget.lines!.length; i++)
                  PillButton(
                    widget.lines![i].name,
                    selected: widget.currentLine == i,
                    onTap: () => widget.onLineChanged?.call(i),
                  ),
              ],
            ),
          ),
        // 工具行：分页 chips + 正/倒序 + 布局（两形态共用，P3-3 上提）
        episodeToolbar(
          context,
          groupCount: _groupCount,
          pageGroup: _pageGroup,
          total: widget.episodes.length,
          onPageChanged: _onPageChanged,
          orderReversed: widget.orderReversed,
          onToggleOrder: widget.onToggleOrder,
          columns: columns,
          chipsHeight: 32,
          currentLine: widget.currentLine,
          onLocateCurrent: _locateCurrent,
          onJumpToEpisode: _jumpToEpisode,
        ),
        const SizedBox(height: 6),
        // 选集网格（按钮高度由布局弹窗滑块控制，按实际宽度换算宽高比）
        LayoutBuilder(builder: (context, cons) {
          final cellW = (cons.maxWidth - 24 - 5 * (columns - 1)) / columns;
          return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
            childAspectRatio: cellW / tileHeight,
          ),
          itemCount: slice.length,
          itemBuilder: (context, i) => buildEpisodeTile(
            context,
            cs,
            name: widget.episodes[slice[i]].name,
            selected: slice[i] == widget.currentIndex,
            onTap: () => _onSelected(slice[i]),
            cached: widget.cachedIndices.contains(slice[i]),
            highlighted: slice[i] == _jumpTarget,
            // 横屏详情进页焦点落选集首格（评估拍板：消除「第一下方向键
            // 盲走」）；数据到达首格 mount 时触发，element 复用不重复抢
            autofocus: i == 0 && isLandscapeUiForm,
          ),
        );
        }),
      ],
      );
      }),
    );
  }
}

/// 详情页主体（需求澄清版）：**详情页滚动区域仅限选集列表**——简介头部/
/// 线路行/工具行全部固定不滚，仅 [GridView] 可滚。组件本身不含 header，
/// 详情页组 Column[header(固定), 本组件放 Expanded]。
class EpisodeBoard extends StatefulWidget {
  const EpisodeBoard({
    super.key,
    required this.episodes,
    required this.currentIndex,
    required this.onSelected,
    this.lines,
    this.currentLine,
    this.onLineChanged,
    this.orderReversed = false,
    this.onToggleOrder,
    this.cachedIndices = const <int>{},
  });

  final List<T4Episode> episodes;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final List<T4PlayLine>? lines;
  final int? currentLine;
  final ValueChanged<int>? onLineChanged;
  final bool orderReversed;
  final VoidCallback? onToggleOrder;

  /// 已缓存未播的集索引（短剧预载命中），选集格标绿
  final Set<int> cachedIndices;

  @override
  State<EpisodeBoard> createState() => _EpisodeBoardState();
}

class _EpisodeBoardState extends State<EpisodeBoard> {
  int _pageGroup = 0;

  /// 定位/跳转目标集索引（0-based），描边高亮，翻页/切集后清除
  int? _jumpTarget;

  /// 用户手动翻页/定位/123 跳集后置位：钉住目标分组，不被连播的
  /// currentIndex 变化拉回（2026-12-08 手机详情页实锤：输入 9 点定位后
  /// 刚跳到 1-50，下一集自动播放立刻把页面拉回 4151-4198）。
  /// 点集数、换线路才解除。
  bool _manualPinned = false;

  /// 有线路就显示线路行（单线路也显示名字，用户可感知当前线路来源）
  bool get _hasMultiLines => widget.lines != null && widget.lines!.isNotEmpty;

  int get _groupCount => (widget.episodes.length / kEpisodePageSize).ceil();

  void _pinTo(int idx) {
    if (!mounted) return;
    if (idx < 0 || idx >= widget.episodes.length) return;
    setState(() {
      _pageGroup = idx ~/ kEpisodePageSize;
      _jumpTarget = idx;
      _manualPinned = true;
    });
    _scrollToTarget(idx);
  }

  /// 定位到当前播放集（所在分组 + 高亮）；预览非播放线路 currentIndex=-1 忽略
  /// 消费 123 跳集信号：新 State 首帧也能拿到目标，走「定位当前」同一条 _pinTo。
  /// 键盘弹起重建页面后，弹窗 await 回来的旧 State 已失效，只有此路可达。
  void _consumeJumpSignal() {
    final jump = EpisodeJumpController.to;
    final serial = jump.serial; // Obx 依赖：信号写入时触发重建
    if (serial == 0) return;
    final idx = jump.take(
      total: widget.episodes.length,
      lineKey: widget.currentLine,
    );
    if (idx == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pinTo(idx);
    });
  }

  void _locateCurrent() => _pinTo(widget.currentIndex);

  /// 123 跳集：定位到输入集所在分组并高亮
  void _jumpToEpisode(int idx) => _pinTo(idx);

  void _onPageChanged(int i) {
    setState(() {
      _pageGroup = i;
      _jumpTarget = null;
      _manualPinned = true;
    });
  }

  void _onSelected(int i) {
    _manualPinned = false;
    _jumpTarget = null;
    widget.onSelected(i);
  }

  /// 详情页网格是唯一滚动区，切组后滚到目标所在行。
  /// 必须等重建完成（下一帧）再滚：setState 当帧 maxScrollExtent 还是旧分组
  /// 的值，切到更大分组时目标会被 clamp 到旧底部，滚不到目标行。
  void _scrollToTarget(int idx) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = _gridController;
      if (!ctrl.hasClients) return;
      final slice = episodeSliceIndices(
        widget.episodes.length,
        _pageGroup,
        kEpisodePageSize,
        widget.orderReversed,
      );
      final pos = slice.indexOf(idx);
      if (pos < 0) return;
      final columns = EpisodeLayoutController.to.columns.value
          .clamp(1, isLandscapeUiForm ? 12 : 6);
      final row = pos ~/ columns;
      final tileH = EpisodeLayoutController.to.tileHeight.value + 4;
      ctrl.animateTo(
        (row * tileH).clamp(0.0, ctrl.position.maxScrollExtent),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  final ScrollController _gridController = ScrollController();

  @override
  void didUpdateWidget(EpisodeBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换线路/换数据源后钉住语义失效，恢复跟随播放集。
    if (oldWidget.episodes != widget.episodes ||
        oldWidget.currentLine != widget.currentLine) {
      _manualPinned = false;
      _jumpTarget = null;
    }
    // 手动跳集/定位的目标分组优先于播放集变化：连播或缓存 ticker 引起的
    // currentIndex 变化不能把用户刚跳到的分组冲掉。
    if (_manualPinned) return;
    final nextGroup = pageGroupAfterUpdate(
      currentIndex: widget.currentIndex,
      oldCurrentIndex: oldWidget.currentIndex,
      currentPageGroup: _pageGroup,
      groupCount: _groupCount,
    );
    if (nextGroup != null) _pageGroup = nextGroup;
    if (widget.currentIndex != oldWidget.currentIndex) _jumpTarget = null;
  }

  @override
  void initState() {
    super.initState();
    _pageGroup = widget.currentIndex ~/ kEpisodePageSize;
    UiActions.bindScope('episode_board', {
      'episode.layout': () => showEpisodeLayoutPicker(context),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('episode_board');
    _gridController.dispose();
    super.dispose();
  }

  /// 线路行尾集数标签：当前集/总集数（1 起），随切集/切线路刷新
  Widget _epCountBadge(ColorScheme cs) {
    final total = widget.episodes.length;
    final cur = total == 0 ? 0 : widget.currentIndex.clamp(0, total - 1) + 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        '$cur/$total',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.text2,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ctl = EpisodeLayoutController.to;
    final slice = episodeSliceIndices(
      widget.episodes.length,
      _pageGroup,
      kEpisodePageSize,
      widget.orderReversed,
    );
    // Obx 包整体：布局弹窗改列数/按钮高度后实时刷新（Obx 内同步读 .value；
    // 高度值必须在同步段读出，LayoutBuilder builder 内读 Rx 不注册依赖）
    return Obx(() {
    _consumeJumpSignal();
    // 渲染侧按当前形态收紧（同 EpisodeGrid：横屏设 12 切回竖屏防挤爆）
    final columns = ctl.columns.value.clamp(1, isLandscapeUiForm ? 12 : 6);
    final tileHeight = ctl.tileHeight.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 固定区：线路行 + 工具行（不随选集滚动）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              if (_hasMultiLines)
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 28,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.lines!.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, i) => Center(
                            child: PillButton(
                              widget.lines![i].name,
                              selected: widget.currentLine == i,
                              onTap: () => widget.onLineChanged?.call(i),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // 行尾固定标签：当前集数/该线路总集数（如 1/2000），
                    // 随切集/切线路动态刷新（宿主 Obx 重建驱动）
                    _epCountBadge(cs),
                  ],
                ),
              if (_hasMultiLines) const SizedBox(height: 8),
              episodeToolbar(
                context,
                groupCount: _groupCount,
                pageGroup: _pageGroup,
                total: widget.episodes.length,
                onPageChanged: _onPageChanged,
                orderReversed: widget.orderReversed,
                onToggleOrder: widget.onToggleOrder,
                columns: columns,
                chipsHeight: 28,
                compactButtons: true,
                currentLine: widget.currentLine,
                onLocateCurrent: _locateCurrent,
                onJumpToEpisode: _jumpToEpisode,
              ),
            ],
          ),
        ),
        // 唯一滚动区：选集网格（按钮高度由布局弹窗滑块控制，按实际宽度换算宽高比）
        Expanded(
          child: LayoutBuilder(builder: (context, cons) {
            final cellW =
                (cons.maxWidth - 24 - 4 * (columns - 1)) / columns;
            return GridView.builder(
            controller: _gridController,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: cellW / tileHeight,
            ),
            itemCount: slice.length,
            itemBuilder: (context, i) => buildEpisodeTile(
              context,
              cs,
              name: widget.episodes[slice[i]].name,
              selected: slice[i] == widget.currentIndex,
              onTap: () => _onSelected(slice[i]),
              cached: widget.cachedIndices.contains(slice[i]),
              highlighted: slice[i] == _jumpTarget,
            ),
          );
          }),
        ),
      ],
      );
    });
  }
}

/// 播放器页底部弹层选集面板
///
/// [binge] 刷剧形态（docs/ui/BINGE-WATCH-DESIGN.md §4.6）：插入顶部信息条
/// （封面/片名/集数/线路）与底部常驻收藏按钮。**只加头尾，不动网格**——
/// 分页大小/列数/定位逻辑与标准入口完全一致；默认 false 零变化
Future<void> showEpisodePanel(
  BuildContext context,
  DetailController c, {
  bool binge = false,
}) async {
  await showAppSheetBox<void>(
    context,
    // 刷剧面板自绘「可拖动改高度」把手，关掉基座拖柄避免双柄重叠
    showDragHandle: !binge,
    builder: (context) {
      // 刷剧形态独立成组件并自带单一 Obx（2026-10-18 红屏实锤）：
      // 不能再被外层 Obx 包着——State.initState 里的 setState/bindScope
      // 在父 Obx build 期间执行会触发「setState during build」红屏。
      // 高度也由它自管（默认半屏，拖动把手可拉到近全屏）
      if (binge) return _BingeEpisodeSheet(controller: c);
      final height = MediaQuery.sizeOf(context).height;
      return SizedBox(
        height: height * (PlatformUtils.isMobile ? 0.75 : 0.65),
        child: Obx(() {
          if (c.lines.isEmpty) {
            return const Center(child: Text('暂无选集'));
          }
          // displayLine：查看态优先——切线路胶囊只换列表不播放不关面板
          // （2026-10-07 用户反馈实锤：此前切线路即播第 0 集，播放被打断）
          final line = c.lines[c.displayLine];
          if (line.episodes.isEmpty) {
            return const Center(child: Text('暂无选集'));
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            children: [
              Text(
                '${stripNameHtml(c.vod.vodName)} · ${line.name}',
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              EpisodeGrid(
                cachedIndices: c.cachedIndicesForLine(c.displayLine),
                episodes: line.episodes,
                // 预览非播放线路时不高亮错位的「当前集」（-1 安全）
                currentIndex: c.displayLine == c.lineIndex.value
                    ? c.episodeIndex.value
                        .clamp(0, line.episodes.length - 1)
                    : -1,
                onSelected: (i) {
                  Navigator.of(context).pop();
                  c.playEpisode(c.displayLine, i);
                },
                lines: c.lines,
                currentLine: c.displayLine,
                onLineChanged: c.switchPreviewLine,
                orderReversed: c.orderReversed.value,
                onToggleOrder: c.toggleOrder,
              ),
            ],
          );
        }),
      );
    },
  );
}

/// 刷剧选集面板（2026-10-18 按红果实截重定，docs/ui/BINGE-WATCH-DESIGN.md
/// §4.6）：顶部信息条（封面 + 片名 + 集数）+「简介 / 选集」双 tab +
/// 底部常驻收藏。**只加头尾与简介 tab，选集网格本身零改动**——分页/列数/
/// 定位/线路胶囊全部复用既有 EpisodeGrid，与标准入口同一套逻辑
class _BingeEpisodeSheet extends StatefulWidget {
  const _BingeEpisodeSheet({required this.controller});

  final DetailController controller;

  @override
  State<_BingeEpisodeSheet> createState() => _BingeEpisodeSheetState();
}

class _BingeEpisodeSheetState extends State<_BingeEpisodeSheet> {
  /// 0=简介（红果默认落在简介）、1=选集
  int _tab = 0;

  /// 面板高度占比（红果同构：默认半屏，拖动顶部把手可拉到近全屏）。
  /// 只在本次面板生命周期内有效，不落盘、不跨会话
  double _fraction = 0.55;
  static const _minFraction = 0.35;
  static const _maxFraction = 0.95;

  /// 拖动期屏幕高（onVerticalDragUpdate 里换算增量用）
  double _viewportH = 1;

  @override
  void initState() {
    super.initState();
    UiActions.bindScope('binge_panel', {
      'episode_board.fav': widget.controller.toggleFavorite,
      'binge_panel.intro': () => setState(() => _tab = 0),
      'binge_panel.episodes': () => setState(() => _tab = 1),
      // 高度拖动自动化通道（无坐标语义）：拉高/拉低一档
      'binge_panel.taller': () => setState(() {
        _fraction = (_fraction + 0.15).clamp(_minFraction, _maxFraction);
      }),
      'binge_panel.shorter': () => setState(() {
        _fraction = (_fraction - 0.15).clamp(_minFraction, _maxFraction);
      }),
    });
  }

  @override
  void dispose() {
    UiActions.unbindOwner('binge_panel');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    _viewportH = MediaQuery.sizeOf(context).height;
    // 单一 Obx：整面板的线/集/收藏态都在这一个同步段读取（内层不再套 Obx，
    // 避免「父 build 期间子 State 触发重建」那类红屏）
    return Obx(() {
      if (c.lines.isEmpty) {
        return const Center(child: Text('暂无选集'));
      }
      final line = c.lines[c.displayLine];
      if (line.episodes.isEmpty) {
        return const Center(child: Text('暂无选集'));
      }
      return SizedBox(
        height: _viewportH * _fraction,
        child: Column(
          children: [
            _dragHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: _header(context, c, line),
            ),
            _tabBar(context),
            const SizedBox(height: 4),
            Expanded(
              child: _tab == 0
                  ? _introBody(context, c)
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      children: [
                        EpisodeGrid(
                          cachedIndices: c.cachedIndicesForLine(c.displayLine),
                          episodes: line.episodes,
                          // 预览非播放线路时不高亮错位的「当前集」（-1 安全）
                          currentIndex: c.displayLine == c.lineIndex.value
                              ? c.episodeIndex.value
                                  .clamp(0, line.episodes.length - 1)
                              : -1,
                          onSelected: (i) {
                            Navigator.of(context).pop();
                            c.playEpisode(c.displayLine, i);
                          },
                          lines: c.lines,
                          currentLine: c.displayLine,
                          onLineChanged: c.switchPreviewLine,
                          orderReversed: c.orderReversed.value,
                          onToggleOrder: c.toggleOrder,
                        ),
                      ],
                    ),
            ),
            // 底部常驻收藏（不随 tab/列表滚动）
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: _BingeEpisodeFav(controller: c),
              ),
            ),
          ],
        ),
      );
    });
  }

  /// 顶部把手 + 上下拖动改高度（红果同构：默认半屏，往上拖近全屏）：
  /// 把手独占 28 高命中区，竖向拖拽只改高度、不滚动内容，也不会误触
  /// 面板自带的「下拉关闭」手势（基座 drag handle 已关）
  Widget _dragHandle() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (d) {
        final next = _fraction - d.delta.dy / _viewportH;
        final clamped = next.clamp(_minFraction, _maxFraction);
        if (clamped != _fraction) setState(() => _fraction = clamped);
      },
      child: SizedBox(
        height: 28,
        child: Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.onSurfaceVariant
                  .withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  /// 顶部信息条（红果同构）：封面 + 片名 + 集数副行 + 线路名
  Widget _header(BuildContext context, DetailController c, T4PlayLine line) {
    final cs = Theme.of(context).colorScheme;
    final total = line.episodes.length;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: c.vod.vodPic.isEmpty
              ? Container(
                  width: 56,
                  height: 76,
                  color: cs.surfaceContainerHighest,
                  child: const Icon(Icons.movie_outlined, size: 22),
                )
              : T4Image(c.vod.vodPic, width: 56, height: 76),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                stripNameHtml(c.vod.vodName),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                bingeSubtitle(
                  episodeNumber: c.episodeIndex.value + 1,
                  total: total,
                  lineName: line.name,
                  lineCount: c.lines.length,
                  vodRemarks: c.vod.vodRemarks,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppColors.text2),
              ),
              const SizedBox(height: 4),
              Text(
                c.site.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: cs.outline),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 「简介 / 选集」tab 行（红果同款：选中加粗 + 主色下划线）
  Widget _tabBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget tab(int index, String label) {
      final active = _tab == index;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _tab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                  color: active ? AppColors.text1 : AppColors.text2,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: 18,
                height: 3,
                decoration: BoxDecoration(
                  color: active ? cs.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [tab(0, '简介'), const SizedBox(width: 8), tab(1, '选集')]),
    );
  }

  /// 简介 tab：正文 + 类型标签（源未给正文时明确空态，不留白）
  Widget _introBody(BuildContext context, DetailController c) {
    final content = stripNameHtml(c.vod.content).trim();
    final tags = _introTagsOf(c);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      children: [
        Text(
          content.isEmpty ? '暂无简介' : content,
          style: TextStyle(
            fontSize: 13,
            height: 1.65,
            color: content.isEmpty ? AppColors.text2 : AppColors.text1,
          ),
        ),
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in tags)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    t,
                    style: TextStyle(fontSize: 12, color: AppColors.text2),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 简介 tab 的标签集合：类型（逗号/斜杠分隔）+ 年份 + 地区，去重保序。
/// 纯函数（单测锚定）：空项丢弃、重复项只留第一次
List<String> bingeIntroTags({
  required String vodClass,
  required String year,
  required String area,
}) {
  final out = <String>[];
  void add(String v) {
    final s = v.trim();
    if (s.isNotEmpty && !out.contains(s)) out.add(s);
  }

  for (final part in vodClass.split(RegExp(r'[,，/、]'))) {
    add(part);
  }
  add(year);
  add(area);
  return out;
}

List<String> _introTagsOf(DetailController c) => bingeIntroTags(
      vodClass: stripNameHtml(c.vod.vodClass),
      year: c.vod.year,
      area: c.vod.area,
    );

/// 刷剧选集面板底部常驻收藏（§4.6）：与详情页/动作列共用同一收藏态 Rx。
/// 红果同构 = 全宽实心主色按钮；注册 `episode_board.fav`（独立 owner
/// `binge_panel`，不覆盖详情页 EpisodeBoard 的注册表）
class _BingeEpisodeFav extends StatelessWidget {
  const _BingeEpisodeFav({required this.controller});

  final DetailController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Obx(() {
      final fav = c.isFavorite.value;
      return SizedBox(
        width: double.infinity,
        height: 44,
        child: FilledButton.icon(
          onPressed: c.toggleFavorite,
          icon: Icon(
            fav ? Icons.favorite : Icons.favorite_border,
            size: 18,
          ),
          label: Text(
            fav ? '已收藏' : '收藏',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      );
    });
  }
}
