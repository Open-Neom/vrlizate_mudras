## 1.0.0

* Initial release of `vrlizate_mudras`:
  * High-precision 21-landmark 5-finger `E/A/F` topology reader with isotropic `worldLandmarks21` support, anti-noise pipeline, EMA + Schmitt-trigger hysteresis, and minimal 6-core orthogonal 1D vMudra set.
  * HaGRID-style 12-20-8 Micro-MLP `no_gesture` classifier with hybrid false-positive veto and multi-view `indexMiddleSpreadOverride` preserving lateral spread without biasing `Padacāra` X phase.
  * Dhyana stacked-hand arm/disarm activation gate (`VrMudraGate`) and open-palm false-OK guard (`thumbContact` + flexed-index check).
  * Flip-proof `Padacāra` finger-walk locomotion detector (`VrMudraFingerWalkDetector`) with proportional cadence speed, 360-degree Chakra-Turn world rotation, right-index steering compass, and fist+index cruise fallback.
  * Multi-view 1D/2D/3D per-digit fusion (`VrMultiViewMudraFusion`) with zero-cut handoff across Visor, Joystick (`C3`), and Desktop Faro (`C_PC`) cameras.
  * Combinatorial `VrMudraActionRegistry`, `VrStandardMudraCatalog` (including `Anjali` Namaste greet and `Hakini` Itzli Sphere hooks), and `VrMudraCommandEngine`.
  * Interactive `VrMudraCatalogPanel` live telemetry, camera-role topology badge, and custom vMudra recorder widget.
