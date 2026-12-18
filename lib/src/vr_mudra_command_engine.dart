import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrVMudraCameraRole,
        VrVMudraEngine,
        VrGamepadStick,
        VrHandPosture,
        VrThumbContactChannel,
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

/// Discrete command event fired once when a vMudra rule finishes its hold timer.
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

  /// Translates this vMudra commit into a standard [VrInputEvent] when it maps
  /// directly to a core VRlizate input action.
  VrInputEvent? toVrInputEvent() {
    switch (action) {
      case VrMudraSemanticAction.confirmSelect:
        return VrInputEvent(
          type: VrInputType.select,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {'action': action.name}),
        );
      case VrMudraSemanticAction.recenterView:
        return VrInputEvent(
          type: VrInputType.recenter,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {'action': action.name}),
        );
      case VrMudraSemanticAction.backExit:
        return VrInputEvent(
          type: VrInputType.back,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {'action': action.name}),
        );
      case VrMudraSemanticAction.jump:
        return VrInputEvent(
          type: VrInputType.buttonB,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {
            'action': action.name,
            'mudraJump': true,
          }),
        );
      case VrMudraSemanticAction.anjaliGreet:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {
            'action': action.name,
            'anjaliGreet': true,
          }),
        );
      case VrMudraSemanticAction.hakiniInvokeItzli:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {
            'action': action.name,
            'hakiniItzli': true,
          }),
        );
      case VrMudraSemanticAction.toggleMenu:
      case VrMudraSemanticAction.togglePassthrough:
      case VrMudraSemanticAction.customCommand:
        return VrInputEvent(
          type: VrInputType.buttonY,
          source: VrInputSource.cameraHand,
          data: VrVMudraEngine.inputData(ruleId, {
            'action': action.name,
            if (customPayload != null) 'payload': customPayload,
          }),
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
    this.captureTimestampMicros,
    this.holdCaptureTimestampMicros,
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

  /// Monotonic timestamp of the newest real camera capture for this hand,
  /// in the receiver's clock domain. Keep it unchanged for predicted poses,
  /// cached packets, and display frames. Use a negative value for a pose
  /// synthesized without optical evidence. Frame-driven legacy callers can omit
  /// it when supplying a new measurement with each update.
  final int? captureTimestampMicros;

  /// Oldest optical capture contributing finger evidence to this fused pose.
  /// This prevents a fresh dorsal view from repeatedly confirming a cached
  /// palmar contact. Single-camera callers can omit it. Negative means that
  /// this pose carries no optical evidence for a discrete gesture.
  final int? holdCaptureTimestampMicros;
}

/// Keeps the acquisition time separate from the display clock. Reusing a
/// capture retains its filtered reading briefly, without charging a gesture.
class _HandCapture {
  int? _stamp;
  int? _holdStamp;
  List<VrCompactMudraSample>? _legacyRemote;
  List<VrCompactMudraSample> _remote = const [];
  List<vm.Vector3>? _localNorm, _localWorld;
  double? _missingSeconds;
  double _poseTime = double.negativeInfinity;
  double holdTime = double.negativeInfinity;
  double seenAt = double.negativeInfinity;
  VrMudraHandReading? reading;
  VrMudraMlpPrediction prediction = VrMudraMlpPrediction.untracked;

  // Display ticks still advance the gate, timers and locomotion. The model
  // only needs a new prediction when a camera changes the stabilized pose.
  VrMudraHandReading record(VrMudraHandReading next) {
    _missingSeconds = 0;
    reading = next;
    prediction = VrMudraMlpClassifier.classifyReading(next);
    return next;
  }

  // Keep filters warm through a dropout. Reset once, not on every empty tick.
  bool needsFilterReset(double dt, double grace) {
    final missing = _missingSeconds;
    if (missing == null) return false;
    reading = null;
    prediction = VrMudraMlpPrediction.untracked;
    _missingSeconds = missing + dt;
    if (_missingSeconds! < grace) return false;
    _missingSeconds = null;
    _remote = const [];
    _localNorm = _localWorld = null;
    return true;
  }

  // A camera may disappear or change its vote between the oldest and
  // newest capture. Compare compact observations by value as a peer may
  // unpack the same wire data into a new object for each presentation.
  static bool _sameVote(VrCompactMudraSample a, VrCompactMudraSample b) =>
      identical(a, b) ||
      a.cameraRole == b.cameraRole &&
          a.hand == b.hand &&
          a.confidence == b.confidence &&
          a.hasDetailedDigits == b.hasDetailedDigits &&
          a.thumbCurl == b.thumbCurl &&
          a.indexCurl == b.indexCurl &&
          a.middleCurl == b.middleCurl &&
          a.ringCurl == b.ringCurl &&
          a.pinkyCurl == b.pinkyCurl &&
          a.thumbContact == b.thumbContact &&
          a.palmZone == b.palmZone &&
          a.palmX == b.palmX &&
          a.palmY == b.palmY &&
          a.palmDepthMeters == b.palmDepthMeters &&
          a.aimSteerX == b.aimSteerX &&
          a.aimForwardY == b.aimForwardY &&
          a.indexMiddlePhaseY == b.indexMiddlePhaseY &&
          a.indexMiddlePhaseZ == b.indexMiddlePhaseZ;

  bool _sameViews(
    List<VrCompactMudraSample> remote,
    List<vm.Vector3>? norm,
    List<vm.Vector3>? world,
  ) {
    if (remote.length != _remote.length) return false;
    if (remote.isEmpty) return true;
    for (var i = 0; i < remote.length; i++) {
      if (!_sameVote(remote[i], _remote[i])) return false;
    }
    return listEquals(norm, _localNorm) && listEquals(world, _localWorld);
  }

  bool advance(
    VrMudraHandInput input,
    double now,
    List<VrCompactMudraSample> remote,
    List<vm.Vector3>? norm,
    List<vm.Vector3>? world,
    double grace,
  ) {
    final stamp = input.captureTimestampMicros;
    if (stamp != null) {
      if (stamp < 0) {
        holdTime = double.negativeInfinity;
        return false;
      }
      final previous = _stamp;
      if (previous != null && stamp < previous) return false;
      final newPose = previous == null || stamp > previous;
      if (newPose) {
        // Preserve acquisition intervals when the display update is delayed.
        _poseTime = previous == null
            ? now
            : math.min(now, _poseTime + (stamp - previous) / 1000000);
        _stamp = stamp;
      }
      final oldest = input.holdCaptureTimestampMicros ?? stamp;
      final newEvidence =
          oldest >= 0 &&
          oldest <= stamp &&
          (_holdStamp == null || oldest > _holdStamp!);
      if (newEvidence) {
        holdTime = _poseTime - (stamp - oldest) / 1000000;
        _holdStamp = oldest;
      } else if (oldest < 0 ||
          oldest > stamp ||
          (_holdStamp != null && oldest < _holdStamp!)) {
        holdTime = double.negativeInfinity;
      }
      // A slower camera can catch up without changing the newest timestamp.
      if (!newPose && !newEvidence) {
        // Reclassify a changed intermediate view without refreshing either
        // the optical hold clock or the age of the last measured capture.
        if (reading == null ||
            now - seenAt > grace ||
            _sameViews(remote, norm, world)) {
          return false;
        }
      } else {
        seenAt = now;
      }
      _remote = remote.isEmpty ? const [] : List.of(remote, growable: false);
      _localNorm = remote.isEmpty ? null : norm;
      _localWorld = remote.isEmpty ? null : world;
      _legacyRemote = null;
    } else {
      if ((!input.tracked ||
              input.landmarks21Normalized == null &&
                  input.worldLandmarks21 == null) &&
          remote.isNotEmpty) {
        if (listEquals(_legacyRemote, remote)) return false;
        _legacyRemote = List.of(remote, growable: false);
      } else {
        _legacyRemote = null;
      }
      _stamp = null;
      _holdStamp = null;
      _poseTime = holdTime = seenAt = now;
    }
    return true;
  }

  bool hasHoldAt(double now, double grace) => now - holdTime <= grace;

  void reset() {
    _stamp = null;
    _holdStamp = null;
    _legacyRemote = null;
    _remote = const [];
    _localNorm = _localWorld = null;
    _missingSeconds = null;
    reading = null;
    prediction = VrMudraMlpPrediction.untracked;
    _poseTime = holdTime = seenAt = double.negativeInfinity;
  }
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
    this.activeCameras = const <VrVMudraCameraRole>{},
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
    activeCameras: const <VrVMudraCameraRole>{},
  );

  final VrMudraGateState gate;
  final VrMudraHandReading left;
  final VrMudraHandReading right;
  final VrMudraWalkUpdate walk;

  /// Real-time Chakra-Turn bimanual world rotation ("Joystick de Mirar").
  final VrMudraWorldTurnUpdate worldTurn;

  /// Active 1D / 2D / 3D multi-camera topology driving this frame's vMudra reading.
  final VrMudraTrackingTopology topology;

  /// Specific camera roles contributing valid hand observations this frame.
  final Set<VrVMudraCameraRole> activeCameras;

  /// Real-time HaGRID-v2-style Micro-MLP neural predictions (including
  /// `no_gesture` false-positive rejection probabilities) per hand.
  final VrMudraMlpPrediction leftMlpPrediction;
  final VrMudraMlpPrediction rightMlpPrediction;

  /// Rule currently charging its hold timer (when armed & matched).
  final VrMudraRule? chargingRule;

  /// Hold progress (`0.0 .. 1.0`) for [chargingRule].
  final double chargingProgress;

  /// Non-null on the exact frame a discrete vMudra action commits.
  final VrMudraCommandEvent? triggeredEvent;

  /// Short recent status banner (e.g. `'👌 Confirmar'`, `'🪷 vMudras ACTIVOS'`).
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

  bool get isLooking => worldTurn.isTurning || walk.turnX != 0;

  /// Builds a standard right-stick [VrInputEvent] for Chakra-Turn world
  /// rotation (equivalent to the Right "MIRAR" Joystick).
  VrInputEvent toLookInputEvent() {
    return VrInputEvent(
      type: VrInputType.navigate,
      source: VrInputSource.cameraHand,
      active: isLooking,
      data: <String, dynamic>{
        'stick': VrGamepadStick.right,
        'x': worldTurn.isTurning ? worldTurn.lookX : walk.turnX,
        'y': worldTurn.isTurning ? worldTurn.lookY : 0.0,
        'mudraLook': true,
        'mudraLookIntensity': worldTurn.intensity,
      },
    );
  }
}

/// A discrete action can fire again only after its pose has been released.
/// Cooldowns alone cannot prevent a long hold from repeatedly toggling a menu.
class _HeldCommand {
  _HeldCommand(this.rule, this.lastMatchedAt);

  final VrMudraRule rule;
  double lastMatchedAt;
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
    VrRemoteCompassMapper? remoteCompassMapper,
    this.dropoutGraceSeconds = 0.28,
    this.handDropoutGraceSeconds = 0.26,
  }) : registry = registry ?? VrMudraActionRegistry(),
       gate = gate ?? VrMudraGate(),
       fingerWalk = fingerWalk ?? VrMudraFingerWalkDetector(),
       worldTurn = worldTurn ?? VrMudraWorldTurnDetector(),
       _leftReader = VrMudraTopologyReader(hand: ControllerHand.left),
       _rightReader = VrMudraTopologyReader(hand: ControllerHand.right),
       _leftMultiView = VrMultiViewMudraFusion(
         hand: ControllerHand.left,
         remoteCompassMapper: remoteCompassMapper,
       ),
       _rightMultiView = VrMultiViewMudraFusion(
         hand: ControllerHand.right,
         remoteCompassMapper: remoteCompassMapper,
       );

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

  final _leftCapture = _HandCapture();
  final _rightCapture = _HandCapture();
  double? _lastCommandCapture;
  bool _readingOnly = false;
  bool _awaitingRelease = false;
  String? _chargingRuleId;
  double _chargingAccumSeconds = 0.0;
  double _chargingGraceRemaining = 0.0;
  String? _pendingSwitchRuleId;
  int _pendingSwitchFrames = 0;
  double? _lastTimeSeconds;
  final Map<String, double> _cooldownUntilByRuleId = <String, double>{};
  final _heldCommands = <String, _HeldCommand>{};
  String? _lastBanner;
  double _lastBannerTime = -1e9;

  void reset() {
    _clearTemporalState();
    stateNotifier.value = VrMudraFrameState(
      gate: VrMudraGateState(
        armed: gate.armed,
        requireGate: gate.requireGate,
        stackedDetected: false,
        holdProgress: 0,
        justToggled: false,
      ),
      left: VrMudraFrameState.idle.left,
      right: VrMudraFrameState.idle.right,
      walk: VrMudraWalkUpdate.idle,
    );
    _syncArmedNotifier();
  }

  void _clearTemporalState() {
    _readingOnly = _awaitingRelease = false;
    _leftCapture.reset();
    _rightCapture.reset();
    _cooldownUntilByRuleId.clear();
    _heldCommands.clear();
    _lastBanner = null;
    _lastBannerTime = -1e9;
    _leftReader.reset();
    _rightReader.reset();
    _leftMultiView.reset();
    _rightMultiView.reset();
    gate.reset();
    fingerWalk.reset();
    worldTurn.reset();
    _clearCharging();
    _lastTimeSeconds = null;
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
    _lastBanner = armed ? '🪷 vMudras ACTIVOS' : '🪷 vMudras en espera';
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
  ///
  /// [readOnly] keeps the live catalog and recorder current while a modal
  /// surface owns input. Call on every modal tick, including empty captures.
  /// A pose held across dismissal must be released before it can act again.
  VrMudraFrameState update({
    VrMudraHandInput? leftInput,
    VrMudraHandInput? rightInput,
    required double timeSeconds,
    bool suppressed = false,
    bool locomotionSuppressed = false,
    bool readOnly = false,
  }) {
    if (_lastTimeSeconds != null && timeSeconds < _lastTimeSeconds!) {
      _clearTemporalState();
    }
    final dt = _lastTimeSeconds == null
        ? 0.033
        : (timeSeconds - _lastTimeSeconds!).clamp(0.0, 0.20);
    _lastTimeSeconds = timeSeconds;

    if (readOnly && !_readingOnly) {
      // Suppressing inputs alone leaves a partial gate hold in its grace
      // period. Discard it without changing the user's armed preference.
      gate.reset();
      // The modal's own release guard takes over until dismissal.
      _heldCommands.clear();
      _clearCharging();
      fingerWalk.reset();
      worldTurn.reset();
    }
    _readingOnly = readOnly;
    final previous = latestState;
    // Only skip a settled standby state. Armed mode can have motion tails,
    // pending commands or grace windows that must keep advancing.
    if (!_awaitingRelease &&
        leftInput == null &&
        rightInput == null &&
        !gate.isEffectiveArmed &&
        !previous.isArmed &&
        !previous.gate.justToggled &&
        !previous.gate.stackedDetected &&
        previous.gate.holdProgress == 0 &&
        !previous.hasAnyTrackedHand &&
        _leftCapture._missingSeconds == null &&
        _rightCapture._missingSeconds == null &&
        previous.lastTriggeredBanner == _lastBanner) {
      return previous;
    }
    final activeCameras = <VrVMudraCameraRole>{};

    VrMudraHandReading resolveHand(
      ControllerHand hand,
      VrMudraHandInput? input,
      VrMudraTopologyReader singleReader,
      VrMultiViewMudraFusion multiView,
    ) {
      final isLeft = hand == ControllerHand.left;
      final capture = isLeft ? _leftCapture : _rightCapture;
      final votes = input?.remoteObservations ?? const <VrCompactMudraSample>[];
      bool usable(VrCompactMudraSample o) =>
          o.hand == hand && o.confidence >= 0.25;
      final remote = votes.isEmpty || votes.every(usable)
          ? votes
          : votes.where(usable).toList(growable: false);
      final hasLocalTracked =
          input != null && input.tracked && input.confidence >= 0.28;

      final hasLocalNorm21 =
          hasLocalTracked && input.landmarks21Normalized?.length == 21;
      final hasLocalWorld21 =
          hasLocalTracked && input.worldLandmarks21?.length == 21;
      final hasLocal21 = hasLocalNorm21 || hasLocalWorld21;
      final hasPose = hasLocalTracked || remote.isNotEmpty;
      final fresh =
          hasPose &&
          capture.advance(
            input!,
            timeSeconds,
            remote,
            hasLocalNorm21 ? input.landmarks21Normalized : null,
            hasLocalWorld21 ? input.worldLandmarks21 : null,
            handDropoutGraceSeconds,
          );
      if (!hasPose ||
          !fresh &&
              (capture.reading == null ||
                  timeSeconds - capture.seenAt > handDropoutGraceSeconds)) {
        if (capture.needsFilterReset(dt, handDropoutGraceSeconds)) {
          singleReader.reset();
          multiView.reset();
        }
        return isLeft
            ? VrMudraFrameState.idle.left
            : VrMudraFrameState.idle.right;
      }

      for (final o in remote) {
        activeCameras.add(o.cameraRole);
      }
      if (hasLocal21) {
        activeCameras.add(VrVMudraCameraRole.visorUltraWide);
      } else if (hasLocalTracked && remote.isEmpty) {
        activeCameras.add(VrVMudraCameraRole.visorUltraWide);
      }

      if (!fresh) return capture.reading!;

      // Multi-view path (`2D` Visor+Joystick, `2D` Visor+PC, `3D` Tri-Camera,
      // or remote-only seamless handoff when Visor loses sight!).
      if (remote.isNotEmpty) {
        final merged = <VrCompactMudraSample>[...remote];
        double? localSpread;
        VrMudraWalkDirection? localWalk;
        if (hasLocal21) {
          final normPts = hasLocalNorm21
              ? input.landmarks21Normalized!
              : input.worldLandmarks21!;
          final world = input.worldLandmarks21;
          final metricPts =
              world != null && VrCompactMudraSample.hasUsablePalmGeometry(world)
              ? world
              : null;
          final observed = VrCompactMudraSample.fromLandmarks21(
            hand: hand,
            cameraRole: VrVMudraCameraRole.visorUltraWide,
            landmarks21Normalized: normPts,
            worldLandmarks21: metricPts,
            confidence: input.confidence,
            palmDepthMeters: input.palmDepthMeters,
          );
          if (observed.hasDetailedDigits) {
            merged.add(observed);
            final pts = metricPts ?? normPts;
            final scale = math.max(.025, pts[9].distanceTo(pts[0]));
            final index = pts[8] - pts[5], middle = pts[12] - pts[9];
            localSpread = index.distanceTo(middle) / scale;
            localWalk = VrMudraWalkDirection.fromMetricPoints(metricPts);
          }
        }
        return capture.record(
          multiView.fuse(
            observations: merged,
            headRelativeMetersOverride: input.headRelativeMeters,
            localIndexMiddleSpread: localSpread,
            localWalkDirection: localWalk,
          ),
        );
      }

      // Pure 1D Visor path (single smartphone, isotropic 3D worldLandmarks +
      // normalized 2D screen coordinates or coarse fallback).
      multiView.reset();
      return capture.record(
        singleReader.read(
          tracked: input.tracked,
          confidence: input.confidence,
          landmarks21Normalized: input.landmarks21Normalized,
          worldLandmarks21: input.worldLandmarks21,
          headRelativeMeters: input.headRelativeMeters,
          palmDepthMeters: input.palmDepthMeters,
          coarsePosture: input.coarsePosture,
          coarseOpenness: input.coarseOpenness,
          coarsePinching: input.coarsePinching,
        ),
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

    final anjaliEnabled = registry.isRuleEnabled(
      VrStandardMudraCatalog.idAnjaliGreet,
    );

    final leftEvidence = _leftCapture.hasHoldAt(
      timeSeconds,
      handDropoutGraceSeconds,
    );
    final rightEvidence = _rightCapture.hasHoldAt(
      timeSeconds,
      handDropoutGraceSeconds,
    );

    // Resolve optical state before suppressing input. Do not run the rule
    // matcher on every modal tick. A short optical dropout is not a release.
    if (readOnly) {
      _awaitingRelease =
          left.isTracked ||
          right.isTracked ||
          timeSeconds - _leftCapture.seenAt <= handDropoutGraceSeconds ||
          timeSeconds - _rightCapture.seenAt <= handDropoutGraceSeconds;
    } else if (_awaitingRelease) {
      bool held(
        VrMudraHandReading hand,
        VrMudraHandInput? input,
        _HandCapture capture,
        bool hasEvidence,
      ) {
        if (!hand.isTracked) {
          return timeSeconds - capture.seenAt <= handDropoutGraceSeconds;
        }
        return !hasEvidence ||
            input?.coarsePinching == true ||
            hand.isConfirmationPinch ||
            hand.signature.thumbContact == VrThumbContactChannel.indexTip ||
            hand.isFingerWalkStance ||
            (hand.isFistStance && hand.walkDirection?.reverse == true);
      }

      _awaitingRelease =
          held(left, leftInput, _leftCapture, leftEvidence) ||
          held(right, rightInput, _rightCapture, rightEvidence) ||
          (left.isFistStance && right.isIndexCompassStance) ||
          (right.isFistStance && left.isIndexCompassStance) ||
          gate.isHandsStacked(left: left, right: right) ||
          _matchGeometricBimanualRule(left: left, right: right) != null ||
          registry.matchBestRule(left: left, right: right) != null;
    }
    suppressed = suppressed || readOnly || _awaitingRelease;

    // 1. Always evaluate Dhyana Stacked-Hands Activation Gate first.
    final gateState = gate.update(
      left: suppressed || !leftEvidence ? null : left,
      right: suppressed || !rightEvidence ? null : right,
      timeSeconds: timeSeconds,
      captureTimeSeconds: math.min(
        _leftCapture.holdTime,
        _rightCapture.holdTime,
      ),
      requireVerticalStackWhenArmed: anjaliEnabled,
    );

    if (gateState.justToggled) {
      _syncArmedNotifier();
      _clearCharging();
      fingerWalk.reset();
      worldTurn.reset();
      _lastBanner = gateState.armed
          ? '🪷 vMudras ACTIVOS'
          : '🪷 vMudras pausados';
      _lastBannerTime = timeSeconds;
    }

    final leftMlp = _leftCapture.prediction;
    final rightMlp = _rightCapture.prediction;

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
      return _publish(
        gate: gateState,
        left: left,
        right: right,
        walk: VrMudraWalkUpdate.idle,
        worldTurn: VrMudraWorldTurnUpdate.idle,
        activeCameras: activeCameras,
      );
    }

    // 2. Evaluate Padacara Finger-Walk + Index Compass (and Fist+Compass cruise).
    final walkUpdate = fingerWalk.update(
      left: left,
      right: right,
      timeSeconds: timeSeconds,
      handednessSwapped: registry.handednessSwapped,
      suppressed: suppressed || locomotionSuppressed,
    );

    // 2b. Evaluate Chakra-Turn bimanual world rotation ("Joystick de Mirar"):
    //     Modifier hand holds OK ring (`👌`) while the other hand sweeps to turn
    //     the world 360° smoothly.
    final worldTurnUpdate = worldTurn.update(
      left: left,
      right: right,
      timeSeconds: timeSeconds,
      handednessSwapped: registry.handednessSwapped,
      suppressed: suppressed || locomotionSuppressed || walkUpdate.isMoving,
    );

    // 3. Evaluate geometric bimanual mystical vMudras (Anjali Namaste & Hakini
    //    Itzli Sphere) first, then fall back to standard/custom discrete rules.
    VrMudraRule? candidate = _matchGeometricBimanualRule(
      left: left,
      right: right,
    );
    candidate ??= registry.matchBestRule(left: left, right: right);

    // Check the raw pose before motion and classifier vetoes. Neither a veto,
    // a brief loss of tracking nor a higher-priority command releases a hold.
    // Independent commands and continuous locomotion remain available.
    if (_heldCommands.isNotEmpty) {
      final bestId = candidate?.id;
      _heldCommands.removeWhere((id, held) {
        final geometric = id == VrStandardMudraCatalog.idAnjaliGreet ||
            id == VrStandardMudraCatalog.idHakiniItzli;
        if (id == bestId ||
            (held.rule.isStandardGyan &&
                (left.hasFingertipContact || right.hasFingertipContact)) ||
            (!geometric &&
                held.rule.matches(
                  left: left,
                  right: right,
                  handednessSwapped: registry.handednessSwapped,
                ))) {
          held.lastMatchedAt = timeSeconds;
          return false;
        }
        return timeSeconds - held.lastMatchedAt > handDropoutGraceSeconds;
      });
    }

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
    final captureTime = candidate == null
        ? null
        : _matchingCaptureTime(
            candidate,
            left,
            right,
            leftMlp,
            rightMlp,
            timeSeconds,
          );
    if (captureTime == null) candidate = null;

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
      if (timeSeconds >= cooldownUntil &&
          !_heldCommands.containsKey(candidate.id)) {
        final stamp = captureTime!;
        final previous = _lastCommandCapture;
        if (previous == null || stamp > previous) {
          final elapsed = previous == null ? 0.0 : stamp - previous;
          final gap = elapsed > handDropoutGraceSeconds;
          if (gap) _clearCharging();
          final credit = gap ? 0.0 : elapsed.clamp(0.0, 0.20);
          _lastCommandCapture = stamp;
          if (_chargingRuleId == null || _chargingRuleId == candidate.id) {
            _chargingRuleId = candidate.id;
            _chargingAccumSeconds += credit;
            _chargingGraceRemaining = dropoutGraceSeconds;
            _pendingSwitchRuleId = null;
            _pendingSwitchFrames = 0;
          } else {
            // Require two distinct captures before switching rules.
            if (_pendingSwitchRuleId == candidate.id) {
              _pendingSwitchFrames++;
            } else {
              _pendingSwitchRuleId = candidate.id;
              _pendingSwitchFrames = 1;
            }
            if (_pendingSwitchFrames >= 2) {
              _chargingRuleId = candidate.id;
              _chargingAccumSeconds = credit;
              _chargingGraceRemaining = dropoutGraceSeconds;
              _pendingSwitchRuleId = null;
              _pendingSwitchFrames = 0;
            }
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
          _heldCommands[activeRule.id] = _HeldCommand(activeRule, timeSeconds);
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
      _lastCommandCapture = null;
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

    return _publish(
      gate: gateState,
      left: left,
      right: right,
      walk: walkUpdate,
      worldTurn: worldTurnUpdate,
      activeCameras: activeCameras,
      chargingRule: activeChargingRule,
      chargingProgress: activeProgress,
      triggeredEvent: triggered,
    );
  }

  // The scene consumes update() on every tick. Only notify HUD listeners
  // when a capture, a timer, an edge event, or the navigation output changes.
  VrMudraFrameState _publish({
    required VrMudraGateState gate,
    required VrMudraHandReading left,
    required VrMudraHandReading right,
    required VrMudraWalkUpdate walk,
    required VrMudraWorldTurnUpdate worldTurn,
    required Set<VrVMudraCameraRole> activeCameras,
    VrMudraRule? chargingRule,
    double chargingProgress = 0,
    VrMudraCommandEvent? triggeredEvent,
  }) {
    final prev = latestState;
    final sameCameras = setEquals(activeCameras, prev.activeCameras);
    if (triggeredEvent == null &&
        prev.triggeredEvent == null &&
        identical(prev.left, left) &&
        identical(prev.right, right) &&
        identical(prev.leftMlpPrediction, _leftCapture.prediction) &&
        identical(prev.rightMlpPrediction, _rightCapture.prediction) &&
        sameCameras &&
        prev.gate == gate &&
        prev.gate.holdProgress == gate.holdProgress &&
        identical(prev.chargingRule, chargingRule) &&
        prev.chargingProgress == chargingProgress &&
        prev.lastTriggeredBanner == _lastBanner &&
        prev.lastTriggeredTimestampSeconds == _lastBannerTime &&
        // Walk and turn == use visual tolerances. Never suppress exact axis
        // changes, including the final zero that stops navigation.
        prev.walk == walk &&
        prev.walk.intensity == walk.intensity &&
        prev.walk.steerX == walk.steerX &&
        prev.walk.forwardY == walk.forwardY &&
        prev.walk.turnX == walk.turnX &&
        prev.walk.compassAngleRadians == walk.compassAngleRadians &&
        !prev.worldTurn.active &&
        !worldTurn.active &&
        prev.worldTurn.modifierHeld == worldTurn.modifierHeld &&
        prev.worldTurn.cumulativeYawRadians == worldTurn.cumulativeYawRadians) {
      return prev;
    }
    final next = VrMudraFrameState(
      gate: gate,
      left: left,
      right: right,
      walk: walk,
      worldTurn: worldTurn,
      topology: sameCameras
          ? prev.topology
          : VrMudraTrackingTopology.fromCameras(activeCameras),
      activeCameras: sameCameras
          ? prev.activeCameras
          : Set<VrVMudraCameraRole>.unmodifiable(activeCameras),
      leftMlpPrediction: _leftCapture.prediction,
      rightMlpPrediction: _rightCapture.prediction,
      chargingRule: chargingRule,
      chargingProgress: chargingProgress,
      triggeredEvent: triggeredEvent,
      lastTriggeredBanner: _lastBanner,
      lastTriggeredTimestampSeconds: _lastBannerTime,
    );
    stateNotifier.value = next;
    return next;
  }

  /// Acquisition time of the hand(s) that actually satisfy this rule. A vetoed
  /// or unrelated moving hand cannot advance a frozen matching hand's hold.
  double? _matchingCaptureTime(
    VrMudraRule rule,
    VrMudraHandReading left,
    VrMudraHandReading right,
    VrMudraMlpPrediction leftMlp,
    VrMudraMlpPrediction rightMlp,
    double timeSeconds,
  ) {
    final handednessSwapped = registry.handednessSwapped;
    final VrMudraMlpClass? expected = switch (rule.id) {
      // The model only knows index rings with open outer fingers. The standard
      // command instead verifies the contacting fingertip on this same hand.
      VrStandardMudraCatalog.idGyanConfirm when rule.isStandardGyan => null,
      VrStandardMudraCatalog.idGyanConfirm => VrMudraMlpClass.gyan,
      VrStandardMudraCatalog.idMerudandaJump => VrMudraMlpClass.shikhara,
      VrStandardMudraCatalog.idAgniMenu => VrMudraMlpClass.agni,
      VrStandardMudraCatalog.idVajraBack => VrMudraMlpClass.vajra,
      _ => null,
    };

    final effLeft = handednessSwapped ? right : left;
    final effRight = handednessSwapped ? left : right;
    final effLeftMlp = handednessSwapped ? rightMlp : leftMlp;
    final effRightMlp = handednessSwapped ? leftMlp : rightMlp;

    final leftCapture = handednessSwapped ? _rightCapture : _leftCapture;
    final rightCapture = handednessSwapped ? _leftCapture : _rightCapture;
    final leftTime = leftCapture.holdTime;
    final rightTime = rightCapture.holdTime;
    final leftOk =
        effLeft.isTracked &&
        leftCapture.hasHoldAt(timeSeconds, handDropoutGraceSeconds) &&
        (expected == null || !effLeftMlp.vetoesClass(expected));
    final rightOk =
        effRight.isTracked &&
        rightCapture.hasHoldAt(timeSeconds, handDropoutGraceSeconds) &&
        (expected == null || !effRightMlp.vetoesClass(expected));
    if (rule.matchEitherHand) {
      final l = leftOk && rule.matchesEitherHandReading(effLeft);
      final r = rightOk && rule.matchesEitherHandReading(effRight);
      if (l && r) return math.max(leftTime, rightTime);
      if (l) return leftTime;
      return r ? rightTime : null;
    }
    if ((rule.leftPattern != null && !leftOk) ||
        (rule.rightPattern != null && !rightOk)) {
      return null;
    }
    // Both hands must contribute new observations to a bimanual hold. The
    // minimum watermark also works when their cameras tick asynchronously.
    if (rule.isBimanual) return math.min(leftTime, rightTime);
    return rule.leftPattern != null ? leftTime : rightTime;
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
    _lastCommandCapture = null;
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
