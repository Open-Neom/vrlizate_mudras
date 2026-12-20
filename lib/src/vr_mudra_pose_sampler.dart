import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show VrCompactMudraSample;

import 'vr_mudra_command_engine.dart';

/// Sampling cadence and pose-stability policy for [VrMudraCommandEngine].
///
/// Separates real-time visual hand capture (rendered smoothly every frame so the
/// user sees their tracked hands immediately) from **vMudra classification**,
/// which only needs to evaluate when:
/// 1. A spaced sampling window has elapsed ([sampleIntervalSeconds] /
///    [unarmedSampleIntervalSeconds]),
/// 2. The hand has **settled in position** for at least [settleDurationSeconds]
///    (drift below [motionEpsilon]), and
/// 3. The settled pose is **meaningfully differentiated** from the last
///    classified sample (delta >= [poseChangeEpsilon]).
@immutable
class VrMudraSamplingPolicy {
  const VrMudraSamplingPolicy({
    this.sampleIntervalSeconds = 0.0,
    this.unarmedSampleIntervalSeconds = 0.0,
    this.settleDurationSeconds = 0.0,
    this.motionEpsilon = 0.068,
    this.poseChangeEpsilon = 0.095,
    this.skipMlpWhenDisarmed = false,
    this.bypassWhileDynamicLocomotion = true,
    this.bypassInReadOnlyCatalog = true,
  });

  /// Legacy per-capture evaluation (zero spaced throttling). Used as the
  /// default constructor policy of [VrMudraCommandEngine] to keep deterministic
  /// low-level capture timing tests backward-compatible.
  static const VrMudraSamplingPolicy continuous = VrMudraSamplingPolicy();

  /// Production spaced settle-and-diff policy for VRlizate:
  /// - Visual hand tracking stays continuous so the user sees their hands live.
  /// - vMudra classification samples on a spaced window (`0.22 s` armed,
  ///   `0.38 s` standby), waits until the hand settles (`0.28 s`), skips
  ///   classification while moving or when the settled pose matches the previous
  ///   classified sample, and skips MLP inference entirely while disarmed.
  static const VrMudraSamplingPolicy settledWindow = VrMudraSamplingPolicy(
    sampleIntervalSeconds: 0.22,
    unarmedSampleIntervalSeconds: 0.38,
    settleDurationSeconds: 0.28,
    motionEpsilon: 0.068,
    poseChangeEpsilon: 0.095,
    skipMlpWhenDisarmed: true,
    bypassWhileDynamicLocomotion: true,
    bypassInReadOnlyCatalog: true,
  );

  /// Minimum interval (`seconds`) between vMudra sampling checks while armed.
  final double sampleIntervalSeconds;

  /// Wider minimum interval (`seconds`) between checks while vMudras are in
  /// standby/disarmed (only watching for the Dhyana activation gate).
  final double unarmedSampleIntervalSeconds;

  /// Minimum time (`seconds`) a hand must stay steady within [motionEpsilon]
  /// before vMudra classification considers it "positioned" and evaluates it.
  final double settleDurationSeconds;

  /// Maximum normalized pose drift allowed during the settle dwell window.
  final double motionEpsilon;

  /// Minimum normalized pose delta against the last classified settled sample
  /// required to trigger a fresh vMudra re-classification.
  final double poseChangeEpsilon;

  /// Avoids running `VrMudraMlpClassifier` while vMudras are disarmed.
  final bool skipMlpWhenDisarmed;

  /// Allows continuous finger-walk (`Padacara`) and world-turn (`Chakra-Turn`)
  /// locomotion to remain responsive while actively moving.
  final bool bypassWhileDynamicLocomotion;

  /// Keeps live finger previews responsive when the user explicitly opens the
  /// interactive `VrMudraCatalogPanel` recorder (`readOnly: true`).
  final bool bypassInReadOnlyCatalog;

  bool get enabled =>
      sampleIntervalSeconds > 0.0 ||
      unarmedSampleIntervalSeconds > 0.0 ||
      settleDurationSeconds > 0.0 ||
      poseChangeEpsilon > 0.0 && (sampleIntervalSeconds > 0.0 || settleDurationSeconds > 0.0);

  double intervalFor({required bool armed}) {
    final raw = armed
        ? sampleIntervalSeconds
        : math.max(sampleIntervalSeconds, unarmedSampleIntervalSeconds);
    return raw.isFinite && raw > 0.0 ? raw : 0.0;
  }
}

/// Outcome of feeding one raw hand sample into [VrMudraHandPoseSampler].
enum VrMudraSampleDecision {
  /// Hand is absent / untracked.
  untracked,

  /// Inside the spaced sampling cooldown window — reuse cached state without
  /// touching topology or MLP classification.
  skipWindow,

  /// Hand is still moving or has not yet held steady for `settleDurationSeconds`
  /// — do not attempt to classify intermediate motion!
  settling,

  /// Hand is settled AND its pose matches the previously classified settled
  /// sample (`delta < poseChangeEpsilon`) — reuse cached reading & prediction!
  reuseUnchangedPose,

  /// Hand has settled into a meaningfully different pose (`delta >=
  /// poseChangeEpsilon`) — run full vMudra topology + MLP classification now.
  classifyNewPose,
}

/// Ultra-lightweight scale-normalized pose vector (`< 25` float ops) extracted
/// directly from raw hand landmarks/votes BEFORE running topology or MLP.
@immutable
class VrMudraPoseFingerprint {
  const VrMudraPoseFingerprint({
    required this.f0,
    required this.f1,
    required this.f2,
    required this.f3,
    required this.f4,
    required this.pinch0,
    required this.pinch1,
    required this.palmX,
    required this.palmY,
    required this.contactCode,
  });

  final double f0;
  final double f1;
  final double f2;
  final double f3;
  final double f4;
  final double pinch0;
  final double pinch1;
  final double palmX;
  final double palmY;
  final int contactCode;

  /// Extracts a compact pose fingerprint from a raw [VrMudraHandInput] and
  /// filtered [remote] compact votes. Returns `null` when no pose is available.
  static VrMudraPoseFingerprint? fromInput(
    VrMudraHandInput? input,
    List<VrCompactMudraSample> remote,
  ) {
    if (input == null) return null;
    final hasLocalTracked = input.tracked && input.confidence >= 0.28;
    final world = hasLocalTracked && input.worldLandmarks21?.length == 21
        ? input.worldLandmarks21
        : null;
    final norm = hasLocalTracked && input.landmarks21Normalized?.length == 21
        ? input.landmarks21Normalized
        : null;
    final pts = world ?? norm;
    if (pts != null) {
      final wrist = pts[0];
      final midMcp = pts[9];
      final palmScale = math.max(0.025, midMcp.distanceTo(wrist));
      final invScale = 1.0 / palmScale;
      // Scale tip-to-wrist ratios into ~0..1 range so epsilon stays invariant
      // across hand sizes, distances, and 16:9 camera FOVs.
      double tipRatio(int idx) =>
          (pts[idx].distanceTo(wrist) * invScale * 0.45).clamp(0.0, 1.5);
      final thumbTip = pts[4];
      final pinchIdx =
          (thumbTip.distanceTo(pts[8]) * invScale * 0.65).clamp(0.0, 1.5);
      final pinchMid =
          (thumbTip.distanceTo(pts[12]) * invScale * 0.65).clamp(0.0, 1.5);
      final pinchRing =
          (thumbTip.distanceTo(pts[16]) * invScale * 0.65).clamp(0.0, 1.5);
      final pinchPinky =
          (thumbTip.distanceTo(pts[20]) * invScale * 0.65).clamp(0.0, 1.5);
      final minOtherPinch = math.min(pinchMid, math.min(pinchRing, pinchPinky));

      // Discrete thumb-tip contact bit for sharp pinch transition detection.
      var contactCode = 0;
      if (pinchIdx < 0.23) {
        contactCode = 1;
      } else if (pinchMid < 0.23) {
        contactCode = 2;
      } else if (pinchRing < 0.23) {
        contactCode = 3;
      } else if (pinchPinky < 0.23) {
        contactCode = 4;
      }

      final palmRef = norm != null ? norm[9] : midMcp;
      return VrMudraPoseFingerprint(
        f0: tipRatio(4),
        f1: tipRatio(8),
        f2: tipRatio(12),
        f3: tipRatio(16),
        f4: tipRatio(20),
        pinch0: pinchIdx,
        pinch1: minOtherPinch,
        palmX: palmRef.x,
        palmY: palmRef.y,
        contactCode: contactCode,
      );
    }

    if (remote.isNotEmpty) {
      VrCompactMudraSample best = remote.first;
      for (var i = 1; i < remote.length; i++) {
        if (remote[i].confidence > best.confidence) best = remote[i];
      }
      return VrMudraPoseFingerprint(
        f0: best.thumbCurl,
        f1: best.indexCurl,
        f2: best.middleCurl,
        f3: best.ringCurl,
        f4: best.pinkyCurl,
        pinch0: best.thumbContact.index == 0 ? 1.0 : 0.0,
        pinch1: best.indexMiddlePhaseY.abs().clamp(0.0, 1.0),
        palmX: best.palmX,
        palmY: best.palmY,
        contactCode: best.thumbContact.index,
      );
    }

    if (hasLocalTracked) {
      final hr = input.headRelativeMeters ?? vm.Vector3.zero();
      return VrMudraPoseFingerprint(
        f0: input.coarseOpenness,
        f1: input.coarseOpenness,
        f2: input.coarseOpenness,
        f3: input.coarseOpenness,
        f4: input.coarseOpenness,
        pinch0: input.coarsePinching ? 0.0 : 1.0,
        pinch1: input.coarsePosture.index * 0.25,
        palmX: hr.x,
        palmY: hr.y,
        contactCode: input.coarsePinching ? 1 : 0,
      );
    }

    return null;
  }

  /// Computes a fast L-infinity pose delta combining digit shape, fingertip
  /// pinch proximity, and lightly-weighted palm position (so moving hands to
  /// stack for the Dhyana gate is detected without jittering on small shifts).
  double distanceTo(VrMudraPoseFingerprint other) {
    if (contactCode != other.contactCode) {
      return 1.0;
    }
    var maxDelta = (f0 - other.f0).abs();
    final d1 = (f1 - other.f1).abs();
    if (d1 > maxDelta) maxDelta = d1;
    final d2 = (f2 - other.f2).abs();
    if (d2 > maxDelta) maxDelta = d2;
    final d3 = (f3 - other.f3).abs();
    if (d3 > maxDelta) maxDelta = d3;
    final d4 = (f4 - other.f4).abs();
    if (d4 > maxDelta) maxDelta = d4;
    final dp0 = (pinch0 - other.pinch0).abs();
    if (dp0 > maxDelta) maxDelta = dp0;
    final dp1 = (pinch1 - other.pinch1).abs();
    if (dp1 > maxDelta) maxDelta = dp1;
    // Palm shift contributes at 0.45x so gentle wrist drift does not re-trigger
    // classification, while deliberate hand repositioning (e.g. stacking hands
    // for Dhyana or raising/lowering a pose) registers cleanly.
    final palmDelta =
        math.max((palmX - other.palmX).abs(), (palmY - other.palmY).abs()) *
        0.45;
    if (palmDelta > maxDelta) maxDelta = palmDelta;
    return maxDelta;
  }
}

/// Stateful per-hand sampler enforcing spaced windows, pose stabilization, and
/// sample-to-sample differentiation before triggering vMudra classification.
class VrMudraHandPoseSampler {
  double _lastCheckedAt = double.negativeInfinity;
  VrMudraPoseFingerprint? _settleAnchor;
  List<VrCompactMudraSample> _anchorViews = const [];
  bool _anchorHasLocal21 = false;
  double _settleStartedAt = double.negativeInfinity;
  VrMudraPoseFingerprint? _lastClassified;
  bool _hasEvaluatedSettledPose = false;

  bool get hasClassifiedSample => _hasEvaluatedSettledPose;
  VrMudraPoseFingerprint? get lastClassified => _lastClassified;

  /// Forces the next settled observation to be classified even if the hand
  /// remained in the same position (e.g. immediately after arming vMudras).
  void invalidateClassifiedSample() {
    _lastClassified = null;
    _hasEvaluatedSettledPose = false;
  }

  void reset() {
    _lastCheckedAt = double.negativeInfinity;
    _settleAnchor = null;
    _anchorViews = const [];
    _anchorHasLocal21 = false;
    _settleStartedAt = double.negativeInfinity;
    _lastClassified = null;
    _hasEvaluatedSettledPose = false;
  }

  // The main fingerprint represents the visor or the strongest remote view.
  // A second camera can still add, correct or withdraw fingertip evidence.
  bool _viewsChanged(List<VrCompactMudraSample> views, double epsilon) {
    if (views.length != _anchorViews.length) return true;
    for (final view in views) {
      VrCompactMudraSample? before;
      for (final old in _anchorViews) {
        if (old.cameraRole == view.cameraRole) {
          before = old;
          break;
        }
      }
      if (before == null ||
          before.hasDetailedDigits != view.hasDetailedDigits ||
          before.thumbContact != view.thumbContact ||
          before.palmZone != view.palmZone ||
          (before.thumbCurl - view.thumbCurl).abs() > epsilon ||
          (before.indexCurl - view.indexCurl).abs() > epsilon ||
          (before.middleCurl - view.middleCurl).abs() > epsilon ||
          (before.ringCurl - view.ringCurl).abs() > epsilon ||
          (before.pinkyCurl - view.pinkyCurl).abs() > epsilon) {
        return true;
      }
    }
    return false;
  }

  /// Evaluates whether the raw hand pose should be skipped, wait to settle,
  /// reuse the cached reading, or trigger a fresh vMudra classification.
  VrMudraSampleDecision evaluate({
    required VrMudraPoseFingerprint? fingerprint,
    required double nowSeconds,
    required VrMudraSamplingPolicy policy,
    required bool armed,
    bool bypassWindow = false,
    List<VrCompactMudraSample> remote = const [],
    bool hasLocal21 = false,
  }) {
    if (fingerprint == null) {
      reset();
      return VrMudraSampleDecision.untracked;
    }

    if (!policy.enabled || bypassWindow) {
      _lastCheckedAt = nowSeconds;
      _settleAnchor = fingerprint;
      _settleStartedAt = nowSeconds;
      _lastClassified = fingerprint;
      _hasEvaluatedSettledPose = true;
      return VrMudraSampleDecision.classifyNewPose;
    }

    // Check release on every distinct observation, even inside a cooldown.
    // Only the expensive classification is rate-limited.
    final anchor = _settleAnchor;
    final moved =
        anchor == null ||
        hasLocal21 != _anchorHasLocal21 ||
        fingerprint.distanceTo(anchor) > policy.motionEpsilon ||
        _viewsChanged(remote, policy.motionEpsilon);
    if (moved) {
      invalidateClassifiedSample();
      _settleAnchor = fingerprint;
      _anchorViews = remote.isEmpty
          ? const []
          : List.of(remote, growable: false);
      _anchorHasLocal21 = hasLocal21;
      _settleStartedAt = nowSeconds;
    }

    final interval = policy.intervalFor(armed: armed);
    if (interval > 0.0 &&
        _lastCheckedAt.isFinite &&
        nowSeconds - _lastCheckedAt < interval) {
      return moved
          ? VrMudraSampleDecision.settling
          : VrMudraSampleDecision.skipWindow;
    }
    _lastCheckedAt = nowSeconds;

    // Hand is steady relative to anchor; check whether it has settled long enough.
    if (nowSeconds - _settleStartedAt < policy.settleDurationSeconds) {
      return VrMudraSampleDecision.settling;
    }

    // Hand is positioned & settled! Only trigger full vMudra detection if this
    // settled sample is meaningfully different from the last classified sample.
    final prev = _lastClassified;
    if (prev != null &&
        fingerprint.distanceTo(prev) < policy.poseChangeEpsilon) {
      return VrMudraSampleDecision.reuseUnchangedPose;
    }

    _lastClassified = fingerprint;
    _hasEvaluatedSettledPose = true;
    return VrMudraSampleDecision.classifyNewPose;
  }
}
