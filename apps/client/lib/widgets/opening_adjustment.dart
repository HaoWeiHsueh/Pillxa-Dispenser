import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dialog_confirmation.dart';
import 'opening_slider.dart';

class OpeningAdjustment extends StatefulWidget {
  const OpeningAdjustment({
    super.key,
    required this.gate,
    required this.enabled,
    required this.trySubmit,
  });

  final double gate;
  final bool enabled;
  // Return false while another device command is in flight.
  final bool Function(double gate) trySubmit;

  @override
  State<OpeningAdjustment> createState() => _OpeningAdjustmentState();
}

class _OpeningAdjustmentState extends State<OpeningAdjustment> {
  final portal = OverlayPortalController();
  Timer? hideTimer;
  Timer? submitTimer;
  late double value;
  double? lastSubmitted;
  double? keyStart;
  bool dragging = false;

  void show() {
    hideTimer?.cancel();
    if (!portal.isShowing) {
      if (submitTimer?.isActive != true) {
        value = widget.gate;
        lastSubmitted = value;
      }
      portal.show();
    }
  }

  void hideSoon() {
    if (dragging || keyStart != null) return;
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(milliseconds: 1500), portal.hide);
  }

  void submit() {
    submitTimer?.cancel();
    if (!widget.enabled || value == lastSubmitted) return;
    if (widget.trySubmit(value)) {
      lastSubmitted = value;
    } else {
      submitTimer = Timer(const Duration(milliseconds: 100), submit);
    }
  }

  void adjustWithKeys(KeyEvent event) {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final left = pressed.contains(LogicalKeyboardKey.arrowLeft);
    final right = pressed.contains(LogicalKeyboardKey.arrowRight);
    if (event is KeyUpEvent) {
      if (!left && !right && keyStart != null) {
        if (keyStart != value) submit();
        keyStart = null;
        hideSoon();
      }
      return;
    }
    show();
    keyStart ??= value;
    if (left == right) return;
    submitTimer?.cancel();
    setState(() {
      value = ((value * 100).round() + (left ? 1 : -1)).clamp(0, 100) / 100;
    });
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    submitTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton.icon(
      key: const ValueKey('adjust-opening'),
      icon: const Icon(Icons.tune_rounded, size: 18),
      label: const Text('调整开口'),
      onPressed: widget.enabled
          ? () {
              show();
              hideSoon();
            }
          : null,
    );
    if (!widget.enabled) return button;
    return WindowsKeys(
      keys: {LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight},
      onKey: adjustWithKeys,
      child: OverlayPortal.overlayChildLayoutBuilder(
        controller: portal,
        overlayChildBuilder: (context, info) {
          final anchor = MatrixUtils.transformRect(
            info.childPaintTransform,
            Offset.zero & info.childSize,
          );
          const margin = 8.0;
          final width = math.min(224.0, info.overlaySize.width - 2 * margin);
          final x = (anchor.center.dx - width / 2).clamp(
            margin,
            info.overlaySize.width - width - margin,
          );
          final above = anchor.top >= 72 + MediaQuery.paddingOf(context).top;
          final tip = (anchor.center.dx - x).clamp(14.0, width - 14);
          return Positioned(
            left: x,
            width: width,
            bottom: above ? info.overlaySize.height - anchor.top + 2 : null,
            top: above ? null : anchor.bottom + 2,
            child: MouseRegion(
              onEnter: (_) => hideTimer?.cancel(),
              onExit: (_) => hideSoon(),
              child: PhysicalShape(
                clipper: _BubbleShape(tip, above),
                elevation: 4,
                shadowColor: Colors.black38,
                color: Theme.of(context).colorScheme.surface,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    above ? 0 : 7,
                    12,
                    above ? 7 : 0,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: OpeningSlider(
                      gate: value,
                      onChangeStart: () {
                        dragging = true;
                        hideTimer?.cancel();
                      },
                      onChanged: (v) {
                        setState(() => value = v);
                        submitTimer?.cancel();
                        submitTimer = Timer(
                          const Duration(milliseconds: 400),
                          submit,
                        );
                      },
                      onChangeEnd: () {
                        dragging = false;
                        submit();
                        hideSoon();
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: MouseRegion(
          onEnter: defaultTargetPlatform == TargetPlatform.windows
              ? (_) => show()
              : null,
          onExit: (_) => hideSoon(),
          child: button,
        ),
      ),
    );
  }
}

class _BubbleShape extends CustomClipper<Path> {
  const _BubbleShape(this.tip, this.above);
  final double tip;
  final bool above;

  @override
  Path getClip(Size size) {
    final edge = above ? size.height - 7 : 7.0;
    final body = Rect.fromLTRB(
      0,
      above ? 0 : edge,
      size.width,
      above ? edge : size.height,
    );
    return Path.combine(
      PathOperation.union,
      Path()
        ..addRRect(RRect.fromRectAndRadius(body, const Radius.circular(12))),
      Path()
        ..moveTo(tip - 7, edge)
        ..lineTo(tip, above ? size.height : 0)
        ..lineTo(tip + 7, edge)
        ..close(),
    );
  }

  @override
  bool shouldReclip(_BubbleShape old) => old.tip != tip || old.above != above;
}
