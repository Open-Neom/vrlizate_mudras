import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrDigitCurlState,
        VrHandMudraSignature,
        VrHandPosture,
        VrPalmOrientationZone,
        VrThumbContactChannel;

import 'vr_mudra_combinatorics.dart';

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
      (signature.ring == VrDigitCurlState.folded || ringCurl >= 0.56) &&
      (signature.little == VrDigitCurlState.folded || pinkyCurl >= 0.56);

  /// True when the hand is clearly pointing with only the index finger
  /// extended (used as the 360-degree directional compass).
  bool get isIndexCompassStance =>
      isTracked &&
      signature.index == VrDigitCurlState.extended &&
      signature.middle == VrDigitCurlState.folded &&
      signature.ring == VrDigitCurlState.folded &&
      signature.little == VrDigitCurlState.folded &&
      signature.thumbContact != VrThumbContactChannel.indexTip;

  /// True when all 4 main fingers are folded into a fist.
  bool get isFistStance => isTracked && signature.isTelarFist;
}

/// High-precision, jitter-resistant 5-digit eMudra topology reader for one hand.
///
/// Combines 3D inter-phalangeal bend angles with scale-invariant tip-to-wrist
/// ratios, applies exponential smoothing, and uses Schmitt-trigger hysteresis
/// so fingers near `E/A` or `A/F` boundaries never flicker.
class VrMudraTopologyReader {
  VrMudraTopologyReader({
    required this.hand,
    this.curlSmoothingAlpha = 0.48,
    this.aimSmoothingAlpha = 0.38,
  });

  final ControllerHand hand;
  final double curlSmoothingAlpha;
  final double aimSmoothingAlpha;

  final List<double> _smoothedCurls = <double>[0.5, 0.5, 0.5, 0.5, 0.5];
  final List<VrDigitCurlState> _digitStates = <VrDigitCurlState>[
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
    VrDigitCurlState.arched,
  ];
  bool _initialized = false;
  double _smoothedAimX = 0.0;
  double _smoothedAimY = 1.0;

  void reset() {
    _initialized = false;
    for (var i = 0; i < 5; i++) {
      _smoothedCurls[i] = 0.5;
      _digitStates[i] = VrDigitCurlState.arched;
    }
    _smoothedAimX = 0.0;
    _smoothedAimY = 1.0;
  }

  /// Extracts a stabilized [VrMudraHandReading] from MediaPipe 21-point
  /// normalized landmarks (`0 = wrist`, `4 = thumbTip`, `8/12/16/20 = tips`)
  /// or falls back gracefully to a coarse [coarsePosture] when 21 points are
  /// unavailable.
  VrMudraHandReading read({
    required bool tracked,
    required double confidence,
    List<vm.Vector3>? landmarks21Normalized,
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

    if (landmarks21Normalized == null || landmarks21Normalized.length != 21) {
      return _readFromCoarseFallback(
        confidence: confidence,
        headRel: headRel,
        palmDepthMeters: palmDepthMeters,
        posture: coarsePosture,
        openness: coarseOpenness,
        pinching: coarsePinching,
      );
    }

    final pts = landmarks21Normalized;
    final wrist = pts[0];
    final middleMcp = pts[9];
    final palmScale = math.max(0.035, (middleMcp - wrist).length);

    final palmCenter =
        (wrist + pts[5] + pts[9] + pts[13] + pts[17]) * (1.0 / 5.0);

    // 1. Scale-invariant continuous curl per digit (0 = fully straight, 1 = folded).
    final rawThumbCurl = _computeThumbCurl(pts, palmScale);
    final rawIndexCurl = _computeFingerCurl(pts, 5, 6, 7, 8, palmScale);
    final rawMiddleCurl = _computeFingerCurl(pts, 9, 10, 11, 12, palmScale);
    final rawRingCurl = _computeFingerCurl(pts, 13, 14, 15, 16, palmScale);
    final rawPinkyCurl = _computeFingerCurl(pts, 17, 18, 19, 20, palmScale);

    final rawCurls = <double>[
      rawThumbCurl,
      rawIndexCurl,
      rawMiddleCurl,
      rawRingCurl,
      rawPinkyCurl,
    ];

    final wasInitialized = _initialized;
    if (!_initialized) {
      for (var i = 0; i < 5; i++) {
        _smoothedCurls[i] = rawCurls[i];
        _digitStates[i] = _classifyInitialCurl(rawCurls[i]);
      }
      _initialized = true;
    } else {
      final a = curlSmoothingAlpha.clamp(0.15, 1.0);
      for (var i = 0; i < 5; i++) {
        _smoothedCurls[i] =
            _smoothedCurls[i] + (rawCurls[i] - _smoothedCurls[i]) * a;
        _digitStates[i] = _classifyWithHysteresis(
          _smoothedCurls[i],
          _digitStates[i],
        );
      }
    }

    // 2. Scale-invariant thumb contact channel.
    final thumbTip = pts[4];
    var contact = VrThumbContactChannel.none;
    var bestContactRatio = 0.34;
    void checkTip(int tipIdx, VrThumbContactChannel channel) {
      final r = (thumbTip - pts[tipIdx]).length / palmScale;
      if (r < bestContactRatio) {
        bestContactRatio = r;
        contact = channel;
      }
    }

    checkTip(8, VrThumbContactChannel.indexTip);
    checkTip(12, VrThumbContactChannel.middleTip);
    checkTip(16, VrThumbContactChannel.ringTip);
    checkTip(20, VrThumbContactChannel.littleTip);
    if (contact == VrThumbContactChannel.none &&
        (thumbTip - palmCenter).length / palmScale < 0.36) {
      contact = VrThumbContactChannel.palmCenter;
    }

    // 3. Palm orientation zone & wrist roll.
    final palmMeta = _estimatePalmZoneAndRoll(pts, palmCenter);

    // 4. Scale-normalized thumb-index aperture in approximate meters (palm ~ 9 cm).
    final apertureMeters =
        ((thumbTip - pts[8]).length / palmScale * 0.09).clamp(0.0, 0.22);

    // 5. Index finger directional compass vector (camera-up frame: +X right, +Y up).
    final idxVecRaw = pts[8] - pts[5];
    final idxUpVec = vm.Vector3(idxVecRaw.x, -idxVecRaw.y, idxVecRaw.z);
    final idxDir = idxUpVec.length2 > 1e-6
        ? idxUpVec.normalized()
        : vm.Vector3(0.0, 1.0, 0.0);

    final len2D = math.sqrt(
      idxUpVec.x * idxUpVec.x + idxUpVec.y * idxUpVec.y,
    );
    double targetAimX;
    double targetAimY;
    if (len2D < palmScale * 0.30) {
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
      indexRelativeToMcp: (pts[8] - pts[5]) / palmScale,
      middleRelativeToMcp: (pts[12] - pts[9]) / palmScale,
      palmScale: palmScale,
      hasFullLandmarks: true,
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

    // Ratio component: tip distance vs palmScale (~1.70+ extended, ~0.85 folded).
    final tipRatio = (tip - wrist).length / palmScale;
    final pipRatio = (pip - wrist).length / palmScale;
    final ratioExtension = ((tipRatio - 0.85) / 0.85).clamp(0.0, 1.0);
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
        (((spreadPinky - 0.68) / 0.62).clamp(0.0, 1.0) * 0.65 +
                ((spreadIndex - 0.30) / 0.42).clamp(0.0, 1.0) * 0.35)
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
    if (curl <= 0.33) return VrDigitCurlState.extended;
    if (curl >= 0.63) return VrDigitCurlState.folded;
    return VrDigitCurlState.arched;
  }

  /// Schmitt-trigger hysteresis prevents rapid chatter near curl boundaries.
  static VrDigitCurlState _classifyWithHysteresis(
    double curl,
    VrDigitCurlState previous,
  ) {
    switch (previous) {
      case VrDigitCurlState.extended:
        if (curl >= 0.66) return VrDigitCurlState.folded;
        if (curl >= 0.38) return VrDigitCurlState.arched;
        return VrDigitCurlState.extended;
      case VrDigitCurlState.arched:
        if (curl <= 0.29) return VrDigitCurlState.extended;
        if (curl >= 0.66) return VrDigitCurlState.folded;
        return VrDigitCurlState.arched;
      case VrDigitCurlState.folded:
        if (curl <= 0.29) return VrDigitCurlState.extended;
        if (curl <= 0.58) return VrDigitCurlState.arched;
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
    if (across.length2 < 1e-6 || along.length2 < 1e-6) {
      return (zone: VrPalmOrientationZone.forward, wristRollRadians: 0.0);
    }

    final roll = math.atan2(across.y, across.x);
    final rawNormal = hand == ControllerHand.right
        ? across.cross(along)
        : along.cross(across);
    if (rawNormal.length2 < 1e-6) {
      return (zone: VrPalmOrientationZone.forward, wristRollRadians: roll);
    }
    final n = rawNormal.normalized();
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
