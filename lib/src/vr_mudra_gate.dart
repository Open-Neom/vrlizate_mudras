import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'vr_mudra_topology_reader.dart';

/// Snapshot returned each frame by [VrMudraGate].
@immutable
class VrMudraGateState {
  const VrMudraGateState({
    required this.armed,
    required this.requireGate,
    required this.stackedDetected,
    required this.holdProgress,
    required this.justToggled,
  });

  static const VrMudraGateState initial = VrMudraGateState(
    armed: false,
    requireGate: true,
    stackedDetected: false,
    holdProgress: 0.0,
    justToggled: false,
  );

  /// True when the vMudra reader is actively interpreting gestures.
  final bool armed;

  /// When false, the gate acts as always-armed (power-user mode).
  final bool requireGate;

  /// True on frames where both hands are stacked one over the other.
  final bool stackedDetected;

  /// Radial charging progress (`0.0 .. 1.0`) while holding stacked hands.
  final double holdProgress;

  /// Edge-triggered flag (`true` on the single frame `armed` flipped).
  final bool justToggled;

  bool get isEffectiveArmed => !requireGate || armed;

  @override
  bool operator ==(Object other) =>
      other is VrMudraGateState &&
      other.armed == armed &&
      other.requireGate == requireGate &&
      other.stackedDetected == stackedDetected &&
      (other.holdProgress - holdProgress).abs() < 0.015 &&
      other.justToggled == justToggled;

  @override
  int get hashCode => Object.hash(
    armed,
    requireGate,
    stackedDetected,
    (holdProgress * 60).round(),
    justToggled,
  );
}

/// **Dhyana Stacked-Hands Activation Gate**.
///
/// Requires placing one hand neatly over the other (both hands relaxed/open,
/// horizontally aligned, vertically stacked or overlapping, and close in depth)
/// for [holdDurationSeconds] (`0.60 s`) to cleanly toggle vMudra reading
/// **ON ↔ OFF**. Eliminates Midas-touch false triggers during everyday hand
/// movement, grabbing props, or resting hands.
class VrMudraGate {
  VrMudraGate({
    this.holdDurationSeconds = 0.48,
    this.cooldownSeconds = 1.15,
    this.dropoutGraceSeconds = 0.28,
    this.maxHorizontalNormDelta = 0.30,
    this.maxVerticalNormDelta = 0.30,
    this.maxDepthDeltaMeters = 0.28,
    this.maxHeadRelDistanceMeters = 0.28,
    bool initialArmed = false,
    bool requireGate = true,
  }) : _armed = initialArmed,
       _requireGate = requireGate;

  final double holdDurationSeconds;
  final double cooldownSeconds;
  final double dropoutGraceSeconds;
  final double maxHorizontalNormDelta;
  final double maxVerticalNormDelta;
  final double maxDepthDeltaMeters;
  final double maxHeadRelDistanceMeters;

  bool _armed;
  bool _requireGate;
  double _holdAccumSeconds = 0.0;
  double _graceRemaining = 0.0;
  double _cooldownUntilSeconds = -1e9;
  bool _awaitingSeparation = false;
  double? _lastTimeSeconds;
  double? _lastStackedCapture;

  bool get armed => _armed;
  bool get requireGate => _requireGate;
  bool get isEffectiveArmed => !_requireGate || _armed;

  void setArmed(bool value) {
    _armed = value;
    _holdAccumSeconds = 0.0;
    _graceRemaining = 0.0;
    _lastStackedCapture = null;
  }

  void setRequireGate(bool value) {
    _requireGate = value;
    if (!value) {
      _armed = true;
    }
    _holdAccumSeconds = 0.0;
    _graceRemaining = 0.0;
    _lastStackedCapture = null;
  }

  void reset() {
    _holdAccumSeconds = 0.0;
    _graceRemaining = 0.0;
    _lastStackedCapture = null;
    _awaitingSeparation = false;
    _lastTimeSeconds = null;
    _cooldownUntilSeconds = -1e9;
  }

  /// Checks whether [left] and [right] are currently stacked one over the other.
  bool isHandsStacked({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    bool requireVerticalStackWhenArmed = false,
  }) {
    if (left == null || right == null) return false;
    if (!left.isTracked || !right.isTracked) return false;
    if (left.confidence < 0.30 || right.confidence < 0.30) return false;

    // Require relaxed / open hands (not closed double-fists, which map to Back).
    if (left.isFistStance || right.isFistStance) return false;
    if (left.openOrArchedCount < 3 || right.openOrArchedCount < 3) return false;

    final depthDelta = (left.palmDepthMeters - right.palmDepthMeters).abs();
    if (depthDelta > maxDepthDeltaMeters) return false;

    final normDx = (left.palmCenterNormalized.x - right.palmCenterNormalized.x)
        .abs();
    final normDy = (left.palmCenterNormalized.y - right.palmCenterNormalized.y)
        .abs();
    // Only enforce strict vertical offset when optional Anjali is also active;
    // in core 1D mode any close overlapping open hands arm/disarm reliably.
    final enforceVertical = _armed && requireVerticalStackWhenArmed;
    final minStackDy = enforceVertical ? 0.045 : 0.0;
    final normClose =
        normDx <= maxHorizontalNormDelta &&
        normDy >= minStackDy &&
        normDy <= maxVerticalNormDelta;

    final headDy = (left.headRelativeMeters.y - right.headRelativeMeters.y)
        .abs();
    final headDist =
        (left.headRelativeMeters - right.headRelativeMeters).length;
    final metricClose =
        headDist <= maxHeadRelDistanceMeters &&
        (!enforceVertical || headDy >= 0.042);

    return normClose || metricClose;
  }

  VrMudraGateState update({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    required double timeSeconds,
    double? captureTimeSeconds,
    bool requireVerticalStackWhenArmed = false,
    double? dropoutGraceOverrideSeconds,
    double? maxStepCreditSeconds,
  }) {
    final effectiveGrace =
        dropoutGraceOverrideSeconds != null &&
            dropoutGraceOverrideSeconds > dropoutGraceSeconds
        ? dropoutGraceOverrideSeconds
        : dropoutGraceSeconds;
    final effectiveMaxCredit =
        maxStepCreditSeconds != null && maxStepCreditSeconds > 0.20
        ? maxStepCreditSeconds
        : 0.20;
    if (_lastTimeSeconds != null && timeSeconds < _lastTimeSeconds!) reset();
    final dt = _lastTimeSeconds == null
        ? 0.033
        : (timeSeconds - _lastTimeSeconds!).clamp(0.0, 0.20);
    _lastTimeSeconds = timeSeconds;

    final stacked = isHandsStacked(
      left: left,
      right: right,
      requireVerticalStackWhenArmed: requireVerticalStackWhenArmed,
    );

    if (!stacked) {
      _lastStackedCapture = null;
      if (_graceRemaining > 0.0 && _holdAccumSeconds > 0.0) {
        _graceRemaining = math.max(0.0, _graceRemaining - dt);
        _holdAccumSeconds = math.max(0.0, _holdAccumSeconds - dt * 0.55);
        return VrMudraGateState(
          armed: _armed,
          requireGate: _requireGate,
          stackedDetected: false,
          holdProgress: (_holdAccumSeconds / holdDurationSeconds).clamp(
            0.0,
            1.0,
          ),
          justToggled: false,
        );
      }
      _holdAccumSeconds = 0.0;
      _awaitingSeparation = false;
      return VrMudraGateState(
        armed: _armed,
        requireGate: _requireGate,
        stackedDetected: false,
        holdProgress: 0.0,
        justToggled: false,
      );
    }

    // Hands are stacked! Wait for brief separation after a toggle.
    if (_awaitingSeparation || timeSeconds < _cooldownUntilSeconds) {
      return VrMudraGateState(
        armed: _armed,
        requireGate: _requireGate,
        stackedDetected: true,
        holdProgress: 0.0,
        justToggled: false,
      );
    }

    final capture = captureTimeSeconds ?? timeSeconds;
    final previous = _lastStackedCapture;
    if (previous == null || capture > previous) {
      final credit = previous == null ? 0.0 : capture - previous;
      _lastStackedCapture = capture;
      _graceRemaining = effectiveGrace;
      if (credit > effectiveGrace) {
        _holdAccumSeconds = 0;
      } else {
        _holdAccumSeconds += credit.clamp(0.0, effectiveMaxCredit);
      }
    }
    final progress = (_holdAccumSeconds / holdDurationSeconds).clamp(0.0, 1.0);

    if (progress >= 1.0) {
      _armed = !_armed;
      _holdAccumSeconds = 0.0;
      _graceRemaining = 0.0;
      _awaitingSeparation = true;
      _cooldownUntilSeconds = timeSeconds + cooldownSeconds;
      return VrMudraGateState(
        armed: _armed,
        requireGate: _requireGate,
        stackedDetected: true,
        holdProgress: 1.0,
        justToggled: true,
      );
    }

    return VrMudraGateState(
      armed: _armed,
      requireGate: _requireGate,
      stackedDetected: true,
      holdProgress: progress,
      justToggled: false,
    );
  }
}
