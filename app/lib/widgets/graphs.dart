import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Compact sparkline-style graph with gradient fill.
class MiniGraph extends StatelessWidget {
  final List<double> values;
  final Color color;
  final double height;
  final List<double>? values2;
  final Color? color2;
  final bool fill;

  const MiniGraph({
    super.key,
    required this.values,
    required this.color,
    this.height = 56,
    this.values2,
    this.color2,
    this.fill = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _GraphPainter(
          values: values,
          values2: values2,
          color: color,
          color2: color2,
          fill: fill,
        ),
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  final List<double> values;
  final List<double>? values2;
  final Color color;
  final Color? color2;
  final bool fill;

  _GraphPainter({required this.values, this.values2, required this.color, this.color2, this.fill = true});

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...values, ...?values2];
    if (all.isEmpty) {
      final p = Paint()
        ..color = color.withValues(alpha: 0.3)
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(0, size.height - 2), Offset(size.width, size.height - 2), p);
      return;
    }
    var minV = all.reduce(math.min);
    var maxV = all.reduce(math.max);
    if (maxV - minV < 1e-6) {
      maxV = minV + 1;
    }
    if (minV > 0 && minV < maxV * 0.5) minV = 0;
    final n = math.max(values.length, 1);
    final dx = n > 1 ? size.width / (n - 1) : size.width;

    Offset pt(int i, double v) {
      final x = values.length > 1 ? i * dx : size.width;
      final y = size.height - 3 - ((v - minV) / (maxV - minV)) * (size.height - 8);
      return Offset(x, y);
    }

    void drawSeries(List<double> vals, Color c) {
      if (vals.isEmpty) return;
      final path = Path();
      final pts = <Offset>[];
      for (var i = 0; i < vals.length; i++) {
        pts.add(pt(i, vals[i]));
      }
      path.moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length; i++) {
        final mid = Offset((pts[i - 1].dx + pts[i].dx) / 2, (pts[i - 1].dy + pts[i].dy) / 2);
        path.quadraticBezierTo(pts[i - 1].dx, pts[i - 1].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);
      if (fill && pts.length > 1) {
        final area = Path.from(path)
          ..lineTo(pts.last.dx, size.height)
          ..lineTo(pts.first.dx, size.height)
          ..close();
        final rect = Rect.fromLTWH(0, 0, size.width, size.height);
        canvas.drawPath(
          area,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [c.withValues(alpha: 0.32), c.withValues(alpha: 0.0)],
            ).createShader(rect),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawCircle(pts.last, 2.8, Paint()..color = c);
    }

    drawSeries(values, color);
    if (values2 != null) drawSeries(values2!, color2 ?? color.withValues(alpha: 0.6));
  }

  @override
  bool shouldRepaint(covariant _GraphPainter old) =>
      old.values != values || old.values2 != values2 || old.color != color;
}

/// Straight progress line for the media tile (no wave effect).
class WaveSlider extends StatelessWidget {
  final double progress; // 0..1
  final bool playing;
  final Color color;
  final double height;

  const WaveSlider({super.key, required this.progress, required this.playing, required this.color, this.height = 28});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _WavePainter(progress: progress.clamp(0.0, 1.0), playing: playing, color: color)),
    );
  }
}

class _WavePainter extends CustomPainter {
  final double progress;
  final bool playing;
  final Color color;
  _WavePainter({required this.progress, required this.playing, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final playedW = (size.width * progress).clamp(0.0, size.width);
    final track = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), track);
    if (playedW > 0) {
      canvas.drawLine(
          Offset(0, mid),
          Offset(playedW, mid),
          Paint()
            ..color = color
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round);
      canvas.drawCircle(Offset(playedW, mid), 8, Paint()..color = color.withValues(alpha: 0.22));
      canvas.drawCircle(Offset(playedW, mid), 4.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter old) => old.progress != progress || old.playing != playing || old.color != color;
}

/// Big interactive graph for the monitoring detail screen.
class DetailGraph extends StatelessWidget {
  final List<List<double>> points;
  final Color color;
  final double? cursorX;
  final List<List<double>>? points2;
  final Color? color2;

  const DetailGraph({super.key, required this.points, required this.color, this.cursorX, this.points2, this.color2});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DetailPainter(points, color, cursorX, points2, color2),
      child: const SizedBox.expand(),
    );
  }
}

class _DetailPainter extends CustomPainter {
  final List<List<double>> points;
  final List<List<double>>? points2;
  final Color color;
  final Color? color2;
  final double? cursorX;

  _DetailPainter(this.points, this.color, this.cursorX, this.points2, this.color2);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = color.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final all = [...points.map((p) => p[1]), ...?points2?.map((p) => p[1])];
    if (all.isEmpty) return;
    final minT = [...points, ...?points2].map((p) => p[0]).reduce(math.min);
    final maxT = [...points, ...?points2].map((p) => p[0]).reduce(math.max);
    var minV = all.reduce(math.min);
    var maxV = all.reduce(math.max);
    if (maxV - minV < 1e-6) maxV = minV + 1;
    minV = math.max(0, minV - (maxV - minV) * 0.1);
    maxV = maxV + (maxV - minV) * 0.1;
    final spanT = math.max(1e-6, maxT - minT);

    Offset map(double t, double v) => Offset(
          (t - minT) / spanT * size.width,
          size.height - ((v - minV) / (maxV - minV)) * size.height,
        );

    void drawSeries(List<List<double>> pts, Color c, bool fill) {
      if (pts.isEmpty) return;
      final path = Path();
      for (var i = 0; i < pts.length; i++) {
        final o = map(pts[i][0], pts[i][1]);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      if (fill && pts.length > 1) {
        final area = Path.from(path)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
        canvas.drawPath(
            area,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [c.withValues(alpha: 0.3), c.withValues(alpha: 0.0)],
              ).createShader(Offset.zero & size));
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..strokeJoin = StrokeJoin.round);
    }

    drawSeries(points, color, points2 == null);
    if (points2 != null) drawSeries(points2!, color2 ?? color.withValues(alpha: 0.6), false);

    if (cursorX != null) {
      final x = cursorX!.clamp(0.0, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = Colors.white54..strokeWidth = 1);
      // nearest point
      final t = minT + (x / size.width) * spanT;
      if (points.isNotEmpty) {
        var best = points.first;
        for (final p in points) {
          if ((p[0] - t).abs() < (best[0] - t).abs()) best = p;
        }
        final o = map(best[0], best[1]);
        canvas.drawCircle(o, 5, Paint()..color = color);
        canvas.drawCircle(o, 8, Paint()..color = color.withValues(alpha: 0.25));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DetailPainter old) => true;
}