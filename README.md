# vrlizate_mudras

Combinatorial **eMudra** hand-gesture reader, **Dhyana** stacked-hand activation gate,
**Padacara** finger-walk locomotion engine, and interactive action catalog UI for the
VRlizate SDK.

## Key Capabilities

- **5-Digit × 3-State Topology Reader (`VrMudraTopologyReader`)**: Classifies each digit
  (Thumb, Index, Middle, Ring, Pinky) into Extended (`E`), Arched (`A`), or Folded (`F`)
  using scale-invariant 3D joint angles + distance ratios with temporal EMA smoothing and
  Schmitt-trigger hysteresis (`3^5 = 243` curl configurations per hand, `59,049` bimanual).
- **Dhyana Activation Gate (`VrMudraGate`)**: Place one hand stacked over the other for
  `0.60 s` to cleanly arm or disarm eMudra reading and eliminate accidental triggers.
- **Padacara Finger-Walk + Index Compass (`VrMudraFingerWalkDetector`)**: Move the left
  index and middle fingers in a walking cadence to control locomotion speed proportionally
  to step intensity, while optionally pointing the right index finger for 360-degree steering
  (or holding left fist + right index for steady hands-free cruise). Works with a single
  smartphone camera or dual-device tracking without needing a physical joystick.
- **Declarative Action Registry & Custom Recorder (`VrMudraActionRegistry`)**: Built-in
  mutually-disjoint standard eMudras (Confirm, Passthrough/Brake, Recenter, Jump, Menu,
  Back) plus one-tap live capture of custom user eMudra bindings.
- **Interactive Reader & Catalog UI (`VrMudraCatalogPanel`)**: Real-time 5-finger visual
  telemetry, walk-cadence meter, 1D/2D/3D multi-camera role badge, left-handed toggle, and
  live custom eMudra recording.
- **Multi-View Fusion & Micro-MLP Veto (`VrMultiViewMudraFusion`)**: Fuses per-digit
  observations across Visor (1D), Joystick (2D), and Desktop Faro (3D) cameras with zero-cut
  handoff, isotropic `worldLandmarks21` geometry, Chakra-Turn 360° rotation, Anjali/Hakini
  hooks, and a HaGRID-style 12-20-8 Micro-MLP `no_gesture` false-positive veto.
