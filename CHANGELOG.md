## 1.0.0

* Initial release of `vrlizate_mudras`:
  * High-precision 21-landmark 5-finger `E/A/F` topology reader with EMA + hysteresis.
  * Dhyana stacked-hand arm/disarm activation gate (`VrMudraGate`).
  * Padacara finger-walk locomotion detector (`VrMudraFingerWalkDetector`) with proportional
    cadence speed, 360-degree right-index steering compass, and fist+index cruise fallback.
  * Combinatorial `VrMudraActionRegistry`, `VrStandardMudraCatalog`, and `VrMudraCommandEngine`.
  * Interactive `VrMudraCatalogPanel` live telemetry & custom eMudra recorder widget.
