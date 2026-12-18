import 'package:flutter/foundation.dart';
import 'package:vrlizate/vrlizate.dart' show VrThumbContactChannel;

import 'vr_mudra_combinatorics.dart';
import 'vr_mudra_topology_reader.dart';
import 'package:vrlizate_commons/vrlizate_commons.dart' show VrSintReactiveMixin;

/// Semantic VRlizate command dispatched when a vMudra rule commits.
enum VrMudraSemanticAction {
  confirmSelect('Confirmar / Clic', '👌'),
  togglePassthrough('Vista Real / Passthrough', '✋'),
  recenterView('Recentrar Vista', '🤙'),
  jump('Saltar', '👍'),
  toggleMenu('Abrir / Cerrar Menú', '🤟'),
  backExit('Volver / Salir', '↩'),
  anjaliGreet('Anjali · Saludo Namaste', '🙏'),
  hakiniInvokeItzli('Hakini · Esfera Itzli', '🤲'),
  customCommand('Acción Personalizada', '✨');

  const VrMudraSemanticAction(this.labelEs, this.emoji);
  final String labelEs;
  final String emoji;
}

/// Declarative rule binding a single-hand or bimanual combinatorial vMudra
/// pattern to a [VrMudraSemanticAction] after holding for [holdDuration].
@immutable
class VrMudraRule {
  const VrMudraRule({
    required this.id,
    required this.nameEs,
    required this.shortLabelEs,
    required this.emoji,
    required this.descriptionEs,
    required this.action,
    this.leftPattern,
    this.rightPattern,
    this.matchEitherHand = false,
    this.holdDuration = const Duration(milliseconds: 550),
    this.cooldown = const Duration(milliseconds: 1100),
    this.priority = 10,
    this.enabled = true,
    this.isCustom = false,
    this.customPayload,
  });

  final String id;
  final String nameEs;
  final String shortLabelEs;
  final String emoji;
  final String descriptionEs;
  final VrMudraSemanticAction action;

  /// Pattern required on the left hand (or either hand when [matchEitherHand]).
  final VrMudraHandPattern? leftPattern;

  /// Pattern required on the right hand (or either hand when [matchEitherHand]).
  final VrMudraHandPattern? rightPattern;

  /// When true, a single-hand rule matches if EITHER left OR right satisfies
  /// its single defined pattern.
  final bool matchEitherHand;

  final Duration holdDuration;
  final Duration cooldown;
  final int priority;
  final bool enabled;
  final bool isCustom;
  final String? customPayload;

  bool get isBimanual =>
      !matchEitherHand && leftPattern != null && rightPattern != null;

  /// Only broaden the built-in Gyan command. Recorded gestures and replacement
  /// rules keep their exact thumb channel and digit constraints.
  bool get isStandardGyan =>
      id == VrStandardMudraCatalog.idGyanConfirm &&
      action == VrMudraSemanticAction.confirmSelect &&
      !isCustom &&
      matchEitherHand &&
      (leftPattern ?? rightPattern) == VrStandardMudraCatalog.gyanPinch;

  /// Shared by priority matching and the per-hand capture clock.
  bool matchesEitherHandReading(VrMudraHandReading? reading) {
    if (!enabled || !matchEitherHand || reading == null || !reading.isTracked) {
      return false;
    }
    if (isStandardGyan) return reading.isConfirmationPinch;
    return (leftPattern ?? rightPattern)?.matchesSignature(reading.signature) ??
        false;
  }

  /// Compact pattern summary shown in HUD and catalog badges.
  String get signaturePreview {
    if (isStandardGyan) return '✋ Pulgar + cualquier dedo';
    if (isBimanual) {
      return 'I:${leftPattern!.patternCode} + D:${rightPattern!.patternCode}';
    }
    final single = leftPattern ?? rightPattern;
    if (single == null) return '—';
    if (matchEitherHand) return '✋ ${single.patternCode}';
    return leftPattern != null
        ? 'I:${single.patternCode}'
        : 'D:${single.patternCode}';
  }

  /// Evaluates whether [left] and [right] currently satisfy this rule.
  bool matches({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    bool handednessSwapped = false,
  }) {
    if (!enabled) return false;
    final effLeft = handednessSwapped ? right : left;
    final effRight = handednessSwapped ? left : right;

    if (matchEitherHand) {
      return matchesEitherHandReading(effLeft) ||
          matchesEitherHandReading(effRight);
    }

    if (leftPattern == null && rightPattern == null) return false;
    if (leftPattern != null) {
      if (effLeft == null ||
          !effLeft.isTracked ||
          !leftPattern!.matchesSignature(effLeft.signature)) {
        return false;
      }
    }
    if (rightPattern != null) {
      if (effRight == null ||
          !effRight.isTracked ||
          !rightPattern!.matchesSignature(effRight.signature)) {
        return false;
      }
    }
    return true;
  }

  VrMudraRule copyWith({
    String? nameEs,
    String? shortLabelEs,
    String? emoji,
    String? descriptionEs,
    VrMudraSemanticAction? action,
    VrMudraHandPattern? leftPattern,
    VrMudraHandPattern? rightPattern,
    bool? matchEitherHand,
    Duration? holdDuration,
    Duration? cooldown,
    int? priority,
    bool? enabled,
    bool? isCustom,
    String? customPayload,
  }) {
    return VrMudraRule(
      id: id,
      nameEs: nameEs ?? this.nameEs,
      shortLabelEs: shortLabelEs ?? this.shortLabelEs,
      emoji: emoji ?? this.emoji,
      descriptionEs: descriptionEs ?? this.descriptionEs,
      action: action ?? this.action,
      leftPattern: leftPattern ?? this.leftPattern,
      rightPattern: rightPattern ?? this.rightPattern,
      matchEitherHand: matchEitherHand ?? this.matchEitherHand,
      holdDuration: holdDuration ?? this.holdDuration,
      cooldown: cooldown ?? this.cooldown,
      priority: priority ?? this.priority,
      enabled: enabled ?? this.enabled,
      isCustom: isCustom ?? this.isCustom,
      customPayload: customPayload ?? this.customPayload,
    );
  }
}

/// Standard VRlizate vMudras and the digit, contact and hand constraints that
/// distinguish their actions. Rules that can overlap have explicit priorities.
abstract final class VrStandardMudraCatalog {
  static const String idVajraBack = 'mudra_vajra_back';
  static const String idAnjaliGreet = 'mudra_anjali_greet';
  static const String idHakiniItzli = 'mudra_hakini_itzli';
  static const String idGyanConfirm = 'mudra_gyan_confirm';
  static const String idAbhayaPassthrough = 'mudra_abhaya_passthrough';
  static const String idShakaRecenter = 'mudra_shaka_recenter';
  static const String idMerudandaJump = 'mudra_merudanda_jump';
  static const String idAgniMenu = 'mudra_agni_menu';

  /// Original index pattern retained for exact matches and compatibility.
  /// The standard command accepts any opposed tip via [VrMudraRule.matches].
  static const gyanPinch = VrMudraHandPattern(
    thumbContact: VrThumbContactChannel.indexTip,
    index: VrMudraDigitFilter.archedOrFolded,
  );

  static const VrMudraRule anjaliRule = VrMudraRule(
    id: idAnjaliGreet,
    nameEs: 'Anjali · Namaste (Opcional)',
    shortLabelEs: 'Saludo Namaste',
    emoji: '🙏',
    descriptionEs:
        'Opcional 2D/3D: une ambas palmas abiertas a la misma altura frente al pecho por 0.65 s.',
    action: VrMudraSemanticAction.anjaliGreet,
    leftPattern: VrMudraHandPattern(
      index: VrMudraDigitFilter.extended,
      middle: VrMudraDigitFilter.extended,
      ring: VrMudraDigitFilter.extended,
      little: VrMudraDigitFilter.extendedOrArched,
    ),
    rightPattern: VrMudraHandPattern(
      index: VrMudraDigitFilter.extended,
      middle: VrMudraDigitFilter.extended,
      ring: VrMudraDigitFilter.extended,
      little: VrMudraDigitFilter.extendedOrArched,
    ),
    holdDuration: Duration(milliseconds: 650),
    cooldown: Duration(milliseconds: 1400),
    priority: 28,
    enabled: false,
  );

  static const VrMudraRule hakiniRule = VrMudraRule(
    id: idHakiniItzli,
    nameEs: 'Hakini · Esfera Itzli (Opcional)',
    shortLabelEs: 'Invocar Itzli',
    emoji: '🤲',
    descriptionEs:
        'Opcional 2D/3D: enfrenta ambas manos con dedos arqueados formando una esfera por 0.65 s.',
    action: VrMudraSemanticAction.hakiniInvokeItzli,
    leftPattern: VrMudraHandPattern(
      index: VrMudraDigitFilter.arched,
      middle: VrMudraDigitFilter.arched,
      ring: VrMudraDigitFilter.arched,
    ),
    rightPattern: VrMudraHandPattern(
      index: VrMudraDigitFilter.arched,
      middle: VrMudraDigitFilter.arched,
      ring: VrMudraDigitFilter.arched,
    ),
    holdDuration: Duration(milliseconds: 650),
    cooldown: Duration(milliseconds: 1500),
    priority: 26,
    enabled: false,
  );

  /// Minimal orthogonal default catalog for single-camera 1D reliability:
  /// - **4 Core Discrete Rules Enabled by Default** (all pairwise separated by
  ///   >= 2 fingers or a disjoint geometric channel — zero Hamming-1 collisions!):
  ///   1. `✊✊ Vajra` (Back / Exit — bimanual closed fists)
  ///   2. `👌 Gyan` (Confirm — thumb-index contact ring)
  ///   3. `🤟 Agni` (Menu — thumb-agnostic Index + Pinky horns)
  ///   4. `👍 Shikhara` (Jump — Thumb extended, 4 fingers closed)
  /// - **4 Optional / Advanced Rules Disabled by Default** (toggleable in UI
  ///   for multi-camera 2D/3D setups): `🤙 Shaka`, `✋ Abhaya`, `🙏 Anjali`, `🤲 Hakini`.
  static List<VrMudraRule> defaults() => <VrMudraRule>[
    // CORE 1 (Prio 30): Bimanual Double Fist (Vajra) -> Back / Exit experience
    const VrMudraRule(
      id: idVajraBack,
      nameEs: 'Vajra · Doble Puño',
      shortLabelEs: 'Volver / Salir',
      emoji: '✊✊',
      descriptionEs:
          'Cierra ambas manos en puño por 0.75 s para volver atrás o salir.',
      action: VrMudraSemanticAction.backExit,
      leftPattern: VrMudraHandPattern(
        index: VrMudraDigitFilter.folded,
        middle: VrMudraDigitFilter.folded,
        ring: VrMudraDigitFilter.folded,
        little: VrMudraDigitFilter.folded,
      ),
      rightPattern: VrMudraHandPattern(
        index: VrMudraDigitFilter.folded,
        middle: VrMudraDigitFilter.folded,
        ring: VrMudraDigitFilter.folded,
        little: VrMudraDigitFilter.folded,
      ),
      holdDuration: Duration(milliseconds: 750),
      cooldown: Duration(milliseconds: 1500),
      priority: 30,
    ),

    // CORE 2 (Prio 22): Gyan (curved fingertip + thumb contact) -> Confirm
    const VrMudraRule(
      id: idGyanConfirm,
      nameEs: 'Gyan · Pinza',
      shortLabelEs: 'Confirmar',
      emoji: '👌',
      descriptionEs:
          'Junta el pulgar con uno o varios dedos de la misma mano. Mantén la pinza 0,38 s para confirmar y suelta para repetir.',
      action: VrMudraSemanticAction.confirmSelect,
      rightPattern: gyanPinch,
      matchEitherHand: true,
      holdDuration: Duration(milliseconds: 380),
      cooldown: Duration(milliseconds: 850),
      priority: 22,
    ),

    // CORE 3 (Prio 20): Agni / Horns (Index + Pinky extended, M/R folded, thumb agnostic!) -> Menu
    const VrMudraRule(
      id: idAgniMenu,
      nameEs: 'Agni · Mano Menú',
      shortLabelEs: 'Menú VR',
      emoji: '🤟',
      descriptionEs:
          'Levanta índice y meñique (medio y anular cerrados, pulgar libre) por 0.55 s para Menú.',
      action: VrMudraSemanticAction.toggleMenu,
      rightPattern: VrMudraHandPattern(
        index: VrMudraDigitFilter.extended,
        middle: VrMudraDigitFilter.folded,
        ring: VrMudraDigitFilter.folded,
        little: VrMudraDigitFilter.extended,
      ),
      matchEitherHand: true,
      holdDuration: Duration(milliseconds: 550),
      cooldown: Duration(milliseconds: 1300),
      priority: 20,
    ),

    // CORE 4 (Prio 16): Shikhara / Merudanda (Thumb extended, all 4 fingers folded) -> Jump
    const VrMudraRule(
      id: idMerudandaJump,
      nameEs: 'Shikhara · Pulgar Arriba',
      shortLabelEs: 'Saltar',
      emoji: '👍',
      descriptionEs:
          'Pulgar arriba con los 4 dedos cerrados por 0.35 s para saltar.',
      action: VrMudraSemanticAction.jump,
      rightPattern: VrMudraHandPattern(
        thumb: VrMudraDigitFilter.extended,
        index: VrMudraDigitFilter.folded,
        middle: VrMudraDigitFilter.folded,
        ring: VrMudraDigitFilter.folded,
        little: VrMudraDigitFilter.folded,
        requireNoThumbContact: true,
      ),
      matchEitherHand: true,
      holdDuration: Duration(milliseconds: 350),
      cooldown: Duration(milliseconds: 900),
      priority: 16,
    ),

    // OPTIONAL (disabled by default in 1D — Hamming-1 with 👍 and 🤟)
    const VrMudraRule(
      id: idShakaRecenter,
      nameEs: 'Vayu · Shaka (Opcional)',
      shortLabelEs: 'Recentrar',
      emoji: '🤙',
      descriptionEs:
          'Opcional 2D/3D: pulgar y meñique extendidos (índice, medio y anular cerrados) por 0.65 s.',
      action: VrMudraSemanticAction.recenterView,
      rightPattern: VrMudraHandPattern(
        thumb: VrMudraDigitFilter.extended,
        index: VrMudraDigitFilter.folded,
        middle: VrMudraDigitFilter.folded,
        ring: VrMudraDigitFilter.folded,
        little: VrMudraDigitFilter.extended,
      ),
      matchEitherHand: true,
      holdDuration: Duration(milliseconds: 650),
      cooldown: Duration(milliseconds: 1300),
      priority: 18,
      enabled: false,
    ),

    // OPTIONAL (disabled by default in 1D so relaxed open palms never misfire)
    const VrMudraRule(
      id: idAbhayaPassthrough,
      nameEs: 'Abhaya · Palma Abierta (Opcional)',
      shortLabelEs: 'Vista Real',
      emoji: '✋',
      descriptionEs:
          'Opcional: palma abierta 5 dedos por 0.90 s alterna Vista Real (siempre frena al caminar).',
      action: VrMudraSemanticAction.togglePassthrough,
      rightPattern: VrMudraHandPattern(
        thumb: VrMudraDigitFilter.extended,
        index: VrMudraDigitFilter.extended,
        middle: VrMudraDigitFilter.extended,
        ring: VrMudraDigitFilter.extended,
        little: VrMudraDigitFilter.extended,
        requireNoThumbContact: true,
      ),
      matchEitherHand: true,
      holdDuration: Duration(milliseconds: 900),
      cooldown: Duration(milliseconds: 1700),
      priority: 12,
      enabled: false,
    ),

    // OPTIONAL bimanual mystical rules (spatial proximity checked in command engine)
    anjaliRule,
    hakiniRule,
  ];
}

/// Mutable reactive registry of built-in and custom user-recorded vMudra rules.
class VrMudraActionRegistry extends ChangeNotifier with VrSintReactiveMixin {
  VrMudraActionRegistry({List<VrMudraRule>? initialRules})
    : _rules = List<VrMudraRule>.from(
        initialRules ?? VrStandardMudraCatalog.defaults(),
      );

  final List<VrMudraRule> _rules;
  // Rebuild only when the catalog changes. Equal scores keep registration order.
  List<VrMudraRule>? _rankedCandidates;
  bool _handednessSwapped = false;
  int _customCounter = 1;

  List<VrMudraRule> get rules => List<VrMudraRule>.unmodifiable(_rules);

  bool get handednessSwapped => _handednessSwapped;

  void setHandednessSwapped(bool swapped) {
    if (_handednessSwapped == swapped) return;
    _handednessSwapped = swapped;
    notifyListeners();
  }

  void registerRule(VrMudraRule rule) {
    _rules.removeWhere((r) => r.id == rule.id);
    _rules.add(rule);
    _rulesChanged();
  }

  void removeRule(String id) {
    final before = _rules.length;
    _rules.removeWhere((r) => r.id == id);
    if (_rules.length != before) _rulesChanged();
  }

  void setRuleEnabled(String id, bool enabled) {
    final idx = _rules.indexWhere((r) => r.id == id);
    if (idx < 0 || _rules[idx].enabled == enabled) return;
    _rules[idx] = _rules[idx].copyWith(enabled: enabled);
    _rulesChanged();
  }

  /// Returns whether a rule with [id] exists and is currently enabled.
  bool isRuleEnabled(String id) {
    for (final r in _rules) {
      if (r.id == id) return r.enabled;
    }
    return false;
  }

  /// Returns the rule matching [id], or `null` if not registered.
  VrMudraRule? ruleById(String id) {
    for (final r in _rules) {
      if (r.id == id) return r;
    }
    return null;
  }

  void resetToDefaults() {
    _rules
      ..clear()
      ..addAll(VrStandardMudraCatalog.defaults());
    _rulesChanged();
  }

  /// Captures the user's currently tracked hand posture(s) as a brand-new
  /// custom combinatorial vMudra rule bound to [action].
  VrMudraRule? recordFromLiveReading({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
    required VrMudraSemanticAction action,
    String? customNameEs,
    Duration holdDuration = const Duration(milliseconds: 600),
  }) {
    final hasLeft = left != null && left.isTracked;
    final hasRight = right != null && right.isTracked;
    if (!hasLeft && !hasRight) return null;

    final leftPattern = hasLeft
        ? VrMudraHandPattern.fromExactSignature(left.signature)
        : null;
    final rightPattern = hasRight
        ? VrMudraHandPattern.fromExactSignature(right.signature)
        : null;
    final singleHand = hasLeft != hasRight;
    final index = _customCounter++;
    final rule = VrMudraRule(
      id: 'custom_mudra_$index',
      nameEs: customNameEs ?? 'Mi vMudra #$index (${action.labelEs})',
      shortLabelEs: action.labelEs,
      emoji: action.emoji,
      descriptionEs:
          'vMudra grabado en vivo · ${singleHand ? '1 mano' : 'bimanual'} '
          '(#${(right ?? left)!.ternaryIndex}/242).',
      action: action,
      leftPattern: leftPattern,
      rightPattern: rightPattern,
      matchEitherHand: singleHand,
      holdDuration: holdDuration,
      priority: 40,
      isCustom: true,
    );
    registerRule(rule);
    return rule;
  }

  void _rulesChanged() {
    _rankedCandidates = null;
    notifyListeners();
  }

  List<VrMudraRule> _rankCandidates() {
    final ranked = <({VrMudraRule rule, int score, int order})>[];
    for (var i = 0; i < _rules.length; i++) {
      final rule = _rules[i];
      // Anjali and Hakini compare both palms in the geometric matcher.
      if (!rule.enabled ||
          rule.id == VrStandardMudraCatalog.idAnjaliGreet ||
          rule.id == VrStandardMudraCatalog.idHakiniItzli) {
        continue;
      }
      final score =
          rule.priority * 100 +
          (rule.leftPattern?.specificity ?? 0) +
          (rule.rightPattern?.specificity ?? 0);
      if (score >= 0) ranked.add((rule: rule, score: score, order: i));
    }
    ranked.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.order.compareTo(b.order);
    });
    return [for (final entry in ranked) entry.rule];
  }

  /// Resolves the highest-priority enabled rule matching [left] and [right].
  VrMudraRule? matchBestRule({
    required VrMudraHandReading? left,
    required VrMudraHandReading? right,
  }) {
    final candidates = _rankedCandidates ??= _rankCandidates();
    for (final rule in candidates) {
      if (rule.matches(
        left: left,
        right: right,
        handednessSwapped: _handednessSwapped,
      )) {
        return rule;
      }
    }
    return null;
  }
}
