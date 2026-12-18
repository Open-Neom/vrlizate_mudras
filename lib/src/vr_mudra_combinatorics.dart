import 'package:flutter/foundation.dart';
import 'package:vrlizate/vrlizate.dart'
    show
        VrDigitCurlState,
        VrHandMudraSignature,
        VrPalmOrientationZone,
        VrThumbContactChannel;

/// Match filter for a single digit's flexion state inside a [VrMudraHandPattern].
enum VrMudraDigitFilter {
  any('*', 'Cualquiera'),
  extended('E', 'Extendido'),
  arched('A', 'Arqueado'),
  folded('F', 'Cerrado'),
  extendedOrArched('E/A', 'Ext. o Arq.'),
  archedOrFolded('A/F', 'Arq. o Cerr.');

  const VrMudraDigitFilter(this.symbol, this.labelEs);

  final String symbol;
  final String labelEs;

  bool matches(VrDigitCurlState state) {
    switch (this) {
      case VrMudraDigitFilter.any:
        return true;
      case VrMudraDigitFilter.extended:
        return state == VrDigitCurlState.extended;
      case VrMudraDigitFilter.arched:
        return state == VrDigitCurlState.arched;
      case VrMudraDigitFilter.folded:
        return state == VrDigitCurlState.folded;
      case VrMudraDigitFilter.extendedOrArched:
        return state == VrDigitCurlState.extended ||
            state == VrDigitCurlState.arched;
      case VrMudraDigitFilter.archedOrFolded:
        return state == VrDigitCurlState.arched ||
            state == VrDigitCurlState.folded;
    }
  }

  static VrMudraDigitFilter fromExactState(VrDigitCurlState state) {
    switch (state) {
      case VrDigitCurlState.extended:
        return VrMudraDigitFilter.extended;
      case VrDigitCurlState.arched:
        return VrMudraDigitFilter.arched;
      case VrDigitCurlState.folded:
        return VrMudraDigitFilter.folded;
    }
  }
}

/// Declarative combinatorial pattern describing a single-hand vMudra posture
/// across the 5 digits (`T-I-M-R-P`), optional thumb-to-finger contact channel,
/// and optional quantized palm orientation zone.
@immutable
class VrMudraHandPattern {
  const VrMudraHandPattern({
    this.thumb = VrMudraDigitFilter.any,
    this.index = VrMudraDigitFilter.any,
    this.middle = VrMudraDigitFilter.any,
    this.ring = VrMudraDigitFilter.any,
    this.little = VrMudraDigitFilter.any,
    this.thumbContact,
    this.requireNoThumbContact = false,
    this.palmZone,
  });

  /// Creates an exact 5-digit pattern captured directly from a live hand.
  factory VrMudraHandPattern.fromExactSignature(
    VrHandMudraSignature signature, {
    bool includeThumbContact = true,
    bool includePalmZone = false,
  }) {
    return VrMudraHandPattern(
      thumb: VrMudraDigitFilter.fromExactState(signature.thumb),
      index: VrMudraDigitFilter.fromExactState(signature.index),
      middle: VrMudraDigitFilter.fromExactState(signature.middle),
      ring: VrMudraDigitFilter.fromExactState(signature.ring),
      little: VrMudraDigitFilter.fromExactState(signature.little),
      thumbContact: includeThumbContact &&
              signature.thumbContact != VrThumbContactChannel.none
          ? signature.thumbContact
          : null,
      palmZone: includePalmZone ? signature.palmZone : null,
    );
  }

  final VrMudraDigitFilter thumb;
  final VrMudraDigitFilter index;
  final VrMudraDigitFilter middle;
  final VrMudraDigitFilter ring;
  final VrMudraDigitFilter little;
  final VrThumbContactChannel? thumbContact;
  final bool requireNoThumbContact;
  final VrPalmOrientationZone? palmZone;

  /// Compact readable descriptor (e.g. `*-E/A-E/A-F-F` or `A-A-E-E-E@idx`).
  String get patternCode {
    final base =
        '${thumb.symbol}-${index.symbol}-${middle.symbol}-${ring.symbol}-${little.symbol}';
    final contactPart = thumbContact != null ? '@${thumbContact!.symbol}' : '';
    final palmPart = palmZone != null ? ':${palmZone!.symbol}' : '';
    return '$base$contactPart$palmPart';
  }

  /// Specificity score used to break ties in favor of tighter rules.
  int get specificity {
    var score = 0;
    for (final f in <VrMudraDigitFilter>[thumb, index, middle, ring, little]) {
      if (f == VrMudraDigitFilter.extended ||
          f == VrMudraDigitFilter.arched ||
          f == VrMudraDigitFilter.folded) {
        score += 2;
      } else if (f != VrMudraDigitFilter.any) {
        score += 1;
      }
    }
    if (thumbContact != null || requireNoThumbContact) score += 2;
    if (palmZone != null) score += 1;
    return score;
  }

  bool matchesSignature(VrHandMudraSignature signature) {
    if (thumbContact != null && signature.thumbContact != thumbContact) {
      return false;
    }
    if (requireNoThumbContact &&
        signature.thumbContact != VrThumbContactChannel.none) {
      return false;
    }
    if (palmZone != null && signature.palmZone != palmZone) {
      return false;
    }
    return (thumb == VrMudraDigitFilter.any || thumb.matches(signature.thumb)) &&
        (index == VrMudraDigitFilter.any || index.matches(signature.index)) &&
        (middle == VrMudraDigitFilter.any || middle.matches(signature.middle)) &&
        (ring == VrMudraDigitFilter.any || ring.matches(signature.ring)) &&
        (little == VrMudraDigitFilter.any || little.matches(signature.little));
  }

  @override
  bool operator ==(Object other) =>
      other is VrMudraHandPattern &&
      other.thumb == thumb &&
      other.index == index &&
      other.middle == middle &&
      other.ring == ring &&
      other.little == little &&
      other.thumbContact == thumbContact &&
      other.requireNoThumbContact == requireNoThumbContact &&
      other.palmZone == palmZone;

  @override
  int get hashCode => Object.hash(
    thumb,
    index,
    middle,
    ring,
    little,
    thumbContact,
    requireNoThumbContact,
    palmZone,
  );
}

/// Combinatorial mathematics and indexing helpers for the 5-digit × 3-state
/// (`E`/`A`/`F`) vMudra gesture space.
abstract final class VrMudraCombinatorics {
  /// Number of digits per hand.
  static const int digitsPerHand = 5;

  /// Flexion states per digit (`extended`, `arched`, `folded`).
  static const int statesPerDigit = 3;

  /// `3^5 = 243` theoretical curl postures on a single hand.
  static const int singleHandCurlSpace = 243;

  /// `243 × 6` thumb-contact channels (theoretical upper bound before anatomical pruning).
  static const int singleHandWithContactUpperBound = 1458;

  /// `243 × 243 = 59,049` theoretical static bimanual curl pairs.
  static const int bimanualCurlSpace = 59049;

  /// Anatomically distinct, single-camera MediaPipe-reliable single-hand vMudras.
  static const int reliableSingleHandBudget = 28;

  /// Anatomically distinct bimanual vMudra pairs (`~28 × 28`, pruned for comfort).
  static const int reliableBimanualBudget = 400;

  /// Bijective ternary index (`0 .. 242`) uniquely encoding a hand's 5-digit
  /// curl configuration (`E = 0`, `A = 1`, `F = 2`).
  static int curlTernaryIndex(VrHandMudraSignature signature) {
    int val(VrDigitCurlState s) => switch (s) {
      VrDigitCurlState.extended => 0,
      VrDigitCurlState.arched => 1,
      VrDigitCurlState.folded => 2,
    };
    return val(signature.thumb) * 81 +
        val(signature.index) * 27 +
        val(signature.middle) * 9 +
        val(signature.ring) * 3 +
        val(signature.little);
  }

  /// Counts how many digits differ between two single-hand curl signatures (`0..5`).
  static int curlHammingDistance(
    VrHandMudraSignature a,
    VrHandMudraSignature b,
  ) {
    var diff = 0;
    if (a.thumb != b.thumb) diff++;
    if (a.index != b.index) diff++;
    if (a.middle != b.middle) diff++;
    if (a.ring != b.ring) diff++;
    if (a.little != b.little) diff++;
    return diff;
  }
}
