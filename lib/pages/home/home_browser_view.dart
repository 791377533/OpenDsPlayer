import 'package:ds_player/pages/browser/browser_page.dart';
import 'package:material_ui/material_ui.dart';

/// 首页浏览器宿主适配（≤60 行）：只做尺寸/背景与 BrowserPage 的装配。
///
/// 真正的浏览器实现见 `lib/pages/browser/`（L0 服务 → L1 controller →
/// L2 widgets → L3 BrowserPage）。原有 `homeweb.*` 语义 id 与
/// `searchengine` / `homewebnav` 动作保持向后兼容。
class HomeBrowserView extends StatelessWidget {
  const HomeBrowserView({super.key});

  @override
  Widget build(BuildContext context) => const BrowserPage();
}
