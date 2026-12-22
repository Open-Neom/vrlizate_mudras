import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

const _pinch = VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: VrVMudraCameraRole.joystickUpward,
  confidence: .95,
  thumbCurl: .44,
  indexCurl: .5,
  middleCurl: .08,
  ringCurl: .08,
  pinkyCurl: .1,
  thumbContact: VrThumbContactChannel.indexTip,
);

VrCompactMudraSample _palm(VrVMudraCameraRole role) => VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: role,
  confidence: .75,
  thumbCurl: .05,
  indexCurl: .05,
  middleCurl: .05,
  ringCurl: .05,
  pinkyCurl: .05,
);

void main() {
  late VrMudraCommandEngine engine;
  setUp(() {
    engine = VrMudraCommandEngine(
      samplingPolicy: VrMudraSamplingPolicy.settledWindow,
    )..setArmed(true);
    addTearDown(engine.dispose);
  });

  VrMudraFrameState step(
    int frame, {
    int? capture,
    int? oldest,
    List<VrCompactMudraSample> views = const [_pinch],
  }) => engine.update(
    rightInput: VrMudraHandInput(
      tracked: false,
      confidence: .95,
      remoteObservations: views,
      captureTimestampMicros: 1000000 + (capture ?? frame) * 40000,
      holdCaptureTimestampMicros: oldest == null
          ? null
          : 1000000 + oldest * 40000,
    ),
    timeSeconds: frame * .04,
  );

  test(
    'render ticks cannot settle a frozen capture or resurrect an expired hand',
    () {
      for (var i = 0; i < 30; i++) {
        expect(step(i, capture: 0).right.isTracked, isFalse);
      }
      expect(engine.classifiedSamples, 0);
      for (var i = 30; i <= 45; i++) {
        step(i);
      }
      expect(engine.latestState.right.isTracked, isTrue);
      expect(engine.classifiedSamples, 1);
      for (var i = 46; i <= 53; i++) {
        expect(step(i, capture: 45).triggeredEvent, isNull);
      }
      expect(engine.latestState.right.isTracked, isFalse);
    },
  );

  test('a release within a sample window stops a pending pinch', () {
    for (var i = 0; i <= 15; i++) {
      step(i);
    }
    expect(engine.latestState.right.isConfirmationPinch, isTrue);
    expect(engine.latestState.chargingProgress, greaterThan(0));
    for (var i = 16; i < 36; i++) {
      final state = step(i, views: [_palm(VrVMudraCameraRole.joystickUpward)]);
      expect(state.right.isConfirmationPinch, isFalse);
      expect(state.triggeredEvent, isNull);
    }
    expect(engine.classifiedSamples, 2);
  });

  test(
    'a changed secondary vote forces fusion even with a stationary primary',
    () {
      for (var i = 0; i <= 15; i++) {
        step(i);
      }
      expect(engine.classifiedSamples, 1);
      for (var i = 16; i < 48; i++) {
        final state = step(
          i,
          oldest: 15,
          views: [_pinch, _palm(VrVMudraCameraRole.desktopDock)],
        );
        expect(state.triggeredEvent, isNull);
      }
      expect(engine.classifiedSamples, 2);
      expect(engine.latestState.activeCameras, hasLength(2));
      for (var i = 48; i < 66; i++) {
        step(i);
      }
      expect(engine.classifiedSamples, 3);
    },
  );

  test('a held stacked gesture cannot toggle twice after arming', () {
    engine.setArmed(false);
    const left = VrCompactMudraSample(
      hand: ControllerHand.left,
      cameraRole: VrVMudraCameraRole.joystickUpward,
      confidence: .94,
      thumbCurl: .06,
      indexCurl: .05,
      middleCurl: .05,
      ringCurl: .06,
      pinkyCurl: .07,
      palmY: .43,
    );
    final right = _palm(VrVMudraCameraRole.joystickUpward);
    var toggles = 0;
    for (var i = 0; i < 500; i++) {
      VrMudraHandInput frame(VrCompactMudraSample sample) => VrMudraHandInput(
        tracked: false,
        confidence: sample.confidence,
        remoteObservations: [sample],
        captureTimestampMicros: 1000000 + (i ~/ 4) * 40000,
      );
      final state = engine.update(
        leftInput: frame(left),
        rightInput: frame(right),
        timeSeconds: i * .01,
      );
      if (state.gate.justToggled) toggles++;
    }
    expect(toggles, 1);
    expect(engine.latestState.isArmed, isTrue);
  });
}
