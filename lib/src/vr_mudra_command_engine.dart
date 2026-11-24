import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrEMudraCameraRole,
        VrGamepadStick,
        VrHandPosture,
        VrInputEvent,
        VrInputSource,
        VrInputType;

import 'vr_mudra_action_registry.dart';
import 'vr_mudra_finger_walk_detector.dart';
import 'vr_mudra_gate.dart';
import 'vr_mudra_mlp_classifier.dart';
import 'vr_mudra_multiview_fusion.dart';
import 'vr_mudra_topology_reader.dart';
import 'vr_mudra_world_turn_detector.dart';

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
      case VrMudraSemanticAction.anjaliGreet:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{
            'emudra': ruleId,
            'action': action.name,
            'anjaliGreet': true,
          },
        );
      case VrMudraSemanticAction.hakiniInvokeItzli:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: <String, dynamic>{
            'emudra': ruleId,
            'action': action.name,
            'hakiniItzli': true,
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
    this.worldLandmarks21,
    this.headRelativeMeters,
    this.palmDepthMeters = 0.50,
    this.coarsePosture = VrHandPosture.unknown,
    this.coarseOpenness = 0.5,
    this.coarsePinching = false,
    this.remoteObservations = const <VrCompactMudraSample>[],
  });

  final bool tracked;
  final double confidence;
  final List<vm.Vector3>? landmarks21Normalized;

  /// Optional 21 isotropic 3D metric MediaPipe world landmarks (meters),
  /// eliminating 16:9 image aspect-ratio distortion in 1D camera detection.
  final List<vm.Vector3>? worldLandmarks21;
  final vm.Vector3? headRelativeMeters;
  final double palmDepthMeters;
  final VrHandPosture coarsePosture;
  final double coarseOpenness;
  final bool coarsePinching;

  /// Optional compact edge-computed observations from complementary remote
  /// cameras (`C3` Joystick upward palmar camera and/or `C_PC` Desktop Faro).
  final List<VrCompactMudraSample> remoteObservations;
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
    this.worldTurn = VrMudraWorldTurnUpdate.idle,
    this.topology = VrMudraTrackingTopology.none,
    this.activeCameras = const <VrEMudraCameraRole>{},
    this.leftMlpPrediction = VrMudraMlpPrediction.untracked,
    this.rightMlpPrediction = VrMudraMlpPrediction.untracked,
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
    worldTurn: VrMudraWorldTurnUpdate.idle,
    topology: VrMudraTrackingTopology.none,
    activeCameras: const <VrEMudraCameraRole>{},
  );

  final VrMudraGateState gate;
  final VrMudraHandReading left;
  final VrMudraHandReading right;
  final VrMudraWalkUpdate walk;

  /// Real-time Chakra-Turn bimanual world rotation ("Joystick de Mirar").
  final VrMudraWorldTurnUpdate worldTurn;

  /// Active 1D / 2D / 3D multi-camera topology driving this frame's eMudra reading.
  final VrMudraTrackingTopology topology;

  /// Specific camera roles contributing valid hand observations this frame.
  final Set<VrEMudraCameraRole> activeCameras;

  /// Real-time HaGRID-v2-style Micro-MLP neural predictions (including
  /// `no_gesture` false-positive rejection probabilities) per hand.
  final VrMudraMlpPrediction leftMlpPrediction;
  final VrMudraMlpPrediction rightMlpPrediction;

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

  /// Builds a standard right-stick [VrInputEvent] for Chakra-Turn world
  /// rotation (equivalent to the Right "MIRAR" Joystick).
  VrInputEvent toLookInputEvent() {
    return VrInputEvent(
      type: VrInputType.navigate,
      source: VrInputSource.cameraHand,
      active: worldTurn.isTurning,
      data: <String, dynamic>{
        'stick': VrGamepadStick.right,
        'x': worldTurn.isTurning ? worldTurn.lookX : 0.0,
        'y': worldTurn.isTurning ? worldTurn.lookY : 0.0,
        'mudraLook': true,
        'mudraLookIntensity': worldTurn.intensity,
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
    VrMudraWorldTurnDetector? worldTurn,
    this.dropoutGraceSeconds = 0.28,
    this.handDropoutGraceSeconds = 0.26,
  }) : registry = registry ?? VrMudraActionRegistry(),
       gate = gate ?? VrMudraGate(),
       fingerWalk = fingerWalk ?? VrMudraFingerWalkDetector(),
       worldTurn = worldTurn ?? VrMudraWorldTurnDetector(),
       _leftReader = VrMudraTopologyReader(hand: ControllerHand.left),
       _rightReader = VrMudraTopologyReader(hand: ControllerHand.right),
       _leftMultiView = VrMultiViewMudraFusion(hand: ControllerHand.left),
       _rightMultiView = VrMultiViewMudraFusion(hand: ControllerHand.right);

  final VrMudraActionRegistry registry;
  final VrMudraGate gate;
  final VrMudraFingerWalkDetector fingerWalk;
  final VrMudraWorldTurnDetector worldTurn;
  final double dropoutGraceSeconds;
  final double handDropoutGraceSeconds;

  final VrMudraTopologyReader _leftReader;
  final VrMudraTopologyReader _rightReader;
  final VrMultiViewMudraFusion _leftMultiView;
  final VrMultiViewMudraFusion _rightMultiView;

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
  String? _pendingSwitchRuleId;
  int _pendingSwitchFrames = 0;
  double _leftDropSeconds = 0.0;
  double _rightDropSeconds = 0.0;
  double? _lastTimeSeconds;
  final Map<String, double> _cooldownUntilByRuleId = <String, double>{};
  String? _lastBanner;
  double _lastBannerTime = -1e9;

  void reset() {
    _leftReader.reset();
    _rightReader.reset();
    _leftMultiView.reset();
    _rightMultiView.reset();
    gate.reset();
    fingerWalk.reset();
    worldTurn.reset();
    _clearCharging();
    _leftDropSeconds = 0.0;
    _rightDropSeconds = 0.0;
    _lastTimeSeconds = null;
    stateNotifier.value = VrMudraFrameState.idle;
  }

  /// Convenience toggle used by HUD / Settings switches.
  void setArmed(bool armed, {double? nowSeconds}) {
    gate.setArmed(armed);
    _syncArmedNotifier();
    if (!armed) {
      fingerWalk.reset();
      worldTurn.reset();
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

    final activeCameras = <VrEMudraCameraRole>{};

    VrMudraHandReading resolveHand(
      ControllerHand hand,
      VrMudraHandInput? input,
      VrMudraTopologyReader singleReader,
      VrMultiViewMudraFusion multiView,
    ) {
      final isLeft = hand == ControllerHand.left;
      final remote = input == null
          ? const <VrCompactMudraSample>[]
          : input.remoteObservations
                .where((o) => o.confidence >= 0.25)
                .toList(growable: false);
      final hasLocalTracked =
          input != null && input.tracked && input.confidence >= 0.28;

      if (!hasLocalTracked && remote.isEmpty) {
        // Keep the reader's median/EMA/hysteresis state warm across brief
        // 1-3 frame MediaPipe dropouts instead of wiping to 0.5 arched noise.
        if (isLeft) {
          _leftDropSeconds += dt;
          if (_leftDropSeconds >= handDropoutGraceSeconds) {
            singleReader.reset();
            multiView.reset();
          }
        } else {
          _rightDropSeconds += dt;
          if (_rightDropSeconds >= handDropoutGraceSeconds) {
            singleReader.reset();
            multiView.reset();
          }
        }
        return VrMudraHandReading.untracked(hand);
      }

      if (isLeft) {
        _leftDropSeconds = 0.0;
      } else {
        _rightDropSeconds = 0.0;
      }

      final hasLocalNorm21 =
          hasLocalTracked &&
          input.landmarks21Normalized != null &&
          input.landmarks21Normalized!.length == 21;
      final hasLocalWorld21 =
          hasLocalTracked &&
          input.worldLandmarks21 != null &&
          input.worldLandmarks21!.length == 21;
      final hasLocal21 = hasLocalNorm21 || hasLocalWorld21;

      for (final o in remote) {
        activeCameras.add(o.cameraRole);
      }
      if (hasLocal21) {
        activeCameras.add(VrEMudraCameraRole.visorUltraWide);
      } else if (hasLocalTracked && remote.isEmpty) {
        activeCameras.add(VrEMudraCameraRole.visorUltraWide);
      }

      // Multi-view path (`2D` Visor+Joystick, `2D` Visor+PC, `3D` Tri-Camera,
      // or remote-only seamless handoff when Visor loses sight!).
      if (remote.isNotEmpty) {
        final merged = <VrCompactMudraSample>[...remote];
        double? localSpreadX;
        if (hasLocal21) {
          final normPts = hasLocalNorm21
              ? input.landmarks21Normalized!
              : input.worldLandmarks21!;
          final worldPts = hasLocalWorld21 ? input.worldLandmarks21! : null;
          merged.add(
            VrCompactMudraSample.fromLandmarks21(
              hand: hand,
              cameraRole: VrEMudraCameraRole.visorUltraWide,
              landmarks21Normalized: normPts,
              worldLandmarks21: worldPts,
              confidence: input.confidence,
              palmDepthMeters: input.palmDepthMeters,
            ),
          );
          final spreadPts = worldPts ?? normPts;
          final pScale = math.max(0.035, (spreadPts[9] - spreadPts[0]).length);
          final relIdxX = (spreadPts[8].x - spreadPts[5].x) / pScale;
          final relMidX = (spreadPts[12].x - spreadPts[9].x) / pScale;
          localSpreadX = relIdxX - relMidX;
        }
        return multiView.fuse(
          observations: merged,
          headRelativeMetersOverride: input?.headRelativeMeters,
          localIndexMiddleSpreadX: localSpreadX,
        );
      }

      // Pure 1D Visor path (single smartphone, isotropic 3D worldLandmarks +
      // normalized 2D screen coordinates or coarse fallback).
      multiView.reset();
      return singleReader.read(
        tracked: input!.tracked,
        confidence: input.confidence,
        landmarks21Normalized: input.landmarks21Normalized,
        worldLandmarks21: input.worldLandmarks21,
        headRelativeMeters: input.headRelativeMeters,
        palmDepthMeters: input.palmDepthMeters,
        coarsePosture: input.coarsePosture,
        coarseOpenness: input.coarseOpenness,
        coarsePinching: input.coarsePinching,
      );
    }

    final left = resolveHand(
      ControllerHand.left,
      leftInput,
      _leftReader,
      _leftMultiView,
    );
    final right = resolveHand(
      ControllerHand.right,
      rightInput,
      _rightReader,
      _rightMultiView,
    );
    final topology = VrMudraTrackingTopology.fromCameras(activeCameras);
    final camerasImmutable = Set<VrEMudraCameraRole>.unmodifiable(activeCameras);

    final anjaliEnabled = registry.isRuleEnabled(
      VrStandardMudraCatalog.idAnjaliGreet,
    );

    // 1. Always evaluate Dhyana Stacked-Hands Activation Gate first.
    final gateState = suppressed
        ? VrMudraGateState(
            armed: gate.armed,
            requireGate: gate.requireGate,
            stackedDetected: false,
            holdProgress: 0.0,
            justToggled: false,
          )
        : gate.update(
            left: left,
            right: right,
            timeSeconds: timeSeconds,
            requireVerticalStackWhenArmed: anjaliEnabled,
          );

    if (gateState.justToggled) {
      _syncArmedNotifier();
      _clearCharging();
      fingerWalk.reset();
      worldTurn.reset();
      _lastBanner = gateState.armed
          ? '🪷 eMudras ACTIVOS'
          : '🪷 eMudras pausados';
      _lastBannerTime = timeSeconds;
    }

    // Evaluate ultra-compact Micro-MLP (`no_gesture` + 7 canonical primitives)
    // on both stabilized hand readings (< 30 µs total).
    final leftMlp = VrMudraMlpClassifier.classifyReading(left);
    final rightMlp = VrMudraMlpClassifier.classifyReading(right);

    // If standby, suppressed, or currently charging the stacked-hands gate,
    // do not emit locomotion or discrete actions.
    if (suppressed ||
        !gateState.isEffectiveArmed ||
        gateState.stackedDetected) {
      if (!gateState.isEffectiveArmed || suppressed) {
        fingerWalk.reset();
        worldTurn.reset();
      }
      _clearCharging();
      final next = VrMudraFrameState(
        gate: gateState,
        left: left,
        right: right,
        walk: VrMudraWalkUpdate.idle,
        worldTurn: VrMudraWorldTurnUpdate.idle,
        topology: topology,
        activeCameras: camerasImmutable,
        leftMlpPrediction: leftMlp,
        rightMlpPrediction: rightMlp,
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

    // 2b. Evaluate Chakra-Turn bimanual world rotation ("Joystick de Mirar"):
    //     Modifier hand holds OK ring (`👌`) while the other hand sweeps to turn
    //     the world 360° smoothly.
    final worldTurnUpdate = worldTurn.update(
      left: left,
      right: right,
      timeSeconds: timeSeconds,
      handednessSwapped: registry.handednessSwapped,
      suppressed: suppressed || walkUpdate.isMoving,
    );

    // 3. Evaluate geometric bimanual mystical eMudras (Anjali Namaste & Hakini
    //    Itzli Sphere) first, then fall back to standard/custom discrete rules.
    VrMudraRule? candidate = _matchGeometricBimanualRule(
      left: left,
      right: right,
    );
    candidate ??= registry.matchBestRule(left: left, right: right);

    // While Chakra-Turn is actively engaged (Left 👌 + Right hand rotating world),
    // never misfire single-hand Gyan Confirm on that left OK ring.
    if (worldTurnUpdate.active &&
        candidate != null &&
        candidate.action == VrMudraSemanticAction.confirmSelect) {
      candidate = null;
    }

    // HaGRID-v2 style Micro-MLP `no_gesture` veto: reject borderline noisy
    // single/bimanual discrete rule hits when the neural model strongly classifies
    // the active hand as `no_gesture`.
    if (candidate != null &&
        _isVetoedByMicroMlp(
          rule: candidate,
          left: left,
          right: right,
          leftMlp: leftMlp,
          rightMlp: rightMlp,
          handednessSwapped: registry.handednessSwapped,
        )) {
      candidate = null;
    }

    VrMudraRule? activeChargingRule;
    double activeProgress = 0.0;
    VrMudraCommandEvent? triggered;

    final allowCandidate =
        candidate != null &&
        (!walkUpdate.isMoving ||
            candidate.action == VrMudraSemanticAction.togglePassthrough ||
            candidate.action == VrMudraSemanticAction.backExit) &&
        (!worldTurnUpdate.isTurning ||
            candidate.action == VrMudraSemanticAction.backExit);

    // Abhaya open palm instantly brakes active finger-walk momentum even when
    // the optional Passthrough-toggle rule is disabled in 1D core mode!
    final stopPalmShown =
        walkUpdate.isMoving &&
        ((left.isTracked &&
                left.openness >= 0.82 &&
                !left.isFingerWalkStance &&
                !left.isIndexCompassStance) ||
            (right.isTracked &&
                right.openness >= 0.82 &&
                !right.isFingerWalkStance &&
                !right.isIndexCompassStance));
    if (stopPalmShown ||
        (candidate != null &&
            candidate.action == VrMudraSemanticAction.togglePassthrough &&
            walkUpdate.isMoving)) {
      fingerWalk.brake();
    }

    if (allowCandidate) {
      final cooldownUntil = _cooldownUntilByRuleId[candidate.id] ?? -1e9;
      if (timeSeconds >= cooldownUntil) {
        if (_chargingRuleId == null || _chargingRuleId == candidate.id) {
          _chargingRuleId = candidate.id;
          _chargingAccumSeconds += dt;
          _chargingGraceRemaining = dropoutGraceSeconds;
          _pendingSwitchRuleId = null;
          _pendingSwitchFrames = 0;
        } else {
          // Require 2 consecutive frames of a different rule before switching,
          // so a 1-frame MediaPipe flicker never wipes an in-progress hold!
          if (_pendingSwitchRuleId == candidate.id) {
            _pendingSwitchFrames++;
          } else {
            _pendingSwitchRuleId = candidate.id;
            _pendingSwitchFrames = 1;
          }
          if (_pendingSwitchFrames >= 2) {
            _chargingRuleId = candidate.id;
            _chargingAccumSeconds = dt;
            _chargingGraceRemaining = dropoutGraceSeconds;
            _pendingSwitchRuleId = null;
            _pendingSwitchFrames = 0;
          } else {
            _chargingGraceRemaining = math.max(0.0, _chargingGraceRemaining - dt);
          }
        }
        final activeRule = _findRuleById(_chargingRuleId!) ?? candidate;
        final targetSec = math.max(
          0.12,
          activeRule.holdDuration.inMilliseconds / 1000.0,
        );
        activeProgress = (_chargingAccumSeconds / targetSec).clamp(0.0, 1.0);
        activeChargingRule = activeRule;

        if (activeProgress >= 1.0) {
          triggered = VrMudraCommandEvent(
            ruleId: activeRule.id,
            action: activeRule.action,
            labelEs: activeRule.shortLabelEs,
            emoji: activeRule.emoji,
            timestampSeconds: timeSeconds,
            customPayload: activeRule.customPayload,
          );
          _cooldownUntilByRuleId[activeRule.id] =
              timeSeconds + (activeRule.cooldown.inMilliseconds / 1000.0);
          _lastBanner = '${activeRule.emoji} ${activeRule.shortLabelEs}';
          _lastBannerTime = timeSeconds;
          _clearCharging();
          activeChargingRule = null;
          activeProgress = 0.0;
        }
      } else {
        _clearCharging();
      }
    } else if (_chargingRuleId != null && _chargingGraceRemaining > 0.0) {
      // Leaky decay during grace window instead of abrupt zero-reset!
      _chargingGraceRemaining = math.max(0.0, _chargingGraceRemaining - dt);
      _chargingAccumSeconds = math.max(0.0, _chargingAccumSeconds - dt * 1.15);
      _pendingSwitchRuleId = null;
      _pendingSwitchFrames = 0;
      final heldRule = _findRuleById(_chargingRuleId!);
      if (heldRule != null && _chargingAccumSeconds > 0.0) {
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
      worldTurn: worldTurnUpdate,
      topology: topology,
      activeCameras: camerasImmutable,
      leftMlpPrediction: leftMlp,
      rightMlpPrediction: rightMlp,
      chargingRule: activeChargingRule,
      chargingProgress: activeProgress,
      triggeredEvent: triggered,
      lastTriggeredBanner: _lastBanner,
      lastTriggeredTimestampSeconds: _lastBannerTime,
    );
    stateNotifier.value = next;
    return next;
  }

  /// Applies HaGRID-v2 `no_gesture` veto to core 1D discrete eMudra rules when
  /// 21-point landmarks are present and the Micro-MLP strongly rejects the pose.
  static bool _isVetoedByMicroMlp({
    required VrMudraRule rule,
    required VrMudraHandReading left,
    required VrMudraHandReading right,
    required VrMudraMlpPrediction leftMlp,
    required VrMudraMlpPrediction rightMlp,
    required bool handednessSwapped,
  }) {
    final VrMudraMlpClass? expected = switch (rule.id) {
      VrStandardMudraCatalog.idGyanConfirm => VrMudraMlpClass.gyan,
      VrStandardMudraCatalog.idMerudandaJump => VrMudraMlpClass.shikhara,
      VrStandardMudraCatalog.idAgniMenu => VrMudraMlpClass.agni,
      VrStandardMudraCatalog.idVajraBack => VrMudraMlpClass.vajra,
      _ => null,
    };
    if (expected == null) return false;

    final effLeft = handednessSwapped ? right : left;
    final effRight = handednessSwapped ? left : right;
    final effLeftMlp = handednessSwapped ? rightMlp : leftMlp;
    final effRightMlp = handednessSwapped ? leftMlp : rightMlp;

    if (rule.matchEitherHand) {
      final single = rule.leftPattern ?? rule.rightPattern;
      if (single == null) return false;
      final leftMatches =
          effLeft.isTracked && single.matchesSignature(effLeft.signature);
      final rightMatches =
          effRight.isTracked && single.matchesSignature(effRight.signature);
      if (leftMatches && !effLeftMlp.vetoesClass(expected)) return false;
      if (rightMatches && !effRightMlp.vetoesClass(expected)) return false;
      return leftMatches || rightMatches;
    }

    if (rule.leftPattern != null && rule.rightPattern != null) {
      return effLeftMlp.vetoesClass(expected) ||
          effRightMlp.vetoesClass(expected);
    }
    if (rule.leftPattern != null) {
      return effLeftMlp.vetoesClass(expected);
    }
    if (rule.rightPattern != null) {
      return effRightMlp.vetoesClass(expected);
    }
    return false;
  }

  /// Evaluates spatial-proximity bimanual Indian mudras (**Anjali Namaste**
  /// pressed palms at chest height vs **Hakini** hollow fingertip sphere)
  /// only when explicitly enabled in [registry].
  VrMudraRule? _matchGeometricBimanualRule({
    required VrMudraHandReading left,
    required VrMudraHandReading right,
  }) {
    final anjaliRule = registry.ruleById(VrStandardMudraCatalog.idAnjaliGreet);
    final hakiniRule = registry.ruleById(VrStandardMudraCatalog.idHakiniItzli);
    final wantAnjali = anjaliRule != null && anjaliRule.enabled;
    final wantHakini = hakiniRule != null && hakiniRule.enabled;
    if (!wantAnjali && !wantHakini) return null;

    if (!left.isTracked || !right.isTracked) return null;
    if (left.confidence < 0.35 || right.confidence < 0.35) return null;
    if (left.isFistStance || right.isFistStance) return null;

    final depthDelta = (left.palmDepthMeters - right.palmDepthMeters).abs();
    if (depthDelta > 0.22) return null;

    final normDx = (left.palmCenterNormalized.x - right.palmCenterNormalized.x)
        .abs();
    final normDy = (left.palmCenterNormalized.y - right.palmCenterNormalized.y)
        .abs();

    // 1. Anjali (Namaste): Both open palms pressed close together at the SAME
    //    vertical height (`normDy < 0.045`, disjoint from stacked Dhyana Gate!).
    if (wantAnjali &&
        normDx <= 0.17 &&
        normDy < 0.045 &&
        anjaliRule.matches(left: left, right: right)) {
      return anjaliRule;
    }

    // 2. Hakini (Itzli Wisdom Sphere): Both hands slightly separated facing
    //    each other with fingers arched into a hollow sphere (`A` curls).
    if (wantHakini) {
      final leftArched =
          (left.indexCurl >= 0.30 && left.indexCurl <= 0.70) &&
          (left.middleCurl >= 0.30 && left.middleCurl <= 0.70) &&
          (left.ringCurl >= 0.30 && left.ringCurl <= 0.70);
      final rightArched =
          (right.indexCurl >= 0.30 && right.indexCurl <= 0.70) &&
          (right.middleCurl >= 0.30 && right.middleCurl <= 0.70) &&
          (right.ringCurl >= 0.30 && right.ringCurl <= 0.70);
      if (normDx >= 0.09 &&
          normDx <= 0.38 &&
          normDy <= 0.12 &&
          leftArched &&
          rightArched) {
        return hakiniRule;
      }
    }

    return null;
  }

  void _clearCharging() {
    _chargingRuleId = null;
    _chargingAccumSeconds = 0.0;
    _chargingGraceRemaining = 0.0;
    _pendingSwitchRuleId = null;
    _pendingSwitchFrames = 0;
  }

  VrMudraRule? _findRuleById(String id) {
    final fromReg = registry.ruleById(id);
    if (fromReg != null) return fromReg;
    if (id == VrStandardMudraCatalog.idAnjaliGreet) {
      return VrStandardMudraCatalog.anjaliRule;
    }
    if (id == VrStandardMudraCatalog.idHakiniItzli) {
      return VrStandardMudraCatalog.hakiniRule;
    }
    return null;
  }

  void dispose() {
    armedNotifier.dispose();
    stateNotifier.dispose();
  }
}
