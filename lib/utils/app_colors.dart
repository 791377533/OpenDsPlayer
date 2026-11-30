import 'dart:ui' show PlatformDispatcher;

import 'package:ds_player/models/common/theme/theme_color_type.dart';
import 'package:ds_player/utils/storage_pref.dart';
import 'package:flutter/material.dart'
    show Color, Brightness, HSLColor, BoxShadow, Offset, Border;
// ThemeMode 必须与 Pref.themeMode 同源（material_ui fork 独立 enum）：
// 用 flutter/material 的同名 enum 比较恒 false（unrelated_type 实锤根因）
import 'package:material_ui/material_ui.dart' show ThemeMode;

/// 「放映手册」设计令牌 · 日场/夜场双轨（docs/ui/UI-REDESIGN-PHASE3.md）。
///
/// 令牌 getter 全部**非 const**：夜场/日场由 [isDark] 切换，依赖主题切换时
/// `ThemeUtils.bumpRevision()` 全树重建重新求值。使用纪律（新增代码必守）：
/// ① 禁止把令牌用于 const 表达式或落 static final 缓存；
/// ② 夜场下卡片无影改描边——用 [cardShadow]/[cardBorder]，勿手写阴影。
abstract final class AppColors {
  // ===== 日场（亮色，默认）=====
  static const _bgAppL = Color(0xFFF7F6F3);      // 纸白
  static const _bgSurfaceL = Color(0xFFFFFFFF);  // 卡片纯白
  static const _bgHoverL = Color(0xFFEFEDEA);
  static const _borderL = Color(0xFFE5E3DE);
  static const _text1L = Color(0xFF16161A);      // 墨黑
  static const _text2L = Color(0xFF5C5F66);
  static const _text3L = Color(0xFF9B9EA6);
  static const _goldL = Color(0xFFC9A227);       // 评分/收藏暗金
  static const _successL = Color(0xFF22C55E);
  static const _warningL = Color(0xFFF59E0B);
  static const _dangerL = Color(0xFFEF4444);

  // ===== 夜场（暗色）：日场的暗室冲洗，色表见 docs §三 =====
  static const _bgAppD = Color(0xFF151417);      // 墨夜纸（带暖的近黑）
  static const _bgSurfaceD = Color(0xFF1E1E23);
  static const _bgHoverD = Color(0xFF26262C);
  static const _borderD = Color(0xFF2E2E35);
  static const _text1D = Color(0xFFECEAE6);      // 暖白（纸白对偶）
  static const _text2D = Color(0xFFA8ABB3);
  static const _text3D = Color(0xFF6B6E76);
  static const _goldD = Color(0xFFE0BC4E);
  static const _successD = Color(0xFF4ADE80);
  static const _warningD = Color(0xFFFBBF24);
  static const _dangerD = Color(0xFFF87171);

  /// 当前是否夜场。与 ThemeUtils.isDarkMode 同语义（模式 + 平台亮度），
  /// 不引 ThemeUtils 防依赖环（theme_utils → style → …）。
  /// 存储未就绪（widget 单测环境/极端启动序）回落日场：令牌层不因 Pref
  /// 缺席而抛——tvLike（TV/桌面）焦点视觉让单测 VM 也走 DsFocusable 视觉
  /// 分支，令牌求值必须可容错（2026-10-08 实锤 child_lock 全组炸）
  static bool get isDark {
    try {
      final mode = Pref.themeMode;
      if (mode == ThemeMode.dark) return true;
      if (mode == ThemeMode.system) {
        return PlatformDispatcher.instance.platformBrightness ==
            Brightness.dark;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // ===== 双轨令牌 =====
  static Color get bgApp => isDark ? _bgAppD : _bgAppL;
  static Color get bgSurface => isDark ? _bgSurfaceD : _bgSurfaceL;
  static Color get bgHover => isDark ? _bgHoverD : _bgHoverL;
  static Color get border => isDark ? _borderD : _borderL;
  static Color get text1 => isDark ? _text1D : _text1L;
  static Color get text2 => isDark ? _text2D : _text2L;
  static Color get text3 => isDark ? _text3D : _text3L;
  static Color get gold => isDark ? _goldD : _goldL;
  static Color get success => isDark ? _successD : _successL;
  static Color get warning => isDark ? _warningD : _warningL;
  static Color get danger => isDark ? _dangerD : _dangerL;

  /// 台标底（频道 logo 透明 PNG 专用中性近黑）：台标多为白字/彩色线条的
  /// 透明图（CCTV 白字红号、CGTN 白标等），贴浅色卡面必发糊（白字融底）；
  /// 统一深底恒清晰，日夜共用——夜场深卡（#1E1E23）上自然融没无边界、
  /// 台标浮起，日场白卡上呈 App 图标式深块（2026-10-17 用户实锤优化）
  static const Color logoBackdrop = _bgAppD;

  static Color _primary = const Color(0xFFE23E2B);   // 影院朱红（默认）
  static List<Color>? _primaryGradient;

  /// 当前主题主色：夜场自动提亮（原朱红在暗底对比度 <3:1）
  static Color get primary =>
      isDark ? resolvePrimary(_primary, Brightness.dark) : _primary;

  /// 当前主题渐变（渐变系列主题非空），品牌强调位装饰用；
  /// 夜场对每个 stop 应用提亮
  static List<Color>? get primaryGradient {
    final g = _primaryGradient;
    if (g == null || !isDark) return g;
    return [for (final c in g) resolvePrimary(c, Brightness.dark)];
  }

  /// 遥控焦点框颜色（TV 焦点视觉唯一来源：DsFocusable 描边/光晕/底衬 +
  /// 主题层按钮 focusOverlay/focusSide 全走此令牌）。默认跟随主题色
  /// （换主题焦点框跟着变）；外观页「遥控焦点色」可覆盖为固定调色板色
  /// （Pref.tvFocusColor ≥ 0）。夜场与 primary 同款提亮适配
  static Color get focusRing {
    try {
      final i = Pref.tvFocusColor;
      if (i < 0 || i >= colorThemeTypes.length) return primary;
      final c = colorThemeTypes[i].color;
      return isDark ? resolvePrimary(c, Brightness.dark) : c;
    } catch (_) {
      return primary; // 存储未就绪兜底：跟随主题色
    }
  }

  /// 主题色亮度适配：日场原样；夜场色相不动、Lightness 拉到 ≥0.62、
  /// 饱和度微降 10%（24 色板全部自动适配，灰色系提亮后仍为灰）
  static Color resolvePrimary(Color c, Brightness b) {
    if (b == Brightness.light) return c;
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation(hsl.saturation * 0.9)
        .withLightness(hsl.lightness < 0.62 ? 0.62 : hsl.lightness)
        .toColor();
  }

  /// 按主题色索引应用（启动与设置页切换时调用）
  static void applyThemeColor(int index) {
    final theme = colorThemeTypes[index.clamp(0, colorThemeTypes.length - 1)];
    _primary = theme.color;
    _primaryGradient = theme.gradient;
  }

  // ===== 卡片影/描边语义助手：日场单层柔影，夜场无影（用 border 表达）=====
  static List<BoxShadow>? get cardShadow => isDark
      ? null
      : [
          BoxShadow(
            color: _text1L.withValues(alpha: 0.06), // 柔影 rgba(22,22,26,.06)
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ];

  static Border? get cardBorder =>
      isDark ? Border.all(color: _borderD, width: 1) : null;
}
