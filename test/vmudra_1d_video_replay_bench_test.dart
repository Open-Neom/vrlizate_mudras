import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart' show ControllerHand, VrDigitCurlState;
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

/// Synthesizes isotropic 3D `worldLandmarks21` (meters) matching MediaPipe's
/// HandLandmarker geometry, with configurable curl per finger, optional true
/// curved OK ring (`thumbIndexRing`), optional oblique open-palm thumb nearness
/// (`obliqueOpenThumbNearIndex` — reproducing video timestamps `00:13`, `00:16`,
/// `00:58`), and Finger-Walk tip oscillations.
List<vm.Vector3> _worldHand({
  required ControllerHand hand,
  bool thumbExt = false,
  bool indexExt = false,
  bool middleExt = false,
  bool ringExt = false,
  bool pinkyExt = false,
  bool thumbIndexRing = false,
  bool obliqueOpenThumbNearIndex = false,
  vm.Vector3? indexDirOverride,
  vm.Vector3? indexTipOffset,
  vm.Vector3? middleTipOffset,
}) {
  const s = 0.088; // ~8.8 cm metric palm scale in worldLandmarks
  final side = hand == ControllerHand.right ? 1.0 : -1.0;
  final wrist = vm.Vector3(0.0, s, 0.0);

  List<vm.Vector3> finger({
    required vm.Vector3 mcp,
    required bool extended,
    vm.Vector3? customDir,
    vm.Vector3? tipExtra,
  }) {
    if (extended) {
      final dir = (customDir ?? vm.Vector3(0.0, -1.0, 0.0)).normalized();
      return <vm.Vector3>[
        mcp,
        mcp + dir * (s * 0.48),
        mcp + dir * (s * 0.84),
        mcp + dir * (s * 1.18) + (tipExtra ?? vm.Vector3.zero()),
      ];
    }
    return <vm.Vector3>[
      mcp,
      mcp + vm.Vector3(0.0, -s * 0.18, -s * 0.14),
      mcp + vm.Vector3(0.0, s * 0.10, -s * 0.18),
      mcp + vm.Vector3(0.0, s * 0.34, -s * 0.08),
    ];
  }

  final idxMcp = vm.Vector3(-side * s * 0.36, 0.0, 0.0);
  final midMcp = vm.Vector3(0.0, 0.0, 0.0);
  final rngMcp = vm.Vector3(side * s * 0.34, s * 0.06, 0.0);
  final pnkMcp = vm.Vector3(side * s * 0.66, s * 0.16, 0.0);

  final idxChain = thumbIndexRing
      ? <vm.Vector3>[
          idxMcp,
          idxMcp + vm.Vector3(-side * s * 0.10, -s * 0.38, -s * 0.12),
          idxMcp + vm.Vector3(-side * s * 0.28, -s * 0.34, -s * 0.22),
          idxMcp + vm.Vector3(-side * s * 0.36, -s * 0.14, -s * 0.24),
        ]
      : finger(
          mcp: idxMcp,
          extended: indexExt,
          customDir: indexDirOverride,
          tipExtra: indexTipOffset,
        );
  final midChain = finger(
    mcp: midMcp,
    extended: middleExt,
    tipExtra: middleTipOffset,
  );
  final rngChain = finger(mcp: rngMcp, extended: ringExt);
  final pnkChain = finger(mcp: pnkMcp, extended: pinkyExt);

  final cmc = wrist + vm.Vector3(-side * s * 0.30, -s * 0.24, -s * 0.04);
  final List<vm.Vector3> thumbChain;
  if (thumbIndexRing) {
    final tMcp = cmc + vm.Vector3(-side * s * 0.26, -s * 0.26, -s * 0.10);
    final tIp = tMcp + vm.Vector3(-side * s * 0.14, -s * 0.22, -s * 0.08);
    final tTip = idxChain[3] + vm.Vector3(0.0, 0.003, 0.0);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  } else if (obliqueOpenThumbNearIndex) {
    // Straight index finger, thumb resting obliquely within ~0.31*palmScale of
    // index tip (reproduces 00:13 D:A-E-E-E-E / 00:16 D:E-E-E-E-A video bug).
    final tMcp = cmc + vm.Vector3(-side * s * 0.20, -s * 0.42, -s * 0.08);
    final tIp = tMcp + vm.Vector3(-side * s * 0.10, -s * 0.38, -s * 0.06);
    final tTip = idxChain[3] + vm.Vector3(-side * s * 0.24, s * 0.18, -s * 0.05);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  } else if (thumbExt) {
    final tMcp = cmc + vm.Vector3(-side * s * 0.36, -s * 0.34, 0.0);
    final tIp = tMcp + vm.Vector3(-side * s * 0.32, -s * 0.34, 0.0);
    final tTip = tIp + vm.Vector3(-side * s * 0.30, -s * 0.32, 0.0);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  } else {
    final tMcp = cmc + vm.Vector3(-side * s * 0.06, -s * 0.16, -s * 0.08);
    final tIp = tMcp + vm.Vector3(side * s * 0.16, -s * 0.06, -s * 0.12);
    final tTip = vm.Vector3(0.0, 0.0, 0.0) + vm.Vector3(0.0, s * 0.18, -s * 0.14);
    thumbChain = <vm.Vector3>[cmc, tMcp, tIp, tTip];
  }

  return <vm.Vector3>[
    wrist,
    ...thumbChain,
    ...idxChain,
    ...midChain,
    ...rngChain,
    ...pnkChain,
  ];
}

List<vm.Vector3> _normFromWorld(
  List<vm.Vector3> world, {
  vm.Vector3? palmOrigin,
}) {
  final o = palmOrigin ?? vm.Vector3(0.50, 0.55, 0.0);
  // Simulate 16:9 image normalization distortion on purpose so the bench also
  // proves worldLandmarks21 immunity on every single gesture!
  return world
      .map((p) => vm.Vector3(o.x + p.x * 0.90, o.y + p.y * 1.55, p.z))
      .toList(growable: false);
}

VrMudraHandInput _inputFromWorld(
  List<vm.Vector3> world, {
  vm.Vector3? palmOrigin,
  vm.Vector3? headRel,
  double confidence = 0.92,
}) {
  return VrMudraHandInput(
    tracked: true,
    confidence: confidence,
    landmarks21Normalized: _normFromWorld(world, palmOrigin: palmOrigin),
    worldLandmarks21: world,
    headRelativeMeters: headRel,
  );
}

void main() {
  group('1D Smartphone vMudra Video-Replay & Precision Bench (NEON-043)', () {
    test('a curved thumb-index pinch selects across palm rotations and free-finger postures', () {
      for (final hand in ControllerHand.values) {
        for (final yaw in [-1.40, 0.0, 1.40]) {
          for (var free = 0; free < 8; free++) {
            final pose = _worldHand(
              hand: hand,
              thumbIndexRing: true,
              middleExt: free & 1 != 0,
              ringExt: free & 2 != 0,
              pinkyExt: free & 4 != 0,
            );
            final rotation = vm.Matrix3.rotationY(yaw);
            final world = pose.map(rotation.transformed).toList();
            final engine = VrMudraCommandEngine()
              ..setArmed(true, nowSeconds: 0);
            final events = <VrMudraSemanticAction>[];
            for (var frame = 0; frame < 16; frame++) {
              final input = _inputFromWorld(world);
              final state = engine.update(
                leftInput: hand == ControllerHand.left ? input : null,
                rightInput: hand == ControllerHand.right ? input : null,
                timeSeconds: .1 + frame * .04,
              );
              if (state.triggeredEvent case final event?) {
                events.add(event.action);
              }
            }
            expect(events, [
              VrMudraSemanticAction.confirmSelect,
            ], reason: 'hand=$hand, yaw=$yaw, free fingers=$free');
            engine.dispose();
          }
        }
      }
    });

    test('one or more curved fingertips can confirm with either hand', () {
      for (final hand in ControllerHand.values) {
        for (final tips in const [
          [8],
          [12],
          [16],
          [20],
          [8, 12],
          [12, 16, 20],
        ]) {
          final world = _worldHand(
            hand: hand,
            indexExt: true,
            middleExt: true,
            ringExt: true,
            pinkyExt: true,
          );
          final tip = vm.Vector3(0, -.015, -.026);
          for (final i in tips) {
            final base = world[i - 3];
            world[i - 2] = base + vm.Vector3(0, -.034, -.010);
            world[i - 1] = (base + tip) * .5 + vm.Vector3(0, -.025, -.010);
            world[i] = tip + vm.Vector3(.001 * (i - 12), 0, 0);
          }
          world[4] = tip;
          final engine = VrMudraCommandEngine()..setArmed(true);
          addTearDown(engine.dispose);
          var confirmations = 0;
          for (var i = 0; i < 20; i++) {
            final input = _inputFromWorld(world);
            final frame = engine.update(
              leftInput: hand == ControllerHand.left ? input : null,
              rightInput: hand == ControllerHand.right ? input : null,
              timeSeconds: i * .04,
            );
            final reading = hand == ControllerHand.left ? frame.left : frame.right;
            expect(reading.isConfirmationPinch, isTrue, reason: '$hand $tips');
            if (!tips.contains(8)) {
              expect(
                VrStandardMudraCatalog.gyanPinch.matchesSignature(reading.signature),
                isFalse,
              );
            }
            if (frame.triggeredEvent case final event?) {
              expect(event.action, VrMudraSemanticAction.confirmSelect);
              confirmations++;
            }
          }
          expect(confirmations, 1, reason: '$hand $tips');
        }
      }
    });

    test(
      'a curved index with only tucked fingertip or missing contact does not select',
      () {
        final ring = _worldHand(
          hand: ControllerHand.right,
          thumbIndexRing: true,
        );
        for (final thumbTip in [
          ring[12],
          ring[16],
          ring[20],
          ring[8] + vm.Vector3(0, 0, -0.07),
        ]) {
          final world = [...ring]..[4] = thumbTip;
          final engine = VrMudraCommandEngine()..setArmed(true, nowSeconds: 0);
          for (var frame = 0; frame < 16; frame++) {
            final state = engine.update(
              rightInput: _inputFromWorld(world),
              timeSeconds: .1 + frame * .04,
            );
            expect(
              state.chargingRule?.action,
              isNot(VrMudraSemanticAction.confirmSelect),
            );
            expect(
              state.triggeredEvent?.action,
              isNot(VrMudraSemanticAction.confirmSelect),
            );
          }
          engine.dispose();
        }
      },
    );

    test(
      'specific poses, stable ties and catalog changes resolve immediately',
      () {
        final world = _worldHand(
          hand: ControllerHand.right,
          thumbIndexRing: true,
        );
        final hand = VrMudraTopologyReader(hand: ControllerHand.right).read(
          tracked: true,
          confidence: .95,
          worldLandmarks21: world,
          landmarks21Normalized: _normFromWorld(world),
        );
        final standard = VrStandardMudraCatalog.defaults().firstWhere(
          (r) => r.id == VrStandardMudraCatalog.idGyanConfirm,
        );
        final registry = VrMudraActionRegistry(initialRules: [standard]);
        String? best() => registry.matchBestRule(left: null, right: hand)?.id;
        VrMudraRule exact(String id) => VrMudraRule(
          id: id,
          nameEs: id,
          shortLabelEs: id,
          descriptionEs: '',
          emoji: '',
          action: VrMudraSemanticAction.customCommand,
          isCustom: true,
          rightPattern: VrMudraHandPattern.fromExactSignature(
            hand.signature,
            includePalmZone: true,
          ),
          priority: standard.priority,
        );
        expect(best(), standard.id);
        registry.registerRule(exact('first'));
        registry.registerRule(exact('second'));
        expect(best(), 'first');
        registry.setRuleEnabled('first', false);
        expect(best(), 'second');
        registry.setRuleEnabled('first', true);
        expect(best(), 'first');
        registry.setHandednessSwapped(true);
        expect(best(), standard.id);
        registry.setHandednessSwapped(false);
        registry.removeRule('first');
        expect(best(), 'second');
        registry.registerRule(exact('second').copyWith(priority: 0));
        expect(best(), standard.id);
        registry.resetToDefaults();
        expect(best(), standard.id);
        registry.dispose();
      },
    );

    test(
      'Video 00:13 / 00:16 / 00:58: open & oblique semi-open palms produce ZERO false 👌 Confirmar triggers',
      () {
        final engine = VrMudraCommandEngine();
        engine.setArmed(true, nowSeconds: 0.0);

        var falseConfirms = 0;
        var falseAnyCommand = 0;

        // 120 frames (~4.8 s) mixing flat open palm + oblique thumb-near-straight-index
        for (var i = 0; i < 120; i++) {
          final w = _worldHand(
            hand: ControllerHand.right,
            thumbExt: i.isEven,
            indexExt: true,
            middleExt: true,
            ringExt: true,
            pinkyExt: i % 3 != 0,
            obliqueOpenThumbNearIndex: i % 2 == 1,
          );
          final st = engine.update(
            rightInput: _inputFromWorld(w),
            timeSeconds: 0.1 + i * 0.04,
          );
          expect(st.right.signature.index, VrDigitCurlState.extended);
          if (st.chargingRule?.action == VrMudraSemanticAction.confirmSelect) {
            falseConfirms++;
          }
          if (st.triggeredEvent != null) {
            falseAnyCommand++;
          }
        }

        expect(falseConfirms, 0);
        expect(falseAnyCommand, 0);
      },
    );

    test(
      'Video 00:43-00:58: Padacara Finger-Walk stays continuous even when 1D MediaPipe flips Left <-> Right mid-stride',
      () {
        final engine = VrMudraCommandEngine();
        engine.setArmed(true, nowSeconds: 0.0);

        var movingFrames = 0;
        var peakIntensity = 0.0;
        var maxSteps = 0;

        for (var i = 0; i < 24; i++) {
          final wave = (i.isEven ? 1.0 : -1.0) * 0.028;
          // Reproduce exact video bug: MediaPipe flips the SAME single visible
          // hand between Right (D) and Left (I) every 3 frames!
          final flippedToRight = (i ~/ 3).isEven;
          final side = flippedToRight
              ? ControllerHand.right
              : ControllerHand.left;
          final w = _worldHand(
            hand: side,
            indexExt: true,
            middleExt: true,
            indexTipOffset: vm.Vector3(0.0, wave, 0.0),
            middleTipOffset: vm.Vector3(0.0, -wave, 0.0),
          );
          final handInput = _inputFromWorld(w, palmOrigin: vm.Vector3(0.5, 0.55, 0.0));
          final st = engine.update(
            leftInput: flippedToRight ? null : handInput,
            rightInput: flippedToRight ? handInput : null,
            timeSeconds: 0.1 + i * 0.04,
          );
          if (st.walk.isMoving) movingFrames++;
          if (st.walk.intensity > peakIntensity) peakIntensity = st.walk.intensity;
          if (st.walk.stepCount > maxSteps) maxSteps = st.walk.stepCount;
          // Walking in ✌️ must NEVER misfire Confirm or any discrete command.
          expect(st.triggeredEvent, isNull);
        }

        expect(movingFrames, greaterThanOrEqualTo(16));
        expect(peakIntensity, greaterThan(0.30));
        expect(maxSteps, greaterThanOrEqualTo(4));
      },
    );

    test(
      'Full 6-Core 1D vMudra End-to-End Session Bench achieves 6/6 recall with 0 cross-triggers',
      () {
        final engine = VrMudraCommandEngine();
        var t = 0.0;

        // 0. Arm via 🙌 Dhyana (both open hands close for ~0.55 s)
        for (var i = 0; i < 18; i++) {
          t += 0.04;
          final l = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.left,
              thumbExt: true,
              indexExt: true,
              middleExt: true,
              ringExt: true,
              pinkyExt: true,
            ),
            palmOrigin: vm.Vector3(0.46, 0.52, 0.0),
            headRel: vm.Vector3(-0.04, -0.02, -0.45),
          );
          final r = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.right,
              thumbExt: true,
              indexExt: true,
              middleExt: true,
              ringExt: true,
              pinkyExt: true,
            ),
            palmOrigin: vm.Vector3(0.54, 0.50, 0.0),
            headRel: vm.Vector3(0.04, 0.02, -0.45),
          );
          engine.update(leftInput: l, rightInput: r, timeSeconds: t);
        }
        expect(engine.latestState.isArmed, isTrue);

        // Brief neutral separation
        for (var i = 0; i < 8; i++) {
          t += 0.04;
          engine.update(timeSeconds: t);
        }

        // 1. ✌️ Padacara Finger-Walk (single right hand!) + 0 misfires
        var walked = false;
        for (var i = 0; i < 16; i++) {
          t += 0.04;
          final wave = (i.isEven ? 1.0 : -1.0) * 0.026;
          final r = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.right,
              indexExt: true,
              middleExt: true,
              indexTipOffset: vm.Vector3(0.0, wave, 0.0),
              middleTipOffset: vm.Vector3(0.0, -wave, 0.0),
            ),
          );
          final st = engine.update(rightInput: r, timeSeconds: t);
          if (st.walk.isMoving) walked = true;
          expect(st.triggeredEvent, isNull);
        }
        expect(walked, isTrue);

        // Brief neutral reset between rituals
        void pauseHands() {
          for (var i = 0; i < 9; i++) {
            t += 0.04;
            engine.update(timeSeconds: t);
          }
        }

        pauseHands();

        // 2. 👌🌀 Chakra-Turn 360° (left curved OK ring + right hand sweep)
        var turned = false;
        for (var i = 0; i < 14; i++) {
          t += 0.04;
          final l = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.left,
              thumbIndexRing: true,
              middleExt: true,
              ringExt: true,
              pinkyExt: true,
            ),
            palmOrigin: vm.Vector3(0.26, 0.55, 0.0),
          );
          final r = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.right,
              thumbExt: true,
              indexExt: true,
              middleExt: true,
              ringExt: true,
              pinkyExt: true,
            ),
            palmOrigin: vm.Vector3(0.60 + i * 0.018, 0.54, 0.0),
          );
          final st = engine.update(leftInput: l, rightInput: r, timeSeconds: t);
          if (st.worldTurn.isTurning) turned = true;
          expect(st.triggeredEvent, isNull);
        }
        expect(turned, isTrue);
        pauseHands();

        // 3. 👌 Gyan Confirm (real curved OK ring on 1 hand)
        VrMudraCommandEvent? gyanEvent;
        for (var i = 0; i < 16; i++) {
          t += 0.04;
          final r = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.right,
              thumbIndexRing: true,
              middleExt: true,
              ringExt: true,
              pinkyExt: true,
            ),
          );
          final st = engine.update(rightInput: r, timeSeconds: t);
          gyanEvent ??= st.triggeredEvent;
        }
        expect(gyanEvent?.action, VrMudraSemanticAction.confirmSelect);
        pauseHands();

        // 4. 👍 Shikhara Jump (Thumb up, 4 fingers folded)
        VrMudraCommandEvent? jumpEvent;
        for (var i = 0; i < 16; i++) {
          t += 0.04;
          final r = _inputFromWorld(
            _worldHand(hand: ControllerHand.right, thumbExt: true),
          );
          final st = engine.update(rightInput: r, timeSeconds: t);
          jumpEvent ??= st.triggeredEvent;
        }
        expect(jumpEvent?.action, VrMudraSemanticAction.jump);
        pauseHands();

        // 5. 🤟 Agni Menu (Index + Pinky horns, thumb folded!)
        VrMudraCommandEvent? menuEvent;
        for (var i = 0; i < 20; i++) {
          t += 0.04;
          final r = _inputFromWorld(
            _worldHand(
              hand: ControllerHand.right,
              indexExt: true,
              pinkyExt: true,
            ),
          );
          final st = engine.update(rightInput: r, timeSeconds: t);
          menuEvent ??= st.triggeredEvent;
        }
        expect(menuEvent?.action, VrMudraSemanticAction.toggleMenu);
        pauseHands();

        // 6. ✊✊ Vajra Back/Exit (both fists closed)
        VrMudraCommandEvent? backEvent;
        for (var i = 0; i < 25; i++) {
          t += 0.04;
          final l = _inputFromWorld(
            _worldHand(hand: ControllerHand.left),
            palmOrigin: vm.Vector3(0.32, 0.55, 0.0),
          );
          final r = _inputFromWorld(
            _worldHand(hand: ControllerHand.right),
            palmOrigin: vm.Vector3(0.68, 0.55, 0.0),
          );
          final st = engine.update(leftInput: l, rightInput: r, timeSeconds: t);
          backEvent ??= st.triggeredEvent;
        }
        expect(backEvent?.action, VrMudraSemanticAction.backExit);
      },
    );
  });
}
