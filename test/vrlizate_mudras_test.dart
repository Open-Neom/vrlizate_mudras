import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrDigitCurlState,
        VrVMudraCameraRole,
        VrHandMudraSignature,
        VrThumbContactChannel;
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

/// Synthesizes a realistic MediaPipe 21-point normalized hand skeleton with
/// configurable per-finger extension (`true` = extended, `false` = folded),
/// optional thumb-index OK ring contact, palm center offset, index pointing
/// vector, and per-tip offsets for Finger-Walk oscillation testing.
List<vm.Vector3> _buildHandLandmarks({
  required ControllerHand hand,
  vm.Vector3? palmOrigin,
  bool thumbExt = false,
  bool indexExt = false,
  bool middleExt = false,
  bool ringExt = false,
  bool pinkyExt = false,
  bool thumbIndexContact = false,
  vm.Vector3? indexDirOverride,
  vm.Vector3? indexTipOffset,
  vm.Vector3? middleTipOffset,
}) {
  final o = palmOrigin ?? vm.Vector3(0.5, 0.55, 0.0);
  final s = 0.10; // palmScale = 0.10
  final sideSign = hand == ControllerHand.right ? 1.0 : -1.0;

  final wrist = o + vm.Vector3(0.0, s, 0.0);

  // Build 4-joint finger chain (MCP, PIP, DIP, TIP)
  List<vm.Vector3> fingerChain({
    required vm.Vector3 mcp,
    required bool extended,
    vm.Vector3? customDir,
    vm.Vector3? tipExtra,
  }) {
    if (extended) {
      final dir = (customDir ?? vm.Vector3(0.0, -1.0, 0.0)).normalized();
      final pip = mcp + dir * (s * 0.48);
      final dip = mcp + dir * (s * 0.84);
      final tip = mcp + dir * (s * 1.18) + (tipExtra ?? vm.Vector3.zero());
      return <vm.Vector3>[mcp, pip, dip, tip];
    }
    // Folded cleanly back toward palm/wrist.
    final pip = mcp + vm.Vector3(0.0, -s * 0.18, -s * 0.14);
    final dip = mcp + vm.Vector3(0.0, s * 0.10, -s * 0.18);
    final tip = mcp + vm.Vector3(0.0, s * 0.34, -s * 0.08);
    return <vm.Vector3>[mcp, pip, dip, tip];
  }

  final idxMcp = o + vm.Vector3(-sideSign * s * 0.36, 0.0, 0.0);
  final midMcp = o + vm.Vector3(0.0, 0.0, 0.0);
  final rngMcp = o + vm.Vector3(sideSign * s * 0.34, s * 0.06, 0.0);
  final pnkMcp = o + vm.Vector3(sideSign * s * 0.66, s * 0.16, 0.0);

  final idxChain = thumbIndexContact
      ? <vm.Vector3>[
          idxMcp,
          idxMcp + vm.Vector3(-sideSign * s * 0.10, -s * 0.38, -s * 0.12),
          idxMcp + vm.Vector3(-sideSign * s * 0.28, -s * 0.34, -s * 0.22),
          idxMcp + vm.Vector3(-sideSign * s * 0.36, -s * 0.14, -s * 0.24),
        ]
      : fingerChain(
          mcp: idxMcp,
          extended: indexExt,
          customDir: indexDirOverride,
          tipExtra: indexTipOffset,
        );
  final midChain = fingerChain(
    mcp: midMcp,
    extended: middleExt,
    tipExtra: middleTipOffset,
  );
  final rngChain = fingerChain(mcp: rngMcp, extended: ringExt);
  final pnkChain = fingerChain(mcp: pnkMcp, extended: pinkyExt);

  // Thumb chain (CMC=1, MCP=2, IP=3, TIP=4)
  final cmc = wrist + vm.Vector3(-sideSign * s * 0.30, -s * 0.24, -s * 0.04);
  final List<vm.Vector3> thumbChain;
  if (thumbIndexContact) {
    final tMcp = cmc + vm.Vector3(-sideSign * s * 0.26, -s * 0.26, -s * 0.10);
    final tIp = tMcp + vm.Vector3(-sideSign * s * 0.14, -s * 0.22, -s * 0.08);
    final tTip = idxChain[3] + vm.Vector3(0.0, 0.004, 0.0);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  } else if (thumbExt) {
    final tMcp = cmc + vm.Vector3(-sideSign * s * 0.36, -s * 0.34, 0.0);
    final tIp = tMcp + vm.Vector3(-sideSign * s * 0.32, -s * 0.34, 0.0);
    final tTip = tIp + vm.Vector3(-sideSign * s * 0.30, -s * 0.32, 0.0);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  } else {
    final tMcp = cmc + vm.Vector3(-sideSign * s * 0.06, -s * 0.16, -s * 0.08);
    final tIp = tMcp + vm.Vector3(sideSign * s * 0.16, -s * 0.06, -s * 0.12);
    final tTip = o + vm.Vector3(sideSign * s * 0.08, s * 0.18, -s * 0.14);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  }

  return <vm.Vector3>[
    wrist, // 0
    ...thumbChain, // 1..4
    ...idxChain, // 5..8
    ...midChain, // 9..12
    ...rngChain, // 13..16
    ...pnkChain, // 17..20
  ];
}

void main() {
  group('VrMudraCombinatorics', () {
    test('ternary index uniquely spans 0..242 across 3^5 states', () {
      final seen = <int>{};
      for (final t in VrDigitCurlState.values) {
        for (final i in VrDigitCurlState.values) {
          for (final m in VrDigitCurlState.values) {
            for (final r in VrDigitCurlState.values) {
              for (final p in VrDigitCurlState.values) {
                final sig = VrHandMudraSignature(
                  hand: ControllerHand.right,
                  thumb: t,
                  index: i,
                  middle: m,
                  ring: r,
                  little: p,
                );
                seen.add(VrMudraCombinatorics.curlTernaryIndex(sig));
              }
            }
          }
        }
      }
      expect(seen.length, VrMudraCombinatorics.singleHandCurlSpace);
      expect(seen.contains(0), isTrue);
      expect(seen.contains(242), isTrue);
    });
  });

  group('VrMudraTopologyReader', () {
    test('classifies canonical postures and 360-degree index compass', () {
      final reader = VrMudraTopologyReader(hand: ControllerHand.right);

      // 1. Open palm
      final open = reader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      expect(open.isTracked, isTrue);
      expect(open.digitsCode, 'E-E-E-E-E');
      expect(open.openness, greaterThan(0.75));

      // 2. Index pointing right -> compass steerX > 0.7
      reader.reset();
      final pointingRight = reader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          indexExt: true,
          indexDirOverride: vm.Vector3(1.0, 0.0, 0.0),
        ),
      );
      expect(pointingRight.isIndexCompassStance, isTrue);
      expect(pointingRight.aimSteerX, greaterThan(0.8));
      expect(pointingRight.aimForwardY.abs(), lessThan(0.25));

      // 3. Gyan OK ring
      reader.reset();
      final gyan = reader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          thumbIndexContact: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      expect(gyan.signature.thumbContact, VrThumbContactChannel.indexTip);
      expect(gyan.signature.middle, VrDigitCurlState.extended);
      expect(gyan.signature.ring, VrDigitCurlState.extended);

      // 4. Shaka (Thumb + Pinky)
      reader.reset();
      final shaka = reader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          thumbExt: true,
          pinkyExt: true,
        ),
      );
      expect(shaka.digitsCode, 'E-F-F-F-E');
    });
  });

  group('VrMudraGate — Dhyana Stacked-Hands Activation', () {
    test('holding hands stacked arms vMudras without double-toggling, then disarms', () {
      final leftReader = VrMudraTopologyReader(hand: ControllerHand.left);
      final rightReader = VrMudraTopologyReader(hand: ControllerHand.right);
      final gate = VrMudraGate(holdDurationSeconds: 0.60, cooldownSeconds: 1.0);

      final leftOpen = leftReader.read(
        tracked: true,
        confidence: 0.95,
        palmDepthMeters: 0.48,
        headRelativeMeters: vm.Vector3(0.0, -0.04, -0.48),
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.left,
          palmOrigin: vm.Vector3(0.50, 0.56, 0.0),
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      final rightOpenOver = rightReader.read(
        tracked: true,
        confidence: 0.95,
        palmDepthMeters: 0.46,
        headRelativeMeters: vm.Vector3(0.01, 0.04, -0.46),
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          palmOrigin: vm.Vector3(0.51, 0.48, 0.0),
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );

      // Hold for 0.66 s -> arms once.
      var toggledCount = 0;
      for (var step = 0; step < 24; step++) {
        final s = gate.update(
          left: leftOpen,
          right: rightOpenOver,
          timeSeconds: step * 0.033,
        );
        if (s.justToggled) toggledCount++;
      }
      expect(gate.armed, isTrue);
      expect(toggledCount, 1);

      // Keep holding without separating -> MUST NOT double-toggle.
      for (var step = 24; step < 60; step++) {
        final s = gate.update(
          left: leftOpen,
          right: rightOpenOver,
          timeSeconds: step * 0.033,
        );
        expect(s.justToggled, isFalse);
      }
      expect(gate.armed, isTrue);

      // Separate hands, then stack again after cooldown -> disarms cleanly.
      final rightApart = rightReader.read(
        tracked: true,
        confidence: 0.95,
        palmDepthMeters: 0.46,
        headRelativeMeters: vm.Vector3(0.35, 0.0, -0.46),
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          palmOrigin: vm.Vector3(0.84, 0.52, 0.0),
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      gate.update(left: leftOpen, right: rightApart, timeSeconds: 2.2);

      var disarmedToggle = false;
      for (var step = 0; step < 25; step++) {
        final s = gate.update(
          left: leftOpen,
          right: rightOpenOver,
          timeSeconds: 2.5 + step * 0.033,
        );
        if (s.justToggled) disarmedToggle = true;
      }
      expect(disarmedToggle, isTrue);
      expect(gate.armed, isFalse);
    });

    test('double closed fists do NOT trigger stacked-hands gate', () {
      final leftReader = VrMudraTopologyReader(hand: ControllerHand.left);
      final rightReader = VrMudraTopologyReader(hand: ControllerHand.right);
      final gate = VrMudraGate();

      final lf = leftReader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.left,
          palmOrigin: vm.Vector3(0.50, 0.52, 0.0),
        ),
      );
      final rf = rightReader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          palmOrigin: vm.Vector3(0.52, 0.50, 0.0),
        ),
      );
      expect(gate.isHandsStacked(left: lf, right: rf), isFalse);
    });
  });

  group('VrMudraFingerWalkDetector — Padacara Finger-Walk + Compass', () {
    test('rigid arm translation produces zero movement; finger stepping scales with cadence and steers with right index', () {
      final leftReader = VrMudraTopologyReader(hand: ControllerHand.left);
      final rightReader = VrMudraTopologyReader(hand: ControllerHand.right);
      final detector = VrMudraFingerWalkDetector();

      // 1. Hold left ✌️ steady while translating whole hand horizontally -> 0 movement!
      VrMudraWalkUpdate last = VrMudraWalkUpdate.idle;
      for (var i = 0; i < 10; i++) {
        final left = leftReader.read(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.left,
            palmOrigin: vm.Vector3(0.25 + i * 0.03, 0.55, 0.0),
            indexExt: true,
            middleExt: true,
          ),
        );
        last = detector.update(
          left: left,
          right: null,
          timeSeconds: i * 0.04,
        );
      }
      expect(last.stanceReady, isTrue);
      expect(last.isMoving, isFalse);

      // 2. Slow alternating index/middle finger steps -> moderate forward speed.
      double slowPeak = 0.0;
      for (var i = 0; i < 16; i++) {
        final wave = (i.isEven ? 1.0 : -1.0) * 0.014;
        final left = leftReader.read(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.left,
            palmOrigin: vm.Vector3(0.30, 0.55, 0.0),
            indexExt: true,
            middleExt: true,
            indexTipOffset: vm.Vector3(0.0, wave, 0.0),
            middleTipOffset: vm.Vector3(0.0, -wave, 0.0),
          ),
        );
        last = detector.update(
          left: left,
          right: null,
          timeSeconds: 1.0 + i * 0.05,
        );
        if (last.intensity > slowPeak) slowPeak = last.intensity;
      }
      expect(slowPeak, greaterThan(0.10));
      expect(last.forwardY, greaterThan(0.10));
      expect(last.steerX.abs(), lessThan(0.01));

      // 3. Fast alternating steps + Right Index pointing RIGHT -> faster speed steered right!
      double fastPeak = 0.0;
      VrMudraWalkUpdate steered = VrMudraWalkUpdate.idle;
      for (var i = 0; i < 16; i++) {
        final wave = (i.isEven ? 1.0 : -1.0) * 0.036;
        final left = leftReader.read(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.left,
            palmOrigin: vm.Vector3(0.30, 0.55, 0.0),
            indexExt: true,
            middleExt: true,
            indexTipOffset: vm.Vector3(0.0, wave, 0.0),
            middleTipOffset: vm.Vector3(0.0, -wave, 0.0),
          ),
        );
        final right = rightReader.read(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.right,
            palmOrigin: vm.Vector3(0.72, 0.52, 0.0),
            indexExt: true,
            indexDirOverride: vm.Vector3(1.0, 0.0, 0.0),
          ),
        );
        steered = detector.update(
          left: left,
          right: right,
          timeSeconds: 2.0 + i * 0.033,
        );
        if (steered.intensity > fastPeak) fastPeak = steered.intensity;
      }
      expect(fastPeak, greaterThan(slowPeak));
      expect(steered.hasCompassSteering, isTrue);
      expect(steered.steerX, greaterThan(0.55));
      expect(steered.stepCount, greaterThanOrEqualTo(4));
    });

    test('left fist + right index engages Prana Compass Cruise', () {
      final leftReader = VrMudraTopologyReader(hand: ControllerHand.left);
      final rightReader = VrMudraTopologyReader(hand: ControllerHand.right);
      final detector = VrMudraFingerWalkDetector();

      final fist = leftReader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(hand: ControllerHand.left),
      );
      final compassLeft = rightReader.read(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          indexExt: true,
          indexDirOverride: vm.Vector3(-1.0, 0.0, 0.0),
        ),
      );

      VrMudraWalkUpdate u = VrMudraWalkUpdate.idle;
      for (var i = 0; i < 6; i++) {
        u = detector.update(
          left: fist,
          right: compassLeft,
          timeSeconds: i * 0.033,
        );
      }
      expect(u.mode, VrMudraWalkMode.fistCompassCruise);
      expect(u.steerX, lessThan(-0.35));
    });
  });

  group('VrMudraCommandEngine — Gate, Commands & Live Recorder', () {
    test('ignores mudras while standby, executes core Agni Menu once armed, and fires recorded custom mudra', () {
      final engine = VrMudraCommandEngine();
      // Default catalog enables only the 4 minimal orthogonal core rules!
      final enabledIds = engine.registry.rules
          .where((r) => r.enabled)
          .map((r) => r.id)
          .toSet();
      expect(enabledIds, <String>{
        VrStandardMudraCatalog.idVajraBack,
        VrStandardMudraCatalog.idGyanConfirm,
        VrStandardMudraCatalog.idAgniMenu,
        VrStandardMudraCatalog.idMerudandaJump,
      });

      // Agni (Index + Pinky horns, thumb folded -> thumb-agnostic!)
      final agniInput = VrMudraHandInput(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          indexExt: true,
          pinkyExt: true,
        ),
      );

      // While standby (not armed), Agni must NOT trigger.
      for (var i = 0; i < 30; i++) {
        final st = engine.update(rightInput: agniInput, timeSeconds: i * 0.04);
        expect(st.isArmed, isFalse);
        expect(st.triggeredEvent, isNull);
      }

      // Arm via stacked hands or toggle -> Agni commits toggleMenu!
      engine.setArmed(true, nowSeconds: 2.0);
      VrMudraCommandEvent? fired;
      for (var i = 0; i < 20; i++) {
        final st = engine.update(
          rightInput: agniInput,
          timeSeconds: 2.1 + i * 0.04,
        );
        if (st.triggeredEvent != null) fired = st.triggeredEvent;
      }
      expect(fired, isNotNull);
      expect(fired!.action, VrMudraSemanticAction.toggleMenu);

      // Record a custom mudra (Index + Ring + Pinky extended) -> bound to Jump!
      final customInput = VrMudraHandInput(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          indexExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      // Settle reader onto new custom posture (median + EMA smoothing).
      late VrMudraFrameState settled;
      for (var i = 0; i < 8; i++) {
        settled = engine.update(
          rightInput: customInput,
          timeSeconds: 4.0 + i * 0.04,
        );
      }
      final recorded = engine.registry.recordFromLiveReading(
        left: settled.left,
        right: settled.right,
        action: VrMudraSemanticAction.jump,
        customNameEs: 'Mi Salto Cósmico',
      );
      expect(recorded, isNotNull);
      expect(recorded!.isCustom, isTrue);

      VrMudraCommandEvent? customFired;
      for (var i = 0; i < 25; i++) {
        final st = engine.update(
          rightInput: customInput,
          timeSeconds: 4.5 + i * 0.04,
        );
        if (st.triggeredEvent != null) customFired = st.triggeredEvent;
      }
      expect(customFired, isNotNull);
      expect(customFired!.ruleId, recorded.id);
      expect(customFired.action, VrMudraSemanticAction.jump);
    });

    test('worldLandmarks21 resist 16:9 distortion and 1D anti-noise survives spike & brief dropout', () {
      final engine = VrMudraCommandEngine();
      engine.setArmed(true, nowSeconds: 0.0);

      // True isotropic 3D Thumbs-Up world landmarks, paired with distorted 2D normalized coords.
      final cleanWorldThumbUp = _buildHandLandmarks(
        hand: ControllerHand.right,
        thumbExt: true,
      );
      final distortedNorm = cleanWorldThumbUp
          .map((p) => vm.Vector3(p.x * 0.52, p.y * 1.45, p.z))
          .toList();

      final thumbUpInput = VrMudraHandInput(
        tracked: true,
        confidence: 0.92,
        landmarks21Normalized: distortedNorm,
        worldLandmarks21: cleanWorldThumbUp,
      );
      final singleFrameNoiseSpike = VrMudraHandInput(
        tracked: true,
        confidence: 0.90,
        landmarks21Normalized: distortedNorm,
        worldLandmarks21: _buildHandLandmarks(
          hand: ControllerHand.right,
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );

      VrMudraCommandEvent? fired;
      for (var i = 0; i < 16; i++) {
        final t = 0.1 + i * 0.04;
        // Inject a 1-frame outlier spike at frame 4 and a 2-frame hand dropout at frames 6..7!
        final VrMudraHandInput? frameInput;
        if (i == 4) {
          frameInput = singleFrameNoiseSpike;
        } else if (i == 6 || i == 7) {
          frameInput = null;
        } else {
          frameInput = thumbUpInput;
        }
        final st = engine.update(rightInput: frameInput, timeSeconds: t);
        if (st.triggeredEvent != null) fired = st.triggeredEvent;
      }
      expect(fired, isNotNull);
      expect(fired!.action, VrMudraSemanticAction.jump);
    });

    test(
      'Shikhara jumps on schedule after a shared engine changes scene clocks',
      () {
        final points = _buildHandLandmarks(
          hand: ControllerHand.right,
          thumbExt: true,
        );
        final hand = VrMudraHandInput(
          tracked: true,
          confidence: .95,
          landmarks21Normalized: points,
          worldLandmarks21: points,
        );
        final engine = VrMudraCommandEngine()..setArmed(true, nowSeconds: 120);
        addTearDown(engine.dispose);
        double? firstJump(double start) {
          for (var frame = 0; frame < 25; frame++) {
            final t = start + frame / 25;
            final event = engine
                .update(rightInput: hand, timeSeconds: t)
                .triggeredEvent;
            if (event?.action == VrMudraSemanticAction.jump) return t;
          }
          return null;
        }

        final first = firstJump(120);
        expect(first, isNotNull);
        for (var frame = 1; frame <= 50; frame++) {
          engine.update(timeSeconds: first! + frame / 25);
        }
        expect(firstJump(0), closeTo(first! - 120, .001));
      },
    );

    test('Chakra-Turn rotates world via left OK ring + right hand sweep without misfiring Confirm', () {
      final engine = VrMudraCommandEngine();
      engine.setArmed(true, nowSeconds: 0.0);

      final leftChakra = VrMudraHandInput(
        tracked: true,
        confidence: 0.95,
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.left,
          palmOrigin: vm.Vector3(0.28, 0.55, 0.0),
          thumbIndexContact: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );

      // Anchor right hand at x=0.62, then sweep right to x=0.84 (+X -> positive yaw).
      late VrMudraFrameState last;
      for (var i = 0; i < 14; i++) {
        final rx = i == 0 ? 0.62 : (0.62 + i * 0.018).clamp(0.62, 0.86);
        final ry = i == 0 ? 0.54 : (0.54 - i * 0.008).clamp(0.42, 0.54);
        final rightManip = VrMudraHandInput(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.right,
            palmOrigin: vm.Vector3(rx, ry, 0.0),
            thumbExt: true,
            indexExt: true,
            middleExt: true,
            ringExt: true,
            pinkyExt: true,
          ),
        );
        last = engine.update(
          leftInput: leftChakra,
          rightInput: rightManip,
          timeSeconds: 0.1 + i * 0.04,
        );
        expect(last.triggeredEvent, isNull);
      }

      expect(last.worldTurn.active, isTrue);
      expect(last.worldTurn.isTurning, isTrue);
      expect(last.worldTurn.lookX, greaterThan(0.55));
      expect(last.worldTurn.lookY, greaterThan(0.15));
      expect(last.worldTurn.cumulativeYawRadians, greaterThan(0.30));
    });

    test('opt-in Anjali pressed palms at same height triggers anjaliGreet without disarming Dhyana Gate', () {
      final engine = VrMudraCommandEngine();
      engine.registry.setRuleEnabled(VrStandardMudraCatalog.idAnjaliGreet, true);
      engine.setArmed(true, nowSeconds: 0.0);

      final leftPalm = VrMudraHandInput(
        tracked: true,
        confidence: 0.95,
        palmDepthMeters: 0.45,
        headRelativeMeters: vm.Vector3(-0.04, 0.0, -0.45),
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.left,
          palmOrigin: vm.Vector3(0.46, 0.52, 0.0),
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );
      final rightPalm = VrMudraHandInput(
        tracked: true,
        confidence: 0.95,
        palmDepthMeters: 0.45,
        headRelativeMeters: vm.Vector3(0.04, 0.0, -0.45),
        landmarks21Normalized: _buildHandLandmarks(
          hand: ControllerHand.right,
          palmOrigin: vm.Vector3(0.54, 0.52, 0.0),
          thumbExt: true,
          indexExt: true,
          middleExt: true,
          ringExt: true,
          pinkyExt: true,
        ),
      );

      VrMudraCommandEvent? fired;
      for (var i = 0; i < 25; i++) {
        final st = engine.update(
          leftInput: leftPalm,
          rightInput: rightPalm,
          timeSeconds: 0.1 + i * 0.035,
        );
        expect(st.isArmed, isTrue);
        if (st.triggeredEvent != null) fired = st.triggeredEvent;
      }
      expect(fired, isNotNull);
      expect(fired!.action, VrMudraSemanticAction.anjaliGreet);
    });
  });

  group('VrMultiViewMudraFusion — 1D, 2D-A (2 Phones), 2D-B (Phone+PC), 3D Tri-Camera', () {
    test('palmar Joystick (C3) resolves dorsal-occluded thumb contact in 2D and Tri-Camera upgrades topology to 3D', () {
      final engine = VrMudraCommandEngine();
      engine.setArmed(true, nowSeconds: 0.0);

      // C1 (Visor dorsal) misses thumb-index contact because knuckles occlude thumb.
      final visorOccludedLandmarks = _buildHandLandmarks(
        hand: ControllerHand.right,
        middleExt: true,
        ringExt: true,
        pinkyExt: true,
      );

      // C3 (Joystick upward palmar) clearly sees thumb-index contact (Gyan OK ring)!
      const joystickPalmar = VrCompactMudraSample(
        hand: ControllerHand.right,
        cameraRole: VrVMudraCameraRole.joystickUpward,
        confidence: 0.92,
        thumbCurl: 0.45,
        indexCurl: 0.48,
        middleCurl: 0.12,
        ringCurl: 0.14,
        pinkyCurl: 0.16,
        thumbContact: VrThumbContactChannel.indexTip,
      );

      final st2D = engine.update(
        rightInput: VrMudraHandInput(
          tracked: true,
          confidence: 0.85,
          landmarks21Normalized: visorOccludedLandmarks,
          remoteObservations: const <VrCompactMudraSample>[joystickPalmar],
        ),
        timeSeconds: 0.2,
      );
      expect(st2D.topology, VrMudraTrackingTopology.twoDeviceVisorJoystick);
      expect(
        st2D.right.signature.thumbContact,
        VrThumbContactChannel.indexTip,
      );

      // Add Dock Station (C_PC) -> upgrades seamlessly to 3D Tri-Camera!
      const desktopDock = VrCompactMudraSample(
        hand: ControllerHand.right,
        cameraRole: VrVMudraCameraRole.desktopDock,
        confidence: 0.94,
        thumbCurl: 0.46,
        indexCurl: 0.46,
        middleCurl: 0.10,
        ringCurl: 0.12,
        pinkyCurl: 0.15,
        thumbContact: VrThumbContactChannel.indexTip,
      );
      final st3D = engine.update(
        rightInput: VrMudraHandInput(
          tracked: true,
          confidence: 0.86,
          landmarks21Normalized: visorOccludedLandmarks,
          remoteObservations: const <VrCompactMudraSample>[
            joystickPalmar,
            desktopDock,
          ],
        ),
        timeSeconds: 0.25,
      );
      expect(st3D.topology, VrMudraTrackingTopology.threeDeviceTriCamera);
      expect(st3D.activeCameras.length, 3);
    });

    test('Padacara Finger-Walk continues seamlessly from Joystick (C3) when hands drop out of Visor FOV', () {
      final engine = VrMudraCommandEngine();
      engine.setArmed(true, nowSeconds: 0.0);

      VrMudraFrameState last = VrMudraFrameState.idle;
      for (var i = 0; i < 14; i++) {
        final phase = (i.isEven ? 1.0 : -1.0) * 0.34;
        final joyLapWalk = VrCompactMudraSample(
          hand: ControllerHand.left,
          cameraRole: VrVMudraCameraRole.joystickUpward,
          confidence: 0.92,
          thumbCurl: 0.55,
          indexCurl: 0.15,
          middleCurl: 0.18,
          ringCurl: 0.88,
          pinkyCurl: 0.90,
          indexMiddlePhaseY: phase,
          indexMiddlePhaseZ: -phase * 0.4,
        );
        // Visor does NOT see left hand (`landmarks21Normalized: null`), only C3 sees it!
        last = engine.update(
          leftInput: VrMudraHandInput(
            tracked: true,
            confidence: 0.92,
            remoteObservations: <VrCompactMudraSample>[joyLapWalk],
          ),
          timeSeconds: 0.2 + i * 0.04,
        );
      }

      expect(last.topology, VrMudraTrackingTopology.joystickOnly);
      expect(last.walk.isMoving, isTrue);
      expect(last.walk.forwardY, greaterThan(0.25));
      expect(last.walk.stepCount, greaterThanOrEqualTo(3));
    });
  });

  group('VrMudraCatalogPanel widget', () {
    testWidgets('renders live finger state, toggles armed & records custom mudra', (
      tester,
    ) async {
      final engine = VrMudraCommandEngine();
      engine.update(
        rightInput: VrMudraHandInput(
          tracked: true,
          confidence: 0.95,
          landmarks21Normalized: _buildHandLandmarks(
            hand: ControllerHand.right,
            thumbExt: true,
            indexExt: true,
            pinkyExt: true,
          ),
        ),
        timeSeconds: 0.1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: VrMudraCatalogPanel(engine: engine)),
          ),
        ),
      );

      expect(find.text('Lector Interfaz vMudras'), findsOneWidget);
      expect(find.text('🪷 EN ESPERA'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('vr_mudra_toggle_armed')));
      await tester.pump();
      expect(engine.latestState.isArmed, isTrue);
      expect(find.text('🪷 vMudras ACTIVOS'), findsOneWidget);

      final beforeRules = engine.registry.rules.length;
      final recordBtn = find.byKey(const ValueKey('vr_mudra_record_current'));
      await tester.ensureVisible(recordBtn);
      await tester.tap(recordBtn);
      await tester.pump();
      expect(engine.registry.rules.length, beforeRules + 1);
    });
  });
}
