import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

VrCompactMudraSample _right(
  VrVMudraCameraRole role, {
  bool pinch = false,
  double confidence = .9,
}) => VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: role,
  confidence: confidence,
  thumbCurl: .44,
  indexCurl: .50,
  middleCurl: .08,
  ringCurl: .08,
  pinkyCurl: .1,
  thumbContact: pinch
      ? VrThumbContactChannel.indexTip
      : VrThumbContactChannel.none,
);

VrMudraHandInput _rightInput(int stamp) => VrMudraHandInput(
  tracked: false,
  confidence: .9,
  remoteObservations: [_right(VrVMudraCameraRole.joystickUpward, pinch: true)],
  captureTimestampMicros: stamp,
);

void main() {
  test('middle camera can change or leave without renewing a hold', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    // Faro and visor mark the two fixed acquisition times. A third source
    // can override an obscured thumb between those times.
    VrMudraFrameState read(double time, bool? pinch) => engine.update(
      timeSeconds: time,
      rightInput: VrMudraHandInput(
        tracked: false,
        confidence: .9,
        captureTimestampMicros: 1000000,
        holdCaptureTimestampMicros: 970000,
        remoteObservations: [
          _right(VrVMudraCameraRole.visorUltraWide, confidence: .32),
          if (pinch != null)
            _right(VrVMudraCameraRole.joystickUpward, pinch: pinch),
          _right(VrVMudraCameraRole.desktopFaro, confidence: .32),
        ],
      ),
    );
    final first = read(0, true);
    expect(first.right.signature.thumbContact, VrThumbContactChannel.indexTip);
    expect(first.activeCameras, hasLength(3));
    // Re-decoding the same packet must leave the reading and classifier alone.
    expect(read(.01, true), same(first));
    final released = read(.02, false);
    expect(released.right.signature.thumbContact, VrThumbContactChannel.none);
    expect(released.rightMlpPrediction, isNot(same(first.rightMlpPrediction)));
    final restored = read(.03, true);
    expect(
      restored.right.signature.thumbContact,
      VrThumbContactChannel.indexTip,
    );
    final lost = read(.04, null);
    expect(lost.activeCameras, hasLength(2));
    expect(lost.right.signature.thumbContact, VrThumbContactChannel.none);
    expect(
      read(.05, true).right.signature.thumbContact,
      VrThumbContactChannel.indexTip,
    );
    for (var i = 6; i < 80; i++) {
      final frame = read(i * .01, i.isEven ? null : true);
      expect(frame.triggeredEvent, isNull);
      expect(frame.chargingProgress, 0);
      if (i > 26) expect(frame.right.isTracked, isFalse);
    }
  });

  test('idle ticks are silent and a missing hand is published once', () {
    final engine = VrMudraCommandEngine();
    addTearDown(engine.dispose);
    var notifications = 0;
    engine.stateNotifier.addListener(() => notifications++);
    for (var i = 0; i < 1200; i++) {
      engine.update(timeSeconds: i / 120);
    }
    expect(notifications, 0);
    for (var i = 0; i < 1200; i++) {
      engine.update(
        timeSeconds: 10 + i / 120,
        rightInput: _rightInput(1000000 + (i ~/ 4) * 33333),
      );
    }
    expect(notifications, 300);
    for (var i = 0; i < 120; i++) {
      engine.update(timeSeconds: 20 + i / 120);
    }
    expect(notifications, 301);
    expect(engine.latestState.hasAnyTrackedHand, isFalse);
    expect(engine.latestState.rightMlpPrediction.evaluated, isFalse);
    engine.update(timeSeconds: 21, rightInput: _rightInput(13000000));
    expect(engine.latestState.right.isTracked, isTrue);
    expect(notifications, 302);
  });

  test(
    'commit and clearing its pulse publish separately and retain banner',
    () {
      final engine = VrMudraCommandEngine()..setArmed(true, nowSeconds: 0);
      addTearDown(engine.dispose);
      final published = <VrMudraFrameState>[];
      engine.stateNotifier.addListener(() => published.add(engine.latestState));
      for (var i = 0; i <= 56; i++) {
        engine.update(
          timeSeconds: i / 120,
          rightInput: _rightInput(1000000 + (i ~/ 12) * 100000),
        );
      }
      final commit = published.singleWhere((s) => s.triggeredEvent != null);
      expect(
        commit.triggeredEvent!.action,
        VrMudraSemanticAction.confirmSelect,
      );
      expect(published.last.triggeredEvent, isNull);
      expect(published.last.lastTriggeredBanner, commit.lastTriggeredBanner);
      expect(published.last.lastTriggeredTimestampSeconds, closeTo(.4, .001));
      expect(engine.latestState.gate.justToggled, isFalse);
    },
  );

  test('walking decay and the final stop are delivered without new hands', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    for (var i = 0; i < 14; i++) {
      engine.update(
        timeSeconds: i * .04,
        leftInput: VrMudraHandInput(
          tracked: false,
          confidence: .9,
          captureTimestampMicros: i * 40000,
          remoteObservations: [
            VrCompactMudraSample(
              hand: ControllerHand.left,
              cameraRole: VrVMudraCameraRole.joystickUpward,
              confidence: .92,
              thumbCurl: .55,
              indexCurl: .15,
              middleCurl: .18,
              ringCurl: .88,
              pinkyCurl: .90,
              indexMiddlePhaseY: i.isEven ? .34 : -.34,
            ),
          ],
        ),
      );
    }
    final initial = engine.latestState.walk;
    expect(initial.isMoving, isTrue);
    final published = <VrMudraWalkUpdate>[];
    engine.stateNotifier.addListener(
      () => published.add(engine.latestState.walk),
    );
    for (var i = 14; i < 60; i++) {
      engine.update(timeSeconds: i * .04);
    }
    expect(published.first.intensity, lessThan(initial.intensity));
    expect(published.last.isMoving, isFalse);
    expect(published.last.forwardY, 0);
    final count = published.length;
    engine.update(timeSeconds: 2.5);
    expect(published, hasLength(count));
  });
}
