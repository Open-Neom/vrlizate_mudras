import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

VrMudraHandInput _compactInput(
  VrCompactMudraSample sample,
  int stampMicros,
) => VrMudraHandInput(
  tracked: false,
  confidence: sample.confidence,
  remoteObservations: <VrCompactMudraSample>[sample],
  captureTimestampMicros: stampMicros,
);

VrCompactMudraSample _openPalm(
  ControllerHand hand, {
  double palmX = 0.50,
  double palmY = 0.50,
  double jitter = 0.0,
}) => VrCompactMudraSample(
  hand: hand,
  cameraRole: VrVMudraCameraRole.joystickUpward,
  confidence: 0.94,
  thumbCurl: (0.06 + jitter).clamp(0.0, 1.0),
  indexCurl: (0.05 + jitter).clamp(0.0, 1.0),
  middleCurl: (0.05 + jitter).clamp(0.0, 1.0),
  ringCurl: (0.06 + jitter).clamp(0.0, 1.0),
  pinkyCurl: (0.07 + jitter).clamp(0.0, 1.0),
  palmX: palmX,
  palmY: palmY,
  palmDepthMeters: 0.45,
);

VrCompactMudraSample _gyanOk(ControllerHand hand, {double jitter = 0.0}) =>
    VrCompactMudraSample(
      hand: hand,
      cameraRole: VrVMudraCameraRole.joystickUpward,
      confidence: 0.95,
      thumbCurl: (0.44 + jitter).clamp(0.0, 1.0),
      indexCurl: (0.50 + jitter).clamp(0.0, 1.0),
      middleCurl: (0.08 + jitter).clamp(0.0, 1.0),
      ringCurl: (0.08 + jitter).clamp(0.0, 1.0),
      pinkyCurl: (0.10 + jitter).clamp(0.0, 1.0),
      thumbContact: VrThumbContactChannel.indexTip,
      palmX: 0.55,
      palmY: 0.48,
      palmDepthMeters: 0.45,
    );

void main() {
  group('VrMudraSamplingPolicy.settledWindow', () {
    test('skips classification completely while hand is continuously moving', () {
      final engine = VrMudraCommandEngine(
        samplingPolicy: VrMudraSamplingPolicy.settledWindow,
      )..setArmed(true);
      addTearDown(engine.dispose);

      // 60 frames (2.4 s at 25 Hz) of continuously changing finger curls.
      for (var i = 0; i < 60; i++) {
        final phase = (i % 10) / 9.0; // moves 0.11+ per step -> never settles
        final moving = VrCompactMudraSample(
          hand: ControllerHand.right,
          cameraRole: VrVMudraCameraRole.joystickUpward,
          confidence: 0.92,
          thumbCurl: phase,
          indexCurl: 1.0 - phase,
          middleCurl: phase * 0.8,
          ringCurl: (1.0 - phase) * 0.7,
          pinkyCurl: phase * 0.6,
        );
        final state = engine.update(
          rightInput: _compactInput(moving, 1000000 + i * 40000),
          timeSeconds: i * 0.04,
        );
        expect(state.triggeredEvent, isNull);
      }

      expect(engine.totalInputFrames, 60);
      expect(engine.classifiedSamples, 0);
      expect(
        engine.skippedWindowFrames + engine.skippedSettlingFrames,
        60,
      );
    });

    test(
      'classifies a settled pose once, reuses it across unchanged samples, and skips MLP while disarmed',
      () {
        final engine = VrMudraCommandEngine(
          samplingPolicy: VrMudraSamplingPolicy.settledWindow,
        );
        addTearDown(engine.dispose);

        var notifications = 0;
        engine.stateNotifier.addListener(() => notifications++);

        // 100 frames (4.0 s at 25 Hz) of holding the same relaxed palm with minor sensor jitter.
        for (var i = 0; i < 100; i++) {
          final jitter = i.isEven ? 0.015 : -0.015;
          engine.update(
            rightInput: _compactInput(
              _openPalm(ControllerHand.right, jitter: jitter),
              1000000 + i * 40000,
            ),
            timeSeconds: i * 0.04,
          );
        }

        expect(engine.totalInputFrames, 100);
        // Classified ONCE after settling — all remaining frames skipped or reused!
        expect(engine.classifiedSamples, 1);
        expect(engine.skippedUnchangedSamples, greaterThanOrEqualTo(5));
        expect(engine.skippedWindowFrames, greaterThan(70));
        // While disarmed, MLP neural classifier is never invoked!
        expect(engine.latestState.rightMlpPrediction.evaluated, isFalse);
        // Only a single HUD state publish instead of 100 per-frame rebuilds!
        expect(notifications, lessThanOrEqualTo(2));
      },
    );

    test(
      'detects a differentiated settled pose after a transition and fires Gyan once without re-classifying during hold',
      () {
        final engine = VrMudraCommandEngine(
          samplingPolicy: VrMudraSamplingPolicy.settledWindow,
        )..setArmed(true);
        addTearDown(engine.dispose);

        final events = <VrMudraCommandEvent>[];
        var tick = 0;

        void step(VrCompactMudraSample sample) {
          final state = engine.update(
            rightInput: _compactInput(sample, 1000000 + tick * 40000),
            timeSeconds: tick * 0.04,
          );
          if (state.triggeredEvent != null) {
            events.add(state.triggeredEvent!);
          }
          tick++;
        }

        // 1. Settle in open palm for 1.6 s -> classifies ONCE (resting palm).
        for (var i = 0; i < 40; i++) {
          step(_openPalm(ControllerHand.right));
        }
        expect(engine.classifiedSamples, 1);
        expect(events, isEmpty);

        // 2. Actively move fingers for 0.6 s -> ZERO new classifications mid-motion.
        for (var i = 0; i < 15; i++) {
          final t = (i % 5) / 4.0;
          step(
            VrCompactMudraSample(
              hand: ControllerHand.right,
              cameraRole: VrVMudraCameraRole.joystickUpward,
              confidence: 0.92,
              thumbCurl: 0.1 + t * 0.6,
              indexCurl: 0.1 + (1 - t) * 0.6,
              middleCurl: 0.2 + t * 0.4,
              ringCurl: 0.1,
              pinkyCurl: 0.1,
            ),
          );
        }
        expect(engine.classifiedSamples, 1);
        expect(events, isEmpty);

        // 3. Position into Gyan OK and hold steady for 2.0 s -> classifies ONCE
        //    more for the new differentiated pose and fires Confirm exactly once!
        for (var i = 0; i < 50; i++) {
          step(_gyanOk(ControllerHand.right, jitter: i.isEven ? 0.01 : -0.01));
        }
        expect(engine.classifiedSamples, 2);
        expect(events, hasLength(1));
        expect(events.single.action, VrMudraSemanticAction.confirmSelect);
        expect(engine.skippedUnchangedSamples, greaterThan(4));
      },
    );

    test(
      'Dhyana stacked-hands gate arms reliably across wide standby windows with minimal classifications',
      () {
        final engine = VrMudraCommandEngine(
          samplingPolicy: VrMudraSamplingPolicy.settledWindow,
        );
        addTearDown(engine.dispose);
        expect(engine.latestState.isArmed, isFalse);

        // Hold both open palms neatly stacked for 2.2 s (55 frames at 25 Hz).
        for (var i = 0; i < 55; i++) {
          engine.update(
            leftInput: _compactInput(
              _openPalm(ControllerHand.left, palmX: 0.50, palmY: 0.48),
              1000000 + i * 40000,
            ),
            rightInput: _compactInput(
              _openPalm(ControllerHand.right, palmX: 0.51, palmY: 0.55),
              1000000 + i * 40000,
            ),
            timeSeconds: i * 0.04,
          );
        }

        expect(engine.latestState.isArmed, isTrue);
        // Only 1 classification per hand to arm + at most 1 re-check after arming!
        expect(engine.classifiedSamples, lessThanOrEqualTo(4));
        expect(engine.totalInputFrames, 110);
      },
    );

    test(
      'Padacara Finger-Walk switches to responsive locomotion once stance settles',
      () {
        final engine = VrMudraCommandEngine(
          samplingPolicy: VrMudraSamplingPolicy.settledWindow,
        )..setArmed(true);
        addTearDown(engine.dispose);

        // 1. Settle in left finger-walk stance (index+middle extended, ring+pinky folded).
        for (var i = 0; i < 16; i++) {
          engine.update(
            leftInput: _compactInput(
              const VrCompactMudraSample(
                hand: ControllerHand.left,
                cameraRole: VrVMudraCameraRole.joystickUpward,
                confidence: 0.94,
                thumbCurl: 0.55,
                indexCurl: 0.14,
                middleCurl: 0.16,
                ringCurl: 0.88,
                pinkyCurl: 0.90,
                indexMiddlePhaseY: 0.02,
              ),
              1000000 + i * 40000,
            ),
            timeSeconds: i * 0.04,
          );
        }
        expect(engine.latestState.walk.stanceReady, isTrue);

        // 2. Alternate index & middle fingers -> bypasses spaced window cleanly!
        var moved = false;
        for (var i = 16; i < 32; i++) {
          final state = engine.update(
            leftInput: _compactInput(
              VrCompactMudraSample(
                hand: ControllerHand.left,
                cameraRole: VrVMudraCameraRole.joystickUpward,
                confidence: 0.94,
                thumbCurl: 0.55,
                indexCurl: 0.14,
                middleCurl: 0.16,
                ringCurl: 0.88,
                pinkyCurl: 0.90,
                indexMiddlePhaseY: i.isEven ? 0.34 : -0.34,
              ),
              1000000 + i * 40000,
            ),
            timeSeconds: i * 0.04,
          );
          if (state.walk.isMoving) moved = true;
        }
        expect(moved, isTrue);
      },
    );

    test('fingerprint extracts isotropic 21-pt landmarks and separates distinct poses', () {
      List<vm.Vector3> makeHand({required bool curled}) {
        final pts = List<vm.Vector3>.generate(21, (_) => vm.Vector3.zero());
        pts[0] = vm.Vector3(0, 0, 0); // wrist
        pts[9] = vm.Vector3(0, 0.09, 0); // middle MCP -> scale = 0.09m
        final ext = curled ? 0.07 : 0.18;
        pts[4] = vm.Vector3(-0.04, ext * 0.7, 0);
        pts[8] = vm.Vector3(-0.02, ext, 0);
        pts[12] = vm.Vector3(0.0, ext, 0);
        pts[16] = vm.Vector3(0.02, ext, 0);
        pts[20] = vm.Vector3(0.04, ext * 0.9, 0);
        return pts;
      }

      final openFp = VrMudraPoseFingerprint.fromInput(
        VrMudraHandInput(
          tracked: true,
          confidence: 0.95,
          worldLandmarks21: makeHand(curled: false),
        ),
        const <VrCompactMudraSample>[],
      )!;
      final openSlightlyJittered = VrMudraPoseFingerprint.fromInput(
        VrMudraHandInput(
          tracked: true,
          confidence: 0.95,
          worldLandmarks21: makeHand(curled: false)
            ..[8] = vm.Vector3(-0.02, 0.182, 0),
        ),
        const <VrCompactMudraSample>[],
      )!;
      final fistFp = VrMudraPoseFingerprint.fromInput(
        VrMudraHandInput(
          tracked: true,
          confidence: 0.95,
          worldLandmarks21: makeHand(curled: true),
        ),
        const <VrCompactMudraSample>[],
      )!;

      expect(openFp.distanceTo(openSlightlyJittered), lessThan(0.03));
      expect(openFp.distanceTo(fistFp), greaterThan(0.40));
    });
  });
}
