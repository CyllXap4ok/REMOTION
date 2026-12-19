import 'package:flutter_test/flutter_test.dart';
import 'package:remotion_app/core/utils.dart';

void main() {
  test('duration formatting', () {
    expect(fmtDuration(65), '01:05');
    expect(fmtDuration(3725), '1:02:05');
  });

  test('uptime formatting', () {
    expect(fmtUptime(125), '2 мин');
    expect(fmtUptime(3725), '1 ч 2 мин');
    expect(fmtUptime(90000), '1 д 1 ч 0 мин');
  });

  test('speed formatting', () {
    expect(fmtSpeed(512), '512 КБ/с');
    expect(fmtSpeed(2048), '2.0 МБ/с');
  });
}