import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

const ok = VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: VrEMudraCameraRole.joystickUpward,
  confidence: .90,
  thumbCurl: .44,
  indexCurl: .50,
  middleCurl: .08,
  ringCurl: .08,
  pinkyCurl: .1,
  thumbContact: VrThumbContactChannel.indexTip,
);

VrMudraHandInput sample(VrCompactMudraSample pose, int? stamp) =>
    VrMudraHandInput(
      tracked: false,
      confidence: pose.confidence,
      remoteObservations: [pose],
      captureTimestampMicros: stamp,
    );

VrCompactMudraSample pose(ControllerHand hand, {required bool closed}) {
  final curl = closed ? .95 : .05;
  return VrCompactMudraSample(
    hand: hand,
    cameraRole: VrEMudraCameraRole.joystickUpward,
    confidence: .95,
    thumbCurl: curl,
    indexCurl: curl,
    middleCurl: curl,
    ringCurl: curl,
    pinkyCurl: curl,
  );
}

void main() {
  test(
    'one compact OK capture, prediction, and reordered samples cannot confirm',
    () {
      for (final stamp in <int?>[null, 1000000, -1]) {
        final engine = VrMudraCommandEngine()..setArmed(true);
        for (var frame = 0; frame < 100; frame++) {
          final state = engine.update(
            rightInput: sample(
              ok,
              stamp == 1000000 && frame.isOdd ? 900000 : stamp,
            ),
            timeSeconds: frame / 120,
          );
          expect(state.triggeredEvent, isNull);
          expect(state.chargingProgress, 0);
        }
        expect(engine.latestState.right.isTracked, isFalse);
        engine.dispose();
      }
    },
  );

  test(
    'OK hold duration follows distinct 10 Hz captures on a 120 Hz display',
    () {
      final engine = VrMudraCommandEngine()..setArmed(true);
      addTearDown(engine.dispose);
      final events = <int>[];
      for (var tick = 0; tick <= 72; tick++) {
        final state = engine.update(
          rightInput: sample(ok, 5000000 + (tick ~/ 12) * 100000),
          timeSeconds: tick / 120,
        );
        if (state.triggeredEvent != null) {
          expect(
            state.triggeredEvent!.action,
            VrMudraSemanticAction.confirmSelect,
          );
          events.add(tick);
        }
      }
      expect(events, [48]);
    },
  );

  test('fresh open palm from Faro cannot renew a frozen joystick OK', () {
    const open = VrCompactMudraSample(
      hand: ControllerHand.right,
      cameraRole: VrEMudraCameraRole.desktopFaro,
      confidence: .40,
      thumbCurl: .05,
      indexCurl: .05,
      middleCurl: .05,
      ringCurl: .05,
      pinkyCurl: .05,
    );
    for (final frozen in [true, false]) {
      final engine = VrMudraCommandEngine()..setArmed(true);
      addTearDown(engine.dispose);
      final events = <VrMudraSemanticAction>[];
      for (var tick = 0; tick < 90; tick++) {
        final newest = tick * 10000;
        final oldest = frozen ? 0 : (tick ~/ 7) * 70000;
        final state = engine.update(
          rightInput: VrMudraHandInput(
            tracked: false,
            confidence: .9,
            remoteObservations: const [open, ok],
            captureTimestampMicros: newest,
            holdCaptureTimestampMicros: oldest,
          ),
          timeSeconds: newest / 1000000,
        );
        expect(state.right.isTracked, isTrue);
        if (frozen) expect(state.chargingProgress, 0);
        if (state.triggeredEvent != null) {
          events.add(state.triggeredEvent!.action);
        }
      }
      expect(events, frozen ? isEmpty : [VrMudraSemanticAction.confirmSelect]);
    }
  });

  test(
    'predicted finger evidence grants no hold even when the visual pose is fresh',
    () {
      final engine = VrMudraCommandEngine()..setArmed(true);
      addTearDown(engine.dispose);
      for (var i = 0; i < 30; i++) {
        final state = engine.update(
          rightInput: VrMudraHandInput(
            tracked: false,
            confidence: .9,
            remoteObservations: const [ok],
            captureTimestampMicros: i * 50000,
            holdCaptureTimestampMicros: -1,
          ),
          timeSeconds: i * .05,
        );
        expect(state.right.isTracked, isTrue);
        expect(state.triggeredEvent, isNull);
        expect(state.chargingProgress, 0);
      }
    },
  );

  test('a long gap between two captures does not complete a partial hold', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    for (final ms in [0, 100, 200, 300, 1500]) {
      final state = engine.update(
        rightInput: sample(ok, 5000000 + ms * 1000),
        timeSeconds: ms / 1000,
      );
      expect(state.triggeredEvent, isNull);
    }
    expect(engine.latestState.chargingProgress, 0);
  });

  test('Dhyana and Vajra wait for both hands across asynchronous captures', () {
    for (final closed in [false, true]) {
      final engine = VrMudraCommandEngine()..setArmed(closed);
      final left = pose(ControllerHand.left, closed: closed);
      final right = pose(ControllerHand.right, closed: closed);
      var toggles = 0, commands = 0;
      for (var tick = 0; tick <= 250; tick++) {
        final leftStamp = (tick ~/ 6) * 60000;
        // First second: freeze left, right keeps streaming. Then left and
        // right update on alternating 60/90 ms intervals.
        final rightStamp = (tick ~/ 9) * 90000;
        final state = engine.update(
          leftInput: sample(left, tick < 100 ? 0 : leftStamp),
          rightInput: sample(right, rightStamp),
          timeSeconds: tick / 100,
        );
        if (state.gate.justToggled) toggles++;
        if (state.triggeredEvent != null) {
          expect(state.triggeredEvent!.action, VrMudraSemanticAction.backExit);
          commands++;
        }
        if (tick < 100) {
          expect(toggles, 0);
          expect(commands, 0);
        }
      }
      expect(toggles, closed ? 0 : 1);
      expect(commands, closed ? 1 : 0);
      engine.dispose();
    }
  });

  test('a matching frozen hand cannot borrow time from the other hand', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    final leftFist = pose(ControllerHand.left, closed: true);
    for (var i = 0; i < 20; i++) {
      final state = engine.update(
        leftInput: sample(leftFist, i * 50000),
        rightInput: sample(ok, 0),
        timeSeconds: i * .05,
      );
      expect(state.triggeredEvent, isNull);
      expect(state.chargingProgress, 0);
    }
  });

  test('a new scene clock and explicit reset drop previous rule cooldowns', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    void verifyWindow(double start) {
      final events = <double>[];
      for (var frame = 0; frame < 15; frame++) {
        final now = start + frame * .04;
        final state = engine.update(
          rightInput: sample(ok, (now * 1000000).round()),
          timeSeconds: now,
        );
        if (state.triggeredEvent != null) events.add(now - start);
      }
      expect(events, hasLength(1));
      expect(events.single, closeTo(.4, .001));
    }

    verifyWindow(120);
    verifyWindow(0);
    engine.reset();
    expect(engine.latestState.isArmed, engine.armedNotifier.value);
    verifyWindow(0);
  });

  test('a joystick and Faro do not report an active visor camera', () {
    final topology = VrMudraTrackingTopology.fromCameras({
      VrEMudraCameraRole.joystickUpward,
      VrEMudraCameraRole.desktopFaro,
    });
    expect(topology, VrMudraTrackingTopology.joystickAndDesktop);
    expect(topology.isMultiView, isTrue);
    expect(topology.shortTag, '2D');
  });
}
