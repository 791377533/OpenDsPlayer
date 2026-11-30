import 'package:ds_player/pages/common/focus/ds_focusable.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

/// 七段 LED 数码管（纯 UI 组件，受控）。
///
/// 拆成「受控 + 回调」而非内置判定：启动锁页全屏承载、设置页「关闭童锁」
/// 弹窗复用同一组件（docs/ui/CHILD-LOCK-DESIGN.md §5/§6）。
/// 组件**不知道目标数字**——不持有答案，不预亮任何段（防泄题，§9）。
class SevenSegmentLock extends StatefulWidget {
  const SevenSegmentLock({
    super.key,
    required this.lit,
    required this.onToggle,
    this.height = 220,
    this.accent,
    this.glow = true,
    this.autofocusSegment,
  });

  /// 已点亮段集合（a–g）；空集 = 全灭
  final Set<String> lit;

  /// 点段回调（传段名 a–g，由宿主切换集合）
  final ValueChanged<String> onToggle;

  /// 显示高度（宽按 140:240 等比，勿传超大值——锁页与弹窗用 220 / 140）
  final double height;

  /// 亮段色；缺省取主题 primary（锁页显式传 AppColors.primary）
  final Color? accent;

  /// 亮段辉光（弹窗内可关，省一层 MaskFilter）
  final bool glow;

  /// 打开时自动取焦的段（a–g，如 'a'）：遥控器入口——锁页全屏承载无
  /// 其它可聚焦项时，初始焦点落段才能 D-pad 遍历（2026-09-25 tv34 实锤
  /// 无入口时方向键/TAB 全部无效，遥控器被锁死）；设置页弹窗不传保持
  /// 原焦点流
  final String? autofocusSegment;

  @override
  State<SevenSegmentLock> createState() => _SevenSegmentLockState();
}

class _SevenSegmentLockState extends State<SevenSegmentLock> {
  /// 段焦点节点（显式导航图用）
  final _nodes = <String, FocusNode>{};

  /// D-pad 显式段间导航图（2026-09-25 tv34 实锤：七段热区紧贴交叠，SDK
  /// 默认几何遍历在 a 的 DOWN 上有 f/b/g 三候选，落点不可预测、拼数几乎
  /// 不可达）。语义：竖段顺列直落（a→g→d / f→e / b→c），横段两端接竖段
  /// （a→f/b，g→e/c），f↔a、c↔d 横向短接——任一段出发均可达全图
  // LogicalKeyboardKey 重载 == 不能当 const map key
  static final _nav = <String, Map<LogicalKeyboardKey, String>>{
    'a': {
      LogicalKeyboardKey.arrowLeft: 'f',
      LogicalKeyboardKey.arrowRight: 'b',
      LogicalKeyboardKey.arrowDown: 'g',
    },
    'b': {
      LogicalKeyboardKey.arrowLeft: 'g',
      LogicalKeyboardKey.arrowDown: 'c',
    },
    'c': {
      LogicalKeyboardKey.arrowUp: 'b',
      LogicalKeyboardKey.arrowLeft: 'd',
    },
    'd': {
      LogicalKeyboardKey.arrowUp: 'g',
      LogicalKeyboardKey.arrowLeft: 'e',
      LogicalKeyboardKey.arrowRight: 'c',
    },
    'e': {
      LogicalKeyboardKey.arrowUp: 'f',
      LogicalKeyboardKey.arrowRight: 'g',
      LogicalKeyboardKey.arrowDown: 'd',
    },
    'f': {
      LogicalKeyboardKey.arrowDown: 'e',
      LogicalKeyboardKey.arrowRight: 'a',
    },
    'g': {
      LogicalKeyboardKey.arrowUp: 'a',
      LogicalKeyboardKey.arrowDown: 'd',
      LogicalKeyboardKey.arrowLeft: 'e',
      LogicalKeyboardKey.arrowRight: 'c',
    },
  };

  FocusNode _nodeOf(String name) =>
      _nodes.putIfAbsent(name, () => FocusNode(debugLabel: 'seg_$name'));

  @override
  void initState() {
    super.initState();
    // autofocus 参数只参与 Flutter 的 autofocus 竞争，实测会输给页面上
    // 的默认焦点落点（tv34 实锤 restart 后焦点落在确认 FilledButton，
    // 第一个 OK 即空集合验证失败 → 防穷举自动退出）——首帧后强制抢焦
    final seg = widget.autofocusSegment;
    if (seg != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nodeOf(seg).requestFocus();
      });
    }
  }

  /// 方向键导航图查询（闭包捕获段名）：命中图 → 移焦点并消费；未命中 →
  /// 返回 false 放行 SDK 几何遍历（段区→确认/清空按钮列的出口）。
  /// OK 翻转走 DsFocusable 的 onActivate（select/enter/gameButtonA 三键
  /// 同义），不再单独挂 onKeyEvent
  bool? _onDirection(String name, TraversalDirection dir) {
    final key = switch (dir) {
      TraversalDirection.up => LogicalKeyboardKey.arrowUp,
      TraversalDirection.down => LogicalKeyboardKey.arrowDown,
      TraversalDirection.left => LogicalKeyboardKey.arrowLeft,
      TraversalDirection.right => LogicalKeyboardKey.arrowRight,
    };
    final target = _nav[name]?[key];
    if (target == null) return false;
    _nodeOf(target).requestFocus();
    return true;
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.accent ?? Theme.of(context).colorScheme.primary;
    final scale = widget.height / _unitHeight;
    final width = _unitWidth * scale;
    return SizedBox(
      width: width,
      height: widget.height,
      child: Stack(
        children: [
          for (final name in _geometry.keys)
            _segment(context, name, color, scale, widget.lit.contains(name),
                autofocus: name == widget.autofocusSegment),
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    String name,
    Color color,
    double scale,
    bool isLit, {
    bool autofocus = false,
  }) {
    final points = _geometry[name]!;
    final bounds = _boundsOf(points);
    // 热区外扩：段本体最窄处仅 18 单位（≈16dp），按 §9 补到 ≥44dp 等效
    const pad = 9.0;
    final box = Rect.fromLTRB(
      bounds.left - pad,
      bounds.top - pad,
      bounds.right + pad,
      bounds.bottom + pad,
    );
    return Positioned(
      left: box.left * scale,
      top: box.top * scale,
      width: box.width * scale,
      height: box.height * scale,
      // 焦点统一由 DsFocusable 持有的 node 承载（focusNode 显式传入）：
      // 旧结构外层再包一个独立 Focus，真焦点落在外层、DsFocusable 视觉
      // 绑定的自建 node 永不获焦——focusFill/描边全盲（DBBOX5C 实锤）。
      // 导航图走 onDirection（未命中放行 SDK = 段区→按钮列出口），OK
      // 翻转走 onActivate。非 TV 触摸行为零变化（GestureDetector 原样）
      child: DsFocusable(
        focusNode: _nodeOf(name),
        autofocus: autofocus,
        borderRadius: 8,
        showBadge: false,
        // 焦点底衬：段是透明热区里的细条 CustomPaint，仅描边在白卡上看
        // 不见（DBBOX5C 实锤「盲操作」），底衬让焦点段一眼可见
        focusFill: true,
        onActivate: () => widget.onToggle(name),
        onDirection: (dir) => _onDirection(name, dir),
        child: GestureDetector(
          key: ValueKey('seg_$name'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onToggle(name),
          child: CustomPaint(
            painter: _SegmentPainter(
              points: points,
              scale: scale,
              offset: box.topLeft,
              lit: isLit,
              color: color,
              glow: widget.glow,
            ),
          ),
        ),
      ),
    );
  }
}

Rect _boundsOf(List<Offset> pts) {
  var l = pts.first.dx, r = pts.first.dx, t = pts.first.dy, b = pts.first.dy;
  for (final p in pts) {
    if (p.dx < l) l = p.dx;
    if (p.dx > r) r = p.dx;
    if (p.dy < t) t = p.dy;
    if (p.dy > b) b = p.dy;
  }
  return Rect.fromLTRB(l, t, r, b);
}

/// 平面几何单位：140×240（与原型 child-lock-prototype-flutter.html 同源），
/// 段厚 18（半厚 9）、段半长 46、斜切 45° 端头
const double _unitWidth = 140;
const double _unitHeight = 240;

const Map<String, List<Offset>> _geometry = <String, List<Offset>>{
  'a': [
    Offset(24, 10),
    Offset(33, 1),
    Offset(107, 1),
    Offset(116, 10),
    Offset(107, 19),
    Offset(33, 19),
  ],
  'g': [
    Offset(24, 120),
    Offset(33, 111),
    Offset(107, 111),
    Offset(116, 120),
    Offset(107, 129),
    Offset(33, 129),
  ],
  'd': [
    Offset(24, 230),
    Offset(33, 221),
    Offset(107, 221),
    Offset(116, 230),
    Offset(107, 239),
    Offset(33, 239),
  ],
  'f': [
    Offset(20, 19),
    Offset(29, 28),
    Offset(29, 102),
    Offset(20, 111),
    Offset(11, 102),
    Offset(11, 28),
  ],
  'b': [
    Offset(120, 19),
    Offset(129, 28),
    Offset(129, 102),
    Offset(120, 111),
    Offset(111, 102),
    Offset(111, 28),
  ],
  'e': [
    Offset(20, 129),
    Offset(29, 138),
    Offset(29, 212),
    Offset(20, 221),
    Offset(11, 212),
    Offset(11, 138),
  ],
  'c': [
    Offset(120, 129),
    Offset(129, 138),
    Offset(129, 212),
    Offset(120, 221),
    Offset(111, 212),
    Offset(111, 138),
  ],
};

/// 段形绘制：亮 = 实色（可叠辉光），暗 = 同色 9% 透明度（深浅双轨自动适配）
class _SegmentPainter extends CustomPainter {
  _SegmentPainter({
    required this.points,
    required this.scale,
    required this.offset,
    required this.lit,
    required this.color,
    required this.glow,
  });

  final List<Offset> points;
  final double scale;
  final Offset offset;
  final bool lit;
  final Color color;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final p = (points[i] - offset) * scale;
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    if (lit && glow) {
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawPath(
      path,
      Paint()..color = lit ? color : color.withValues(alpha: 0.09),
    );
  }

  @override
  bool shouldRepaint(_SegmentPainter old) =>
      old.lit != lit || old.color != color || old.glow != glow;
}
