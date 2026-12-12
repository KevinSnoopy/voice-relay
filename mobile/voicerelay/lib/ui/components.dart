import 'package:flutter/material.dart';

import '../state/history_entry.dart';
import 'theme.dart';
import 'tokens.dart';

/// Shared UI atoms (docs/12, doc2 §9). Values come from design tokens so the
/// phone keeps one visual language as pages are added.
class VrSectionTitle extends StatelessWidget {
  const VrSectionTitle(this.title, {super.key, this.trailing, this.large = false});

  final String title;
  final Widget? trailing;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: large ? VRTokens.fontTitle : VRTokens.fontSection,
            fontWeight: large ? FontWeight.w700 : FontWeight.w600,
            color: vrInkOf(context),
          ),
        ),
        if (trailing != null) ...[
          const Spacer(),
          trailing!,
        ],
      ],
    );
  }
}

class VrCardSurface extends StatelessWidget {
  const VrCardSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(VRTokens.spaceMd),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: vrSurfaceOf(context),
        borderRadius: BorderRadius.circular(VRTokens.radiusCard),
        border: Border.all(color: vrBorderOf(context)),
      ),
      child: child,
    );
  }
}

class VrEmptyState extends StatelessWidget {
  const VrEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
  });

  final IconData icon;
  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(VRTokens.spaceXl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: vrPrimary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(icon, color: vrPrimary, size: 30),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: vrInkOf(context)),
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: vrMutedOf(context), height: 1.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class VrStatusDot extends StatelessWidget {
  const VrStatusDot({super.key, required this.active, this.size = 8});

  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: active ? vrSuccess : vrMutedOf(context).withValues(alpha: 0.4),
        shape: BoxShape.circle,
      ),
    );
  }
}
/// Light-theme status capsule used by the connection bar.
class VrStatusPill extends StatelessWidget {
  const VrStatusPill({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(VRTokens.radiusChip),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class VrDeviceCard extends StatelessWidget {
  const VrDeviceCard({
    super.key,
    required this.name,
    required this.subtitle,
    required this.online,
  });

  final String name;
  final String subtitle;
  final bool online;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.laptop_mac_rounded),
        title: Text(name),
        subtitle: Text(subtitle),
        trailing: Text(
          online ? '在线' : '离线',
          style: TextStyle(fontSize: 11, color: online ? vrSuccess : vrMutedOf(context)),
        ),
      ),
    );
  }
}

class VrMetaChip extends StatelessWidget {
  const VrMetaChip({super.key, required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final chipColor = color ?? vrMutedOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: chipColor.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(text, style: TextStyle(fontSize: 9, color: chipColor)),
    );
  }
}

class VrHistoryTile extends StatelessWidget {
  const VrHistoryTile({
    super.key,
    required this.entry,
    required this.onCopy,
    required this.onInject,
    required this.onDelete,
  });

  final HistoryEntry entry;
  final VoidCallback onCopy;
  final VoidCallback onInject;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final color = entry.path == 'ime'
        ? vrPrimary
        : entry.ok
            ? vrSuccess
            : vrWarning;
    final icon = entry.path == 'ime'
        ? Icons.arrow_upward_rounded
        : entry.ok
            ? Icons.check_circle_rounded
            : Icons.error_outline_rounded;

    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: vrRecording.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(VRTokens.radiusCard),
        ),
        child: const Icon(Icons.delete_outline_rounded, color: vrRecording),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: vrSurfaceOf(context),
          borderRadius: BorderRadius.circular(VRTokens.radiusCard),
          border: Border.all(color: vrBorderOf(context)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.text,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, height: 1.45, color: vrInkOf(context)),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      VrMetaChip(text: entry.timeLabel),
                      VrMetaChip(text: entry.statusLabel, color: color),
                      if (entry.app != null && entry.app!.isNotEmpty) VrMetaChip(text: entry.app!),
                      if (entry.ms > 0) VrMetaChip(text: '${entry.ms} ms'),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '重新输入到 Mac',
              onPressed: onInject,
              icon: const Icon(Icons.send_rounded, size: 17, color: vrPrimary),
            ),
            IconButton(
              tooltip: '复制',
              onPressed: onCopy,
              icon: Icon(Icons.copy_rounded, size: 17, color: vrMutedOf(context)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Option model for the text-mode selector (AI processing mode in doc2 §9).
class VrModeOption {
  const VrModeOption({required this.id, required this.label, required this.hint});

  final String id;
  final String label;
  final String hint;
}

class VrModeSelector extends StatelessWidget {
  const VrModeSelector({
    super.key,
    required this.options,
    required this.selectedId,
    required this.onSelect,
    required this.confirmMode,
    required this.onConfirmChanged,
  });

  final List<VrModeOption> options;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final bool confirmMode;
  final ValueChanged<bool> onConfirmChanged;

  @override
  Widget build(BuildContext context) {
    final selected = options.firstWhere(
      (option) => option.id == selectedId,
      orElse: () => options.first,
    );
    return VrCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('输入模式', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vrInkOf(context))),
              const Spacer(),
              FilterChip(
                label: const Text('确认后发送', style: TextStyle(fontSize: 11)),
                selected: confirmMode,
                onSelected: onConfirmChanged,
                visualDensity: VisualDensity.compact,
                selectedColor: vrPrimary.withValues(alpha: 0.14),
                checkmarkColor: vrPrimary,
              ),
            ],
          ),
          const SizedBox(height: VRTokens.spaceSm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final option in options) ...[
                  ChoiceChip(
                    label: Text(option.label, style: const TextStyle(fontSize: 11)),
                    selected: selectedId == option.id,
                    onSelected: (_) => onSelect(option.id),
                    visualDensity: VisualDensity.compact,
                    selectedColor: vrPrimary.withValues(alpha: 0.14),
                    labelStyle: TextStyle(
                      fontSize: 11,
                      color: selectedId == option.id ? vrPrimary : vrMutedOf(context),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            selected.hint + (confirmMode ? ' · 识别后先在手机上确认' : ''),
            style: TextStyle(fontSize: 10, color: vrMutedOf(context)),
          ),
        ],
      ),
    );
  }
}

/// The hold-to-talk mic button (VoiceRecordButton in doc2 §9) with pulse rings
/// and level-driven halo. Gesture handling stays with the caller.
class VrRecordButton extends StatefulWidget {
  const VrRecordButton({
    super.key,
    required this.listening,
    required this.enabled,
    required this.level,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });

  final bool listening;
  final bool enabled;
  final int level;
  final void Function(PointerDownEvent) onDown;
  final void Function(PointerMoveEvent) onMove;
  final void Function(PointerUpEvent) onUp;
  final void Function(PointerCancelEvent) onCancel;

  @override
  State<VrRecordButton> createState() => _VrRecordButtonState();
}

class _VrRecordButtonState extends State<VrRecordButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.listening) _pulse.repeat();
  }

  @override
  void didUpdateWidget(covariant VrRecordButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.listening && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.listening && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final listening = widget.listening;
    final size = listening ? 120.0 : 112.0;
    return SizedBox(
      width: 184,
      height: 158,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (listening)
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) {
                return Stack(
                  alignment: Alignment.center,
                  children: List.generate(3, (index) {
                    final t = (_pulse.value + index / 3) % 1.0;
                    final ring = size + 54 * t;
                    return Container(
                      width: ring,
                      height: ring,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: vrRecording.withValues(alpha: (1 - t) * 0.32),
                          width: 2,
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          if (listening)
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final wave = (1 - (_pulse.value * 2 - 1).abs()).clamp(0.0, 1.0);
                final level = (widget.level / 100).clamp(0.0, 1.0);
                final halo = size + 18 + wave * 8 + level * 16;
                return Container(
                  width: halo,
                  height: halo,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: vrRecording.withValues(alpha: 0.05 + wave * 0.04 + level * 0.08),
                  ),
                );
              },
            ),
          Listener(
            onPointerDown: widget.enabled ? widget.onDown : null,
            onPointerMove: widget.onMove,
            onPointerUp: widget.onUp,
            onPointerCancel: widget.onCancel,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: !widget.enabled
                      ? [vrMuted.withValues(alpha: 0.3), vrMuted.withValues(alpha: 0.2)]
                      : listening
                          ? [VRTokens.recordLight, VRTokens.recordDeep]
                          : [vrPrimaryLight, vrPrimary],
                ),
                boxShadow: widget.enabled
                    ? [
                        BoxShadow(
                          color: (listening ? vrRecording : vrPrimary).withValues(alpha: 0.3),
                          blurRadius: listening ? 30 : 20,
                          spreadRadius: listening ? 8 : 2,
                        ),
                      ]
                    : null,
              ),
              child: Icon(
                listening ? Icons.stop_rounded : Icons.mic_rounded,
                color: widget.enabled ? Colors.white : Colors.white70,
                size: 42,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Listening level bar (AudioWaveform in doc2 §9 is a single bar here).
class VrLevelBar extends StatelessWidget {
  const VrLevelBar({super.key, required this.value, this.color = vrRecording});

  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: (value / 100).clamp(0.0, 1.0),
        minHeight: 4,
        backgroundColor: vrBorderOf(context),
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}

class VrQuickPhrases extends StatelessWidget {
  const VrQuickPhrases({
    super.key,
    required this.phrases,
    required this.busy,
    required this.onTap,
  });

  final List<String> phrases;
  final bool busy;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return VrCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('快捷短语', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vrInkOf(context))),
          const SizedBox(height: VRTokens.spaceSm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final phrase in phrases)
                ActionChip(
                  label: Text(phrase,
                      style: const TextStyle(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: vrPrimary.withValues(alpha: 0.06),
                  onPressed: busy ? null : () => onTap(phrase),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Confirm-mode review card (TranscriptionCard in doc2 §9).
class VrReviewCard extends StatefulWidget {
  const VrReviewCard({
    super.key,
    required this.initialText,
    required this.rawText,
    required this.latencyMs,
    this.modeLabel,
    required this.busy,
    required this.onCancel,
    required this.onSend,
  });

  final String initialText;
  final String? rawText;
  final int latencyMs;
  final String? modeLabel;
  final bool busy;
  final VoidCallback onCancel;
  final ValueChanged<String> onSend;

  @override
  State<VrReviewCard> createState() => _VrReviewCardState();
}

class _VrReviewCardState extends State<VrReviewCard> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.rawText;
    return Container(
      padding: const EdgeInsets.all(VRTokens.spaceMd),
      decoration: BoxDecoration(
        color: vrPrimary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(VRTokens.radiusCard),
        border: Border.all(color: vrPrimary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.edit_note_rounded, size: 18, color: vrPrimary),
              const SizedBox(width: 6),
              const Text('确认后发送',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vrPrimary)),
              if (widget.modeLabel != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: vrPrimary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(widget.modeLabel!,
                      style: const TextStyle(fontSize: 9, color: vrPrimary)),
                ),
              ],
              const Spacer(),
              Text('${widget.latencyMs} ms', style: TextStyle(fontSize: 10, color: vrMutedOf(context))),
            ],
          ),
          const SizedBox(height: VRTokens.spaceSm),
          TextField(
            controller: _controller,
            minLines: 2,
            maxLines: 6,
            style: TextStyle(fontSize: 14, color: vrInkOf(context), height: 1.45),
            decoration: InputDecoration(
              filled: true,
              fillColor: vrSurfaceOf(context),
              contentPadding: const EdgeInsets.all(10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              isDense: true,
            ),
          ),
          if (raw != null && raw.isNotEmpty && raw != widget.initialText) ...[
            const SizedBox(height: 6),
            Text('原文：$raw',
                style: TextStyle(fontSize: 10, color: vrMutedOf(context)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: VRTokens.spaceSm),
          Row(
            children: [
              TextButton(
                onPressed: widget.busy ? null : widget.onCancel,
                child: const Text('取消'),
              ),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: widget.busy ? null : () => widget.onSend(_controller.text),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: Text(widget.busy ? '发送中…' : '发送到 Mac'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Home-screen preview of the latest inputs (doc2 §2 M-05 "最近输入").
class VrRecentInputs extends StatelessWidget {
  const VrRecentInputs({
    super.key,
    required this.entries,
    required this.onOpenAll,
    required this.onTapEntry,
    this.maxItems = 2,
  });

  final List<HistoryEntry> entries;
  final VoidCallback onOpenAll;
  final ValueChanged<HistoryEntry> onTapEntry;
  final int maxItems;

  @override
  Widget build(BuildContext context) {
    final items = entries.take(maxItems).toList();
    return VrCardSurface(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('最近输入', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: vrInkOf(context))),
              const Spacer(),
              TextButton(
                onPressed: onOpenAll,
                child: const Text('查看全部', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
          for (final entry in items)
            InkWell(
              onTap: () => onTapEntry(entry),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: vrInkOf(context), height: 1.35),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        VrMetaChip(text: entry.timeLabel),
                        const SizedBox(width: 6),
                        VrMetaChip(
                          text: entry.statusLabel,
                          color: entry.path == 'ime'
                              ? vrPrimary
                              : entry.ok
                                  ? vrSuccess
                                  : vrWarning,
                        ),
                        const Spacer(),
                        Icon(Icons.keyboard_return_rounded, size: 13, color: vrMutedOf(context)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
