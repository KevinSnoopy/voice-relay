import '../state/app_state.dart';

String macFocusStatusText(AppState state) {
  if (state.frontEditable) {
    final count = state.frontFieldCount;
    final index = state.frontFocusedIndex;
    if (count != null && count > 0 && index != null && index > 0) {
      return '可直接输入 · 输入框 $index/$count';
    }
    if (count != null && count > 0) return '可直接输入 · 发现 $count 个输入框';
    return '当前输入框已聚焦，可直接语音输入';
  }
  switch (state.frontFocusReason) {
    case 'no_accessibility':
      return '缺少辅助功能权限，无法读取或定位输入框；请在 Mac 系统设置中授权';
    case 'secure_input':
      return '安全输入已开启（如密码框），系统禁止读取和自动操作';
    case 'no_app':
      return '未检测到前台 App，请先切换到 Mac 上的目标窗口';
    case 'not_editable':
      final count = state.frontFieldCount;
      if (count != null && count > 0) return '当前焦点不是文本框 · 发现 $count 个可选输入框';
      return '当前焦点不是可编辑文本框，可尝试重新选择输入框';
    case 'no_focus':
      final count = state.frontFieldCount;
      if (count != null && count > 0) return '当前未输入 · 有 $count 个可选输入框';
      if (count == 0) return '当前 App 未发现可编辑输入框，请先点选网页或文档中的输入位置';
      return '当前没有文本输入焦点，可尝试自动选择输入框';
    default:
      return '当前 App 没有可输入焦点';
  }
}
