import 'package:flutter/material.dart';
import 'package:vrlizate/vrlizate.dart'
    show VrDigitCurlState, VrVMudraCameraRole;

import '../vr_mudra_action_registry.dart';
import '../vr_mudra_combinatorics.dart';
import '../vr_mudra_command_engine.dart';
import '../vr_mudra_finger_walk_detector.dart';
import '../vr_mudra_multiview_fusion.dart';
import '../vr_mudra_topology_reader.dart';

/// Interactive **Lector & Catálogo de vMudras** panel.
///
/// Displays live 5-digit `E/A/F` readings for both hands, Dhyana stacked-hands
/// arming controls, Padacara finger-walk cadence meter, the built-in vMudra
/// command catalog, and a one-tap live custom vMudra recorder.
class VrMudraCatalogPanel extends StatefulWidget {
  const VrMudraCatalogPanel({
    super.key,
    required this.engine,
    this.onClose,
    this.onOpenSanctuary,
    this.compact = false,
    this.inWorld = false,
  });

  final VrMudraCommandEngine engine;
  final VoidCallback? onClose;
  final VoidCallback? onOpenSanctuary;
  final bool compact;

  /// Use text and larger targets on stereo textures, independent of emoji fonts.
  final bool inWorld;

  @override
  State<VrMudraCatalogPanel> createState() => _VrMudraCatalogPanelState();
}

class _VrMudraCatalogPanelState extends State<VrMudraCatalogPanel> {
  VrMudraSemanticAction _recordAction = VrMudraSemanticAction.customCommand;
  String? _recordToast;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        widget.engine.stateNotifier,
        widget.engine.registry,
      ]),
      builder: (context, _) {
        final state = widget.engine.latestState;
        final registry = widget.engine.registry;
        final armed = state.isArmed;

        return Material(
          color: Colors.transparent,
          child: Container(
            key: const ValueKey('vr_mudra_catalog_panel'),
            constraints: BoxConstraints(
              maxWidth: widget.compact ? 420 : 540,
              maxHeight: widget.compact ? 380 : 560,
            ),
            decoration: BoxDecoration(
              color: const Color(0xEC071122),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: armed
                    ? const Color(0xFF34D399).withValues(alpha: 0.70)
                    : const Color(0xFF38BDF8).withValues(alpha: 0.45),
                width: 1.4,
              ),
              boxShadow: const <BoxShadow>[
                BoxShadow(
                  color: Color(0xAA000000),
                  blurRadius: 24,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _buildHeader(state, armed),
                const Divider(height: 1, color: Colors.white12),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _buildControlsStrip(state, registry),
                        const SizedBox(height: 10),
                        _buildLiveReaderCard(state),
                        const SizedBox(height: 10),
                        _buildLocomotionOverviewCard(state, registry),
                        const SizedBox(height: 10),
                        _buildRecorderCard(state, registry),
                        const SizedBox(height: 10),
                        _buildRulesList(registry),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(VrMudraFrameState state, bool armed) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: armed ? const Color(0x3334D399) : const Color(0x3338BDF8),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: armed
                    ? const Color(0xFF34D399)
                    : const Color(0xFF38BDF8),
              ),
            ),
            child: Text(
              widget.inWorld
                  ? (armed ? 'ACTIVO' : 'EN ESPERA')
                  : (armed ? '🪷 vMudras ACTIVOS' : '🪷 EN ESPERA'),
              style: TextStyle(
                color: armed
                    ? const Color(0xFF6EE7B7)
                    : const Color(0xFF7DD3FC),
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  widget.inWorld
                      ? 'Lector de vMudras'
                      : 'Lector Interfaz vMudras',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  widget.inWorld
                      ? 'Prueba tus gestos aquí sin mover al personaje.'
                      : state.topology != VrMudraTrackingTopology.none
                      ? '${state.topology.labelEs} · ${VrMudraCombinatorics.singleHandCurlSpace} posturas/mano'
                      : '${VrMudraCombinatorics.singleHandCurlSpace} posturas/mano · '
                            '${VrMudraCombinatorics.bimanualCurlSpace} bimanuales',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.inWorld || state.topology.isMultiView
                        ? const Color(0xFF6EE7B7)
                        : Colors.white54,
                    fontSize: 10,
                    fontWeight: state.topology.isMultiView
                        ? FontWeight.w700
                        : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onClose != null)
            IconButton(
              key: const ValueKey('vr_mudra_catalog_close'),
              onPressed: widget.onClose,
              icon: const Icon(Icons.close_rounded, color: Colors.white70),
              tooltip: widget.inWorld ? 'Cerrar catálogo' : null,
              iconSize: widget.inWorld ? 26 : 20,
              style: widget.inWorld
                  ? IconButton.styleFrom(
                      minimumSize: const Size.square(48),
                      backgroundColor: const Color(0xFF233952),
                    )
                  : null,
              visualDensity: widget.inWorld
                  ? VisualDensity.standard
                  : VisualDensity.compact,
            ),
        ],
      ),
    );
  }

  Widget _buildControlsStrip(
    VrMudraFrameState state,
    VrMudraActionRegistry registry,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: <Widget>[
        _ModeChip(
          chipKey: const ValueKey('vr_mudra_toggle_armed'),
          active: state.isArmed,
          activeColor: const Color(0xFF34D399),
          label: state.isArmed ? 'Lectura: ON' : 'Activar lectura',
          icon: Icons.pan_tool_alt_rounded,
          onTap: () => widget.engine.setArmed(!state.isArmed),
        ),
        _ModeChip(
          chipKey: const ValueKey('vr_mudra_toggle_gate'),
          active: state.gate.requireGate,
          activeColor: const Color(0xFFFBBF24),
          label: state.gate.requireGate
              ? (widget.inWorld
                    ? 'Manos superpuestas'
                    : 'Seguro 🙌 Manos superpuestas')
              : 'Siempre activo',
          icon: Icons.verified_user_rounded,
          onTap: () => widget.engine.setRequireGate(!state.gate.requireGate),
        ),
        _ModeChip(
          chipKey: const ValueKey('vr_mudra_toggle_handedness'),
          active: registry.handednessSwapped,
          activeColor: const Color(0xFFA78BFA),
          label: registry.handednessSwapped ? 'Modo Zurdo' : 'Mano Izq. Camina',
          icon: Icons.swap_horiz_rounded,
          onTap: () =>
              registry.setHandednessSwapped(!registry.handednessSwapped),
        ),
        if (widget.onOpenSanctuary != null)
          _ModeChip(
            chipKey: const ValueKey('vr_mudra_open_sanctuary'),
            active: true,
            activeColor: const Color(0xFFF59E0B),
            label: widget.inWorld
                ? 'Tutorial del Santuario'
                : '🪷 Santuario Tutorial',
            icon: Icons.auto_awesome_rounded,
            onTap: widget.onOpenSanctuary!,
          ),
      ],
    );
  }

  Widget _buildLiveReaderCard(VrMudraFrameState state) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1B33),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'LECTURA EN VIVO (5 DEDOS · 1D / 2D / 3D)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Color(0xFF7DD3FC),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _CamRoleDot(
                label: 'C1',
                active: state.activeCameras.contains(
                  VrVMudraCameraRole.visorUltraWide,
                ),
              ),
              const SizedBox(width: 3),
              _CamRoleDot(
                label: 'C3',
                active: state.activeCameras.contains(
                  VrVMudraCameraRole.joystickUpward,
                ),
              ),
              const SizedBox(width: 3),
              _CamRoleDot(
                label: 'PC',
                active: state.activeCameras.contains(
                  VrVMudraCameraRole.desktopFaro,
                ),
              ),
              if (state.gate.holdProgress > 0.01) ...<Widget>[
                const SizedBox(width: 6),
                Text(
                  '${widget.inWorld ? '' : '🙌 '}${(state.gate.holdProgress * 100).round()}%',
                  style: const TextStyle(
                    color: Color(0xFFFBBF24),
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _HandLiveColumn(title: 'Mano Izq.', reading: state.left),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HandLiveColumn(
                  title: 'Mano Der.',
                  reading: state.right,
                ),
              ),
            ],
          ),
          if (state.chargingRule != null) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: state.chargingProgress,
                minHeight: 6,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF34D399),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Cargando ${state.chargingRule!.emoji} ${state.chargingRule!.nameEs} '
              '(${(state.chargingProgress * 100).round()}%)',
              style: const TextStyle(
                color: Color(0xFF6EE7B7),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLocomotionOverviewCard(
    VrMudraFrameState state,
    VrMudraActionRegistry registry,
  ) {
    final walk = state.walk;
    final walkSide = registry.handednessSwapped ? 'Derecha' : 'Izquierda';
    final compassSide = registry.handednessSwapped ? 'Izquierda' : 'Derecha';
    final pct = (walk.intensity * 100).round();

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1D2C),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: walk.isMoving
              ? const Color(0xFF34D399).withValues(alpha: 0.75)
              : const Color(0xFF38BDF8).withValues(alpha: 0.30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  widget.inWorld
                      ? 'Caminar y girar al cerrar el catálogo'
                      : '✌️🚶 Padacāra · Caminata + ☝️ Brújula',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.2,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                walk.isMoving
                    ? '${walk.mode.labelEs} · $pct%'
                    : (walk.stanceReady ? 'Listo · mueve dedos' : 'Reposo'),
                style: TextStyle(
                  color: walk.isMoving
                      ? const Color(0xFF34D399)
                      : Colors.white60,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            widget.inWorld
                ? 'Junta las manos abiertas durante medio segundo para activar los gestos.\n'
                      'Alterna índice y medio de la mano ${walkSide.toLowerCase()} para caminar.\n'
                      'Señala con la ${compassSide.toLowerCase()} para marcar el rumbo.\n'
                      'Para girar, haz una pinza con la ${walkSide.toLowerCase()} y desliza la ${compassSide.toLowerCase()}.'
                : '1) Activar (🙌 0.48 s): junta ambas manos abiertas frente a ti.\n'
                      '2) Caminar (✌️ $walkSide): alterna índice y medio + ☝️ $compassSide brújula 360°.\n'
                      '3) Girar Mundo (👌 $walkSide + deslizar $compassSide): rota el horizonte 360°.\n'
                      '4) 4 Sellos 1D sin colisión: 👌 Confirmar · 👍 Saltar · 🤟 Menú · ✊✊ Volver.',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10.0,
              height: 1.34,
            ),
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: state.worldTurn.active
                  ? state.worldTurn.intensity.clamp(0.0, 1.0)
                  : (walk.intensity / 1.15).clamp(0.0, 1.0),
              minHeight: 7,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(
                state.worldTurn.active
                    ? const Color(0xFFFBBF24)
                    : (walk.mode == VrMudraWalkMode.fistCompassCruise
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF34D399)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            state.worldTurn.active
                ? '🌀 Chakra-Turn activo · Giro (${state.worldTurn.lookX.toStringAsFixed(2)}, ${state.worldTurn.lookY.toStringAsFixed(2)})'
                : 'Pasos: ${walk.stepCount} · '
                      'Brújula: ${walk.hasCompassSteering ? 'Activa (${walk.steerX.toStringAsFixed(2)}, ${walk.forwardY.toStringAsFixed(2)})' : 'Hacia tu mirada'}',
            style: const TextStyle(color: Colors.white54, fontSize: 9.8),
          ),
        ],
      ),
    );
  }

  Widget _buildRecorderCard(
    VrMudraFrameState state,
    VrMudraActionRegistry registry,
  ) {
    final canRecord = state.hasAnyTrackedHand;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF131830),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x44A78BFA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'GRABAR vMudra PERSONALIZADO (243+ COMBINACIONES)',
            style: TextStyle(
              color: Color(0xFFC4B5FD),
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: <Widget>[
              for (final action in VrMudraSemanticAction.values)
                ChoiceChip(
                  label: Text(
                    '${action.emoji} ${action.labelEs}',
                    style: const TextStyle(fontSize: 10),
                  ),
                  selected: _recordAction == action,
                  selectedColor: const Color(0xFF4C1D95),
                  backgroundColor: const Color(0xFF1E293B),
                  labelStyle: const TextStyle(color: Colors.white),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _recordAction = action),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: ElevatedButton.icon(
                  key: const ValueKey('vr_mudra_record_current'),
                  onPressed: canRecord
                      ? () {
                          final recorded = registry.recordFromLiveReading(
                            left: state.left,
                            right: state.right,
                            action: _recordAction,
                          );
                          setState(() {
                            _recordToast = recorded != null
                                ? 'Guardado: ${recorded.nameEs} (${recorded.signaturePreview})'
                                : 'Muestra al menos una mano en cámara.';
                          });
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C3AED),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.white12,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                  icon: const Icon(Icons.fiber_manual_record_rounded, size: 16),
                  label: Text(
                    canRecord
                        ? 'Grabar postura actual → ${_recordAction.labelEs}'
                        : 'Muestra tu mano para grabar vMudra',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_recordToast != null) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              _recordToast!,
              style: const TextStyle(
                color: Color(0xFF6EE7B7),
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRulesList(VrMudraActionRegistry registry) {
    final activeCount = registry.rules.where((r) => r.enabled).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'COMANDOS vMudra ($activeCount ACTIVOS · ÓPTIMO 1D)',
          style: const TextStyle(
            color: Colors.white60,
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        for (final rule in registry.rules)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: rule.enabled
                  ? const Color(0xFF0E1B33)
                  : const Color(0xFF09101E),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: rule.isCustom ? const Color(0x66A78BFA) : Colors.white12,
              ),
            ),
            child: Row(
              children: <Widget>[
                if (!widget.inWorld) ...[
                  Text(rule.emoji, style: const TextStyle(fontSize: 18)),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${rule.nameEs} · ${rule.shortLabelEs}',
                        style: TextStyle(
                          color: rule.enabled ? Colors.white : Colors.white38,
                          fontSize: 11.2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${rule.signaturePreview} · ${(rule.holdDuration.inMilliseconds / 1000.0).toStringAsFixed(2)} s',
                        style: const TextStyle(
                          color: Color(0xFF7DD3FC),
                          fontSize: 9.5,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
                if (rule.isCustom)
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFF87171),
                      size: 18,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => registry.removeRule(rule.id),
                  ),
                Switch(
                  value: rule.enabled,
                  activeThumbColor: const Color(0xFF34D399),
                  onChanged: (v) => registry.setRuleEnabled(rule.id, v),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _HandLiveColumn extends StatelessWidget {
  const _HandLiveColumn({required this.title, required this.reading});

  final String title;
  final VrMudraHandReading reading;

  @override
  Widget build(BuildContext context) {
    final digits = <(String, VrDigitCurlState, double)>[
      ('P', reading.signature.thumb, reading.thumbCurl),
      ('I', reading.signature.index, reading.indexCurl),
      ('M', reading.signature.middle, reading.middleCurl),
      ('A', reading.signature.ring, reading.ringCurl),
      ('Ñ', reading.signature.little, reading.pinkyCurl),
    ];

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF091326),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: reading.isTracked ? const Color(0x6634D399) : Colors.white10,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              Text(
                reading.isTracked ? '#${reading.ternaryIndex}' : '',
                style: TextStyle(
                  color: reading.isTracked
                      ? const Color(0xFF6EE7B7)
                      : Colors.white38,
                  fontSize: 9.5,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              for (final d in digits)
                _DigitBadge(
                  letter: d.$1,
                  state: d.$2,
                  tracked: reading.isTracked,
                ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            reading.isTracked ? reading.signature.code : 'Sin mano en cámara',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white70,
              fontSize: 9.5,
              fontFamily: reading.isTracked ? 'monospace' : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _DigitBadge extends StatelessWidget {
  const _DigitBadge({
    required this.letter,
    required this.state,
    required this.tracked,
  });

  final String letter;
  final VrDigitCurlState state;
  final bool tracked;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    if (!tracked) {
      bg = Colors.white10;
    } else {
      bg = switch (state) {
        VrDigitCurlState.extended => const Color(0xFF059669),
        VrDigitCurlState.arched => const Color(0xFFD97706),
        VrDigitCurlState.folded => const Color(0xFF334155),
      };
    }

    return Container(
      width: 28,
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: <Widget>[
          Text(
            letter,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 8,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            tracked ? state.symbol : '·',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _CamRoleDot extends StatelessWidget {
  const _CamRoleDot({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: active ? const Color(0x3334D399) : Colors.white10,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: active ? const Color(0xFF34D399) : Colors.white12,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: active ? const Color(0xFF6EE7B7) : Colors.white38,
          fontSize: 8.2,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    this.chipKey,
    required this.active,
    required this.activeColor,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final Key? chipKey;
  final bool active;
  final Color activeColor;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: chipKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? activeColor.withValues(alpha: 0.20)
              : const Color(0xFF0F1B30),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? activeColor : Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 13.5,
              color: active ? activeColor : Colors.white60,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : Colors.white70,
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
