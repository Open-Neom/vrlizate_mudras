import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show VrDigitCurlState, VrThumbContactChannel;

import 'vr_mudra_topology_reader.dart';

/// Active locomotion sub-mode produced by [VrMudraFingerWalkDetector].
enum VrMudraWalkMode {
  /// No vMudra walking currently active.
  idle('Detenido'),

  /// **Padacara Finger-Walk**: Index + Middle fingers alternating like legs;
  /// speed scales proportionally with finger-step intensity.
  fingerWalk('Caminata de dedos'),

  /// **Prana Compass Cruise**: Left fist walk-lock + Right index finger
  /// compass pointing for steady hands-free cruising.
  fistCompassCruise('Crucero brújula'),
  directedWalk('Marcha dirigida');

  const VrMudraWalkMode(this.labelEs);
  final String labelEs;
}

/// Real-time locomotion output emitted each frame by [VrMudraFingerWalkDetector].
@immutable
class VrMudraWalkUpdate {
  const VrMudraWalkUpdate({
    required this.mode,
    required this.stanceReady,
    required this.intensity,
    required this.steerX,
    required this.forwardY,
    required this.stepCount,
    required this.hasCompassSteering,
    required this.compassAngleRadians,
    this.turnX = 0,
  });

  static const VrMudraWalkUpdate idle = VrMudraWalkUpdate(
    mode: VrMudraWalkMode.idle,
    stanceReady: false,
    intensity: 0.0,
    steerX: 0.0,
    forwardY: 0.0,
    stepCount: 0,
    hasCompassSteering: false,
    compassAngleRadians: 0.0,
  );

  final VrMudraWalkMode mode;

  /// True whenever the walking hand is poised in the 2-finger stance even at
  /// `intensity == 0` (so the HUD can hint "mueve índice y medio para caminar").
  final bool stanceReady;

  /// Normalized movement speed (`0.0 .. 1.15`).
  final double intensity;

  /// Strafe / lateral component (`-1.15 .. +1.15`, `+X` right).
  final double steerX;

  /// Forward / backward component (`-1.15 .. +1.15`, `+Y` forward).
  final double forwardY;

  /// Monotonic finger-step count since detector start/reset.
  final int stepCount;

  /// True when the companion hand is steering direction via extended index finger.
  final bool hasCompassSteering;

  /// Steering heading angle (`0` = straight forward, `+pi/2` = right, `-pi/2` = left).
  final double compassAngleRadians;
  final double turnX;

  bool get isMoving =>
      mode != VrMudraWalkMode.idle &&
      (steerX.abs() > 0.03 || forwardY.abs() > 0.03);

  @override
  bool operator ==(Object other) =>
      other is VrMudraWalkUpdate &&
      other.mode == mode &&
      other.stanceReady == stanceReady &&
      (other.intensity - intensity).abs() < 0.015 &&
      (other.steerX - steerX).abs() < 0.015 &&
      (other.forwardY - forwardY).abs() < 0.015 &&
      (other.turnX - turnX).abs() < .015 &&
      other.stepCount == stepCount &&
      other.hasCompassSteering == hasCompassSteering;

  @override
  int get hashCode => Object.hash(
    mode,
    stanceReady,
    (intensity * 50).round(),
    (steerX * 50).round(),
    (forwardY * 50).round(),
    stepCount,
    hasCompassSteering,
  );
}

/// **Padacara Finger-Walk + Index Compass Locomotion Detector**.
///
/// Tracks alternating walking oscillations between the **Index** and **Middle**
/// fingers of the walking hand (Left by default; Right when [handednessSwapped])
/// in knuckle-relative, palm-scale-normalized coordinates — making it completely
/// invariant to rigid arm translation and camera distance.
///
/// - **Walking speed** scales smoothly and proportionally with finger-step
///   cadence/intensity (`0.0` standstill .. `1.15` brisk jog).
/// - **Direction**: when the opposite hand points with its **Index finger**,
///   movement steers continuously along that 360-degree compass vector; when
///   only the walking hand is visible (single-smartphone, one-hand use),
///   walking moves cleanly forward along head gaze.
/// - **Prana Cruise fallback**: holding a steady **Fist** on the walking hand
///   plus **Index Point** on the compass hand cruises at [fistCruiseSpeed].
class VrMudraFingerWalkDetector {
  VrMudraFingerWalkDetector({
    this.minStepVelocity = 0.42,
    this.maxStepVelocity = 4.60,
    this.maxIntensity = 1.15,
    this.fistCruiseSpeed = 0.58,
    this.attackAlpha = 0.42,
    this.releaseDecayPerSec = 1.85,
    this.stepSignThreshold = 0.09,
  });

  /// Minimum knuckle-relative finger differential velocity (`palmScales/sec`)
  /// before movement begins (filters out natural hand tremor).
  final double minStepVelocity;

  /// Differential velocity (`palmScales/sec`) mapping to full speed (`1.0`).
  final double maxStepVelocity;

  /// Peak intensity cap (allows brisk sprint up to `1.15`).
  final double maxIntensity;

  /// Steady speed used for Fist + Index Compass cruise mode.
  final double fistCruiseSpeed;
  final double attackAlpha;
  final double releaseDecayPerSec;
  final double stepSignThreshold;

  vm.Vector3? _prevRelativeDelta;
  double? _lastTimeSeconds;
  double _smoothedIntensity = 0.0;
  int _lastPhaseSign = 0;
  int _stepCount = 0;
  double _stanceGraceRemaining = 0.0;
  bool _usedCompass = false;

  VrMudraHandReading? _lastDirectedReading;
  int _direction = 0, _directionCaptures = 0;
  double _directionSince = 0, _lastDirectionCapture = -1;

  void _clearDirected() {
    _lastDirectedReading = null;
    _direction = _directionCaptures = 0;
    _lastDirectionCapture = -1;
  }

  int _directionFor(VrMudraHandReading? h) {
    final axis = h?.walkDirection;
    if (h == null ||
        axis == null ||
        !h.isTracked ||
        h.confidence < .55 ||
        h.signature.thumbContact == VrThumbContactChannel.indexTip) {
      return 0;
    }
    final pair = h.isFingerWalkStance && axis.forward;
    if (axis.reverse &&
        h.signature.thumb != VrDigitCurlState.folded &&
        (pair || h.isFistStance)) {
      return -1;
    }
    return pair ? 1 : 0;
  }

  VrMudraWalkUpdate? _updateDirected(VrMudraHandReading? a, VrMudraHandReading? b, double now) {
    final da = _directionFor(a), db = _directionFor(b);
    final reading = da != 0 ? a : b;
    final direction = da != 0 ? da : db;
    if (reading == null || direction == 0 || (da != 0 && db == -da)) {
      _clearDirected();
      return null;
    }
    final sameCapture = identical(reading, _lastDirectedReading);
    if (direction != _direction || reading.hand != _lastDirectedReading?.hand ||
        now - _lastDirectionCapture > .24 || now < _lastDirectionCapture) {
      _direction = direction;
      _directionSince = now;
      _directionCaptures = 0;
    }
    if (!sameCapture) {
      _directionCaptures++;
      _lastDirectionCapture = now;
    }
    _lastDirectedReading = reading;
    if (_directionCaptures < 3 || _lastDirectionCapture - _directionSince < .16) {
      return VrMudraWalkUpdate.idle;
    }
    final speed = direction > 0 ? .54 : .38;
    return VrMudraWalkUpdate(mode: VrMudraWalkMode.directedWalk, stanceReady:true,
        intensity:speed, steerX:0, forwardY:direction * speed, turnX:reading.isFingerWalkStance ? reading.walkDirection!.turn : 0,
        stepCount:_stepCount, hasCompassSteering:false, compassAngleRadians:0);
  }

  void reset() {
    _clearDirected();
    _usedCompass = false;
    _prevRelativeDelta = null;
    _lastTimeSeconds = null;
    _smoothedIntensity = 0.0;
    _lastPhaseSign = 0;
    _stanceGraceRemaining = 0.0;
  }

  /// Immediately cuts locomotion momentum (e.g. when Abhaya open palm is shown).
  void brake() {
    _clearDirected();
    _usedCompass = false;
    _smoothedIntensity = 0.0;
    _prevRelativeDelta = null;
    _lastPhaseSign = 0;
  }

  VrMudraWalkUpdate update({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    required double timeSeconds,
    bool handednessSwapped = false,
    bool suppressed = false,
  }) {
    if (suppressed) {
      reset();
      return VrMudraWalkUpdate.idle;
    }

    final dt = _lastTimeSeconds == null
        ? 0.033
        : (timeSeconds - _lastTimeSeconds!).clamp(0.005, 0.20);
    _lastTimeSeconds = timeSeconds;

    final preferredWalk = handednessSwapped ? right : left;
    final preferredCompass = handednessSwapped ? left : right;

    final directed = _updateDirected(preferredWalk, preferredCompass, timeSeconds);
    if (directed != null) {
      _usedCompass = false;
      _smoothedIntensity = 0;
      _prevRelativeDelta = null;
      return directed;
    }

    // Handedness-flip-proof resolution for 1D single-camera tracking:
    // MediaPipe dorsal view can occasionally flip Left <-> Right on a single
    // visible hand. If the preferred walk hand is not in ✌️ while the other
    // hand IS clearly in ✌️, seamlessly let that hand drive Padacara walk!
    final VrMudraHandReading? walkHand;
    final VrMudraHandReading? compassHand;
    if (preferredWalk?.isFingerWalkStance == true) {
      walkHand = preferredWalk;
      compassHand = preferredCompass;
    } else if (preferredCompass?.isFingerWalkStance == true) {
      walkHand = preferredCompass;
      compassHand = preferredWalk;
    } else {
      walkHand = preferredWalk;
      compassHand = preferredCompass;
    }

    final hasCompass = compassHand?.isIndexCompassStance == true;
    final missingHeading = hasCompass &&
        compassHand != null &&
        (!compassHand.hasFullLandmarks ||
            (compassHand.aimSteerX == 0 && compassHand.aimForwardY == 0));
    if (missingHeading || (_usedCompass && !hasCompass)) {
      // Losing the compass must not rotate residual motion toward gaze.
      brake();
      return VrMudraWalkUpdate.idle;
    }
    _usedCompass = hasCompass;
    final compassX = hasCompass ? compassHand!.aimSteerX : 0.0;
    final compassY = hasCompass ? compassHand!.aimForwardY : 1.0;
    final compassAngle = math.atan2(compassX, compassY);

    // Case 1: Padacara Finger-Walk (Index + Middle extended/arched, Ring + Pinky folded).
    final inWalkStance = walkHand?.isFingerWalkStance == true;
    if (inWalkStance) {
      _stanceGraceRemaining = 0.24;
    } else if (_stanceGraceRemaining > 0.0) {
      _stanceGraceRemaining = math.max(0.0, _stanceGraceRemaining - dt);
    }

    if (walkHand != null && (inWalkStance || _stanceGraceRemaining > 0.0)) {
      if (inWalkStance && walkHand.hasFullLandmarks) {
        final relDelta =
            walkHand.indexRelativeToMcp - walkHand.middleRelativeToMcp;
        if (_prevRelativeDelta != null) {
          final deltaSpeed = (relDelta - _prevRelativeDelta!).length / dt;
          final rawNorm =
              ((deltaSpeed - minStepVelocity) /
                      math.max(0.1, maxStepVelocity - minStepVelocity))
                  .clamp(0.0, maxIntensity);
          if (rawNorm >= _smoothedIntensity) {
            _smoothedIntensity +=
                (rawNorm - _smoothedIntensity) * attackAlpha.clamp(0.1, 1.0);
          } else {
            _smoothedIntensity = math.max(
              rawNorm,
              _smoothedIntensity - releaseDecayPerSec * dt,
            );
          }

          // Detect alternating half-steps across Y/Z/X phase reversals.
          final signedPhase =
              relDelta.y * 0.80 + relDelta.z * 0.55 + relDelta.x * 0.40;
          if (signedPhase >= stepSignThreshold && _lastPhaseSign <= 0) {
            if (_lastPhaseSign < 0) _stepCount++;
            _lastPhaseSign = 1;
          } else if (signedPhase <= -stepSignThreshold && _lastPhaseSign >= 0) {
            if (_lastPhaseSign > 0) _stepCount++;
            _lastPhaseSign = -1;
          }
        }
        _prevRelativeDelta = relDelta;
      } else {
        // Brief occlusion grace or coarse-only pose: gently decay momentum.
        _smoothedIntensity = math.max(
          0.0,
          _smoothedIntensity - releaseDecayPerSec * dt,
        );
      }

      if (_smoothedIntensity > 0.04) {
        final speed = _smoothedIntensity.clamp(0.0, maxIntensity);
        return VrMudraWalkUpdate(
          mode: VrMudraWalkMode.fingerWalk,
          stanceReady: true,
          intensity: speed,
          steerX: (compassX * speed).clamp(-maxIntensity, maxIntensity),
          forwardY: (compassY * speed).clamp(-maxIntensity, maxIntensity),
          stepCount: _stepCount,
          hasCompassSteering: hasCompass,
          compassAngleRadians: compassAngle,
        );
      }

      return VrMudraWalkUpdate(
        mode: VrMudraWalkMode.idle,
        stanceReady: inWalkStance,
        intensity: 0.0,
        steerX: 0.0,
        forwardY: 0.0,
        stepCount: _stepCount,
        hasCompassSteering: hasCompass,
        compassAngleRadians: compassAngle,
      );
    }

    // Not in Finger-Walk stance: decay any residual tail and clear delta history.
    _prevRelativeDelta = null;
    _lastPhaseSign = 0;

    // Case 2: Prana Compass Cruise (Walk hand = Fist + Compass hand = Index Point).
    if (walkHand?.isFistStance == true && hasCompass) {
      final targetSpeed = fistCruiseSpeed.clamp(0.2, 1.0);
      _smoothedIntensity +=
          (targetSpeed - _smoothedIntensity) * attackAlpha.clamp(0.1, 1.0);
      return VrMudraWalkUpdate(
        mode: VrMudraWalkMode.fistCompassCruise,
        stanceReady: true,
        intensity: _smoothedIntensity,
        steerX: (compassX * _smoothedIntensity).clamp(-1.0, 1.0),
        forwardY: (compassY * _smoothedIntensity).clamp(-1.0, 1.0),
        stepCount: _stepCount,
        hasCompassSteering: true,
        compassAngleRadians: compassAngle,
      );
    }

    // Smooth deceleration when exiting walk posture.
    if (_smoothedIntensity > 0.04) {
      _smoothedIntensity = math.max(
        0.0,
        _smoothedIntensity - releaseDecayPerSec * 1.4 * dt,
      );
      if (_smoothedIntensity > 0.04) {
        return VrMudraWalkUpdate(
          mode: VrMudraWalkMode.fingerWalk,
          stanceReady: false,
          intensity: _smoothedIntensity,
          steerX: (compassX * _smoothedIntensity).clamp(-1.0, 1.0),
          forwardY: (compassY * _smoothedIntensity).clamp(-1.0, 1.0),
          stepCount: _stepCount,
          hasCompassSteering: hasCompass,
          compassAngleRadians: compassAngle,
        );
      }
    }

    _smoothedIntensity = 0.0;
    return VrMudraWalkUpdate.idle;
  }
}
