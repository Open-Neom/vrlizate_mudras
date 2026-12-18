import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

const ok = VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: VrVMudraCameraRole.joystickUpward,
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
    cameraRole: VrVMudraCameraRole.joystickUpward,
    confidence: .95,
    thumbCurl: curl,
    indexCurl: curl,
    middleCurl: curl,
    ringCurl: curl,
    pinkyCurl: curl,
  );
}

void main() {
  test('Gyan keeps one hold across fingertip changes on either hand', () {
    const contacts = [
      VrThumbContactChannel.indexTip,
      VrThumbContactChannel.middleTip,
      VrThumbContactChannel.ringTip,
      VrThumbContactChannel.littleTip,
    ];
    for (final hand in ControllerHand.values) {
      final engine = VrMudraCommandEngine()..setArmed(true);
      addTearDown(engine.dispose);
      final events = <int>[];
      for (var i = 0; i < 100; i++) {
        final contact = contacts[(i ~/ 4) % contacts.length];
        final input = sample(
          VrCompactMudraSample(
            hand: hand,
            cameraRole: VrVMudraCameraRole.joystickUpward,
            confidence: .95,
            thumbCurl: .44,
            indexCurl: .50,
            middleCurl: .50,
            ringCurl: .50,
            pinkyCurl: .50,
            thumbContact: contact,
          ),
          i * 40000,
        );
        final frame = engine.update(
          leftInput: hand == ControllerHand.left ? input : null,
          rightInput: hand == ControllerHand.right ? input : null,
          timeSeconds: i * .04,
        );
        final reading = hand == ControllerHand.left ? frame.left : frame.right;
        expect(reading.isConfirmationPinch, isTrue);
        expect(reading.signature.thumbContact, contact);
        if (frame.triggeredEvent case final event?) {
          expect(event.action, VrMudraSemanticAction.confirmSelect);
          events.add(i);
        }
      }
      expect(events, [10]);
    }
  });

  test('a slow change of finger does not release a continuous pinch', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    var events = 0;
    for (var i = 0; i < 90; i++) {
      final next = VrCompactMudraSample(
        hand: ControllerHand.right,
        cameraRole: VrVMudraCameraRole.joystickUpward,
        confidence: .95,
        thumbCurl: .44,
        indexCurl: .1,
        middleCurl: i < 55 ? .2 : .5,
        ringCurl: .1,
        pinkyCurl: .1,
        thumbContact: VrThumbContactChannel.middleTip,
      );
      final frame = engine.update(
        rightInput: sample(i < 40 ? ok : next, i * 40000),
        timeSeconds: i * .04,
      );
      if (frame.triggeredEvent != null) events++;
    }
    expect(events, 1);
    expect(engine.latestState.right.isConfirmationPinch, isTrue);
  });

  test('opposite-hand observations cannot supply a missing pinch', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    for (var i = 0; i < 20; i++) {
      final frame = engine.update(
        leftInput: sample(ok, i * 40000),
        timeSeconds: i * .04,
      );
      expect(frame.left.isConfirmationPinch, isFalse);
      expect(frame.triggeredEvent, isNull);
    }
  });

  test('straight tips, closed fists and palm contacts cannot confirm', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    for (final curl in [.05, .70, .95, .50]) {
      for (final contact in VrThumbContactChannel.values) {
        if (curl == .50 &&
            contact != VrThumbContactChannel.none &&
            contact != VrThumbContactChannel.palmCenter) {
          continue;
        }
        engine.reset();
        final posture = VrCompactMudraSample(
          hand: ControllerHand.right,
          cameraRole: VrVMudraCameraRole.desktopFaro,
          confidence: .95,
          thumbCurl: curl,
          indexCurl: curl,
          middleCurl: curl,
          ringCurl: curl,
          pinkyCurl: curl,
          thumbContact: contact,
        );
        for (var i = 0; i < 20; i++) {
          final frame = engine.update(
            rightInput: sample(posture, i * 40000),
            timeSeconds: i * .04,
          );
          expect(frame.right.isConfirmationPinch, isFalse);
          expect(frame.triggeredEvent, isNull);
        }
      }
    }
  });

  test('reuses one classification per optical reading and refreshes late evidence', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    VrMudraHandInput input(int latest, int shared) => VrMudraHandInput(
      tracked: false,
      confidence: ok.confidence,
      remoteObservations: const [ok],
      captureTimestampMicros: latest,
      holdCaptureTimestampMicros: shared,
    );
    final first = engine.update(rightInput: input(1000000, 990000), timeSeconds: 0);
    final repeated = engine.update(rightInput: input(1000000, 990000), timeSeconds: .008);
    expect(first.rightMlpPrediction.evaluated, isTrue);
    expect(repeated.rightMlpPrediction, same(first.rightMlpPrediction));
    final converged = engine.update(rightInput: input(1000000, 1000000), timeSeconds: .016);
    expect(converged.rightMlpPrediction, isNot(same(first.rightMlpPrediction)));
    final fresh = engine.update(rightInput: input(1033000, 1033000), timeSeconds: .034);
    expect(fresh.rightMlpPrediction, isNot(same(converged.rightMlpPrediction)));
    final stale = engine.update(rightInput: input(1033000, 1033000), timeSeconds: .6);
    expect(stale.rightMlpPrediction.evaluated, isFalse);
    expect(engine.update(timeSeconds: .62).rightMlpPrediction.evaluated, isFalse);
  });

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
      cameraRole: VrVMudraCameraRole.desktopFaro,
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

  test('a long pinch fires once until released, even across brief noise', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    final open = pose(ControllerHand.right, closed: false);
    final events = <int>[];
    for (var i = 0; i < 150; i++) {
      final released = i >= 100 && i < 115;
      final frame = engine.update(
        rightInput: i >= 40 && i < 44
            ? null
            : sample(released || i == 70 ? open : ok, i * 40000),
        timeSeconds: i * .04,
      );
      if (frame.triggeredEvent != null) events.add(i);
      if (i >= 15 && i < 100) expect(frame.chargingProgress, 0);
    }
    expect(events, hasLength(2));
    expect(events.first, lessThan(15));
    expect(events.last, greaterThanOrEqualTo(115));
  });

  test('a different command can follow a pinch without a neutral pose', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    final left = pose(ControllerHand.left, closed: true);
    final right = pose(ControllerHand.right, closed: true);
    final events = <VrMudraSemanticAction>[];
    for (var i = 0; i < 130; i++) {
      final fists = i >= 15;
      final frame = engine.update(
        leftInput: fists ? sample(left, i * 40000) : null,
        rightInput: sample(fists ? right : ok, i * 40000),
        timeSeconds: i * .04,
      );
      final event = frame.triggeredEvent;
      if (event != null) events.add(event.action);
    }
    expect(events, [
      VrMudraSemanticAction.confirmSelect,
      VrMudraSemanticAction.backExit,
    ]);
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
      VrVMudraCameraRole.joystickUpward,
      VrVMudraCameraRole.desktopFaro,
    });
    expect(topology, VrMudraTrackingTopology.joystickAndDesktop);
    expect(topology.isMultiView, isTrue);
    expect(topology.shortTag, '2D');
  });
}
