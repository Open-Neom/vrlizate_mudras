import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrDigitCurlState,
        VrHandMudraSignature,
        VrHandPosture,
        VrPalmOrientationZone,
        VrThumbContactChannel;

import 'vr_mudra_combinatorics.dart';

/// Local visor-camera optical axes (+X right, +Z away from the wearer).
/// Remote cameras without an extrinsic transform cannot supply this direction.
class VrMudraWalkDirection {
  const VrMudraWalkDirection({this.forward = false, this.reverse = false, this.turn = 0});
  final bool forward;
  final bool reverse;
  final double turn;

  static VrMudraWalkDirection? fromMetricPoints(List<vm.Vector3>? points) {
    if (points == null || points.length != 21) return null;
    final palm = (points[9] - points[0]).length;
    if (!palm.isFinite || palm < .025) return null;
    final index = points[8] - points[5], middle = points[12] - points[9];
    final thumb = points[4] - points[2];
    if (![index, middle, thumb].every((v) => v.length2.isFinite && v.length2 > .00001)) return null;
    final straightPair = index.length > palm * .63 && middle.length > palm * .65;
    final longThumb = thumb.length > palm * .45;
    index.normalize(); middle.normalize(); thumb.normalize();
    final forward = straightPair && index.z > .36 && middle.z > .36 && index.dot(middle) > .75;
    final reverse = longThumb && thumb.z < -.68 &&
        (points[4] - points[8]).length > palm * .48 &&
        (points[4] - points[12]).length > palm * .42;
    final lean = (index.x + middle.x) * .5;
    // A central dead zone keeps forward locomotion free of yaw jitter.
    final turn = lean.sign * ((lean.abs() - .20) / .57).clamp(0.0, .85);
    return VrMudraWalkDirection(forward: forward, reverse: reverse, turn: turn);
  }
}

/// Complete stabilized topological + kinematic reading of a single hand
/// extracted from MediaPipe 21-point landmarks (or coarse pose fallback).
@immutable
class VrMudraHandReading {
  const VrMudraHandReading({
    required this.hand,
    required this.isTracked,
    required this.confidence,
    required this.signature,
    required this.thumbCurl,
    required this.indexCurl,
    required this.middleCurl,
    required this.ringCurl,
    required this.pinkyCurl,
    required this.openness,
    required this.palmDepthMeters,
    required this.palmCenterNormalized,
    required this.headRelativeMeters,
    required this.indexPointDirection,
    required this.aimSteerX,
    required this.aimForwardY,
    required this.indexRelativeToMcp,
    required this.middleRelativeToMcp,
    required this.palmScale,
    required this.hasFullLandmarks,
    this.hasCurvedTipContact,
    this.indexMiddleSpreadOverride,
    this.walkDirection,
  });

  factory VrMudraHandReading.untracked(ControllerHand hand) {
    return VrMudraHandReading(
      hand: hand,
      isTracked: false,
      confidence: 0.0,
      signature: VrHandMudraSignature(
        hand: hand,
        thumb: VrDigitCurlState.arched,
        index: VrDigitCurlState.arched,
        middle: VrDigitCurlState.arched,
        ring: VrDigitCurlState.arched,
        little: VrDigitCurlState.arched,
      ),
      thumbCurl: 0.5,
      indexCurl: 0.5,
      middleCurl: 0.5,
      ringCurl: 0.5,
      pinkyCurl: 0.5,
      openness: 0.0,
      palmDepthMeters: 0.50,
      palmCenterNormalized: vm.Vector3(0.5, 0.5, 0.0),
      headRelativeMeters: vm.Vector3(0.0, -0.25, -0.50),
      indexPointDirection: vm.Vector3(0.0, 1.0, 0.0),
      aimSteerX: 0.0,
      aimForwardY: 1.0,
      indexRelativeToMcp: vm.Vector3.zero(),
      middleRelativeToMcp: vm.Vector3.zero(),
      palmScale: 0.12,
      hasFullLandmarks: false,
    );
  }

  final ControllerHand hand;
  final bool isTracked;
  final double confidence;
  final VrHandMudraSignature signature;

  /// Continuous smoothed curl ratio (`0.0` straight .. `1.0` tightly folded).
  final double thumbCurl;
  final double indexCurl;
  final double middleCurl;
  final double ringCurl;
  final double pinkyCurl;

  /// Normalized openness (`0.0` closed fist .. `1.0` spread open palm).
  final double openness;

  /// Estimated metric palm distance from camera (`meters`).
  final double palmDepthMeters;

  /// Palm center in normalized image coordinates (`x, y` in `0..1`).
  final vm.Vector3 palmCenterNormalized;

  /// Hand center in head-relative meters (`+X` right, `+Y` up, `-Z` forward).
  final vm.Vector3 headRelativeMeters;

  /// Unit 3D vector along `indexMCP(5) -> indexTIP(8)` in camera-up space
  /// (`+X` right, `+Y` up, `+Z` depth away from camera).
  final vm.Vector3 indexPointDirection;

  /// Horizontal steering component (`-1.0` left .. `+1.0` right) derived from
  /// the index finger compass direction.
  final double aimSteerX;

  /// Forward/backward steering component (`-1.0` back .. `+1.0` forward)
  /// derived from the index finger compass direction.
  final double aimForwardY;

  /// Scale-normalized vector `(indexTip - indexMcp) / palmScale` (invariant to
  /// rigid hand translation — used by Finger-Walk cadence detection).
  final vm.Vector3 indexRelativeToMcp;

  /// Scale-normalized vector `(middleTip - middleMcp) / palmScale`.
  final vm.Vector3 middleRelativeToMcp;

  /// Instantaneous palm length `‖wrist(0) - middleMCP(9)‖` in normalized coords.
  final double palmScale;
  final bool hasFullLandmarks;

  /// Local landmarks can report more than one touching fingertip. The compact
  /// wire signature still carries the dominant finger for exact custom rules.
  final bool? hasCurvedTipContact;

  /// A straight fingertip brushing the thumb or a tightly curled finger tucked
  /// into the palm is not a deliberate pinch. Check only the participating digit.
  static bool _canPinch(VrDigitCurlState state, double curl) =>
      state != VrDigitCurlState.extended && curl >= .24 && curl < .80;

  /// Contact may persist while a newly opposing finger is still being
  /// classified. Keep an existing command latched without starting a new one.
  bool get hasFingertipContact =>
      isTracked &&
      signature.thumbContact != VrThumbContactChannel.none &&
      signature.thumbContact != VrThumbContactChannel.palmCenter;

  bool get isConfirmationPinch {
    if (!hasFingertipContact) return false;
    if (hasCurvedTipContact != null) return hasCurvedTipContact!;
    // A compact sample has no fingertip coordinates to distinguish a fist
    // with the thumb folded across its fingers from multiple opposing tips.
    if (isFistStance && signature.thumb == VrDigitCurlState.folded) {
      return false;
    }
    return switch (signature.thumbContact) {
      VrThumbContactChannel.indexTip => _canPinch(signature.index, indexCurl),
      VrThumbContactChannel.middleTip => _canPinch(signature.middle, middleCurl),
      VrThumbContactChannel.ringTip => _canPinch(signature.ring, ringCurl),
      VrThumbContactChannel.littleTip => _canPinch(signature.little, pinkyCurl),
      VrThumbContactChannel.none || VrThumbContactChannel.palmCenter => false,
    };
  }

  /// Optional explicit scale-normalized index-middle tip separation for
  /// multi-view 2D/3D fusion where [indexRelativeToMcp] carries only the
  /// zero-centered Padacara Y/Z walk phase differential.
  final double? indexMiddleSpreadOverride;
  final VrMudraWalkDirection? walkDirection;

  /// Unique ternary code index (`0 .. 242`) for this hand's 5-digit curl state.
  int get ternaryIndex => VrMudraCombinatorics.curlTernaryIndex(signature);

  /// Compact 5-digit curl string (`E-E-F-F-F`).
  String get digitsCode =>
      '${signature.thumb.symbol}-${signature.index.symbol}-'
      '${signature.middle.symbol}-${signature.ring.symbol}-'
      '${signature.little.symbol}';

  /// Count of digits that are currently extended or arched (not folded).
  int get openOrArchedCount {
    var count = 0;
    if (signature.thumb != VrDigitCurlState.folded) count++;
    if (signature.index != VrDigitCurlState.folded) count++;
    if (signature.middle != VrDigitCurlState.folded) count++;
    if (signature.ring != VrDigitCurlState.folded) count++;
    if (signature.little != VrDigitCurlState.folded) count++;
    return count;
  }

  /// True when the hand is held in the two-finger "walking legs" stance
  /// (Index + Middle extended/arched, Ring + Pinky folded).
  bool get isFingerWalkStance =>
      isTracked &&
      signature.index != VrDigitCurlState.folded &&
      signature.middle != VrDigitCurlState.folded &&
      (signature.ring == VrDigitCurlState.folded || ringCurl >= 0.52) &&
      (signature.little == VrDigitCurlState.folded || pinkyCurl >= 0.52);

  /// True when the hand is clearly pointing with only the index finger
  /// extended (used as the 360-degree directional compass).
  bool get isIndexCompassStance =>
      isTracked &&
      signature.index == VrDigitCurlState.extended &&
      (signature.middle == VrDigitCurlState.folded || middleCurl >= 0.54) &&
      (signature.ring == VrDigitCurlState.folded || ringCurl >= 0.54) &&
      (signature.little == VrDigitCurlState.folded || pinkyCurl >= 0.54) &&
      signature.thumbContact != VrThumbContactChannel.indexTip;

  /// True when all 4 main fingers are folded into a fist.
  bool get isFistStance => isTracked && signature.isTelarFist;
}

/// High-precision, jitter-resistant 5-digit vMudra topology reader for one hand.
///
/// Combines 3D inter-phalangeal bend angles with scale-invariant tip-to-wrist
/// ratios, applies exponential smoothing, and uses Schmitt-trigger hysteresis
/// so fingers near `E/A` or `A/F` boundaries never flicker.
class VrMudraTopologyReader {
  VrMudraTopologyReader({
    required this.hand,
    this.curlSmoothingAlpha = 0.36,
    this.aimSmoothingAlpha = 0.36,
  });

  final ControllerHand hand;
  final double curlSmoothingAlpha;
  final double aimSmoothingAlpha;

  final List<double> _smoothedCurls = <double>[0.5, 0.5, 0.5, 0.5, 0.5];
  // 3-frame rolling raw curl history per digit for median spike rejection.
  final List<List<double>> _rawHistory = List<List<double>>.generate(
    5,
    (_) => <double>[],
    growable: false,
  );
  final List<VrDigitCurlState> _digitStates = <VrDigitCurlState>[
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
  ];
  VrThumbContactChannel _lastThumbContact = VrThumbContactChannel.none;
  bool _initialized = false;
  double _smoothedAimX = 0.0;
  double _smoothedAimY = 1.0;

  void reset() {
    _initialized = false;
    _lastThumbContact = VrThumbContactChannel.none;
    for (var i = 0; i < 5; i++) {
      _smoothedCurls[i] = 0.5;
      _rawHistory[i].clear();
      _digitStates[i] = VrDigitCurlState.arched;
    }
    _smoothedAimX = 0.0;
    _smoothedAimY = 1.0;
  }

  /// Extracts a stabilized [VrMudraHandReading] from MediaPipe 21-point
  /// landmarks (`0 = wrist`, `4 = thumbTip`, `8/12/16/20 = tips`), preferring
  /// isotropic 3D metric [worldLandmarks21] for curl/angle/contact geometry
  /// when available so 16:9 camera aspect ratios never distort 1D readings.
  VrMudraHandReading read({
    required bool tracked,
    required double confidence,
    List<vm.Vector3>? landmarks21Normalized,
    List<vm.Vector3>? worldLandmarks21,
    vm.Vector3? headRelativeMeters,
    double palmDepthMeters = 0.50,
    VrHandPosture coarsePosture = VrHandPosture.unknown,
    double coarseOpenness = 0.5,
    bool coarsePinching = false,
  }) {
    if (!tracked || confidence < 0.28) {
      reset();
      return VrMudraHandReading.untracked(hand);
    }

    final headRel =
        headRelativeMeters?.clone() ??
        vm.Vector3(
          hand == ControllerHand.left ? -0.18 : 0.18,
          -0.16,
          -palmDepthMeters,
        );

    final hasNorm21 =
        landmarks21Normalized != null && landmarks21Normalized.length == 21;
    final hasWorld21 =
        worldLandmarks21 != null && worldLandmarks21.length == 21;
    if (!hasNorm21 && !hasWorld21) {
      return _readFromCoarseFallback(
        confidence: confidence,
        headRel: headRel,
        palmDepthMeters: palmDepthMeters,
        posture: coarsePosture,
        openness: coarseOpenness,
        pinching: coarsePinching,
      );
    }

    // Prefer true isotropic 3D metric worldLandmarks for all anatomical curl,
    // joint bend, thumb contact, and finger-walk differential vectors.
    final metricValid = hasWorld21 &&
        VrCompactMudraSample.hasUsablePalmGeometry(worldLandmarks21);
    if (!metricValid &&
        (!hasNorm21 ||
            !VrCompactMudraSample.hasUsablePalmGeometry(landmarks21Normalized))) {
      reset();
      return VrMudraHandReading.untracked(hand);
    }
    final geomPts = metricValid ? worldLandmarks21 : landmarks21Normalized!;
    final screenPts = hasNorm21 ? landmarks21Normalized : worldLandmarks21!;
    final geomWrist = geomPts[0];
    final geomMiddleMcp = geomPts[9];
    final palmScale = math.max(0.025, (geomMiddleMcp - geomWrist).length);

    final geomPalmCenter =
        (geomWrist + geomPts[5] + geomPts[9] + geomPts[13] + geomPts[17]) *
        (1.0 / 5.0);
    final palmCenter = hasNorm21
        ? (screenPts[0] +
                  screenPts[5] +
                  screenPts[9] +
                  screenPts[13] +
                  screenPts[17]) *
              (1.0 / 5.0)
        : vm.Vector3(0.5, 0.5, 0.0);

    // 1. Scale-invariant continuous curl per digit (0 = fully straight, 1 = folded).
    final rawCurls = <double>[
      _computeThumbCurl(geomPts, palmScale),
      _computeFingerCurl(geomPts, 5, 6, 7, 8, palmScale),
      _computeFingerCurl(geomPts, 9, 10, 11, 12, palmScale),
      _computeFingerCurl(geomPts, 13, 14, 15, 16, palmScale),
      _computeFingerCurl(geomPts, 17, 18, 19, 20, palmScale),
    ];

    final wasInitialized = _initialized;
    if (!_initialized) {
      for (var i = 0; i < 5; i++) {
        _rawHistory[i]
          ..clear()
          ..add(rawCurls[i]);
        _smoothedCurls[i] = rawCurls[i];
        _digitStates[i] = _classifyInitialCurl(rawCurls[i]);
      }
      _initialized = true;
    } else {
      final a = curlSmoothingAlpha.clamp(0.15, 1.0);
      for (var i = 0; i < 5; i++) {
        final hist = _rawHistory[i];
        hist.add(rawCurls[i]);
        if (hist.length > 3) hist.removeAt(0);
        final denoised = _medianOfWindow(hist);
        _smoothedCurls[i] =
            _smoothedCurls[i] + (denoised - _smoothedCurls[i]) * a;
        _digitStates[i] = _classifyWithHysteresis(
          _smoothedCurls[i],
          _digitStates[i],
        );
      }
    }

    // 2. Scale-invariant thumb contact channel with Schmitt-trigger hysteresis.
    //    Tightened for 1D worldLandmarks21 (0.34 enter / 0.40 release) and
    //    gated against straight-index open palms so flat hands never misfire 👌.
    final thumbTip = geomPts[4];
    var contact = VrThumbContactChannel.none;
    final palm2 = palmScale * palmScale;
    var bestDistance2 = double.infinity;
    var retainedDistance2 = double.infinity;
    var hasCurvedTipContact = false;
    void checkTip(int tipIdx, VrThumbContactChannel channel) {
      final distance2 = thumbTip.distanceToSquared(geomPts[tipIdx]);
      final retained = _lastThumbContact == channel;
      final limit = retained ? .40 : .34;
      if (!distance2.isFinite || distance2 >= limit * limit * palm2) return;
      // A straight index passing near the thumb is not evidence of a ring.
      if (tipIdx == 8 &&
          _smoothedCurls[1] < .24 &&
          distance2 >= .24 * .24 * palm2) {
        return;
      }
      // 8, 12, 16, 20 map to curls 1..4. A nearer resting fingertip must not
      // obscure a second finger deliberately opposing the thumb.
      final digit = tipIdx ~/ 4 - 1;
      if (VrMudraHandReading._canPinch(_digitStates[digit], rawCurls[digit]) &&
          thumbTip.distanceToSquared(geomPalmCenter) >= .35 * .35 * palm2) {
        hasCurvedTipContact = true;
      }
      if (retained) retainedDistance2 = distance2;
      if (distance2 < bestDistance2) {
        bestDistance2 = distance2;
        contact = channel;
      }
    }

    checkTip(8, VrThumbContactChannel.indexTip);
    checkTip(12, VrThumbContactChannel.middleTip);
    checkTip(16, VrThumbContactChannel.ringTip);
    checkTip(20, VrThumbContactChannel.littleTip);
    // When fingertips overlap in an oblique view, a new finger must be
    // appreciably closer than the held one. A clear switch takes one frame.
    if (retainedDistance2.isFinite && bestDistance2 >= .81 * retainedDistance2) {
      contact = _lastThumbContact;
    }
    if (contact == VrThumbContactChannel.none &&
        thumbTip.distanceToSquared(geomPalmCenter) < .35 * .35 * palm2) {
      contact = VrThumbContactChannel.palmCenter;
    }
    _lastThumbContact = contact;

    // 3. Palm orientation zone & wrist roll.
    final palmMeta = _estimatePalmZoneAndRoll(geomPts, geomPalmCenter);

    // 4. Scale-normalized thumb-index aperture in approximate meters (palm ~ 9 cm).
    final apertureMeters =
        ((thumbTip - geomPts[8]).length / palmScale * 0.09).clamp(0.0, 0.22);

    // 5. Index finger directional compass vector (camera-up frame: +X right, +Y up).
    final screenPalmScale = math.max(
      0.025,
      (screenPts[9] - screenPts[0]).length,
    );
    final idxVecRaw = screenPts[8] - screenPts[5];
    final idxUpVec = vm.Vector3(idxVecRaw.x, -idxVecRaw.y, idxVecRaw.z);
    final idxDir = idxUpVec.length2 > 1e-6
        ? idxUpVec.normalized()
        : vm.Vector3(0.0, 1.0, 0.0);

    final len2D = math.sqrt(
      idxUpVec.x * idxUpVec.x + idxUpVec.y * idxUpVec.y,
    );
    double targetAimX;
    double targetAimY;
    if (len2D < screenPalmScale * 0.30) {
      // Index finger pointing straight into the screen (foreshortened) => straight forward!
      targetAimX = 0.0;
      targetAimY = 1.0;
    } else {
      targetAimX = (idxUpVec.x / len2D).clamp(-1.0, 1.0);
      targetAimY = (idxUpVec.y / len2D).clamp(-1.0, 1.0);
    }
    if (!wasInitialized) {
      _smoothedAimX = targetAimX;
      _smoothedAimY = targetAimY;
    } else {
      final aimAlpha = aimSmoothingAlpha.clamp(0.15, 1.0);
      _smoothedAimX += (targetAimX - _smoothedAimX) * aimAlpha;
      _smoothedAimY += (targetAimY - _smoothedAimY) * aimAlpha;
    }
    final normAim = math.sqrt(
      _smoothedAimX * _smoothedAimX + _smoothedAimY * _smoothedAimY,
    );
    final aimX = normAim > 0.05 ? (_smoothedAimX / normAim).clamp(-1.0, 1.0) : 0.0;
    final aimY = normAim > 0.05 ? (_smoothedAimY / normAim).clamp(-1.0, 1.0) : 1.0;

    final openness =
        (1.0 -
                (_smoothedCurls[0] +
                        _smoothedCurls[1] +
                        _smoothedCurls[2] +
                        _smoothedCurls[3] +
                        _smoothedCurls[4]) /
                    5.0)
            .clamp(0.0, 1.0);

    final signature = VrHandMudraSignature(
      hand: hand,
      thumb: _digitStates[0],
      index: _digitStates[1],
      middle: _digitStates[2],
      ring: _digitStates[3],
      little: _digitStates[4],
      thumbContact: contact,
      palmZone: palmMeta.zone,
      thumbIndexApertureMeters: apertureMeters,
      wristRollRadians: palmMeta.wristRollRadians,
      depthMeters: palmDepthMeters,
    );

    return VrMudraHandReading(
      hand: hand,
      isTracked: true,
      confidence: confidence.clamp(0.0, 1.0),
      signature: signature,
      thumbCurl: _smoothedCurls[0],
      indexCurl: _smoothedCurls[1],
      middleCurl: _smoothedCurls[2],
      ringCurl: _smoothedCurls[3],
      pinkyCurl: _smoothedCurls[4],
      openness: openness,
      palmDepthMeters: palmDepthMeters,
      palmCenterNormalized: palmCenter,
      headRelativeMeters: headRel,
      indexPointDirection: idxDir,
      aimSteerX: aimX,
      aimForwardY: aimY,
      indexRelativeToMcp: (geomPts[8] - geomPts[5]) / palmScale,
      middleRelativeToMcp: (geomPts[12] - geomPts[9]) / palmScale,
      palmScale: palmScale,
      hasFullLandmarks: true,
      hasCurvedTipContact: hasCurvedTipContact,
      walkDirection: metricValid ? VrMudraWalkDirection.fromMetricPoints(worldLandmarks21) : null,
    );
  }

  VrMudraHandReading _readFromCoarseFallback({
    required double confidence,
    required vm.Vector3 headRel,
    required double palmDepthMeters,
    required VrHandPosture posture,
    required double openness,
    required bool pinching,
  }) {
    final VrHandMudraSignature sig;
    switch (posture) {
      case VrHandPosture.openPalm:
        sig = VrHandMudraSignature.fromCoarsePose(
          hand: hand,
          isPinching: false,
          isOpenPalm: true,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.fist:
        sig = VrHandMudraSignature.fromCoarsePose(
          hand: hand,
          isPinching: false,
          isFist: true,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.pinch:
        sig = VrHandMudraSignature.fromCoarsePose(
          hand: hand,
          isPinching: true,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.pointing:
        sig = VrHandMudraSignature(
          hand: hand,
          thumb: VrDigitCurlState.folded,
          index: VrDigitCurlState.extended,
          middle: VrDigitCurlState.folded,
          ring: VrDigitCurlState.folded,
          little: VrDigitCurlState.folded,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.peace:
        sig = VrHandMudraSignature(
          hand: hand,
          thumb: VrDigitCurlState.folded,
          index: VrDigitCurlState.extended,
          middle: VrDigitCurlState.extended,
          ring: VrDigitCurlState.folded,
          little: VrDigitCurlState.folded,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.thumbsUp:
        sig = VrHandMudraSignature(
          hand: hand,
          thumb: VrDigitCurlState.extended,
          index: VrDigitCurlState.folded,
          middle: VrDigitCurlState.folded,
          ring: VrDigitCurlState.folded,
          little: VrDigitCurlState.folded,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.rockOn:
        sig = VrHandMudraSignature(
          hand: hand,
          thumb: VrDigitCurlState.extended,
          index: VrDigitCurlState.extended,
          middle: VrDigitCurlState.folded,
          ring: VrDigitCurlState.folded,
          little: VrDigitCurlState.extended,
          depthMeters: palmDepthMeters,
        );
      case VrHandPosture.unknown:
        sig = VrHandMudraSignature.fromCoarsePose(
          hand: hand,
          isPinching: pinching,
          isOpenPalm: openness >= 0.72,
          isFist: openness <= 0.25,
          depthMeters: palmDepthMeters,
        );
    }

    double curlFor(VrDigitCurlState s) => switch (s) {
      VrDigitCurlState.extended => 0.12,
      VrDigitCurlState.arched => 0.48,
      VrDigitCurlState.folded => 0.88,
    };

    // Approximate normalized image center from head-relative meters.
    final normX = (0.5 + headRel.x / (math.max(0.25, palmDepthMeters) * 1.4))
        .clamp(0.05, 0.95);
    final normY = (0.5 - headRel.y / (math.max(0.25, palmDepthMeters) * 1.2))
        .clamp(0.05, 0.95);

    return VrMudraHandReading(
      hand: hand,
      isTracked: true,
      confidence: confidence.clamp(0.0, 1.0),
      signature: sig,
      thumbCurl: curlFor(sig.thumb),
      indexCurl: curlFor(sig.index),
      middleCurl: curlFor(sig.middle),
      ringCurl: curlFor(sig.ring),
      pinkyCurl: curlFor(sig.little),
      openness: openness.clamp(0.0, 1.0),
      palmDepthMeters: palmDepthMeters,
      palmCenterNormalized: vm.Vector3(normX, normY, 0.0),
      headRelativeMeters: headRel,
      indexPointDirection: vm.Vector3(0.0, 1.0, 0.0),
      aimSteerX: 0.0,
      aimForwardY: 1.0,
      indexRelativeToMcp: vm.Vector3.zero(),
      middleRelativeToMcp: vm.Vector3.zero(),
      palmScale: 0.12,
      hasFullLandmarks: false,
    );
  }

  static double _medianOfWindow(List<double> values) {
    if (values.length == 1) return values[0];
    if (values.length == 2) return (values[0] + values[1]) * 0.5;
    final a = values[0];
    final b = values[1];
    final c = values[2];
    if ((a <= b && b <= c) || (c <= b && b <= a)) return b;
    if ((b <= a && a <= c) || (c <= a && a <= b)) return a;
    return c;
  }

  /// Blends 3D PIP/DIP joint bend angles with scale-invariant tip-to-wrist
  /// extension ratio so curl readings remain accurate across hand distances.
  static double _computeFingerCurl(
    List<vm.Vector3> pts,
    int mcpIdx,
    int pipIdx,
    int dipIdx,
    int tipIdx,
    double palmScale,
  ) {
    final wrist = pts[0];
    final mcp = pts[mcpIdx];
    final pip = pts[pipIdx];
    final dip = pts[dipIdx];
    final tip = pts[tipIdx];

    // Ratio component: tip distance vs palmScale (~1.68+ extended, ~0.88 folded).
    final tipRatio = (tip - wrist).length / palmScale;
    final pipRatio = (pip - wrist).length / palmScale;
    final ratioExtension = ((tipRatio - 0.88) / 0.80).clamp(0.0, 1.0);
    final tipBeyondPip = tipRatio < pipRatio * 0.98 ? 0.25 : 0.0;
    final ratioCurl = (1.0 - ratioExtension + tipBeyondPip).clamp(0.0, 1.0);

    // Joint-angle component: 1.0 when straight, -1.0 when bent 180 deg.
    final anglePip = _segmentBendCurl(mcp, pip, dip);
    final angleDip = _segmentBendCurl(pip, dip, tip);
    final angleCurl = (anglePip * 0.62 + angleDip * 0.38).clamp(0.0, 1.0);

    return (ratioCurl * 0.56 + angleCurl * 0.44).clamp(0.0, 1.0);
  }

  static double _computeThumbCurl(List<vm.Vector3> pts, double palmScale) {
    final cmc = pts[1];
    final mcp = pts[2];
    final ip = pts[3];
    final tip = pts[4];
    final pinkyMcp = pts[17];
    final indexMcp = pts[5];

    final spreadPinky = (tip - pinkyMcp).length / palmScale;
    final spreadIndex = (tip - indexMcp).length / palmScale;
    final spreadScore =
        (((spreadPinky - 0.56) / 0.58).clamp(0.0, 1.0) * 0.65 +
                ((spreadIndex - 0.28) / 0.40).clamp(0.0, 1.0) * 0.35)
            .clamp(0.0, 1.0);
    final angleCurl =
        (_segmentBendCurl(cmc, mcp, ip) * 0.45 +
                _segmentBendCurl(mcp, ip, tip) * 0.55)
            .clamp(0.0, 1.0);

    return ((1.0 - spreadScore) * 0.65 + angleCurl * 0.35).clamp(0.0, 1.0);
  }

  static double _segmentBendCurl(vm.Vector3 a, vm.Vector3 b, vm.Vector3 c) {
    final v1 = b - a;
    final v2 = c - b;
    final l1 = v1.length;
    final l2 = v2.length;
    if (l1 < 1e-5 || l2 < 1e-5) return 0.5;
    final cosTheta = (v1.dot(v2) / (l1 * l2)).clamp(-1.0, 1.0);
    // cosTheta == 1 => straight (curl 0.0); cosTheta <= -0.35 => tightly bent (curl 1.0).
    return ((1.0 - cosTheta) / 1.35).clamp(0.0, 1.0);
  }

  static VrDigitCurlState _classifyInitialCurl(double curl) {
    if (curl <= 0.41) return VrDigitCurlState.extended;
    if (curl >= 0.56) return VrDigitCurlState.folded;
    return VrDigitCurlState.arched;
  }

  /// Binary-crisp Schmitt-trigger hysteresis prevents chatter near boundaries
  /// while shrinking the ambiguous arched band so 1D gestures lock cleanly.
  static VrDigitCurlState _classifyWithHysteresis(
    double curl,
    VrDigitCurlState previous,
  ) {
    switch (previous) {
      case VrDigitCurlState.extended:
        if (curl >= 0.57) return VrDigitCurlState.folded;
        if (curl >= 0.48) return VrDigitCurlState.arched;
        return VrDigitCurlState.extended;
      case VrDigitCurlState.arched:
        if (curl <= 0.39) return VrDigitCurlState.extended;
        if (curl >= 0.56) return VrDigitCurlState.folded;
        return VrDigitCurlState.arched;
      case VrDigitCurlState.folded:
        if (curl <= 0.39) return VrDigitCurlState.extended;
        if (curl <= 0.48) return VrDigitCurlState.arched;
        return VrDigitCurlState.folded;
    }
  }

  ({VrPalmOrientationZone zone, double wristRollRadians})
  _estimatePalmZoneAndRoll(List<vm.Vector3> pts, vm.Vector3 palmCenter) {
    // Convert image-down Y into camera-up Y before computing cross product.
    vm.Vector3 up(vm.Vector3 p) => vm.Vector3(p.x, -p.y, p.z);
    final wrist = up(pts[0]);
    final idxMcp = up(pts[5]);
    final litMcp = up(pts[17]);
    final palm = up(palmCenter);

    final across = litMcp - idxMcp;
    final along = palm - wrist;
    final roll = math.atan2(across.y, across.x);
    final n = hand == ControllerHand.right
        ? across.cross(along)
        : along.cross(across);
    // This measures collinearity independently of palm size or distance.
    if (n.length2 <= 1e-10 * across.length2 * along.length2) {
      return (zone: VrPalmOrientationZone.forward, wristRollRadians: roll);
    }
    final VrPalmOrientationZone zone;
    if (n.y.abs() >= n.x.abs() && n.y.abs() >= n.z.abs()) {
      zone = n.y > 0
          ? VrPalmOrientationZone.upwardSky
          : VrPalmOrientationZone.downwardEarth;
    } else if (n.z.abs() >= n.x.abs()) {
      zone = n.z > 0
          ? VrPalmOrientationZone.forward
          : VrPalmOrientationZone.towardSelf;
    } else {
      final inward =
          (hand == ControllerHand.right && n.x < 0) ||
          (hand == ControllerHand.left && n.x > 0);
      zone = inward
          ? VrPalmOrientationZone.inwardCenter
          : VrPalmOrientationZone.outward;
    }
    return (zone: zone, wristRollRadians: roll);
  }
}
