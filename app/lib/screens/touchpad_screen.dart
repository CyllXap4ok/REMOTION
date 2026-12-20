import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../core/l10n.dart';
import '../main.dart';
import '../widgets/common.dart';

class TouchpadScreen extends StatefulWidget {
  const TouchpadScreen({super.key});

  @override
  State<TouchpadScreen> createState() => _TouchpadScreenState();
}

class _TouchpadScreenState extends State<TouchpadScreen> {
  // multi-touch state
  final Map<int, Offset> _ptrs = {};
  Size _size = Size.zero;
  DateTime _downTime = DateTime.now();
  Offset _downPos = Offset.zero;
  Offset _lastTapPos = Offset.zero;
  DateTime? _twoStart;
  Offset _lastMid2 = Offset.zero;
  double _lastDist2 = 0;
  // two-finger gesture classifier: 'none' (undecided) | 'scroll' | 'pinch'
  String _twoMode = 'none';
  double _startDist2 = 0;
  Offset _startMid2 = Offset.zero;
  double _scrollAccX = 0, _scrollAccY = 0;
  double _threeStartX = 0;
  bool _singleMoved = false;
  bool _dragActive = false;
  bool _pendingDragCandidate = false;
  bool _multiUsed = false;
  bool _twoMoved = false;
  bool _threeTriggered = false;
  // Ожидание второго действия: одиночный клик уходит только по истечении
  // таймера touchpad.maxTapMs (настройка «Задержка одиночного клика»).
  // Пока таймер идёт, второе касание рядом превращает тап в двойной тап /
  // двойной тап с перетаскиванием. _tapPending — одиночный клик ещё должен
  // уйти: таймер идёт либо второй тап уже начался и ещё не решил, станет ли
  // он двойным тапом или перетаскиванием.
  Timer? _tapTimer;
  bool _tapPending = false;
  double _pendingDx = 0, _pendingDy = 0;
  Timer? _flushTimer;
  Timer? _edgeTimer;
  int _edgeDir = 0;
  DateTime _lastEdgeMove = DateTime.now();
  // индикация касаний на тачпаде
  final ValueNotifier<int> _overlayTick = ValueNotifier<int>(0);
  final List<_Ripple> _ripples = [];

  // voice input
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _listening = false;
  String _voiceSent = '';
  bool _speechInit = false;

  @override
  void initState() {
    super.initState();
    _flushTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      _flush();
      if (_ptrs.isNotEmpty || _ripples.isNotEmpty) {
        final now = DateTime.now().millisecondsSinceEpoch;
        _ripples.removeWhere((r) => now - r.startMs > 420);
        _overlayTick.value++;
      }
    });
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _edgeTimer?.cancel();
    _tapTimer?.cancel();
    _overlayTick.dispose();
    if (_dragActive) _mouse({'action': 'up', 'button': 'left'});
    _speech.stop();
    super.dispose();
  }

  void _mouse(Map<String, dynamic> m) {
    if (!conn.connected) return;
    conn.send({'type': 'input.mouse', ...m});
  }

  void _key(Map<String, dynamic> m) {
    if (!conn.connected) return;
    conn.send({'type': 'input.key', ...m});
  }

  void _haptic([bool strong = false]) {
    final strength = store.getDouble('touchpad.hapticStrength', 50);
    if (!store.getBool('touchpad.haptic', true) || strength <= 0) return;
    if (store.getBool('touchpad.haptic', true)) {
      strong ? HapticFeedback.mediumImpact() : HapticFeedback.lightImpact();
    }
  }

  bool _gestureOn(String id) {
    final all = store.get('touchpad.gestures', const {});
    if (all is Map && all[id] is Map) return all[id]['enabled'] != false;
    return true;
  }

  // ---------------------------------------------------------------- flush
  void _flush() {
    if (_pendingDx != 0 || _pendingDy != 0) {
      _mouse({'action': 'move', 'dx': double.parse(_pendingDx.toStringAsFixed(2)), 'dy': double.parse(_pendingDy.toStringAsFixed(2))});
      _pendingDx = 0;
      _pendingDy = 0;
    }
    if (_scrollAccX.abs() > 0.02 || _scrollAccY.abs() > 0.02) {
      _mouse({
        'action': 'scroll',
        'dx': double.parse(_scrollAccX.toStringAsFixed(3)),
        'dy': double.parse(_scrollAccY.toStringAsFixed(3)),
      });
      _scrollAccX = 0;
      _scrollAccY = 0;
    }
  }

  void _queueMove(Offset delta) {
    final speed = delta.distance;
    final accel = store.getDouble('touchpad.accel', 0.35).clamp(0.0, 2.0);
    final sens = store.getDouble('touchpad.sensitivity', 1.0).clamp(0.2, 3.0);
    final f = sens * (1 + accel * (speed / 12.0).clamp(0.0, 2.0));
    _pendingDx += delta.dx * f;
    _pendingDy += delta.dy * f;
  }

  int _maxTapMs() => store.getInt('touchpad.maxTapMs', 175).clamp(50, 175);

  /// Таймер ожидания второго действия: если в течение maxTapMs не начнётся
  /// второе касание, отложенный одиночный клик уходит на ПК.
  void _scheduleSingleClick() {
    _tapTimer?.cancel();
    _tapTimer = Timer(Duration(milliseconds: _maxTapMs()), () {
      _tapTimer = null;
      _sendPendingSingleClick();
    });
  }

  void _sendPendingSingleClick() {
    _tapTimer?.cancel();
    _tapTimer = null;
    if (!_tapPending) return;
    _tapPending = false;
    _mouse({'action': 'click', 'button': 'left', 'count': 1});
    _haptic();
  }

  // -------------------------------------------------------------- pointer
  double _avgX() => _ptrs.values.isEmpty ? 0 : _ptrs.values.map((e) => e.dx).reduce((a, b) => a + b) / _ptrs.length;

  void _onDown(PointerDownEvent e) {
    _ptrs[e.pointer] = e.localPosition;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _ripples.add(_Ripple(e.localPosition, nowMs));
    if (_ripples.length > 12) _ripples.removeAt(0);
    _overlayTick.value++;
    final n = _ptrs.length;
    if (n == 1) {
      _singleMoved = false;
      _dragActive = false;
      _downTime = DateTime.now();
      _downPos = e.localPosition;
      // Окно второго тапа — время работы таймера одиночного клика (maxTapMs).
      final windowOpen = _tapPending && _tapTimer != null;
      final isSecondTap = windowOpen && (e.localPosition - _lastTapPos).distance < 80;
      _pendingDragCandidate = isSecondTap;
      if (isSecondTap) {
        // Второй тап внутри окна: отложенный одиночный клик отменяется —
        // вместо него будет двойной тап или перетаскивание.
        _tapTimer!.cancel();
        _tapTimer = null;
      } else if (windowOpen) {
        // Касание в стороне от первого тапа — вторым тапом не считается,
        // прежний одиночный клик уходит сразу.
        _sendPendingSingleClick();
      }
      _multiUsed = false;
      _threeTriggered = false;
    } else {
      _multiUsed = true;
      _pendingDragCandidate = false;
      if (n == 2) {
        if (_tapPending) {
          // В окне ожидания начался двухпальцевый жест (ПКМ): одиночный клик
          // первого тапа не подавляем и отправляем сразу, чтобы он пришёл
          // на ПК раньше ПКМ.
          _sendPendingSingleClick();
        }
        _twoMoved = false;
        _twoMode = 'none';
        _twoStart = DateTime.now();
        _scrollAccX = 0;
        _scrollAccY = 0;
        final pts = _ptrs.values.toList();
        _lastDist2 = (pts[0] - pts[1]).distance;
        _lastMid2 = (pts[0] + pts[1]) / 2;
        _startDist2 = _lastDist2;
        _startMid2 = _lastMid2;
      } else if (n == 3) {
        _twoMode = 'none';
        _threeStartX = _avgX();
        _threeTriggered = false;
      }
    }
  }

  void _onMove(PointerMoveEvent e) {
    final prev = _ptrs[e.pointer];
    if (prev == null) return;
    _ptrs[e.pointer] = e.localPosition;
    final n = _ptrs.length;
    if (n == 1) {
      if (_multiUsed) return; // leftover finger after a multi-touch gesture
      final total = (e.localPosition - _downPos).distance;
      if (_dragActive) {
        _queueMove(e.localPosition - prev);
      } else if (_pendingDragCandidate && total > 10) {
        _pendingDragCandidate = false;
        _dragActive = true;
        _singleMoved = true;
        _tapPending = false; // одиночный клик поглощён жестом перетаскивания
        _mouse({'action': 'down', 'button': 'left'});
        _queueMove(e.localPosition - prev);
        _haptic();
      } else if (total > 10) {
        _singleMoved = true;
        _queueMove(e.localPosition - prev);
      }
      _updateEdge(e.localPosition);
    } else if (n == 2) {
      final pts = _ptrs.values.toList();
      final dist = (pts[0] - pts[1]).distance;
      final mid = (pts[0] + pts[1]) / 2;
      final dMid = mid - _lastMid2;
      _lastMid2 = mid;
      final dSpan = dist - _lastDist2;
      _lastDist2 = dist;
      final zoomAllowed = store.getBool('touchpad.pinchZoom', true) && _gestureOn('pinch');
      if (_twoMode == 'none') {
        // Сначала определяем намерение жеста, потом действуем — без переключений
        // «скролл ↔ зум» посреди жеста.
        // Сравниваем ЧИСТОЕ смещение: изменение расстояния между пальцами
        // против смещения их середины (дрожание туда-сюда не копится).
        final netSpan = (dist - _startDist2).abs();
        final netMid = (mid - _startMid2).distance;
        if (!zoomAllowed) {
          if (netSpan + netMid >= 8) {
            _twoMode = 'scroll';
            _twoMoved = true;
          }
          return;
        }
        if (netSpan + netMid < 22) return; // ещё мало движения для решения
        _twoMoved = true;
        // Зум: пальцы расходятся/сходятся (меняется расстояние между ними),
        // а середина почти стоит. Скролл: оба пальца едут вместе (меняется середина).
        _twoMode = (netSpan >= 16 && netSpan > netMid * 1.5) ? 'pinch' : 'scroll';
        if (_twoMode != 'scroll') return;
      }
      if (_twoMode == 'pinch') {
        _twoMoved = true;
        if (dSpan.abs() > 0.8) {
          _mouse({'action': 'zoom', 'delta': double.parse((dSpan / 70).toStringAsFixed(3))});
        }
      } else if (dMid.distance > 0.01) {
        _twoMoved = true;
        final k = store.getDouble('touchpad.scrollSpeed', 1.0).clamp(0.2, 3.0) / 34.0;
        final natural = store.getBool('touchpad.naturalScroll', false);
        final sign = natural ? 1.0 : -1.0;
        _scrollAccY += sign * dMid.dy * k;
        _scrollAccX += sign * dMid.dx * k;
      }
    } else if (n == 3) {
      final dx = _avgX() - _threeStartX;
      if (dx.abs() > 70 && !_threeTriggered) {
        _threeTriggered = true;
        _twoMoved = true;
        _key({'action': 'key', 'key': dx < 0 ? 'alt_tab' : 'alt_shift_tab'});
        _haptic(true);
      }
    }
  }

  void _onUp(PointerUpEvent e) {
    if (!_ptrs.containsKey(e.pointer)) return;
    _ptrs.remove(e.pointer);
    final n = _ptrs.length;
    if (n == 0) {
      _stopEdge();
      _flush();
      final dur = DateTime.now().difference(_downTime).inMilliseconds;
      final maxTap = _maxTapMs();
      // Касание без сдвига дольше этого времени тапом не считается
      // (клик при этом уходит сразу при отпускании, задержка ~0 мс <= 175 мс).
      final tapLimit = 260 + maxTap;
      if (_dragActive) {
        _mouse({'action': 'up', 'button': 'left'});
        _dragActive = false;
        _tapPending = false;
      } else if (_multiUsed) {
        if (_twoStart != null && !_twoMoved && !_threeTriggered &&
            DateTime.now().difference(_twoStart!).inMilliseconds < 420) {
          _mouse({'action': 'click', 'button': 'right', 'count': 1});
          _haptic(true);
        }
      } else if (_pendingDragCandidate) {
        // Второй тап начался внутри окна таймера (отложенный клик отменён).
        _pendingDragCandidate = false;
        if (!_singleMoved && dur <= 600) {
          // Второй тап без сдвига — двойной клик.
          _tapPending = false;
          _mouse({'action': 'click', 'button': 'left', 'count': 2});
          _haptic();
        } else if (_tapPending) {
          // Второе касание оказалось долгим удержанием без движения —
          // отложенный одиночный клик первого тапа не теряем.
          _sendPendingSingleClick();
        }
      } else if (!_singleMoved && dur <= tapLimit) {
        // Одиночный тап: клик уйдёт по истечении таймера maxTapMs, если
        // второго касания в окне не будет. Пока окно открыто, таймер — оно и есть.
        _lastTapPos = e.localPosition;
        _tapPending = true;
        _scheduleSingleClick();
      }
      _resetGesture();
    } else if (n == 1) {
      _stopEdge();
      if (_multiUsed && !_twoMoved && !_threeTriggered && _twoStart != null &&
          DateTime.now().difference(_twoStart!).inMilliseconds < 420) {
        _mouse({'action': 'click', 'button': 'right', 'count': 1});
        _haptic(true);
        _multiUsed = false;
      }
      _twoMode = 'none';
      _singleMoved = true;
      _dragActive = false;
      _pendingDragCandidate = false;
      _downPos = _ptrs.values.first;
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _ptrs.remove(e.pointer);
    if (_ptrs.isEmpty) {
      _stopEdge();
      if (_tapPending) _sendPendingSingleClick();
      if (_dragActive) {
        _mouse({'action': 'up', 'button': 'left'});
        _dragActive = false;
      }
      _resetGesture();
    }
  }

  void _resetGesture() {
    _singleMoved = false;
    _multiUsed = false;
    _twoMoved = false;
    _twoMode = 'none';
    _pendingDragCandidate = false;
    _threeTriggered = false;
    _twoStart = null;
  }

  // ----------------------------------------------------------- edge drag
  void _updateEdge(Offset pos) {
    if (!store.getBool('touchpad.edgeDrag', true) || _size.width == 0) return;
    final w = store.getDouble('touchpad.edgeWidth', 44).clamp(20.0, 120.0);
    int dir = 0;
    if (pos.dx <= w) {
      dir = -1;
    } else if (pos.dx >= _size.width - w) {
      dir = 1;
    }
    if (dir != _edgeDir) {
      _edgeDir = dir;
      _edgeTimer?.cancel();
      _edgeTimer = null;
      if (dir != 0) {
        _lastEdgeMove = DateTime.now();
        _edgeTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
          final now = DateTime.now();
          final dt = now.difference(_lastEdgeMove).inMilliseconds.clamp(1, 50);
          _lastEdgeMove = now;
          final sens = store.getDouble('touchpad.sensitivity', 1.0).clamp(0.2, 3.0);
          _pendingDx += _edgeDir * 0.55 * sens * dt;
          if (_singleMoved && !_dragActive && !_multiUsed) {
            // moving inside the zone already moves the pointer; edge only boosts it
          }
        });
      }
    }
  }

  void _stopEdge() {
    _edgeDir = 0;
    _edgeTimer?.cancel();
    _edgeTimer = null;
  }

  // -------------------------------------------------------------- keyboard
  Future<void> _openKeyboard() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _TouchpadKeyboardSheet(
        onSendText: _sendTypedText,
        onKeyMsg: _key,
        onHaptic: _haptic,
      ),
    );
  }

  /// Печатаемый текст уходит на ПК сразу; переводы строк превращаются в Enter.
  void _sendTypedText(String text) {
    if (!text.contains('\n')) {
      _key({'action': 'text', 'text': text});
      return;
    }
    final parts = text.split('\n');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isNotEmpty) _key({'action': 'text', 'text': parts[i]});
      if (i < parts.length - 1) _key({'action': 'key', 'key': 'enter'});
    }
  }

  // ----------------------------------------------------------------- voice
  Future<void> _toggleVoice() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    if (!_speechInit) {
      try {
        _speechInit = await _speech.initialize(onStatus: (s) {
          if (s == 'done' || s == 'notListening') {
            if (mounted) setState(() => _listening = false);
          }
        });
      } catch (_) {
        _speechInit = false;
      }
    }
    if (!_speechInit) {
      if (mounted) showToast(context, 'Голосовой ввод недоступен на этом устройстве', error: true);
      return;
    }
    _voiceSent = '';
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (r) {
        final words = r.recognizedWords;
        if (words.length > _voiceSent.length && words.startsWith(_voiceSent)) {
          final add = words.substring(_voiceSent.length);
          final prefix = _voiceSent.isEmpty ? '' : (_voiceSent.endsWith(' ') ? '' : ' ');
          _key({'action': 'text', 'text': prefix + add});
          _voiceSent = words;
        }
      },
      listenOptions: stt.SpeechListenOptions(partialResults: true),
      localeId: null,
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locked = conn.connected && !conn.perm('touchpad');
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Тачпад')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (conn.connected ? const Color(0xFF22C59B) : const Color(0xFF8A94A6)).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(conn.connected ? tr('Подключено') : tr('Нет связи'),
                    style: TextStyle(fontSize: 12, color: conn.connected ? const Color(0xFF22C59B) : scheme.onSurfaceVariant)),
              ),
            ),
          ),
        ],
      ),
      body: locked
          ? EmptyState(icon: Icons.lock_outline, title: tr('Запрещено на ПК'), subtitle: tr('Запрещено в настройках на ПК'))
          : Column(
              children: [
                Expanded(
                  child: LayoutBuilder(builder: (context, constraints) {
                    _size = Size(constraints.maxWidth, constraints.maxHeight);
                    return Container(
                      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainer,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: scheme.outline.withValues(alpha: 0.2)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: Listener(
                              behavior: HitTestBehavior.opaque,
                              onPointerDown: _onDown,
                              onPointerMove: _onMove,
                              onPointerUp: _onUp,
                              onPointerCancel: _onCancel,
                            ),
                          ),
                          // только иконка пальца, без подсказок
                          IgnorePointer(
                            child: Center(
                              child: Icon(Icons.touch_app_outlined,
                                  size: 46, color: scheme.onSurfaceVariant.withValues(alpha: 0.22)),
                            ),
                          ),
                          // индикация касаний: круги под пальцами и «волны» в точках нажатия
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _TouchOverlayPainter(
                                  pointers: _ptrs,
                                  ripples: _ripples,
                                  color: scheme.primary,
                                  repaint: _overlayTick,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: _BarButton(icon: Icons.keyboard_alt_outlined, label: tr('Клавиши'), onTap: _openKeyboard),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _BarButton(
                            icon: _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                            label: tr('Голос'),
                            active: _listening,
                            onTap: _toggleVoice,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ClickButton(label: tr('ЛКМ'), onTap: () {
                          _mouse({'action': 'click', 'button': 'left', 'count': 1});
                          _haptic();
                        }),
                        const SizedBox(width: 6),
                        _ClickButton(label: tr('ПКМ'), onTap: () {
                          _mouse({'action': 'click', 'button': 'right', 'count': 1});
                          _haptic(true);
                        }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Нижняя панель «Клавиатура»: без видимого поля ввода.
///
/// Внутри листа есть невидимое текстовое поле с одним служебным символом
/// (zero-width space). Каждое нажатие клавиши на экранной клавиатуре меняет
/// содержимое поля, мы сразу отправляем на ПК введённый текст и возвращаем
/// поле к исходному виду. Благодаря служебному символу нажатие встроенной
/// клавиши «стереть» всегда даёт изменение поля — даже когда на ПК уже давно
/// ничего не «вводилось» в буфере, поэтому ⌫ стирает любой текст на ПК.
class _TouchpadKeyboardSheet extends StatefulWidget {
  final void Function(String text) onSendText;
  final void Function(Map<String, dynamic> msg) onKeyMsg;
  final void Function([bool strong]) onHaptic;

  const _TouchpadKeyboardSheet({required this.onSendText, required this.onKeyMsg, required this.onHaptic});

  @override
  State<_TouchpadKeyboardSheet> createState() => _TouchpadKeyboardSheetState();
}

class _TouchpadKeyboardSheetState extends State<_TouchpadKeyboardSheet> {
  static const String _sentinel = '\u200B';
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _resetting = false;

  @override
  void initState() {
    super.initState();
    _resetField();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _resetField() {
    _resetting = true;
    _ctrl.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange.empty,
    );
    _resetting = false;
  }

  void _refocus() {
    _resetField();
    if (!_focus.hasFocus) _focus.requestFocus();
  }

  void _onChanged(String v) {
    if (_resetting) return;
    if (v.startsWith(_sentinel)) {
      final inserted = v.substring(1);
      if (inserted.isNotEmpty) {
        widget.onSendText(inserted);
        widget.onHaptic();
      }
    } else if (v.isEmpty) {
      // В поле был только служебный символ — клавиша «стереть» на клавиатуре
      // телефона удалила его: отправляем Backspace на ПК.
      widget.onKeyMsg({'action': 'key', 'key': 'backspace', 'count': 1});
      widget.onHaptic();
    } else {
      // Нестандартная замена (например, вставка из буфера обмена IME).
      widget.onSendText(v);
      widget.onHaptic();
    }
    _resetField();
  }

  void _chip(String label, Map<String, dynamic> msg, {bool refocus = true}) {
    widget.onKeyMsg(msg);
    widget.onHaptic();
    if (refocus) _refocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget chip(String label, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ActionChip(label: Text(label), onPressed: onTap),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(
          14, 0, 14, 14 + MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _refocus,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.keyboard_alt_outlined),
                const SizedBox(width: 8),
                Text(tr('Клавиатура'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('Готово')),
                ),
              ],
            ),
            // Невидимое поле ввода: только принимает нажатия клавиш, ничего не показывает.
            SizedBox(
              width: 1,
              height: 1,
              child: Opacity(
                opacity: 0,
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  autofocus: true,
                  maxLines: null,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  enableSuggestions: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  textCapitalization: TextCapitalization.none,
                  style: const TextStyle(fontSize: 1, color: Colors.transparent),
                  cursorColor: Colors.transparent,
                  decoration: const InputDecoration.collapsed(hintText: ''),
                  onChanged: _onChanged,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  chip('Tab', () => _chip('tab', {'action': 'key', 'key': 'tab'})),
                  chip('Enter', () => _chip('enter', {'action': 'key', 'key': 'enter'})),
                  chip('Esc', () => _chip('esc', {'action': 'key', 'key': 'esc'})),
                  chip('Win', () => _chip('win', {'action': 'key', 'key': 'win'})),
                  chip('Alt+Tab', () => _chip('alt_tab', {'action': 'key', 'key': 'alt_tab'})),
                  chip('Ctrl+C', () => _chip('copy', {'action': 'key', 'key': 'copy'})),
                  chip('Ctrl+V', () => _chip('paste', {'action': 'key', 'key': 'paste'})),
                  chip('←', () => _chip('left', {'action': 'key', 'key': 'left'})),
                  chip('→', () => _chip('right', {'action': 'key', 'key': 'right'})),
                  chip('↑', () => _chip('up', {'action': 'key', 'key': 'up'})),
                  chip('↓', () => _chip('down', {'action': 'key', 'key': 'down'})),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _BarButton({required this.icon, required this.label, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: active ? scheme.primary : scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: active ? Colors.white : scheme.onSurface),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: active ? Colors.white : scheme.onSurface)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClickButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _ClickButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}

/// «Волна» в точке касания тачпада.
class _Ripple {
  final Offset pos;
  final int startMs;
  const _Ripple(this.pos, this.startMs);
}

/// Отображение области нажатия: круги под активными пальцами и расходящиеся
/// волны в точках касания. Перерисовывается по тику [_TouchpadScreenState].
class _TouchOverlayPainter extends CustomPainter {
  final Map<int, Offset> pointers;
  final List<_Ripple> ripples;
  final Color color;

  _TouchOverlayPainter({
    required this.pointers,
    required this.ripples,
    required this.color,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // волны от нажатий
    for (final r in ripples) {
      final t = ((now - r.startMs) / 420.0).clamp(0.0, 1.0);
      if (t >= 1.0) continue;
      final radius = 20.0 + 36.0 * t;
      final alpha = (1.0 - t);
      canvas.drawCircle(
          r.pos,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = color.withValues(alpha: 0.55 * alpha));
      canvas.drawCircle(r.pos, 16.0 * (1.0 - t * 0.5), Paint()..color = color.withValues(alpha: 0.22 * alpha));
    }
    // круги под пальцами, которые сейчас касаются экрана
    for (final p in pointers.values) {
      canvas.drawCircle(p, 30, Paint()..color = color.withValues(alpha: 0.14));
      canvas.drawCircle(
          p,
          24,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = color.withValues(alpha: 0.7));
      canvas.drawCircle(p, 6, Paint()..color = Colors.white.withValues(alpha: 0.85));
    }
  }

  @override
  bool shouldRepaint(covariant _TouchOverlayPainter old) => old.color != color;
}