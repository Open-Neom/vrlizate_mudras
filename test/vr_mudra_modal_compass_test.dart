import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

const _visor = VrVMudraCameraRole.visorUltraWide;
const _phone = VrVMudraCameraRole.joystickUpward;
const _dock = VrVMudraCameraRole.desktopDock;

const _pinch = VrCompactMudraSample(
  hand: ControllerHand.right,
  cameraRole: _phone,
  confidence: .9,
  thumbCurl: .44,
  indexCurl: .50,
  middleCurl: .08,
  ringCurl: .08,
  pinkyCurl: .10,
  thumbContact: VrThumbContactChannel.indexTip,
);

VrCompactMudraSample _palm(ControllerHand hand, {bool fist = false}) {
  final curl = fist ? .95 : .05;
  return VrCompactMudraSample(
    hand: hand,
    cameraRole: _phone,
    confidence: .95,
    thumbCurl: curl,
    indexCurl: curl,
    middleCurl: curl,
    ringCurl: curl,
    pinkyCurl: curl,
  );
}

VrCompactMudraSample _index(VrVMudraCameraRole role, double x, double y) =>
    VrCompactMudraSample(
      hand: ControllerHand.right,
      cameraRole: role,
      confidence: role == _visor ? .60 : .90,
      thumbCurl: .9,
      indexCurl: .1,
      middleCurl: .9,
      ringCurl: .9,
      pinkyCurl: .9,
      aimSteerX: x,
      aimForwardY: y,
    );

VrMudraHandInput _sample(VrCompactMudraSample pose, int tick) =>
    VrMudraHandInput(
      tracked: false,
      confidence: pose.confidence,
      remoteObservations: [pose],
      captureTimestampMicros: tick * 60000,
    );

void _expectIdle(VrMudraFrameState frame) {
  expect(frame.triggeredEvent, isNull);
  expect(frame.chargingProgress, 0);
  expect(frame.gate.justToggled, isFalse);
  expect(frame.gate.holdProgress, 0);
  expect(frame.walk.isMoving, isFalse);
  expect(frame.isLooking, isFalse);
}

void main() {
  testWidgets(
    'stereo catalog has a readable close target and mirrors the guide',
    (tester) async {
      final engine = VrMudraCommandEngine();
      addTearDown(engine.dispose);
      var closed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 736,
              height: 460,
              child: MediaQuery.withClampedTextScaling(
                minScaleFactor: 1.35,
                child: VrMudraCatalogPanel(
                  engine: engine,
                  inWorld: true,
                  onClose: () => closed++,
                ),
              ),
            ),
          ),
        ),
      );
      final close = find.byKey(const ValueKey('vr_mudra_catalog_close'));
      expect(tester.getSize(close).shortestSide, greaterThanOrEqualTo(48));
      expect(
        find.textContaining('de la mano izquierda para caminar'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('vr_mudra_toggle_handedness')),
      );
      await tester.pump();
      expect(
        find.textContaining('de la mano derecha para caminar'),
        findsOneWidget,
      );
      expect(find.textContaining('Señala con la izquierda'), findsOneWidget);
      await tester.tap(close);
      await tester.pump();
      expect(closed, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('modal catalog follows the visible hand and drops it on loss', () {
    final engine = VrMudraCommandEngine();
    addTearDown(engine.dispose);
    engine.update(rightInput: _sample(_pinch, 0), timeSeconds: 0);
    expect(engine.latestState.right.isTracked, isTrue);
    for (var i = 1; i <= 16; i++) {
      final frame = engine.update(
        leftInput: _sample(_palm(ControllerHand.left), i),
        timeSeconds: i * .06,
        readOnly: true,
      );
      expect(frame.left.isTracked, isTrue);
      expect(frame.right.isTracked, isFalse);
      expect(frame.topology, VrMudraTrackingTopology.joystickOnly);
      _expectIdle(frame);
    }
    engine.update(timeSeconds: 1, readOnly: true);
    expect(engine.latestState.hasAnyTrackedHand, isFalse);
  });

  test(
    'a closing pinch cannot charge a command until release, even with a dropout',
    () {
      final engine = VrMudraCommandEngine()..setArmed(true);
      addTearDown(engine.dispose);
      for (var i = 0; i < 5; i++) {
        engine.update(rightInput: _sample(_pinch, i), timeSeconds: i * .06);
      }
      expect(engine.latestState.chargingProgress, greaterThan(0));
      for (var i = 5; i < 38; i++) {
        final frame = engine.update(
          rightInput: i == 21 ? null : _sample(_pinch, i),
          timeSeconds: i * .06,
          readOnly: i < 21,
        );
        expect(frame.isArmed, isTrue);
        _expectIdle(frame);
      }
      for (var i = 38; i < 44; i++) {
        _expectIdle(
          engine.update(
            rightInput: _sample(_palm(ControllerHand.right), i),
            timeSeconds: i * .06,
          ),
        );
      }
      final actions = <VrMudraSemanticAction>[];
      for (var i = 44; i < 57; i++) {
        final e = engine
            .update(rightInput: _sample(_pinch, i), timeSeconds: i * .06)
            .triggeredEvent;
        if (e != null) actions.add(e.action);
      }
      expect(actions, [VrMudraSemanticAction.confirmSelect]);
    },
  );

  test('stacked hands cannot arm through a modal or retain a partial hold', () {
    final engine = VrMudraCommandEngine();
    addTearDown(engine.dispose);
    for (var i = 0; i < 36; i++) {
      final frame = engine.update(
        leftInput: _sample(_palm(ControllerHand.left), i),
        rightInput: _sample(_palm(ControllerHand.right), i),
        timeSeconds: i * .06,
        readOnly: i >= 5 && i < 20,
      );
      expect(frame.isArmed, isFalse);
      if (i >= 5) _expectIdle(frame);
    }
    engine.update(timeSeconds: 2.6);
    for (var i = 44; i < 56; i++) {
      engine.update(
        leftInput: _sample(_palm(ControllerHand.left), i),
        rightInput: _sample(_palm(ControllerHand.right), i),
        timeSeconds: i * .06,
      );
    }
    expect(engine.latestState.isArmed, isTrue);
  });

  test('modal stops finger-walk and a sustained stance cannot restart it', () {
    final engine = VrMudraCommandEngine()..setArmed(true);
    addTearDown(engine.dispose);
    for (var i = 0; i < 40; i++) {
      final walking = VrCompactMudraSample(
        hand: ControllerHand.left,
        cameraRole: _phone,
        confidence: .95,
        thumbCurl: .45,
        indexCurl: .12,
        middleCurl: .13,
        ringCurl: .9,
        pinkyCurl: .9,
        indexMiddlePhaseY: i.isEven ? .4 : -.4,
      );
      final frame = engine.update(
        leftInput: _sample(walking, i),
        timeSeconds: i * .06,
        readOnly: i >= 10 && i < 25,
      );
      if (i == 9) expect(frame.walk.isMoving, isTrue);
      if (i >= 10) _expectIdle(frame);
    }
  });

  test(
    'rotated phone and Dock keep gesture votes but cannot rotate the visor heading',
    () {
      final fusion = VrMultiViewMudraFusion(hand: ControllerHand.right);
      for (final y in [1.0, 0.0, -1.0]) {
        final f = fusion.fuse(
          observations: [
            _index(_visor, 1, 0),
            _index(_phone, y == 0 ? -1 : 0, y),
            _index(_dock, -1, 0),
          ],
        );
        expect(f.aimSteerX, closeTo(1, .0001));
        expect(f.aimForwardY, closeTo(0, .0001));
        expect(f.isIndexCompassStance, isTrue);
        expect(f.confidence, greaterThan(.90));
      }
      final remote = fusion.fuse(
        observations: [_index(_phone, 1, 0), _index(_dock, 1, 0)],
      );
      expect(remote.isIndexCompassStance, isTrue);
      expect(remote.aimSteerX, 0);
      expect(remote.aimForwardY, 0);
      final fresh = fusion.fuse(observations: [_index(_visor, -1, 0)]);
      expect(fresh.aimSteerX, -1);
    },
  );

  test(
    'only a registered heading enables cruise and cancellation brakes immediately',
    () {
      final compass = VrMultiViewMudraFusion(
        hand: ControllerHand.right,
        remoteCompassMapper: (o) =>
            o.cameraRole == _phone ? (x: o.aimForwardY, y: -o.aimSteerX) : null,
      );
      final fist = VrMultiViewMudraFusion(
        hand: ControllerHand.left,
      ).fuse(observations: [_palm(ControllerHand.left, fist: true)]);
      final walk = VrMudraFingerWalkDetector();
      VrMudraWalkUpdate tick(double t, List<VrCompactMudraSample> samples) =>
          walk.update(
            left: fist,
            right: compass.fuse(observations: samples),
            timeSeconds: t,
          );
      final aligned = tick(0, [_index(_phone, 0, 1)]);
      expect(aligned.mode, VrMudraWalkMode.fistCompassCruise);
      expect(aligned.steerX, greaterThan(0));
      expect(aligned.forwardY, 0);
      final conflict = tick(.06, [_index(_phone, 0, -1), _index(_visor, 1, 0)]);
      expect(conflict.isMoving, isFalse);
      expect(conflict.forwardY, 0);
      expect(tick(.12, [_index(_dock, 0, 1)]).isMoving, isFalse);
      expect(tick(.18, [_index(_visor, -1, 0)]).steerX, lessThan(0));
      expect(
        tick(.21, const []).isMoving,
        isFalse,
        reason:
            'losing all index observations cannot turn cruise into forward motion',
      );
    },
  );
}
