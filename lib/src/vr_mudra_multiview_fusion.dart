import 'dart:math' as math;

import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrDigitCurlState,
        VrVMudraCameraRole,
        VrHandMudraSignature,
        VrPalmOrientationZone,
        VrThumbContactChannel;

import 'vr_mudra_topology_reader.dart';

/// Active multi-device vision topology currently powering vMudra recognition.
enum VrMudraTrackingTopology {
  none(shortTag: '—', labelEs: 'Sin cámara activa'),
  oneDeviceVisor(shortTag: '1D', labelEs: '1D · Visor'),
  twoDeviceVisorJoystick(shortTag: '2D', labelEs: '2D · Visor + Mando'),
  twoDeviceVisorDesktop(shortTag: '2D', labelEs: '2D · Visor + PC Dock Station'),
  threeDeviceTriCamera(shortTag: '3D', labelEs: '3D · Tri-Cámara'),
  joystickOnly(shortTag: '2D', labelEs: '2D · Cámara Mando'),
  desktopOnly(shortTag: '2D', labelEs: '2D · PC Dock Station'),
  joystickAndDesktop(shortTag: '2D', labelEs: '2D · Mando + PC Dock Station');

  const VrMudraTrackingTopology({
    required this.shortTag,
    required this.labelEs,
  });

  final String shortTag;
  final String labelEs;

  bool get isMultiView =>
      this == twoDeviceVisorJoystick ||
      this == twoDeviceVisorDesktop ||
      this == joystickAndDesktop ||
      this == threeDeviceTriCamera;

  /// Resolves the canonical `1D / 2D / 3D` topology from the active camera set.
  static VrMudraTrackingTopology fromCameras(Set<VrVMudraCameraRole> cameras) {
    final hasVisor = cameras.contains(VrVMudraCameraRole.visorUltraWide);
    final hasJoy = cameras.contains(VrVMudraCameraRole.joystickUpward);
    final hasPc = cameras.contains(VrVMudraCameraRole.desktopDock);
    if (hasVisor && hasJoy && hasPc) return threeDeviceTriCamera;
    if (hasVisor && hasJoy) return twoDeviceVisorJoystick;
    if (hasVisor && hasPc) return twoDeviceVisorDesktop;
    if (hasJoy && hasPc) return joystickAndDesktop;
    if (hasVisor) return oneDeviceVisor;
    if (hasJoy) return joystickOnly;
    if (hasPc) return desktopOnly;
    return none;
  }
}

/// Maps an optical index direction to the visor's steering plane (+X right,
/// +Y forward). Return null if the camera is not currently registered.
/// A camera's position alone does not determine its optical orientation.
typedef VrRemoteCompassMapper =
    ({double x, double y})? Function(VrCompactMudraSample observation);

/// Per-digit multi-view vMudra sensor fusion for a single hand across up to
/// three complementary viewpoints:
/// - **`C1` (`visorUltraWide`)**: dorsal egocentric view (strongest on Index
///   Compass direction & close depth).
/// - **`C3` (`joystickUpward`)**: upward palmar view from lap/desk (strongest
///   on occluded thumb-to-finger contacts and relaxed lap Finger-Walk).
/// - **`C_PC` (`desktopDock`)**: 3rd-person frontal webcam (strongest on
///   bimanual geometry, 60 Hz smoothness, and wide no-fatigue FOV).
///
/// Maintains temporal EMA smoothing and Schmitt-trigger hysteresis across
/// camera handoffs so dropping hands out of `C1` into `C3`/`C_PC` (or turning
/// away from `C_PC` into `C1`) never drops an active walk or hold timer.
class VrMultiViewMudraFusion {
  VrMultiViewMudraFusion({
    required this.hand,
    this.curlSmoothingAlpha = 0.48,
    this.aimSmoothingAlpha = 0.40,
    this.remoteCompassMapper,
  });

  final ControllerHand hand;
  final double curlSmoothingAlpha;
  final double aimSmoothingAlpha;
  final VrRemoteCompassMapper? remoteCompassMapper;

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
  double _smoothedAimY = 0.0;

  void reset() {
    _initialized = false;
    for (var i = 0; i < 5; i++) {
      _smoothedCurls[i] = 0.5;
      _digitStates[i] = VrDigitCurlState.arched;
    }
    _smoothedAimX = 0.0;
    _smoothedAimY = 0.0;
  }

  /// Fuses one or more [observations] (from `C1`, `C3`, and/or `C_PC`) for
  /// [hand] into a single stabilized [VrMudraHandReading].
  ///
  /// [localIndexMiddleSpread] is the measured 3D separation of the two
  /// knuckle-relative tips. The legacy X-only argument remains available
  /// for callers providing a lateral separation.
  VrMudraHandReading fuse({
    required List<VrCompactMudraSample> observations,
    vm.Vector3? headRelativeMetersOverride,
    double? localIndexMiddleSpreadX,
    double? localIndexMiddleSpread,
    VrMudraWalkDirection? localWalkDirection,
  }) {
    final valid = observations
        .where((o) => o.confidence >= 0.25)
        .toList(growable: false);
    if (valid.isEmpty) {
      reset();
      return VrMudraHandReading.untracked(hand);
    }

    // 1. Per-digit weighted average curls (detailed 21-pt beats coarse fallback).
    var wSumCurl = 0.0;
    var c0 = 0.0, c1 = 0.0, c2 = 0.0, c3 = 0.0, c4 = 0.0;
    var wSumAim = 0.0;
    VrCompactMudraSample? strongestPose;
    var aimXAcc = 0.0, aimYAcc = 0.0;
    var wSumWalk = 0.0;
    var walkYAcc = 0.0, walkZAcc = 0.0;
    var wSumPalm = 0.0;
    var palmXAcc = 0.0, palmYAcc = 0.0, depthAcc = 0.0;
    var peakConfidence = 0.0;
    var anyDetailed = false;

    final contactVotes = <VrThumbContactChannel, double>{};
    final palmZoneVotes = <VrPalmOrientationZone, double>{};

    for (final obs in valid) {
      final detailFactor = obs.hasDetailedDigits ? 1.0 : 0.42;
      if (obs.hasDetailedDigits) anyDetailed = true;
      if (obs.confidence > peakConfidence) peakConfidence = obs.confidence;

      final curlRoleWeight = switch (obs.cameraRole) {
        VrVMudraCameraRole.desktopDock => 1.25,
        VrVMudraCameraRole.joystickUpward => 1.20,
        VrVMudraCameraRole.visorUltraWide => 1.00,
      };
      final wCurl = obs.confidence * curlRoleWeight * detailFactor;
      wSumCurl += wCurl;
      c0 += obs.thumbCurl * wCurl;
      c1 += obs.indexCurl * wCurl;
      c2 += obs.middleCurl * wCurl;
      c3 += obs.ringCurl * wCurl;
      c4 += obs.pinkyCurl * wCurl;

      // Palmar upward Joystick (`C3`) excels on occluded thumb-to-finger contact!
      final contactRoleWeight = switch (obs.cameraRole) {
        VrVMudraCameraRole.joystickUpward => 1.48,
        VrVMudraCameraRole.desktopDock => 1.18,
        VrVMudraCameraRole.visorUltraWide => 0.85,
      };
      final wContact = obs.confidence * contactRoleWeight * detailFactor;
      // Non-none contacts get a mild disocclusion priority when palmar camera sees contact.
      final contactBoost =
          obs.thumbContact != VrThumbContactChannel.none &&
              obs.cameraRole == VrVMudraCameraRole.joystickUpward
          ? 1.18
          : 1.0;
      contactVotes[obs.thumbContact] =
          (contactVotes[obs.thumbContact] ?? 0.0) + wContact * contactBoost;

      palmZoneVotes[obs.palmZone] =
          (palmZoneVotes[obs.palmZone] ?? 0.0) + wCurl;

      // The wire directions are camera-local. An unregistered side view
      // can still improve posture, contact, and cadence but cannot steer.
      if (obs.hasDetailedDigits) {
        if (strongestPose == null ||
            obs.confidence > strongestPose.confidence) {
          strongestPose = obs;
        }
        final aim = obs.cameraRole == VrVMudraCameraRole.visorUltraWide
            ? (x: obs.aimSteerX, y: obs.aimForwardY)
            : remoteCompassMapper?.call(obs);
        if (aim != null) {
          final norm = math.sqrt(aim.x * aim.x + aim.y * aim.y);
          if (norm.isFinite && norm > .05) {
            final weight =
                obs.confidence *
                switch (obs.cameraRole) {
                  VrVMudraCameraRole.visorUltraWide => 1.32,
                  VrVMudraCameraRole.desktopDock => 1.15,
                  VrVMudraCameraRole.joystickUpward => 0.88,
                };
            wSumAim += weight;
            aimXAcc += aim.x / norm * weight;
            aimYAcc += aim.y / norm * weight;
          }
        }
      }

      // Padacara Finger-Walk phase: detailed cameras only (coarse has zero phase).
      if (obs.hasDetailedDigits) {
        final walkRoleWeight = switch (obs.cameraRole) {
          VrVMudraCameraRole.joystickUpward => 1.30,
          VrVMudraCameraRole.desktopDock => 1.15,
          VrVMudraCameraRole.visorUltraWide => 1.00,
        };
        final wWalk = obs.confidence * walkRoleWeight;
        wSumWalk += wWalk;
        walkYAcc += obs.indexMiddlePhaseY * wWalk;
        walkZAcc += obs.indexMiddlePhaseZ * wWalk;
      }

      // Palm framing: Dock Station (`C_PC`) excels on wide bimanual framing,
      // Visor (`C1`) excels on close metric depth.
      final palmRoleWeight = switch (obs.cameraRole) {
        VrVMudraCameraRole.desktopDock => 1.35,
        VrVMudraCameraRole.visorUltraWide => 1.25,
        VrVMudraCameraRole.joystickUpward => 1.00,
      };
      final wPalm = obs.confidence * palmRoleWeight;
      wSumPalm += wPalm;
      palmXAcc += obs.palmX * wPalm;
      palmYAcc += obs.palmY * wPalm;
      depthAcc += obs.palmDepthMeters * wPalm;
    }

    final rawCurls = <double>[
      (c0 / wSumCurl).clamp(0.0, 1.0),
      (c1 / wSumCurl).clamp(0.0, 1.0),
      (c2 / wSumCurl).clamp(0.0, 1.0),
      (c3 / wSumCurl).clamp(0.0, 1.0),
      (c4 / wSumCurl).clamp(0.0, 1.0),
    ];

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

    // Winning thumb contact & palm orientation zone.
    var bestContact = VrThumbContactChannel.none;
    var bestContactScore = -1.0;
    contactVotes.forEach((ch, score) {
      if (score > bestContactScore) {
        bestContactScore = score;
        bestContact = ch;
      }
    });

    var bestZone = VrPalmOrientationZone.forward;
    var bestZoneScore = -1.0;
    palmZoneVotes.forEach((z, score) {
      if (score > bestZoneScore) {
        bestZoneScore = score;
        bestZone = z;
      }
    });

    // Fused Index Compass direction.
    final rawAimX = wSumAim > 1e-6 ? aimXAcc / wSumAim : 0.0;
    final rawAimY = wSumAim > 1e-6 ? aimYAcc / wSumAim : 0.0;
    // Drop the old direction immediately on loss or cancellation. The first
    // registered reading then seeds the filter without a stale turn.
    if (rawAimX * rawAimX + rawAimY * rawAimY <= .05 * .05) {
      _smoothedAimX = _smoothedAimY = 0;
    } else if (_smoothedAimX == 0 && _smoothedAimY == 0) {
      _smoothedAimX = rawAimX;
      _smoothedAimY = rawAimY;
    } else {
      final a = aimSmoothingAlpha.clamp(0.15, 1.0);
      _smoothedAimX += (rawAimX - _smoothedAimX) * a;
      _smoothedAimY += (rawAimY - _smoothedAimY) * a;
    }
    final aimNorm = math.sqrt(
      _smoothedAimX * _smoothedAimX + _smoothedAimY * _smoothedAimY,
    );
    final aimX = aimNorm > 0.05
        ? (_smoothedAimX / aimNorm).clamp(-1.0, 1.0)
        : 0.0;
    final aimY = aimNorm > 0.05
        ? (_smoothedAimY / aimNorm).clamp(-1.0, 1.0)
        : 0.0;
    // Keep a camera-space feature for the posture classifier even when
    // the steering axes are deliberately neutral.
    final poseDirection = aimNorm > .05
        ? vm.Vector3(aimX, aimY, 0)
        : vm.Vector3(
            strongestPose?.aimSteerX ?? 0,
            strongestPose?.aimForwardY ?? 1,
            0,
          );
    if (!poseDirection.length2.isFinite || poseDirection.length2 < .0025) {
      poseDirection.setValues(0, 1, 0);
    }

    final palmX = (palmXAcc / wSumPalm).clamp(0.0, 1.0);
    final palmY = (palmYAcc / wSumPalm).clamp(0.0, 1.0);
    final depth = (depthAcc / wSumPalm).clamp(0.15, 2.50);

    final headRel =
        headRelativeMetersOverride?.clone() ??
        vm.Vector3(
          (palmX - 0.5) * depth * 1.4,
          (0.5 - palmY) * depth * 1.2,
          -depth,
        );

    // Multi-camera agreement bonus gently boosts fused confidence when 2-3 views agree.
    final distinctRoles = valid.map((o) => o.cameraRole).toSet().length;
    final multiBonus = distinctRoles >= 3
        ? 0.08
        : (distinctRoles == 2 ? 0.05 : 0.0);
    final fusedConfidence = (peakConfidence + multiBonus).clamp(0.0, 1.0);

    final walkY = wSumWalk > 1e-6 ? walkYAcc / wSumWalk : 0.0;
    final walkZ = wSumWalk > 1e-6 ? walkZAcc / wSumWalk : 0.0;

    final openness =
        (1.0 -
                (_smoothedCurls[0] +
                        _smoothedCurls[1] +
                        _smoothedCurls[2] +
                        _smoothedCurls[3] +
                        _smoothedCurls[4]) /
                    5.0)
            .clamp(0.0, 1.0);

    final apertureMeters = bestContact == VrThumbContactChannel.indexTip
        ? 0.016
        : (0.04 + (1.0 - _smoothedCurls[1]) * 0.05).clamp(0.02, 0.14);

    final signature = VrHandMudraSignature(
      hand: hand,
      thumb: _digitStates[0],
      index: _digitStates[1],
      middle: _digitStates[2],
      ring: _digitStates[3],
      little: _digitStates[4],
      thumbContact: bestContact,
      palmZone: bestZone,
      thumbIndexApertureMeters: apertureMeters,
      depthMeters: depth,
    );

    // Preserve real index-middle spread when Visor 21-pt landmarks exist, or
    // synthesize an anatomically consistent spread from fused curls so the
    // Micro-MLP `imSpread` feature stays calibrated in 2D/3D multi-view modes
    // while keeping indexRelativeToMcp.x = 0.0 for unbiased Padacara zero-crossings.
    final double spreadMag;
    if (localIndexMiddleSpread != null && localIndexMiddleSpread.isFinite) {
      spreadMag = localIndexMiddleSpread.abs();
    } else if (localIndexMiddleSpreadX != null && localIndexMiddleSpreadX.isFinite) {
      spreadMag = localIndexMiddleSpreadX.abs().clamp(0.08, 1.45);
    } else {
      final curlDiff = (_smoothedCurls[1] - _smoothedCurls[2]).abs();
      final bothFolded = _smoothedCurls[1] > 0.58 && _smoothedCurls[2] > 0.58;
      spreadMag = bothFolded
          ? 0.14
          : (0.34 + curlDiff * 0.62).clamp(0.14, 1.15);
    }

    return VrMudraHandReading(
      hand: hand,
      isTracked: true,
      confidence: fusedConfidence,
      signature: signature,
      thumbCurl: _smoothedCurls[0],
      indexCurl: _smoothedCurls[1],
      middleCurl: _smoothedCurls[2],
      ringCurl: _smoothedCurls[3],
      pinkyCurl: _smoothedCurls[4],
      openness: openness,
      palmDepthMeters: depth,
      palmCenterNormalized: vm.Vector3(palmX, palmY, 0.0),
      headRelativeMeters: headRel,
      indexPointDirection: poseDirection..normalize(),
      aimSteerX: aimX,
      aimForwardY: aimY,
      // Keep X = 0.0 so Padacara Finger-Walk phase zero-crossings stay unbiased
      // on Visor (C1), Joystick (C3), and PC Dock Station!
      indexRelativeToMcp: vm.Vector3(0.0, walkY, walkZ),
      middleRelativeToMcp: vm.Vector3.zero(),
      palmScale: 0.12,
      hasFullLandmarks: anyDetailed,
      indexMiddleSpreadOverride: spreadMag,
      walkDirection: localWalkDirection,
    );
  }

  static VrDigitCurlState _classifyInitialCurl(double curl) {
    if (curl <= 0.33) return VrDigitCurlState.extended;
    if (curl >= 0.63) return VrDigitCurlState.folded;
    return VrDigitCurlState.arched;
  }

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
}
