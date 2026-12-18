import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart';
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

List<vm.Vector3> _pinchedHand() => [
  vm.Vector3(0, .08, 0),
  vm.Vector3(-.025, .06, 0),
  vm.Vector3(-.046, .036, -.008),
  vm.Vector3(-.048, .012, -.018),
  vm.Vector3(-.050, -.012, -.019),
  vm.Vector3(-.028, 0, 0),
  vm.Vector3(-.033, -.034, -.009),
  vm.Vector3(-.045, -.031, -.020),
  vm.Vector3(-.050, -.014, -.021),
  vm.Vector3(0, 0, 0),
  vm.Vector3(0, -.038, 0),
  vm.Vector3(0, -.066, 0),
  vm.Vector3(0, -.088, 0),
  vm.Vector3(.024, .004, 0),
  vm.Vector3(.025, -.010, -.011),
  vm.Vector3(.025, .012, -.015),
  vm.Vector3(.025, .028, -.008),
  vm.Vector3(.045, .014, 0),
  vm.Vector3(.045, .001, -.010),
  vm.Vector3(.045, .022, -.015),
  vm.Vector3(.045, .038, -.007),
];

List<vm.Vector3> _pose(
  List<vm.Vector3> hand,
  ControllerHand side,
  double yaw, {
  double roll = 0,
}) {
  final rotation = vm.Matrix4.identity()
    ..rotateZ(roll)
    ..rotateY(yaw);
  return [
    for (final p in hand)
      rotation.transformed3(
        vm.Vector3(side == ControllerHand.left ? -p.x : p.x, p.y, p.z),
      ),
  ];
}

// An edge-on camera projection can fuse two physically separated fingers into
// the same pixel. Flatten Z deliberately to exercise the ambiguous fallback.
List<vm.Vector3> _projection(List<vm.Vector3> points) => [
  for (final p in points) vm.Vector3(.5 + p.x, .5 + p.y, 0),
];

VrCompactMudraSample _sample(
  ControllerHand hand,
  List<vm.Vector3> screen, [
  List<vm.Vector3>? world,
]) => VrCompactMudraSample.fromLandmarks21(
  hand: hand,
  cameraRole: VrVMudraCameraRole.joystickUpward,
  landmarks21Normalized: screen,
  worldLandmarks21: world,
  confidence: .92,
);

void main() {
  test(
    'metric curls and thumb contact survive frontal, profile, roll and mirroring',
    () {
      for (final hand in ControllerHand.values) {
        final reader = VrMudraTopologyReader(hand: hand);
        String? digits;
        for (final yaw in [0.0, math.pi / 2, -math.pi / 2, math.pi]) {
          for (final roll in [0.0, .6, -1.1]) {
            final world = _pose(_pinchedHand(), hand, yaw, roll: roll);
            final screen = _projection(world);
            final reading = reader.read(
              tracked: true,
              confidence: .92,
              landmarks21Normalized: screen,
              worldLandmarks21: world,
            );
            final remote = _sample(hand, screen, world);
            expect(reading.isTracked && remote.hasDetailedDigits, isTrue);
            expect(
              reading.signature.thumbContact,
              VrThumbContactChannel.indexTip,
            );
            expect(remote.thumbContact, VrThumbContactChannel.indexTip);
            digits ??= reading.digitsCode;
            expect(reading.digitsCode, digits);
          }
        }
      }
    },
  );

  test(
    'palm direction remains meaningful on small but well-resolved hands',
    () {
      final hand = ControllerHand.right;
      final reader = VrMudraTopologyReader(hand: hand);
      final profile = _pose(_pinchedHand(), hand, math.pi / 2);
      final zone = _sample(hand, _projection(profile), profile).palmZone;
      expect(zone, isNot(VrPalmOrientationZone.forward));
      for (final size in [1.0, .55, .4]) {
        final world = [for (final p in profile) p * size];
        final screen = _projection(world);
        expect(_sample(hand, screen, world).palmZone, zone);
        final local = reader.read(
          tracked: true,
          confidence: .92,
          landmarks21Normalized: screen,
          worldLandmarks21: world,
        );
        expect(local.signature.palmZone, zone);
      }
    },
  );

  test(
    'edge-on overlap with depth measures separation; without depth abstains',
    () {
      final open = _pinchedHand();
      open[4] = open[8] + vm.Vector3(.07, 0, 0);
      final world = _pose(open, ControllerHand.right, math.pi / 2);
      final screen = _projection(world);
      expect(screen[4].distanceTo(screen[8]), lessThan(.0001));
      final reader = VrMudraTopologyReader(hand: ControllerHand.right);
      final ambiguous = reader.read(
        tracked: true,
        confidence: .92,
        landmarks21Normalized: screen,
      );
      expect(ambiguous.isTracked, isFalse);
      expect(_sample(ControllerHand.right, screen).confidence, 0);
      final detailed = reader.read(
        tracked: true,
        confidence: .92,
        landmarks21Normalized: screen,
        worldLandmarks21: world,
      );
      expect(detailed.isTracked, isTrue);
      expect(
        detailed.signature.thumbContact,
        isNot(VrThumbContactChannel.indexTip),
      );
      expect(
        _sample(ControllerHand.right, screen, world).thumbContact,
        isNot(VrThumbContactChannel.indexTip),
      );
      // A clear frontal image can still support contact without metric points.
      final frontal = _projection(_pinchedHand());
      expect(
        reader
            .read(
              tracked: true,
              confidence: .92,
              landmarks21Normalized: frontal,
            )
            .signature
            .thumbContact,
        VrThumbContactChannel.indexTip,
      );
      expect(_sample(ControllerHand.right, frontal).hasDetailedDigits, isTrue);
    },
  );

  test('a clear joystick observation survives an ambiguous visor profile', () {
    final hand = ControllerHand.right;
    final world = _pinchedHand();
    final profile = _projection(_pose(world, hand, math.pi / 2));
    final remote = _sample(hand, _projection(world), world);
    final engine = VrMudraCommandEngine();
    addTearDown(engine.dispose);
    final reading = engine
        .update(
          timeSeconds: 0,
          rightInput: VrMudraHandInput(
            confidence: .92,
            tracked: true,
            landmarks21Normalized: profile,
            remoteObservations: [remote],
          ),
        )
        .right;
    expect(reading.isTracked, isTrue);
    expect(reading.signature.thumbContact, VrThumbContactChannel.indexTip);
  });

  test(
    'held contact survives a near-tie, switches to a clearly closer finger, then releases',
    () {
      final world = _pinchedHand();
      final reader = VrMudraTopologyReader(hand: ControllerHand.right);
      VrThumbContactChannel contact() => reader
          .read(tracked: true, confidence: .92, worldLandmarks21: world)
          .signature
          .thumbContact;
      expect(contact(), VrThumbContactChannel.indexTip);
      world[4] = world[8] + vm.Vector3(0, .012, 0);
      world[12] = world[4] + vm.Vector3(.0116, 0, 0);
      expect(contact(), VrThumbContactChannel.indexTip);
      world[12] = world[4] + vm.Vector3(.004, 0, 0);
      expect(contact(), VrThumbContactChannel.middleTip);
      world[4] = vm.Vector3(-.12, .05, -.015);
      expect(contact(), VrThumbContactChannel.none);
    },
  );

  test(
    'multi-camera finger spread matches single-camera geometry for all rotations',
    () {
      for (final yaw in [0.0, math.pi / 2, -math.pi / 2]) {
        for (final roll in [0.0, 1.0]) {
          final hand = _pose(
            _pinchedHand(),
            ControllerHand.right,
            yaw,
            roll: roll,
          );
          final norm = _projection(hand);
          final input = VrMudraHandInput(
            confidence: .92,
            tracked: true,
            landmarks21Normalized: norm,
            worldLandmarks21: hand,
            remoteObservations: [_sample(ControllerHand.right, norm, hand)],
          );
          final engine = VrMudraCommandEngine();
          addTearDown(engine.dispose);
          final state = engine.update(timeSeconds: 0, rightInput: input);
          final index = hand[8] - hand[5], middle = hand[12] - hand[9];
          final expected =
              index.distanceTo(middle) / hand[9].distanceTo(hand[0]);
          expect(
            state.right.indexMiddleSpreadOverride,
            closeTo(expected, .00001),
          );
        }
      }
    },
  );
}
