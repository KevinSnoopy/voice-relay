import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';
import 'components.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key, required this.state, this.embedded = false});

  final AppState state;
  /// Embedded in the tab shell: no Scaffold/AppBar/back button.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final items = state.history;
        final body = items.isEmpty
            ? const _EmptyHistory()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) => VrHistoryTile(
                  entry: items[index],
                  onCopy: () => _copy(context, items[index].text),
                  onInject: () => state.reinjectHistory(items[index].text),
                  onDelete: () => state.deleteHistory(items[index].id),
                ),
              );
        if (embedded) {
          return SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: VrSectionTitle(
                    '历史记录',
                    large: true,
                    trailing: items.isNotEmpty
                        ? TextButton(
                            onPressed: () => _clear(context),
                            child: const Text('清空'),
                          )
                        : null,
                  ),
                ),
                Expanded(child: body),
              ],
            ),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('历史记录'),
            actions: [
              if (items.isNotEmpty)
                TextButton(
                  onPressed: () => _clear(context),
                  child: const Text('清空'),
                ),
            ],
          ),
          body: SafeArea(child: body),
        );
      },
    );
  }

  Future<void> _clear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空历史记录？'),
        content: const Text('只删除手机上的本地记录，不影响 Mac 上的最近一条。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) await state.clearHistory();
  }

  void _copy(BuildContext context, String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory();

  @override
  Widget build(BuildContext context) {
    return const VrEmptyState(
      icon: Icons.history_rounded,
      title: '还没有历史记录',
      message: '每次识别并尝试上屏后，文字会保存在这里。',
    );
  }
}
