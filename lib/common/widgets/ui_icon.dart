/// 1.3.4 彩色图片图标组件（2026-12-18 用户诉求「软件图标换成 1.3.4 的」）。
///
/// 1.3.4 用 96×96 彩色 PNG（assets/images/ui_icons/）替代 Material Icons，
/// 本组件封装加载与降级：
/// - 【彩色模式】（默认，tinted=false）：直接显示原图，用于内容型图标
///   （收藏红心/历史时钟/源地球等），即用户截图红框里 1.3.4 的效果。
/// - 【染色模式】（tinted=true）：用 ColorFiltered 把原图染成 color，
///   用于箭头/勾选/关闭等功能型小图标——保持与主题色一致，避免彩色拟物
///   图标破坏扁平配色（这类图标若用原图会突兀）。
/// - 资源缺失时回退到 [fallback]（Material Icons），保证任何名字都不会白屏。
///
/// 名字与 1.3.4 ui_icons 文件名一一对应（favorite/history/language/...）。
library;

import 'package:flutter/widgets.dart';

/// 1.3.4 图标资源前缀（相对 assets/）。
const String kUiIconAssetPrefix = 'assets/images/ui_icons/';

/// 该名字在 1.3.4/1.36/1.3.9 ui_icons 里是否存在（供测试/调用方判断，纯函数）。
bool isUiIconName(String name) => _kKnownNames.contains(name);

/// 1.3.9 随包自带的 130 个图标名（与 assets/images/ui_icons/*.png 一一对应；
/// 1.3.4 为其中 90 个，1.36 新增 33 个，1.3.9 新增 7 个）。由构建期清单同步；
/// 运行时只用于白名单判断，不读文件系统。
const Set<String> _kKnownNames = {
  'add',
  'add_link',
  'animation',
  'apps',
  'arrow_back',
  'arrow_back_ios_new',
  'arrow_drop_down',
  'arrow_forward',
  'auto_awesome',
  'backup',
  'block',
  'bolt',
  'bookmarks',
  'broken_image',
  'bug',
  'cast',
  'changelog',
  'check',
  'check_circle',
  'check_circle_outline',
  'check_rounded',
  'checklist',
  'chevron_right',
  'chip',
  'circle_outlined',
  'clean',
  'clear_all',
  'clear_data',
  'close',
  'close_rounded',
  'cloud',
  'collection',
  'content_copy',
  'content_paste',
  'copy',
  'copy_link',
  'danger',
  'delete',
  'desktop',
  'devices',
  'diamond',
  'disclaimer',
  'dns',
  'download',
  'drag_indicator',
  'edit',
  'error_outline',
  'expand_more',
  'explore',
  'favorite',
  'filter',
  'find_in_page',
  'folder',
  'folder_new',
  'fullscreen',
  'game',
  'grid_view',
  'guide',
  'headphones',
  'help',
  'history',
  'home',
  'image',
  'import',
  'inbox',
  'info',
  'js',
  'key',
  'keyboard_arrow_down',
  'keyboard_arrow_up',
  'language',
  'lock',
  'menu',
  'menu_book',
  'more_vert',
  'movie',
  'music',
  'network_check',
  'next_plan',
  'open_in_new',
  'palette',
  'pause',
  'php',
  'pin',
  'play',
  'play_arrow',
  'play_circle',
  'plugin',
  'power_settings_new',
  'push',
  'python',
  'queue',
  'radar',
  'radio_button_unchecked',
  'refresh',
  'restore',
  'retry',
  'rss',
  'save',
  'science',
  'search',
  'search_off',
  'settings',
  'share',
  'shuffle',
  'site_link',
  'skip_next',
  'skip_previous',
  'smart_display',
  'sort',
  'speed',
  'star',
  'stop',
  'storage',
  'store',
  'subtitles',
  'subtitles_outlined',
  'swap_horiz',
  'sync',
  'tab',
  'tab_unselected',
  'terminal',
  'tune',
  'tv',
  'unfold_pages',
  'verified',
  'view_list',
  'visibility',
  'visibility_off',
  'warning',
};

/// 功能性小图标：这些是箭头/勾选/关闭/增删等语义，1.3.4 原图是彩色拟物，
/// 用在需要跟随主题色的场景会突兀——默认按染色模式处理。
/// 内容型图标（favorite/history/language 等）不在此列，显示彩色原图。
const Set<String> kTintedByName = {
  'arrow_back',
  'arrow_back_ios_new',
  'arrow_drop_down',
  'arrow_forward',
  'check',
  'check_circle',
  'check_circle_outline',
  'check_rounded',
  'chevron_right',
  'close',
  'close_rounded',
  'expand_more',
  'keyboard_arrow_down',
  'keyboard_arrow_up',
  'skip_next',
  'skip_previous',
  'add',
  'delete',
  'edit',
  'radio_button_unchecked',
  'drag_indicator',
};

/// 点播页顶栏已迁移到 1.3.4 图片图标的名字（2026-12-18 用户诉求「点播里
/// 这几个没换过来」）。逐项须在 [isUiIconName] 白名单内，供测试校验顶栏
/// 图标全部换成 1.3.4 资源、无遗漏。
const List<String> kVodHeaderUiIcons = [
  'grid_view',
  'search',
  'bolt',
  'favorite',
  'history',
  'push',
];

/// Python 爬虫源页顶栏 1.3.9 图标清单（2026-12-22 用户诉求「这几个按钮
/// 没换过来，前面再加一个云同步」）：云同步 + 性能设置/刷新/导入/多选。
const List<String> kPySourcesHeaderUiIcons = [
  'cloud',
  'tune',
  'refresh',
  'import',
  'checklist',
];

/// 卡片布局名（VodCardLayout.name）→ 1.36 图标名；无对应返回 null（回退矢量）。
/// 仅 grid/list/still 有 1.36 彩色图，其余布局保持 Material 图标以表达状态差异。
String? uiIconForLayout(String layoutName) => switch (layoutName) {
  'grid' => 'grid_view',
  'list' => 'view_list',
  'still' => 'smart_display',
  _ => null,
};

/// 彩色图片图标。
///
/// [name] 为 ui_icons 文件名（不含扩展）；[size] 逻辑像素（默认 24）。
/// [tinted] 为 null 时按 [kTintedByName] 自动判断；[color] 仅在染色模式生效。
/// [fallback] 为资源缺失时的 Material 图标（默认 null=留空）。
class UiIcon extends StatelessWidget {
  const UiIcon(
    this.name, {
    super.key,
    this.size = 24,
    this.color,
    this.tinted,
    this.fallback,
    this.semanticLabel,
  });

  final String name;
  final double size;
  final Color? color;
  final bool? tinted;
  final IconData? fallback;
  final String? semanticLabel;

  /// 该名字是否按染色模式渲染（纯函数，供测试）。
  bool get shouldTint => tinted ?? kTintedByName.contains(name);

  @override
  Widget build(BuildContext context) {
    final asset = '$kUiIconAssetPrefix$name.png';
    if (fallback != null && !isUiIconName(name)) {
      return Icon(
        fallback,
        size: size,
        color: color,
        semanticLabel: semanticLabel,
      );
    }
    final image = Image.asset(
      asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      semanticLabel: semanticLabel,
      errorBuilder: (_, _, _) => fallback == null
          ? const SizedBox.shrink()
          : Icon(fallback, size: size, color: color),
    );
    if (!shouldTint || color == null) return image;
    // 染色：把彩色原图整体染成 color（保留 alpha 形状）。
    return ColorFiltered(
      colorFilter: ColorFilter.mode(color!, BlendMode.srcIn),
      child: image,
    );
  }
}
