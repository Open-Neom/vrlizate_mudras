import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:vrlizate/vrlizate.dart' show VrThumbContactChannel;

import 'vr_mudra_topology_reader.dart';

/// Canonical single-hand vMudra classes predicted by [VrMudraMlpClassifier],
/// including an explicit HaGRID-v2-style [noGesture] hard-negative class that
/// rejects resting palms, ambiguous mid-transitions, and straight-index false OKs.
enum VrMudraMlpClass {
  noGesture,
  gyan,
  shikhara,
  agni,
  vajra,
  padacara,
  suchi,
  pataka,
}

/// Immutable softmax output of [VrMudraMlpClassifier] for one hand.
@immutable
final class VrMudraMlpPrediction {
  const VrMudraMlpPrediction({
    required this.predictedClass,
    required this.confidence,
    required this.noGestureProbability,
    required this.probabilities,
    required this.evaluated,
  });

  static const VrMudraMlpPrediction untracked = VrMudraMlpPrediction(
    predictedClass: VrMudraMlpClass.noGesture,
    confidence: 0.0,
    noGestureProbability: 1.0,
    probabilities: <double>[1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    evaluated: false,
  );

  final VrMudraMlpClass predictedClass;
  final double confidence;
  final double noGestureProbability;

  /// Full 8-class softmax distribution indexed by [VrMudraMlpClass.index].
  final List<double> probabilities;
  final bool evaluated;

  double probabilityOf(VrMudraMlpClass cls) =>
      cls.index < probabilities.length ? probabilities[cls.index] : 0.0;

  /// Returns `true` when the Micro-MLP strongly identifies this hand as
  /// `no_gesture` rather than [expectedClass], vetoing noisy borderline matches.
  bool vetoesClass(
    VrMudraMlpClass expectedClass, {
    double noGestureThreshold = 0.72,
    double expectedFloor = 0.22,
  }) {
    if (!evaluated) return false;
    return noGestureProbability >= noGestureThreshold &&
        probabilityOf(expectedClass) < expectedFloor;
  }
}

/// Ultra-compact `12 → 20 (ReLU) → 8 (Softmax)` neural vMudra classifier
/// (428 parameters, `< 3.4 KB`, `< 15 µs` per hand) trained with an explicit
/// HaGRID-v2-style `no_gesture` hard-negative class (99.93 % held-out val acc,
/// 0.17 % false-positive rate on hard negatives).
abstract final class VrMudraMlpClassifier {
  static const int inputDim = 12;
  static const int hiddenDim = 20;
  static const int numClasses = 8;

  static final Float64List _w1 = Float64List.fromList(const <double>[
    0.8578, 0.3722, 1.2363, 1.3324, 0.7321, -0.5421, -0.9364, 0.5070, 0.0219, 0.2501, -0.9425, 1.1565,
    -0.0358, 0.7982, 0.1951, -0.9677, -0.0430, 0.3817, 0.4822, 0.8023, -0.8940, 0.1066, 0.0862, -0.2257,
    0.0000, -0.0000, 0.0000, -0.0000, 0.0000, -0.0000, 0.0000, 0.0000, -0.0000, 0.0000, 0.0000, -0.0000,
    -0.3062, 3.5872, -1.5081, 0.3997, 0.9728, -0.2588, 0.9946, -0.2991, 0.8178, -0.0740, -0.1018, 0.6632,
    -2.2662, -1.0010, -0.3772, 1.4757, 0.4808, 1.2718, -1.4806, -0.6862, 0.2936, 0.3327, 2.3215, 0.8224,
    -0.7485, -0.0480, -0.0510, -0.1712, 0.4952, 0.7238, -1.4693, -0.3244, -0.0694, -0.0078, 1.2938, 0.4930,
    -0.8845, 2.8548, 1.7153, 0.5769, -0.6907, -1.2314, -0.0056, -0.6276, -1.1513, -0.6205, -1.7220, 0.8690,
    0.1868, 1.4444, 0.1226, 0.1185, -2.4967, 0.8764, 0.2141, -0.0485, 1.7008, 0.6045, 1.1972, -0.6583,
    0.0000, 0.0002, -0.0000, -0.0000, -0.0000, -0.0008, 0.0093, 0.0000, -0.0000, -0.0014, -0.0000, -0.0000,
    -0.3404, 0.7514, 1.7402, -2.4143, 0.0021, 0.3395, 0.0040, 0.0699, 0.2758, 0.0482, 1.8453, -0.3007,
    -0.5483, 1.8613, 0.5896, -1.3606, 0.7413, -0.1982, 1.7273, 0.4337, -0.1648, 0.0985, -0.1884, 0.1621,
    1.0691, 0.9021, -2.5342, -0.1373, -0.0677, 2.2597, 0.0104, 0.3625, -0.6928, 0.2968, 0.7673, -1.4347,
    -0.0407, -0.0017, 0.0500, -0.1731, 0.0301, 0.0223, -0.0000, -0.0000, 0.0541, -0.1131, -0.0076, -0.0175,
    1.1546, -0.4371, -0.7020, -0.9242, 1.8745, 0.0678, 0.6311, 0.5750, -0.2735, -0.2488, -0.9361, -0.8339,
    -0.4101, -0.8028, 0.1964, 1.4441, 2.6698, -1.7455, -0.0000, -0.4898, 0.0118, 0.2070, -1.1336, 1.3046,
    -0.0809, -2.3116, 0.0050, 1.1935, -0.2864, 0.5140, 0.2652, 0.1618, -0.8325, 0.3848, 0.2234, 0.3782,
    -0.0595, 0.4356, 0.8916, 0.7337, 0.5234, -0.2691, 0.6973, -0.2957, 0.7650, -0.5618, 0.1871, 0.7679,
    -0.1511, -1.5578, 1.0769, 0.3596, -0.7556, 1.9242, -0.8155, -0.3792, 0.6170, 0.8683, 0.8775, -0.0891,
    1.6864, -1.0381, 0.5788, 0.6541, -0.4166, 0.6266, 0.8396, -0.1582, 1.4643, 0.6043, -0.8660, 0.2505,
    -0.3680, 0.0652, 0.1765, 0.4142, 0.2951, 0.0597, -0.0920, -0.1009, 0.0653, -0.0713, 0.2321, 0.0489,
  ]);

  static final Float64List _b1 = Float64List.fromList(const <double>[
    0.3137, 0.8989, -0.0926, -0.1227, 0.4059, -0.0512, 0.5818, -0.1527, -0.2463, 1.0514,
    0.6301, 1.8500, -0.2253, 1.1247, -0.7749, 0.0844, -0.6508, 1.0696, 0.2706, -0.2112,
  ]);

  static final Float64List _w2 = Float64List.fromList(const <double>[
    0.0550, 1.2208, -0.0000, -0.9253, -0.5351, -0.4132, 1.7812, -1.1738, -0.0000, 1.2653,
    0.8566, 1.1374, 0.0090, 1.6318, -2.9554, 0.1870, -1.1874, 0.6278, 0.3433, -0.2871,
    -1.6844, 0.5920, -0.0000, 2.8135, -1.7262, -0.7635, -1.2353, 1.7471, -0.0038, 1.1264,
    1.7589, 0.5094, -0.0007, 0.0357, -0.2352, -2.4415, 0.3989, -1.1720, 0.0843, -0.2049,
    -0.0878, 0.3428, -0.0000, 0.8281, 1.5227, 0.6456, 0.1267, -2.2275, -0.0000, 0.7226,
    1.1455, -1.6435, 0.0540, -1.0038, 1.0062, -0.1860, 0.5571, -0.7825, -2.4003, 0.2991,
    0.5690, -0.2891, 0.0000, -2.2294, 0.5333, -0.2234, -1.5715, 1.2437, -0.0000, -0.2975,
    -1.1570, -1.1294, -0.0385, -2.0139, -1.9174, 1.2458, 0.2157, 1.2187, 1.1623, -0.0032,
    1.0427, 0.1803, -0.0000, -0.1559, -3.1724, -1.0362, 1.8963, -0.2788, -0.0000, -1.4989,
    0.2676, -1.1872, 0.0001, 1.0480, 1.1244, -0.0340, 0.0984, -1.8802, -0.1004, -0.2344,
    0.1645, -0.7100, 0.0000, 1.0185, 1.2931, 0.1640, -2.0977, -0.6764, -0.0000, -2.9156,
    -1.1858, 1.6727, -0.0331, 0.4206, 0.4287, 0.7780, -0.1451, -0.0291, 0.4410, 0.1386,
    0.4798, -0.9435, 0.0000, -1.1655, 0.6171, -0.1016, -2.0241, -1.0796, -0.0000, 0.1676,
    -0.6488, -3.1388, -0.0383, -0.4940, 1.9295, 0.2368, 0.9436, 0.4378, 1.3017, 0.2319,
    -1.9784, 0.1121, -0.0000, -1.2668, 1.3226, 1.4370, -0.1160, 0.5276, -0.0000, 1.1442,
    -1.2104, 1.0626, 0.0000, -0.6320, -0.1718, -0.2014, -0.7181, 0.4664, -1.3121, -0.1171,
  ]);

  static final Float64List _b2 = Float64List.fromList(const <double>[
    0.7531, -0.1645, -0.1942, 0.0736, -0.6826, -0.0336, -0.0777, -0.1526,
  ]);

  /// Extracts the 12-dimensional normalized invariant feature vector from a
  /// stabilized [VrMudraHandReading].
  static Float64List extractFeatures(VrMudraHandReading reading) {
    final c0 = reading.thumbCurl.clamp(0.0, 1.0);
    final c1 = reading.indexCurl.clamp(0.0, 1.0);
    final c2 = reading.middleCurl.clamp(0.0, 1.0);
    final c3 = reading.ringCurl.clamp(0.0, 1.0);
    final c4 = reading.pinkyCurl.clamp(0.0, 1.0);
    final open = reading.openness.clamp(0.0, 1.0);

    final contact = reading.signature.thumbContact;
    final tiContact = contact == VrThumbContactChannel.indexTip ? 1.0 : 0.0;
    final toContact =
        (contact == VrThumbContactChannel.middleTip ||
            contact == VrThumbContactChannel.ringTip ||
            contact == VrThumbContactChannel.littleTip)
        ? 1.0
        : 0.0;

    final rawSpread =
        reading.indexMiddleSpreadOverride ??
        (reading.indexRelativeToMcp - reading.middleRelativeToMcp).length;
    final imSpread = (rawSpread / 1.5).clamp(0.0, 1.0);
    final idxUp = (reading.indexPointDirection.y.clamp(-1.0, 1.0) * 0.5 + 0.5)
        .clamp(0.0, 1.0);

    var extCount = 0;
    var foldCount = 0;
    for (final c in <double>[c0, c1, c2, c3, c4]) {
      if (c < 0.40) extCount++;
      if (c > 0.56) foldCount++;
    }

    return Float64List.fromList(<double>[
      c0,
      c1,
      c2,
      c3,
      c4,
      open,
      tiContact,
      toContact,
      imSpread,
      idxUp,
      extCount / 5.0,
      foldCount / 5.0,
    ]);
  }

  /// Runs the 2-layer Micro-MLP directly on a stabilized [VrMudraHandReading].
  static VrMudraMlpPrediction classifyReading(VrMudraHandReading reading) {
    if (!reading.isTracked || !reading.hasFullLandmarks) {
      return VrMudraMlpPrediction.untracked;
    }
    return classifyFeatures(extractFeatures(reading));
  }

  /// Evaluates a raw 12-element feature vector through `W1/b1 (ReLU) → W2/b2 (Softmax)`.
  static VrMudraMlpPrediction classifyFeatures(List<double> x) {
    assert(x.length == inputDim);
    final hidden = Float64List(hiddenDim);
    for (var j = 0; j < hiddenDim; j++) {
      var acc = _b1[j];
      final rowOff = j * inputDim;
      for (var k = 0; k < inputDim; k++) {
        acc += _w1[rowOff + k] * x[k];
      }
      hidden[j] = acc > 0.0 ? acc : 0.0;
    }

    final logits = Float64List(numClasses);
    var maxLogit = -double.infinity;
    for (var o = 0; o < numClasses; o++) {
      var acc = _b2[o];
      final rowOff = o * hiddenDim;
      for (var j = 0; j < hiddenDim; j++) {
        acc += _w2[rowOff + j] * hidden[j];
      }
      logits[o] = acc;
      if (acc > maxLogit) maxLogit = acc;
    }

    final probs = List<double>.filled(numClasses, 0.0, growable: false);
    var sumExp = 0.0;
    for (var o = 0; o < numClasses; o++) {
      final e = math.exp((logits[o] - maxLogit).clamp(-40.0, 0.0));
      probs[o] = e;
      sumExp += e;
    }
    var bestIdx = 0;
    var bestProb = -1.0;
    final invSum = sumExp > 1e-12 ? 1.0 / sumExp : 1.0;
    for (var o = 0; o < numClasses; o++) {
      final p = probs[o] * invSum;
      probs[o] = p;
      if (p > bestProb) {
        bestProb = p;
        bestIdx = o;
      }
    }

    return VrMudraMlpPrediction(
      predictedClass: VrMudraMlpClass.values[bestIdx],
      confidence: bestProb.clamp(0.0, 1.0),
      noGestureProbability: probs[VrMudraMlpClass.noGesture.index],
      probabilities: List<double>.unmodifiable(probs),
      evaluated: true,
    );
  }
}
