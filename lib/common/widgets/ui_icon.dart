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

/// 该名字在 1.3.4 ui_icons 里是否存在（供测试/调用方判断，纯函数）。
bool isUiIconName(String name) => _kKnownNames.contains(name);

/// 1.3.4 随包自带的 90 个图标名（与 assets/images/ui_icons/*.png 一一对应）。
/// 由构建期清单同步；运行时只用于白名单判断，不读文件系统。
const Set<String> _kKnownNames = {
  'add', 'add_link', 'apps', 'arrow_back', 'arrow_back_ios_new',
  'arrow_drop_down', 'arrow_forward', 'auto_awesome', 'block', 'bolt',
  'bookmarks', 'broken_image', 'changelog', 'check', 'check_circle',
  'check_circle_outline', 'check_rounded', 'checklist', 'chevron_right',
  'circle_outlined', 'clear_all', 'clear_data', 'close', 'close_rounded',
  'cloud', 'content_copy', 'content_paste', 'copy', 'copy_link', 'delete',
  'desktop', 'diamond', 'disclaimer', 'dns', 'download', 'drag_indicator',
  'edit', 'error_outline', 'expand_more', 'explore', 'favorite',
  'find_in_page', 'folder', 'fullscreen', 'grid_view', 'guide', 'history',
  'home', 'image', 'info', 'keyboard_arrow_down', 'keyboard_arrow_up',
  'language', 'menu_book', 'more_vert', 'movie', 'music', 'network_check',
  'open_in_new', 'palette', 'play', 'play_arrow', 'play_circle', 'plugin',
  'power_settings_new', 'push', 'radar', 'radio_button_unchecked', 'refresh',
  'restore', 'retry', 'search', 'settings', 'share', 'site_link', 'skip_next',
  'skip_previous', 'smart_display', 'star', 'storage', 'subtitles',
  'subtitles_outlined', 'swap_horiz', 'sync', 'tab', 'tab_unselected', 'tune',
  'tv', 'verified', 'visibility_off',
};

/// 功能性小图标：这些是箭头/勾选/关闭/增删等语义，1.3.4 原图是彩色拟物，
/// 用在需要跟随主题色的场景会突兀——默认按染色模式处理。
/// 内容型图标（favorite/history/language 等）不在此列，显示彩色原图。
const Set<String> kTintedByName = {
  'arrow_back', 'arrow_back_ios_new', 'arrow_drop_down', 'arrow_forward',
  'check', 'check_circle', 'check_circle_outline', 'check_rounded',
  'chevron_right', 'close', 'close_rounded', 'expand_more',
  'keyboard_arrow_down', 'keyboard_arrow_up', 'skip_next', 'skip_previous',
  'add', 'delete', 'edit', 'radio_button_unchecked', 'drag_indicator',
};

/// 点播页顶栏已迁移到 1.3.4 图片图标的名字（2026-12-18 用户诉求「点播里
/// 这几个没换过来」）。逐项须在 [isUiIconName] 白名单内，供测试校验顶栏
/// 图标全部换成 1.3.4 资源、无遗漏。
const List<String> kVodHeaderUiIcons = [
  'grid_view', 'search', 'bolt', 'favorite', 'history', 'push',
];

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
      return Icon(fallback, size: size, color: color, semanticLabel: semanticLabel);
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
