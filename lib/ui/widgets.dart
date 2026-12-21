import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../domain/models.dart';
import '../l10n/gen/app_localizations.dart';

const _palette = <int>[
  0xFF4ADE80, 0xFF60A5FA, 0xFFF0883E, 0xFFC084FC, 0xFFF472B6,
  0xFF34D399, 0xFFFACC15, 0xFF22D3EE, 0xFFA78BFA,
];

Color colorForName(String name) {
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return Color(_palette[h % _palette.length]);
}

Color? namedColor(String? n) {
  switch (n) {
    case 'mint':
    case 'green':
      return const Color(0xFF4ADE80);
    case 'pink':
      return const Color(0xFFF472B6);
    case 'blue':
      return const Color(0xFF60A5FA);
    case 'orange':
      return const Color(0xFFF0883E);
    case 'purple':
      return const Color(0xFFC084FC);
    case 'yellow':
      return const Color(0xFFFACC15);
    case 'red':
      return const Color(0xFFF85149);
    case 'cyan':
      return const Color(0xFF22D3EE);
    default:
      return null;
  }
}

/// Project / repo avatar: override|url image, else monogram on a colored tile.
class ProjectAvatar extends StatelessWidget {
  final String name;
  final ProjectIcon? icon;
  final double size;

  const ProjectAvatar({
    super.key,
    required this.name,
    this.icon,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final fg = colorForName(name);
    final bg = namedColor(icon?.color) ?? fg;
    final img = _imageChild(fg, bg);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: img ?? _monogram(fg, bg),
    );
  }

  Widget _monogram(Color fg, Color bg) => Container(
    foregroundDecoration: BoxDecoration(
      color: bg.withAlpha(40),
      borderRadius: BorderRadius.circular(size * 0.28),
      border: Border.all(color: bg.withAlpha(90), width: 1),
    ),
    child: Center(
      child: Text(
        _initial(name),
        style: TextStyle(
          color: fg,
          fontWeight: FontWeight.w600,
          fontSize: size * 0.42,
        ),
      ),
    ),
  );

  Widget? _imageChild(Color fg, Color bg) {
    final src = icon?.image;
    if (src == null || src.isEmpty) return null;
    if (src.startsWith('data:')) {
      final comma = src.indexOf(',');
      if (comma == -1) return null;
      final header = src.substring(0, comma).toLowerCase();
      final isSvg = header.startsWith('data:image/svg');
      final payload = src.substring(comma + 1);
      if (header.contains(';base64')) {
        try {
          final bytes = base64.decode(payload);
          if (isSvg) {
            return SvgPicture.memory(
              bytes,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _monogram(fg, bg),
            );
          }
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _monogram(fg, bg),
          );
        } catch (_) {
          return null;
        }
      }
      if (!isSvg || payload.isEmpty) return null;
      return SvgPicture.string(
        payload,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _monogram(fg, bg),
      );
    }
    if (src.startsWith('http://') || src.startsWith('https://')) {
      final path = Uri.tryParse(src)?.path.toLowerCase() ?? '';
      if (path.endsWith('.svg')) {
        return SvgPicture.network(
          src,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _monogram(fg, bg),
        );
      }
      return Image.network(
        src,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _monogram(fg, bg),
      );
    }
    return null;
  }

  String _initial(String n) =>
      n.isEmpty ? '?' : n.trim().characters.first.toString().toUpperCase();
}

class AgentStatusIndicator extends StatelessWidget {
  final AgentIndicatorState state;
  const AgentStatusIndicator({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final color = _agentAccentColor(state.state, context);
    final background = state.state == AgentRunState.idle
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : color.withAlpha(31);
    final label = switch (state.state) {
      AgentRunState.working => l.agentRunning,
      AgentRunState.retrying => l.agentRetrying,
      AgentRunState.failed => l.agentFailed,
      AgentRunState.idle => l.agentIdle,
      AgentRunState.unread => l.agentUnread,
      AgentRunState.paused => state.pauseReason == AgentPauseReason.permission
          ? l.agentNeedAuth
          : l.agentNeedChoice,
    };
    final dot = switch (state.state) {
      AgentRunState.working => _HaloDot(
          key: const ValueKey('working'), color: color),
      AgentRunState.retrying => _HaloDot(
          key: const ValueKey('retrying'), color: color),
      AgentRunState.failed => _StaticDot(
          key: const ValueKey('failed'), color: color),
      AgentRunState.idle => _StaticDot(
          key: const ValueKey('idle'), color: color, alpha: 140),
      AgentRunState.unread => _StaticDot(
          key: const ValueKey('unread'), color: color),
      AgentRunState.paused => _StaticDot(
          key: const ValueKey('paused'), color: color),
    };
    final text = state.pendingCount > 1 ? '$label · ${state.pendingCount}' : label;
    return Semantics(
      label: 'Agent $label${state.pendingCount > 1 ? l.agentPendingCount(state.pendingCount) : ''}',
      excludeSemantics: true,
      child: RepaintBoundary(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 120),
                child: dot,
              ),
              const SizedBox(width: 5),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 120),
                child: Text(text,
                    key: ValueKey(text),
                    style: TextStyle(
                        color: color,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Status name for [state], used as tooltip by the compact indicators below.
String _agentStatusLabel(AgentIndicatorState state, AppLocalizations l) =>
    switch (state.state) {
      AgentRunState.working => l.agentRunning,
      AgentRunState.retrying => l.agentRetrying,
      AgentRunState.failed => l.agentFailed,
      AgentRunState.idle => l.agentIdle,
      AgentRunState.unread => l.agentUnread,
      AgentRunState.paused =>
        state.pauseReason == AgentPauseReason.permission
            ? l.agentNeedAuth
            : l.agentNeedChoice,
    };

/// Five-color dot palette, one row per brightness. Dark theme keeps the
/// openbuilder-desktop session dots (tokens.css --status-running /
/// --status-error / --status-waiting, tuned for #0E0F12). Light theme darkens
/// green/red to >= 4.5:1 on #F7F8FA — the accent also paints the pill label
/// text (11.5px), not just the dot. The waiting amber
/// keeps the desktop light value #B8860B: darker compliant variants read as
/// mud-brown and lose meaning when the dot is used alone (recognition over
/// contrast, per design-error-message §3.3). Unread blue matches the desktop
/// --status-unread tokens (#58A6FF dark / #0969DA light, GitHub blue) so the
/// marker reads the same across clients. Single source of truth for the
/// pill and the compact indicators: working = green (breathing), retrying =
/// red (breathing, red only flags the error cause), failed = red (static,
/// terminal), paused/waiting = amber (static), unread = blue (static,
/// produced-but-unreviewed), idle = outline gray (static).
Color _agentAccentColor(AgentRunState state, BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (state) {
    AgentRunState.working =>
      dark ? const Color(0xFF1DAE4E) : const Color(0xFF15803D),
    AgentRunState.retrying =>
      dark ? const Color(0xFFE5484D) : const Color(0xFFB91C1C),
    AgentRunState.failed =>
      dark ? const Color(0xFFE5484D) : const Color(0xFFB91C1C),
    AgentRunState.paused =>
      dark ? const Color(0xFFFBBF24) : const Color(0xFFB8860B),
    AgentRunState.unread =>
      dark ? const Color(0xFF58A6FF) : const Color(0xFF0969DA),
    AgentRunState.idle => Theme.of(context).colorScheme.outline,
  };
}

/// Compact, dot-only agent status indicator: the same dot used by
/// [AgentStatusIndicator] but without the pill or label. A [Tooltip] carries
/// the status name. Used where horizontal space is limited (e.g. one dot per
/// session in the project list).
class AgentStatusGlyph extends StatelessWidget {
  final AgentIndicatorState state;
  final double size;
  const AgentStatusGlyph({super.key, required this.state, this.size = 16});

  @override
  Widget build(BuildContext context) {
    final color = _agentAccentColor(state.state, context);
    final glyph = switch (state.state) {
      AgentRunState.working ||
      AgentRunState.retrying => _HaloDot(color: color),
      AgentRunState.failed => _StaticDot(color: color),
      AgentRunState.paused => _StaticDot(color: color),
      AgentRunState.unread => _StaticDot(color: color),
      AgentRunState.idle => _StaticDot(color: color, alpha: 140),
    };
    return Tooltip(
      message: _agentStatusLabel(state, AppLocalizations.of(context)!),
      child: SizedBox(
        width: size,
        height: size,
        child: Center(child: glyph),
      ),
    );
  }
}

/// A compact status + count badge: the status glyph followed by the session
/// count, with no status label. Shown when a project has too many sessions to
/// display per-session glyphs.
class AgentStatusCountChip extends StatelessWidget {
  final AgentIndicatorState state;
  final int count;
  const AgentStatusCountChip(
      {super.key, required this.state, required this.count});

  @override
  Widget build(BuildContext context) {
    final color = _agentAccentColor(state.state, context);
    final background = state.state == AgentRunState.idle
        ? Theme.of(context).colorScheme.surfaceContainerHighest
        : color.withAlpha(31);
    return Tooltip(
      message: '$count ${_agentStatusLabel(state, AppLocalizations.of(context)!)}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AgentStatusGlyph(state: state, size: 13),
            const SizedBox(width: 3),
            Text('$count',
                style: TextStyle(
                    fontSize: 11,
                    color: color,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

class _HaloDot extends StatefulWidget {
  final Color color;
  const _HaloDot({super.key, required this.color});

  @override
  State<_HaloDot> createState() => _HaloDotState();
}

class _HaloDotState extends State<_HaloDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) {
        final value = MediaQuery.disableAnimationsOf(context)
            ? 0.5
            : Curves.easeInOut.transform(_controller.value);
        return SizedBox.square(
          dimension: 13,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.scale(
                scale: 0.75 + value * 0.4,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: widget.color.withAlpha((51 + value * 89).round()),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: widget.color,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StaticDot extends StatelessWidget {
  final Color color;
  final int alpha;
  const _StaticDot({super.key, required this.color, this.alpha = 255});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 13,
      child: Center(
        child: Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: color.withAlpha(alpha),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

String relTime(int ms) {
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  final d = DateTime.now().difference(dt);
  if (d.isNegative) return 'now';
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  return '${dt.month}/${dt.day}';
}

/// A subtle SSE connection status indicator (small dot).
/// Green = connected, amber = connecting/reconnecting, hidden = disconnected.
class SseStatusDot extends StatelessWidget {
  final bool connected;
  final bool reconnecting;
  final double size;
  const SseStatusDot({super.key, required this.connected, this.reconnecting = false, this.size = 8});

  @override
  Widget build(BuildContext context) {
    if (kReleaseMode) return const SizedBox.shrink();
    // Disconnected: don't show.
    if (!connected && !reconnecting) return const SizedBox.shrink();

    final l = AppLocalizations.of(context)!;
    final (color, tooltip) = switch ((connected, reconnecting)) {
      (true, _) => (const Color(0xFF3FB950), l.sseConnected),
      (false, true) => (const Color(0xFFF0883E), l.sseReconnecting),
      (false, false) => (const Color(0xFF3FB950), ''),
    };
    return Tooltip(
      message: tooltip,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: Theme.of(context).colorScheme.surface,
            width: 1.5,
          ),
          boxShadow: reconnecting
              ? [
                  BoxShadow(
                    color: color.withAlpha(80),
                    blurRadius: 6,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  final VoidCallback? onRetry;
  const ErrorView({this.onRetry, super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off,
                size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(l.errorViewTitle,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(l.errorViewHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.outline)),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: Text(l.retry)),
            ],
          ],
        ),
      ),
    );
  }
}

Widget emptyScrollable(Widget child) {
  return LayoutBuilder(
    builder: (context, constraints) => ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: constraints.maxHeight * 0.35),
        child,
      ],
    ),
  );
}

const appBarActionsTrailing = SizedBox(width: 4);

const popupMenuAnimationStyle = AnimationStyle(
  duration: Duration(milliseconds: 120),
  curve: Curves.easeOutCubic,
);
