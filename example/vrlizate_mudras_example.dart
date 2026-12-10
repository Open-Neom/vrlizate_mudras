import 'package:vrlizate_mudras/vrlizate_mudras.dart';

/// Minimal example inspecting canonical semantic eMudra actions.
Map<String, String> listCanonicalActions() {
  return {
    for (final action in VrMudraSemanticAction.values)
      action.name: action.labelEs,
  };
}

void main() {
  final actions = listCanonicalActions();
  assert(actions.containsKey('confirmSelect'));
}
