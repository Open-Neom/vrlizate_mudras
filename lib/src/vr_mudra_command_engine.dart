import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrGamepadStick,
        VrHandPosture,
        VrInputEvent,
        VrInputSource,
        VrInputType;

import 'vr_mudra_action_registry.dart';
import 'vr_mudra_finger_walk_detector.dart';
import 'vr_mudra_gate.dart';
import 'vr_mudra_topology_reader.dart';

/// Discrete command event fired once when an eMudra rule finishes its hold timer.
@immutable
class VrMudraCommandEvent {
  const VrMudraCommandEvent({
    required this.ruleId,
    required this.action,
    required this.labelEs,
    required this.emoji,
    required this.timestampSeconds,
    this.customPayload,
  });

  final String ruleId;
  final VrMudraSemanticAction action;
  final String labelEs;
  final String emoji;
  final double timestampSeconds;
  final String? customPayload;

  /// Translates this eMudra commit into a standard [VrInputEvent] when it maps
  /// directly to a core VRlizate input action.
  VrInputEvent? toVrInputEvent() {
    switch (action) {
      case VrMudraSemanticAction.confirmSelect:
        return VrInputEvent(
          type: VrInputType.select,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{'emudra': ruleId, 'action': action.name},
        );
      case VrMudraSemanticAction.recenterView:
        return VrInputEvent(
          type: VrInputType.recenter,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{'emudra': ruleId, 'action': action.name},
        );
      case VrMudraSemanticAction.backExit:
        return VrInputEvent(
          type: VrInputType.back,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{'emudra': ruleId, 'action': action.name},
        );
      case VrMudraSemanticAction.jump:
        return VrInputEvent(
          type: VrInputType.buttonB,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{
            'emudra': ruleId,
            'action': action.name,
            'mudraJump': true,
          },
        );
      case VrMudraSemanticAction.toggleMenu:
      case VrMudraSemanticAction.togglePassthrough:
      case VrMudraSemanticAction.customCommand:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{
            'emudra': ruleId,
            'action': action.name,
            if (customPayload != null) 'payload': customPayload,
          },
        );
    }
  }
}

/// Single-hand raw tracking frame passed into [VrMudraCommandEngine.update].
@immutable
class VrMudraHandInput {
  const VrMudraHandInput({
    required this.tracked,
    required this.confidence,
    this.landmarks21Normalized,
    this.headRelativeMeters,
    this.palmDepthMeters = 0.50,
    this.coarsePosture = VrHandPosture.unknown,
    this.coarseOpenness = 0.5,
    this.coarsePinching = false,
  });

  final bool tracked;
  final double confidence;
  final List<vm.Vector3>? landmarks21Normalized;
  final vm.Vector3? headRelativeMeters;
  final double palmDepthMeters;
  final VrHandPosture coarsePosture;
  final double coarseOpenness;
  final bool coarsePinching;
}

/// Complete immutable per-frame output of [VrMudraCommandEngine], ready for
/// both 3D scene routing and HUD/Catalog visual feedback.
@immutable
class VrMudraFrameState {
  const VrMudraFrameState({
    required this.gate,
    required this.left,
    required this.right,
    required this.walk,
    this.chargingRule,
    this.chargingProgress = 0.0,
    this.triggeredEvent,
    this.lastTriggeredBanner,
    this.lastTriggeredTimestampSeconds = -1e9,
  });

  static final VrMudraFrameState idle = VrMudraFrameState(
    gate: VrMudraGateState.initial,
    left: VrMudraHandReading.untracked(ControllerHand.left),
    right: VrMudraHandReading.untracked(ControllerHand.right),
    walk: VrMudraWalkUpdate.idle,
  );

  final VrMudraGateState gate;
  final VrMudraHandReading left;
  final VrMudraHandReading right;
  final VrMudraWalkUpdate walk;

  /// Rule currently charging its hold timer (when armed & matched).
  final VrMudraRule? chargingRule;

  /// Hold progress (`0.0 .. 1.0`) for [chargingRule].
  final double chargingProgress;

  /// Non-null on the exact frame a discrete eMudra action commits.
  final VrMudraCommandEvent? triggeredEvent;

  /// Short recent status banner (e.g. `'👌 Confirmar'`, `'🪷 eMudras ACTIVOS'`).
  final String? lastTriggeredBanner;
  final double lastTriggeredTimestampSeconds;

  bool get isArmed => gate.isEffectiveArmed;
  bool get hasAnyTrackedHand => left.isTracked || right.isTracked;

  /// Builds a standard left-stick [VrInputEvent] for Padacara Finger-Walk or
  /// Prana Compass Cruise locomotion.
  VrInputEvent toNavigationInputEvent() {
    return VrInputEvent(
      type: VrInputType.navigate,
      source: VrInputSource.cameraHand,
      active: walk.isMoving,
      data: <String, dynamic>{
        'stick': VrGamepadStick.left,
        'x': walk.isMoving ? walk.steerX : 0.0,
        'y': walk.isMoving ? walk.forwardY : 0.0,
        'mudraLocomotion': true,
        'mudraWalkMode': walk.mode.name,
        'mudraIntensity': walk.intensity,
        'mudraCompass': walk.hasCompassSteering,
      },
    );
  }
}

/// Real-time orchestrator combining:
/// 1. High-precision 21-pt 5-digit topology readers (`Left` + `Right`),
/// 2. **Dhyana Stacked-Hands Activation Gate** (arm/disarm),
/// 3. **Padacara Finger-Walk + Index Compass** locomotion engine, and
/// 4. **Combinatorial Discrete Action Registry** with hold timers & cooldowns.
class VrMudraCommandEngine {
  VrMudraCommandEngine({
    VrMudraActionRegistry? registry,
    VrMudraGate? gate,
    VrMudraFingerWalkDetector? fingerWalk,
    this.dropoutGraceSeconds = 0.12,
  }) : registry = registry ?? VrMudraActionRegistry(),
       gate = gate ?? VrMudraGate(),
       fingerWalk = fingerWalk ?? VrMudraFingerWalkDetector(),
       _leftReader = VrMudraTopologyReader(hand: ControllerHand.left),
       _rightReader = VrMudraTopologyReader(hand: ControllerHand.right);

  final VrMudraActionRegistry registry;
  final VrMudraGate gate;
  final VrMudraFingerWalkDetector fingerWalk;
  final double dropoutGraceSeconds;

  final VrMudraTopologyReader _leftReader;
  final VrMudraTopologyReader _rightReader;

  /// Reactive latest snapshot for HUDs and interactive catalog panels.
  final ValueNotifier<VrMudraFrameState> stateNotifier =
      ValueNotifier<VrMudraFrameState>(VrMudraFrameState.idle);

  /// Edge-only notifier that fires exclusively when effective armed status
  /// toggles (`false <-> true`), avoiding per-frame widget tree rebuilds.
  late final ValueNotifier<bool> armedNotifier = ValueNotifier<bool>(
    gate.isEffectiveArmed,
  );

  VrMudraFrameState get latestState => stateNotifier.value;

  void _syncArmedNotifier() {
    final effective = gate.isEffectiveArmed;
    if (armedNotifier.value != effective) {
      armedNotifier.value = effective;
    }
  }

  String? _chargingRuleId;
  double _chargingAccumSeconds = 0.0;
  double _chargingGraceRemaining = 0.0;
  double? _lastTimeSeconds;
  final Map<String, double> _cooldownUntilByRuleId = <String, double>{};
  String? _lastBanner;
  double _lastBannerTime = -1e9;

  void reset() {
    _leftReader.reset();
    _rightReader.reset();
    gate.reset();
    fingerWalk.reset();
    _chargingRuleId = null;
    _chargingAccumSeconds = 0.0;
    _chargingGraceRemaining = 0.0;
    _lastTimeSeconds = null;
    stateNotifier.value = VrMudraFrameState.idle;
  }

  /// Convenience toggle used by HUD / Settings switches.
  void setArmed(bool armed, {double? nowSeconds}) {
    gate.setArmed(armed);
    _syncArmedNotifier();
    if (!armed) {
      fingerWalk.reset();
      _clearCharging();
    }
    final t = nowSeconds ?? _lastTimeSeconds ?? 0.0;
    _lastBanner = armed ? '🪷 eMudras ACTIVOS' : '🪷 eMudras en espera';
    _lastBannerTime = t;
    final prev = stateNotifier.value;
    stateNotifier.value = VrMudraFrameState(
      gate: VrMudraGateState(
        armed: gate.armed,
        requireGate: gate.requireGate,
        stackedDetected: false,
        holdProgress: 0.0,
        justToggled: true,
      ),
      left: prev.left,
      right: prev.right,
      walk: armed ? prev.walk : VrMudraWalkUpdate.idle,
      lastTriggeredBanner: _lastBanner,
      lastTriggeredTimestampSeconds: _lastBannerTime,
    );
  }

  void setRequireGate(bool requireGate) {
    gate.setRequireGate(requireGate);
    _syncArmedNotifier();
    final prev = stateNotifier.value;
    stateNotifier.value = VrMudraFrameState(
      gate: VrMudraGateState(
        armed: gate.armed,
        requireGate: gate.requireGate,
        stackedDetected: prev.gate.stackedDetected,
        holdProgress: 0.0,
        justToggled: false,
      ),
      left: prev.left,
      right: prev.right,
      walk: prev.walk,
      lastTriggeredBanner: _lastBanner,
      lastTriggeredTimestampSeconds: _lastBannerTime,
    );
  }

  /// Processes one hand-tracking frame and returns the updated [VrMudraFrameState].
  VrMudraFrameState update({
    VrMudraHandInput? leftInput,
    VrMudraHandInput? rightInput,
    required double timeSeconds,
    bool suppressed = false,
  }) {
    final dt = _lastTimeSeconds == null
        ? 0.033
        : (timeSeconds - _lastTimeSeconds!).clamp(0.005, 0.20);
    _lastTimeSeconds = timeSeconds;

    final left = leftInput != null
        ? _leftReader.read(
            tracked: leftInput.tracked,
            confidence: leftInput.confidence,
            landmarks21Normalized: leftInput.landmarks21Normalized,
            headRelativeMeters: leftInput.headRelativeMeters,
            palmDepthMeters: leftInput.palmDepthMeters,
            coarsePosture: leftInput.coarsePosture,
            coarseOpenness: leftInput.coarseOpenness,
            coarsePinching: leftInput.coarsePinching,
          )
        : VrMudraHandReading.untracked(ControllerHand.left);

    final right = rightInput != null
        ? _rightReader.read(
            tracked: rightInput.tracked,
            confidence: rightInput.confidence,
            landmarks21Normalized: rightInput.landmarks21Normalized,
            headRelativeMeters: rightInput.headRelativeMeters,
            palmDepthMeters: rightInput.palmDepthMeters,
            coarsePosture: rightInput.coarsePosture,
            coarseOpenness: rightInput.coarseOpenness,
            coarsePinching: rightInput.coarsePinching,
          )
        : VrMudraHandReading.untracked(ControllerHand.right);

    // 1. Always evaluate Dhyana Stacked-Hands Activation Gate first.
    final gateState = suppressed
        ? VrMudraGateState(
            armed: gate.armed,
            requireGate: gate.requireGate,
            stackedDetected: false,
            holdProgress: 0.0,
            justToggled: false,
          )
        : gate.update(left: left, right: right, timeSeconds: timeSeconds);

    if (gateState.justToggled) {
      _syncArmedNotifier();
      _clearCharging();
      fingerWalk.reset();
      _lastBanner = gateState.armed
          ? '🪷 eMudras ACTIVOS'
          : '🪷 eMudras pausados';
      _lastBannerTime = timeSeconds;
    }

    // If standby, suppressed, or currently charging the stacked-hands gate,
    // do not emit locomotion or discrete actions.
    if (suppressed ||
        !gateState.isEffectiveArmed ||
        gateState.stackedDetected) {
      if (!gateState.isEffectiveArmed || suppressed) {
        fingerWalk.reset();
      }
      _clearCharging();
      final next = VrMudraFrameState(
        gate: gateState,
        left: left,
        right: right,
        walk: VrMudraWalkUpdate.idle,
        lastTriggeredBanner: _lastBanner,
        lastTriggeredTimestampSeconds: _lastBannerTime,
      );
      stateNotifier.value = next;
      return next;
    }

    // 2. Evaluate Padacara Finger-Walk + Index Compass (and Fist+Compass cruise).
    final walkUpdate = fingerWalk.update(
      left: left,
      right: right,
      timeSeconds: timeSeconds,
      handednessSwapped: registry.handednessSwapped,
      suppressed: suppressed,
    );

    // 3. Evaluate discrete combinatorial rules (skip single-hand discrete holds
    //    while actively finger-walking, EXCEPT Abhaya open-palm brake & Vajra double-fist).
    final candidate = registry.matchBestRule(left: left, right: right);
    VrMudraRule? activeChargingRule;
    double activeProgress = 0.0;
    VrMudraCommandEvent? triggered;

    final allowCandidate =
        candidate != null &&
        (!walkUpdate.isMoving ||
            candidate.action == VrMudraSemanticAction.togglePassthrough ||
            candidate.action == VrMudraSemanticAction.backExit);

    // Abhaya open palm instantly brakes active finger-walk momentum!
    if (candidate != null &&
        candidate.action == VrMudraSemanticAction.togglePassthrough &&
        walkUpdate.isMoving) {
      fingerWalk.brake();
    }

    if (allowCandidate) {
      final cooldownUntil = _cooldownUntilByRuleId[candidate.id] ?? -1e9;
      if (timeSeconds >= cooldownUntil) {
        if (_chargingRuleId == candidate.id) {
          _chargingAccumSeconds += dt;
        } else {
          _chargingRuleId = candidate.id;
          _chargingAccumSeconds = dt;
        }
        _chargingGraceRemaining = dropoutGraceSeconds;
        final targetSec = math.max(
          0.12,
          candidate.holdDuration.inMilliseconds / 1000.0,
        );
        activeProgress = (_chargingAccumSeconds / targetSec).clamp(0.0, 1.0);
        activeChargingRule = candidate;

        if (activeProgress >= 1.0) {
          triggered = VrMudraCommandEvent(
            ruleId: candidate.id,
            action: candidate.action,
            labelEs: candidate.shortLabelEs,
            emoji: candidate.emoji,
            timestampSeconds: timeSeconds,
            customPayload: candidate.customPayload,
          );
          _cooldownUntilByRuleId[candidate.id] =
              timeSeconds + (candidate.cooldown.inMilliseconds / 1000.0);
          _lastBanner = '${candidate.emoji} ${candidate.shortLabelEs}';
          _lastBannerTime = timeSeconds;
          _clearCharging();
          activeChargingRule = null;
          activeProgress = 0.0;
        }
      } else {
        _clearCharging();
      }
    } else if (_chargingRuleId != null && _chargingGraceRemaining > 0.0) {
      _chargingGraceRemaining = math.max(0.0, _chargingGraceRemaining - dt);
      final heldRule = _findRuleById(_chargingRuleId!);
      if (heldRule != null) {
        final targetSec = math.max(
          0.12,
          heldRule.holdDuration.inMilliseconds / 1000.0,
        );
        activeChargingRule = heldRule;
        activeProgress = (_chargingAccumSeconds / targetSec).clamp(0.0, 1.0);
      } else {
        _clearCharging();
      }
    } else {
      _clearCharging();
    }

    final next = VrMudraFrameState(
      gate: gateState,
      left: left,
      right: right,
      walk: walkUpdate,
      chargingRule: activeChargingRule,
      chargingProgress: activeProgress,
      triggeredEvent: triggered,
      lastTriggeredBanner: _lastBanner,
      lastTriggeredTimestampSeconds: _lastBannerTime,
    );
    stateNotifier.value = next;
    return next;
  }

  void _clearCharging() {
    _chargingRuleId = null;
    _chargingAccumSeconds = 0.0;
    _chargingGraceRemaining = 0.0;
  }

  VrMudraRule? _findRuleById(String id) {
    for (final rule in registry.rules) {
      if (rule.id == id) return rule;
    }
    return null;
  }

  void dispose() {
    armedNotifier.dispose();
    stateNotifier.dispose();
  }
}
