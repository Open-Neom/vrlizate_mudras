import 'package:flutter/foundation.dart';
import 'package:vrlizate/vrlizate.dart' show VrThumbContactChannel;
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

/// Escenario 1: Inspeccionar el catálogo semántico oficial de acciones vMudra.
void scenarioCanonicalSemanticActions() {
  final catalog = {
    for (final action in VrMudraSemanticAction.values)
      action.name: '${action.emoji} ${action.labelEs}',
  };

  assert(catalog.containsKey('confirmSelect'));
  assert(catalog.containsKey('togglePassthrough'));
  assert(catalog.containsKey('recenterView'));
  debugPrint('[1] Acciones vMudra estándar (${catalog.length}): $catalog');
}

/// Escenario 2: Crear una regla combinatoria personalizada (gesto de "puño + pulgar arriba"
/// o gesto personalizado para lanzar magia / abrir mapa sin mando físico).
void scenarioCustomCombinatorialRule() {
  const openMapRule = VrMudraRule(
    id: 'custom_open_map',
    nameEs: 'Mapa Espacial',
    shortLabelEs: 'Mapa',
    emoji: '🗺️',
    descriptionEs: 'Extiende índice y meñique con pulgar libre por 0.55 s.',
    action: VrMudraSemanticAction.customCommand,
    leftPattern: VrMudraHandPattern(
      thumb: VrMudraDigitFilter.extended,
      index: VrMudraDigitFilter.extended,
      middle: VrMudraDigitFilter.folded,
      ring: VrMudraDigitFilter.folded,
      little: VrMudraDigitFilter.extended,
      requireNoThumbContact: true,
    ),
    matchEitherHand: true,
    holdDuration: Duration(milliseconds: 550),
    isCustom: true,
    customPayload: 'open_minimap',
  );

  assert(!openMapRule.isBimanual && openMapRule.matchEitherHand);
  assert(openMapRule.customPayload == 'open_minimap');
  debugPrint(
    '[2] Regla personalizada "${openMapRule.nameEs}" lista '
    '(hold=${openMapRule.holdDuration.inMilliseconds} ms)',
  );
}

/// Escenario 3: Revisar patrones bimanuales opcionales (Anjali / Hakini) y
/// canal de pinza estándar (`VrStandardMudraCatalog.gyanPinch`).
void scenarioBimanualAndStandardPatterns() {
  const gyan = VrStandardMudraCatalog.gyanPinch;
  const anjali = VrStandardMudraCatalog.anjaliRule;
  const hakini = VrStandardMudraCatalog.hakiniRule;

  assert(gyan.thumbContact == VrThumbContactChannel.indexTip);
  assert(anjali.isBimanual && hakini.isBimanual);
  debugPrint(
    '[3] Gyan contact=${gyan.thumbContact?.name} | '
    'Bimanuales: ${anjali.shortLabelEs}, ${hakini.shortLabelEs}',
  );
}

void main() {
  scenarioCanonicalSemanticActions();
  scenarioCustomCombinatorialRule();
  scenarioBimanualAndStandardPatterns();
}
