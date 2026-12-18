# vrlizate_mudras

![Arquitectura de vrlizate_mudras](doc/overview.png)

Lector combinatorio de **vMudras** (gestos de mano de 21 puntos) para el **VRlizate SDK** (`v1.0.0`): compuerta de activación **Dhyana**, locomoción sin mando mediante caminata de dedos **Padacāra**, giro de 360° **Chakra-Turn**, fusión multi-cámara **1D / 2D / 3D** y panel visual de catálogo y grabación de gestos propios.

> Versión actual: **1.0.0**. Consulta [CHANGELOG.md](CHANGELOG.md). Permite controlar experiencias VR completamente manos libres usando la cámara del smartphone visor, el segundo teléfono o la Estación Faro.

---

## ¿Qué resuelve y cuándo usarlo?

- **Interacción VR sin controles físicos:** clasifica cada uno de los 5 dedos en **Extendido (`E`)**, **Arqueado (`A`)** o **Cerrado (`F`)** usando ángulos 3D invariantes a la escala (`3^5 = 243` configuraciones por mano, `59,049` bimanuales).
- **Cero disparos accidentales (`VrMudraGate`):** la compuerta **Dhyana** (apilar una mano sobre la otra durante `0.60 s`) arma o desarma la lectura de gestos de forma deliberada.
- **Caminar y girar sin joystick:** con **Padacāra** (`VrMudraFingerWalkDetector`) mueves los dedos índice y medio para caminar a velocidad proporcional y giras 360° con **Chakra-Turn** (`VrMudraWorldTurnDetector`).
- **Filtro anti-falsos positivos y fusión tri-cámara:** `VrMultiViewMudraFusion` combina observaciones del visor (1D), teléfono mando (2D) y Estación Faro PC (3D) con un clasificador ligero Micro-MLP (`no_gesture`).

---

## Instalación

```yaml
dependencies:
  vrlizate_mudras: ^1.0.0
  vrlizate: ^1.13.0
```

---

## Ejemplos de implementación

Consulta los 3 escenarios verificables en [example/vrlizate_mudras_example.dart](example/vrlizate_mudras_example.dart).

### 1. Listar las acciones semánticas estándar de vMudras

```dart
import 'package:vrlizate_mudras/vrlizate_mudras.dart';

for (final action in VrMudraSemanticAction.values) {
  print('${action.emoji} ${action.name}: ${action.labelEs}');
}
// 👌 confirmSelect, ✋ togglePassthrough, 🤙 recenterView, 👍 jump, 🤟 toggleMenu, ...
```

### 2. Definir un vMudra combinatorio personalizado para tu app o juego

```dart
const openMapRule = VrMudraRule(
  id: 'custom_open_map',
  nameEs: 'Mapa Espacial',
  shortLabelEs: 'Mapa',
  emoji: '🗺️',
  descriptionEs: 'Extiende pulgar, índice y meñique durante 0.55 s.',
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
```

### 3. Mostrar el catálogo visual y grabador en vivo (`VrMudraCatalogPanel`)

```dart
// Incrusta el panel de diagnóstico y grabación de vMudras en tu pantalla de ajustes:
VrMudraCatalogPanel(
  registry: mudraRegistry,
  // Muestra telemetría de 5 dedos en tiempo real, cadencia Padacāra,
  // insignia 1D/2D/3D, modo zurdo y botón de grabación en 1 toque.
);
```

---

## API principal

| Componente | Función principal |
| --- | --- |
| `VrMudraTopologyReader` | Clasifica cada dedo (`E`/`A`/`F`) con suavizado EMA e histéresis Schmitt-trigger. |
| `VrMudraGate` | Compuerta **Dhyana** (`0.60 s`) para armar/desarmar lectura de gestos sin falsos positivos. |
| `VrMudraCommandEngine` | Evalúa reglas activas, tiempos de retención (*hold*) y enfriamiento (*cooldown*). |
| `VrMudraFingerWalkDetector` | Locomoción **Padacāra** con dedos índice/medio + brújula de dirección. |
| `VrMudraWorldTurnDetector` | Giro espacial continuo **Chakra-Turn** de 360° sin joystick. |
| `VrMudraActionRegistry` & `VrStandardMudraCatalog` | Catálogo estándar (Gyan, Abhaya, Shaka, Merudanda, Agni, Vajra, Anjali, Hakini) + grabación personalizada. |
| `VrMultiViewMudraFusion` & `VrMudraMlpClassifier` | Fusión tri-cámara (1D/2D/3D) y veto Micro-MLP contra gestos accidentales. |
| `VrMudraCatalogPanel` | Interfaz Flutter interactiva para probar, activar y grabar vMudras. |

---

## Verificación

```sh
flutter analyze
flutter test
```

## Licencia

Apache License 2.0 — consulta [LICENSE](LICENSE).
