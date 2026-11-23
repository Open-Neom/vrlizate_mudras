import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vrlizate/vrlizate.dart'
    show VrDigitCurlState, VrThumbContactChannel;

import 'vr_mudra_topology_reader.dart';

/// Real-time world-rotation ("Joystick de Mirar") output produced by
/// [VrMudraWorldTurnDetector] when the user holds the **Chakra / Gyan Ring (`👌`)**
/// modifier on one hand and sweeps the other hand to rotate the VR world 360°.
@immutable
class VrMudraWorldTurnUpdate {
  const VrMudraWorldTurnUpdate({
    required this.active,
    required this.modifierHeld,
    required this.lookX,
    required this.lookY,
    required this.anchorNormX,
    required this.anchorNormY,
    required this.currentNormX,
    required this.currentNormY,
    required this.cumulativeYawRadians,
    required this.intensity,
  });

  static const VrMudraWorldTurnUpdate idle = VrMudraWorldTurnUpdate(
    active: false,
    modifierHeld: false,
    lookX: 0.0,
    lookY: 0.0,
    anchorNormX: 0.5,
    anchorNormY: 0.5,
    currentNormX: 0.5,
    currentNormY: 0.5,
    cumulativeYawRadians: 0.0,
    intensity: 0.0,
  );

  /// True when both the Chakra modifier (`👌`) and the manipulator hand are active.
  final bool active;

  /// True whenever the modifier hand is holding the Chakra ring (`👌`).
  final bool modifierHeld;

  /// Proportional horizontal world-turn rate (`-1.0` turn left .. `+1.0` turn right),
  /// matching the right joystick's horizontal Look axis.
  final double lookX;

  /// Proportional vertical pitch rate (`-1.0` look down .. `+1.0` look up),
  /// matching the right joystick's vertical Look axis.
  final double lookY;

  /// Normalized screen-space anchor captured when Chakra-Turn engaged.
  final double anchorNormX;
  final double anchorNormY;

  /// Current normalized position of the manipulator hand.
  final double currentNormX;
  final double currentNormY;

  /// Accumulated absolute yaw rotation (radians) across the current session.
  final double cumulativeYawRadians;

  /// Magnitude of active rotation (`0.0 .. 1.0`).
  final double intensity;

  bool get isTurning =>
      active && (lookX.abs() > 0.03 || lookY.abs() > 0.03);

  @override
  bool operator ==(Object other) =>
      other is VrMudraWorldTurnUpdate &&
      other.active == active &&
      other.modifierHeld == modifierHeld &&
      (other.lookX - lookX).abs() < 0.015 &&
      (other.lookY - lookY).abs() < 0.015 &&
      (other.intensity - intensity).abs() < 0.015;

  @override
  int get hashCode => Object.hash(
    active,
    modifierHeld,
    (lookX * 50).round(),
    (lookY * 50).round(),
    (intensity * 50).round(),
  );
}

/// **Chakra-Turn Bimanual World-Rotation Detector**.
///
/// Follows Guiard's asymmetric bimanual interaction model:
/// - **Non-dominant hand (Left by default, Right when `handednessSwapped`)**
///   holds the **Chakra / Gyan Ring (`👌`)** ("Rotate World Mode").
/// - **Dominant hand (Right by default)** sweeps left/right/up/down in space
///   relative to its initial anchor point, rotating the entire 3D world
///   smoothly like the physical Right **"MIRAR" Joystick** with zero fatigue.
class VrMudraWorldTurnDetector {
  VrMudraWorldTurnDetector({
    this.deadzoneNorm = 0.032,
    this.fullDeflectionNorm = 0.22,
    this.smoothingAlpha = 0.44,
    this.estimatedMaxYawRadPerSec = 1.75,
  });

  final double deadzoneNorm;
  final double fullDeflectionNorm;
  final double smoothingAlpha;
  final double estimatedMaxYawRadPerSec;

  bool _anchored = false;
  double _anchorX = 0.5;
  double _anchorY = 0.5;
  double _smoothedX = 0.0;
  double _smoothedY = 0.0;
  double _cumulativeYaw = 0.0;
  double? _lastTimeSeconds;
  double _graceRemaining = 0.0;

  void reset() {
    _anchored = false;
    _smoothedX = 0.0;
    _smoothedY = 0.0;
    _lastTimeSeconds = null;
    _graceRemaining = 0.0;
  }

  /// Checks if [hand] is holding the Chakra / Gyan ring (`👌`).
  static bool isChakraTurnModifier(VrMudraHandReading? hand) {
    if (hand == null || !hand.isTracked) return false;
    final sig = hand.signature;
    if (sig.index == VrDigitCurlState.extended && hand.indexCurl < 0.24) {
      return false;
    }
    final ringContact =
        sig.thumbContact == VrThumbContactChannel.indexTip ||
        sig.thumbIndexApertureMeters <= 0.035;
    final outerOpen =
        sig.middle != VrDigitCurlState.folded &&
        sig.ring != VrDigitCurlState.folded;
    return ringContact && outerOpen;
  }

  VrMudraWorldTurnUpdate update({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    required double timeSeconds,
    bool handednessSwapped = false,
    bool suppressed = false,
  }) {
    if (suppressed) {
      reset();
      return VrMudraWorldTurnUpdate.idle;
    }

    final dt = _lastTimeSeconds == null
        ? 0.033
        : (timeSeconds - _lastTimeSeconds!).clamp(0.005, 0.20);
    _lastTimeSeconds = timeSeconds;

    final modifierHand = handednessSwapped ? right : left;
    final manipHand = handednessSwapped ? left : right;

    final modHeld = isChakraTurnModifier(modifierHand);
    final manipTracked =
        manipHand != null && manipHand.isTracked && manipHand.confidence >= 0.30;

    if (!modHeld) {
      if (_anchored && _graceRemaining > 0.0) {
        _graceRemaining = math.max(0.0, _graceRemaining - dt);
        return VrMudraWorldTurnUpdate(
          active: true,
          modifierHeld: true,
          lookX: _smoothedX * 0.85,
          lookY: _smoothedY * 0.85,
          anchorNormX: _anchorX,
          anchorNormY: _anchorY,
          currentNormX: _anchorX + _smoothedX * fullDeflectionNorm,
          currentNormY: _anchorY - _smoothedY * fullDeflectionNorm,
          cumulativeYawRadians: _cumulativeYaw,
          intensity: math
              .sqrt(_smoothedX * _smoothedX + _smoothedY * _smoothedY)
              .clamp(0.0, 1.0),
        );
      }
      _anchored = false;
      _smoothedX = 0.0;
      _smoothedY = 0.0;
      return VrMudraWorldTurnUpdate(
        active: false,
        modifierHeld: false,
        lookX: 0.0,
        lookY: 0.0,
        anchorNormX: 0.5,
        anchorNormY: 0.5,
        currentNormX: 0.5,
        currentNormY: 0.5,
        cumulativeYawRadians: _cumulativeYaw,
        intensity: 0.0,
      );
    }

    if (!manipTracked) {
      _anchored = false;
      _smoothedX = 0.0;
      _smoothedY = 0.0;
      return VrMudraWorldTurnUpdate(
        active: false,
        modifierHeld: true,
        lookX: 0.0,
        lookY: 0.0,
        anchorNormX: 0.5,
        anchorNormY: 0.5,
        currentNormX: 0.5,
        currentNormY: 0.5,
        cumulativeYawRadians: _cumulativeYaw,
        intensity: 0.0,
      );
    }

    final curX = manipHand.palmCenterNormalized.x;
    final curY = manipHand.palmCenterNormalized.y;
    if (!_anchored) {
      _anchored = true;
      _anchorX = curX;
      _anchorY = curY;
      _smoothedX = 0.0;
      _smoothedY = 0.0;
    }
    _graceRemaining = 0.24;

    final rawDx = curX - _anchorX;
    // Camera normalized Y increases downward -> invert so moving hand UP looks UP.
    final rawDy = -((curY - _anchorY));

    double mapAxis(double delta) {
      final mag = delta.abs();
      if (mag <= deadzoneNorm) return 0.0;
      final norm = ((mag - deadzoneNorm) /
              math.max(0.05, fullDeflectionNorm - deadzoneNorm))
          .clamp(0.0, 1.0);
      // Gentle quadratic response curve gives fine precision near center and
      // fast 360-degree sweep at wider arm deflection.
      final curved = norm * (0.45 + 0.55 * norm);
      return delta.isNegative ? -curved : curved;
    }

    final targetX = mapAxis(rawDx);
    final targetY = mapAxis(rawDy) * 0.78;

    final a = smoothingAlpha.clamp(0.15, 1.0);
    _smoothedX += (targetX - _smoothedX) * a;
    _smoothedY += (targetY - _smoothedY) * a;

    final intensity = math
        .sqrt(_smoothedX * _smoothedX + _smoothedY * _smoothedY)
        .clamp(0.0, 1.0);
    _cumulativeYaw += _smoothedX.abs() * estimatedMaxYawRadPerSec * dt;

    return VrMudraWorldTurnUpdate(
      active: true,
      modifierHeld: true,
      lookX: _smoothedX.clamp(-1.0, 1.0),
      lookY: _smoothedY.clamp(-1.0, 1.0),
      anchorNormX: _anchorX,
      anchorNormY: _anchorY,
      currentNormX: curX,
      currentNormY: curY,
      cumulativeYawRadians: _cumulativeYaw,
      intensity: intensity,
    );
  }
}
