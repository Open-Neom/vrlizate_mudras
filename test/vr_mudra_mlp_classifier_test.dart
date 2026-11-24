import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;
import 'package:vrlizate/vrlizate.dart'
    show
        ControllerHand,
        VrCompactMudraSample,
        VrDigitCurlState,
        VrEMudraCameraRole,
        VrHandMudraSignature,
        VrThumbContactChannel;
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

VrMudraHandReading _reading({
  required double t,
  required double i,
  required double m,
  required double r,
  required double p,
  VrThumbContactChannel contact = VrThumbContactChannel.none,
  double openness = 0.5,
  double imSpread = 0.5,
  double idxUp = 0.5,
}) {
  VrDigitCurlState toState(double c) => c < 0.40
      ? VrDigitCurlState.extended
      : (c > 0.56 ? VrDigitCurlState.folded : VrDigitCurlState.arched);
  return VrMudraHandReading(
    hand: ControllerHand.right,
    isTracked: true,
    confidence: 0.92,
    signature: VrHandMudraSignature(
      hand: ControllerHand.right,
      thumb: toState(t),
      index: toState(i),
      middle: toState(m),
      ring: toState(r),
      little: toState(p),
      thumbContact: contact,
    ),
    thumbCurl: t,
    indexCurl: i,
    middleCurl: m,
    ringCurl: r,
    pinkyCurl: p,
    openness: openness,
    palmDepthMeters: 0.46,
    palmCenterNormalized: vm.Vector3(0.5, 0.5, 0.0),
    headRelativeMeters: vm.Vector3(0.1, -0.1, -0.46),
    indexPointDirection: vm.Vector3(0.0, idxUp, 0.0),
    aimSteerX: 0.0,
    aimForwardY: 1.0,
    indexRelativeToMcp: vm.Vector3(imSpread, 0.8, 0.0),
    middleRelativeToMcp: vm.Vector3(0.0, 0.8, 0.0),
    palmScale: 0.09,
    hasFullLandmarks: true,
  );
}

void main() {
  group('VrMudraMlpClassifier (Phase 3 HaGRID-v2 no_gesture Micro-MLP)', () {
    test('classifies all 7 canonical eMudra primitives with high confidence', () {
      // 1. Gyan 👌
      final gyan = VrMudraMlpClassifier.classifyReading(
        _reading(
          t: 0.44,
          i: 0.55,
          m: 0.12,
          r: 0.14,
          p: 0.16,
          contact: VrThumbContactChannel.indexTip,
          openness: 0.72,
          imSpread: 0.65,
        ),
      );
      expect(gyan.predictedClass, VrMudraMlpClass.gyan);
      expect(gyan.confidence, greaterThan(0.85));
      expect(gyan.vetoesClass(VrMudraMlpClass.gyan), isFalse);

      // 2. Shikhara 👍
      final shikhara = VrMudraMlpClassifier.classifyReading(
        _reading(t: 0.12, i: 0.82, m: 0.86, r: 0.88, p: 0.86, openness: 0.18),
      );
      expect(shikhara.predictedClass, VrMudraMlpClass.shikhara);
      expect(shikhara.confidence, greaterThan(0.85));

      // 3. Agni 🤟
      final agni = VrMudraMlpClassifier.classifyReading(
        _reading(
          t: 0.30,
          i: 0.10,
          m: 0.84,
          r: 0.86,
          p: 0.12,
          openness: 0.55,
          imSpread: 0.85,
        ),
      );
      expect(agni.predictedClass, VrMudraMlpClass.agni);
      expect(agni.confidence, greaterThan(0.85));

      // 4. Vajra ✊
      final vajra = VrMudraMlpClassifier.classifyReading(
        _reading(t: 0.72, i: 0.88, m: 0.90, r: 0.90, p: 0.88, openness: 0.08),
      );
      expect(vajra.predictedClass, VrMudraMlpClass.vajra);
      expect(vajra.confidence, greaterThan(0.85));

      // 5. Padacara ✌️
      final padacara = VrMudraMlpClassifier.classifyReading(
        _reading(
          t: 0.60,
          i: 0.14,
          m: 0.16,
          r: 0.82,
          p: 0.84,
          openness: 0.48,
          imSpread: 0.55,
        ),
      );
      expect(padacara.predictedClass, VrMudraMlpClass.padacara);
      expect(padacara.confidence, greaterThan(0.85));

      // 6. Suchi ☝️
      final suchi = VrMudraMlpClassifier.classifyReading(
        _reading(
          t: 0.65,
          i: 0.10,
          m: 0.84,
          r: 0.86,
          p: 0.86,
          openness: 0.28,
          imSpread: 0.78,
        ),
      );
      expect(suchi.predictedClass, VrMudraMlpClass.suchi);
      expect(suchi.confidence, greaterThan(0.85));

      // 7. Pataka ✋ / 🙌
      final pataka = VrMudraMlpClassifier.classifyReading(
        _reading(t: 0.10, i: 0.08, m: 0.08, r: 0.10, p: 0.12, openness: 0.90),
      );
      expect(pataka.predictedClass, VrMudraMlpClass.pataka);
      expect(pataka.confidence, greaterThan(0.85));
    });

    test('rejects hard-negative open palm + straight index thumbContact as noGesture', () {
      // Exact video 00:13 / 00:58 false-OK failure mode!
      final falseOk = VrMudraMlpClassifier.classifyReading(
        _reading(
          t: 0.35,
          i: 0.10,
          m: 0.12,
          r: 0.14,
          p: 0.18,
          contact: VrThumbContactChannel.indexTip,
          openness: 0.84,
          imSpread: 0.25,
        ),
      );
      expect(falseOk.predictedClass, VrMudraMlpClass.noGesture);
      expect(falseOk.noGestureProbability, greaterThan(0.80));
      expect(falseOk.vetoesClass(VrMudraMlpClass.gyan), isTrue);
    });

    test('rejects relaxed neutral hand and half-closed transition claw as noGesture', () {
      final relaxed = VrMudraMlpClassifier.classifyReading(
        _reading(t: 0.46, i: 0.48, m: 0.50, r: 0.52, p: 0.52, openness: 0.50),
      );
      expect(relaxed.predictedClass, VrMudraMlpClass.noGesture);
      expect(relaxed.noGestureProbability, greaterThan(0.80));

      final threeFingers = VrMudraMlpClassifier.classifyReading(
        _reading(t: 0.62, i: 0.14, m: 0.16, r: 0.18, p: 0.78, openness: 0.58),
      );
      expect(threeFingers.predictedClass, VrMudraMlpClass.noGesture);
      expect(threeFingers.noGestureProbability, greaterThan(0.80));
    });

    test(
      'P0-1: multi-view fusion preserves lateral imSpread for Micro-MLP and keeps normalized palm UV',
      () {
        final fusion = VrMultiViewMudraFusion(hand: ControllerHand.right);
        final remoteGyan = VrCompactMudraSample(
          hand: ControllerHand.right,
          cameraRole: VrEMudraCameraRole.joystickUpward,
          confidence: 0.92,
          thumbCurl: 0.44,
          indexCurl: 0.56,
          middleCurl: 0.10,
          ringCurl: 0.12,
          pinkyCurl: 0.14,
          thumbContact: VrThumbContactChannel.indexTip,
          palmX: 0.52,
          palmY: 0.48,
          palmDepthMeters: 0.44,
          hasDetailedDigits: true,
        );
        final fused = fusion.fuse(observations: [remoteGyan]);
        // Lateral spread override is calibrated without biasing Padacara X phase.
        expect(fused.indexRelativeToMcp.x, 0.0);
        expect(fused.indexMiddleSpreadOverride, greaterThan(0.25));
        expect(fused.palmCenterNormalized.x, closeTo(0.52, 0.02));
        expect(fused.palmCenterNormalized.y, closeTo(0.48, 0.02));
        final pred = VrMudraMlpClassifier.classifyReading(fused);
        expect(pred.predictedClass, VrMudraMlpClass.gyan);
        expect(pred.vetoesClass(VrMudraMlpClass.gyan), isFalse);
      },
    );
  });
}
