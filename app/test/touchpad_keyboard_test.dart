import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotion_app/core/store.dart';
import 'package:remotion_app/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

import 'touchpad_gesture_test.dart' as tp;

const String kSentinel = '\u200B';

Future<tp.RecordingConn> openKeyboardSheet(WidgetTester tester) async {
  final rec = await tp.pumpTouchpad(tester);
  await tester.tap(find.text('Клавиши'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  return rec;
}

void typeEditingValue(WidgetTester tester, String text) {
  tester.testTextInput.updateEditingValue(TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  ));
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    app.store = SettingsStore();
    await app.store.load();
  });

  testWidgets('keyboard sheet has no visible input field and keeps the IME focused', (tester) async {
    final rec = await openKeyboardSheet(tester);
    expect(find.byType(TextField), findsOneWidget);
    final tf = tester.widget<TextField>(find.byType(TextField));
    expect(tf.decoration?.hintText, '');
    expect(tf.enableSuggestions, isFalse);
    expect(tf.autocorrect, isFalse);
    // поле спрятано: его обёртка полностью прозрачна
    final opacities = find
        .ancestor(of: find.byType(TextField), matching: find.byType(Opacity))
        .evaluate()
        .map((e) => (e.widget as Opacity).opacity)
        .toList();
    expect(opacities.contains(0.0), isTrue, reason: 'поле ввода должно быть невидимым');
    expect(tester.testTextInput.isVisible, isTrue, reason: 'скрытое поле должно держать фокус и открывать клавиатуру');
    expect(find.textContaining('Печатайте'), findsNothing, reason: 'подсказок в панели клавиатуры быть не должно');
    expect(find.textContaining('⌫'), findsNothing, reason: 'кнопка стирания убрана — есть на клавиатуре телефона');
    expect(rec.sent, isEmpty);
  });

  testWidgets('every typed character is sent to the PC immediately', (tester) async {
    final rec = await openKeyboardSheet(tester);
    for (final ch in ['п', 'р', 'и', 'в', 'е', 'т']) {
      typeEditingValue(tester, '$kSentinel$ch');
      await tester.pump();
    }
    final texts = rec.keys.where((m) => m['action'] == 'text').map((m) => m['text']).toList();
    expect(texts, ['п', 'р', 'и', 'в', 'е', 'т']);
    expect(rec.keys.where((m) => m['action'] == 'key'), isEmpty);
  });

  testWidgets('IME backspace always sends Backspace to the PC, even with an empty buffer', (tester) async {
    final rec = await openKeyboardSheet(tester);
    // ничего не печатали — сразу стираем: в поле только служебный символ
    for (var i = 0; i < 4; i++) {
      typeEditingValue(tester, '');
      await tester.pump();
    }
    final backspaces = rec.keys.where((m) => m['action'] == 'key' && m['key'] == 'backspace').toList();
    expect(backspaces.length, 4, reason: 'каждое нажатие ⌫ должно стирать символ на ПК');
    expect(backspaces.every((m) => m['count'] == 1), isTrue);
    // после стирания снова печатаем — текст уходит
    typeEditingValue(tester, '${kSentinel}Z');
    await tester.pump();
    expect(rec.keys.last['action'], 'text');
    expect(rec.keys.last['text'], 'Z');
  });

  testWidgets('multi-character insert (autocomplete/word commit) is sent as one chunk', (tester) async {
    final rec = await openKeyboardSheet(tester);
    typeEditingValue(tester, '${kSentinel}hello');
    await tester.pump();
    final texts = rec.keys.where((m) => m['action'] == 'text').toList();
    expect(texts.length, 1);
    expect(texts.first['text'], 'hello');
  });

  testWidgets('newline from keyboard becomes the Enter key on the PC', (tester) async {
    final rec = await openKeyboardSheet(tester);
    typeEditingValue(tester, '$kSentinel\n');
    await tester.pump();
    final enters = rec.keys.where((m) => m['action'] == 'key' && m['key'] == 'enter').toList();
    expect(enters.length, 1);
    expect(rec.keys.where((m) => m['action'] == 'text'), isEmpty);
    typeEditingValue(tester, '${kSentinel}ab\ncd');
    await tester.pump();
    final texts = rec.keys.where((m) => m['action'] == 'text').map((m) => m['text']).toList();
    expect(texts, ['ab', 'cd']);
    expect(rec.keys.where((m) => m['action'] == 'key' && m['key'] == 'enter').length, 2);
  });

  testWidgets('special key chips work and Готово closes the sheet', (tester) async {
    final rec = await openKeyboardSheet(tester);
    await tester.tap(find.text('Esc'));
    await tester.pump();
    expect(rec.keys.where((m) => m['action'] == 'key' && m['key'] == 'esc').length, 1);
    await tester.tap(find.text('Готово'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(TextField), findsNothing);
  });
}