import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Local illustrations shared by the mock feed and player. Crop the same
/// composition for 4:3 covers without changing the player aspect ratio.
class QuickSetupArt extends CustomPainter {
  const QuickSetupArt(this.scene);
  final int scene;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final scale = math.max(size.width / 480, size.height / 270);
    canvas.translate(
      (size.width - 480 * scale) / 2,
      (size.height - 270 * scale) / 2,
    );
    canvas.scale(scale);
    final brush = Paint();
    void box(int color, double x, double y, double w, double h) =>
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), brush..color = Color(color));
    void disc(int color, double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, brush..color = Color(color));
    void shape(int color, List<double> xy) {
      final path = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i], xy[i + 1]);
      }
      canvas.drawPath(path..close(), brush..color = Color(color));
    }

    void gradient(double top, List<Color> colors) {
      final rect = Rect.fromLTRB(0, top, 480, 270);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ).createShader(rect),
      );
    }

    switch (scene) {
      case 0:
        gradient(0, const [
          Color(0xff698adc),
          Color(0xffff9993),
          Color(0xffffdf9f),
        ]);
        disc(0xffffedb1, 311, 129, 50);
        shape(0x99ffe3cd, [0, 45, 70, 50, 96, 61, 175, 61, 206, 70, 0, 63]);
        shape(0x99ffe3cd, [480, 25, 378, 34, 315, 33, 250, 46, 480, 39]);
        shape(0xffab6b8c, [
          0,
          83,
          42,
          99,
          66,
          93,
          116,
          119,
          155,
          124,
          244,
          162,
          0,
          162,
        ]);
        shape(0xffab6b8c, [
          480,
          78,
          437,
          106,
          418,
          104,
          362,
          134,
          305,
          164,
          480,
          164,
        ]);
        shape(0xff644f83, [0, 111, 81, 141, 174, 159, 0, 159]);
        gradient(158, const [
          Color(0xfffc9991),
          Color(0xff957aa5),
          Color(0xff354d89),
        ]);
        for (var i = 0; i < 15; i++) {
          final w = 110 - 5.0 * i;
          box(
            0xffffe7a6,
            310 - w / 2 + math.sin(i * 3) * 17,
            159 + 4.0 * i,
            w,
            2.8,
          );
        }
        for (var i = 0; i < 17; i++) {
          box(
            0x93ffc6a4,
            (i * 91 % 420).toDouble(),
            177 + (i * 23 % 86).toDouble(),
            44,
            1.6,
          );
        }
        box(0xff382643, 177, 83, 3, 112);
        canvas.drawPath(
          Path()
            ..moveTo(174, 90)
            ..quadraticBezierTo(165, 140, 134, 184)
            ..lineTo(174, 185)
            ..close(),
          brush..color = const Color(0xfffff7dc),
        );
        shape(0xffffd197, [183, 107, 185, 185, 225, 185]);
        shape(0xff252648, [127, 192, 230, 189, 214, 201, 146, 201]);
        shape(0xffd94b68, [180, 82, 158, 89, 180, 95]);
        shape(0xff1c2e56, [0, 196, 38, 199, 187, 270, 0, 270]);
        shape(0xff1c2e56, [
          480,
          187,
          455,
          200,
          434,
          225,
          391,
          234,
          369,
          255,
          299,
          270,
          480,
          270,
        ]);
      case 1:
        gradient(0, const [
          Color(0xff306aae),
          Color(0xff9cdad8),
          Color(0xfffff3c8),
        ]);
        shape(0xfffff8e7, [0, 68, 141, 68, 202, 75, 0, 87]);
        shape(0xff3e73a1, [
          0,
          181,
          65,
          106,
          126,
          138,
          237,
          33,
          271,
          56,
          381,
          156,
          460,
          124,
          480,
          182,
        ]);
        shape(0xfffffaf0, [
          148,
          117,
          237,
          33,
          271,
          56,
          334,
          119,
          275,
          92,
          287,
          118,
          249,
          83,
          231,
          109,
          225,
          82,
          201,
          106,
          199,
          95,
          168,
          115,
        ]);
        shape(0xff398381, [
          0,
          114,
          137,
          164,
          244,
          179,
          358,
          128,
          381,
          135,
          480,
          83,
          480,
          204,
          0,
          204,
        ]);
        box(0xff68b3bf, 0, 185, 480, 86);
        shape(0xffdaebd4, [
          110,
          187,
          395,
          187,
          240,
          194,
          306,
          196,
          228,
          206,
          149,
          195,
        ]);
        for (final x in <double>[5, 46, 73, 415, 440, 468]) {
          final top = 58 + (x < 240 ? x : 480 - x) * .75;
          for (var i = 0; i < 4; i++) {
            shape(0xff163b43, [
              x,
              top + 20 * i,
              x - 23,
              top + 65 + 20 * i,
              x + 23,
              top + 65 + 20 * i,
            ]);
          }
        }
        shape(0xff20474e, [0, 151, 164, 216, 111, 251, 0, 270]);
        shape(0xff20474e, [480, 152, 313, 230, 287, 270, 480, 270]);
        shape(0xff96b556, [0, 222, 53, 220, 246, 270, 0, 270]);
        shape(0xffffa332, [242, 205, 284, 206, 272, 212, 248, 212]);
        box(0xff152743, 260, 195, 5, 10);
      case 2:
        box(0xffffd797, 0, 0, 480, 270);
        shape(0xffed9e80, [
          0,
          0,
          480,
          0,
          480,
          45,
          329,
          92,
          216,
          48,
          160,
          107,
          0,
          60,
        ]);
        shape(0xff6e7850, [
          0,
          123,
          74,
          96,
          202,
          156,
          391,
          66,
          424,
          83,
          480,
          23,
          480,
          225,
          0,
          225,
        ]);
        canvas.save();
        canvas.translate(60, 82);
        canvas.skew(0, .09);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(0, 0, 342, 99),
            const Radius.circular(17),
          ),
          brush..color = const Color(0xfffdf0bd),
        );
        box(0xffd6483e, 0, 57, 342, 42);
        box(0xff8f3b32, 0, 9, 342, 5);
        for (var i = 0; i < 8; i++) {
          box(0xff384447, 10 + 41.0 * i, 20, 35, 31);
        }
        for (final x in [267.0, 313.0]) {
          disc(0xffffc185, x, 74, 9);
        }
        canvas.restore();
        box(0xff4b4341, 36, 0, 6, 190);
        canvas.drawPath(
          Path()
            ..moveTo(0, 56)
            ..quadraticBezierTo(214, 100, 480, 12),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..color = const Color(0xff4b4341),
        );
        shape(0xff574232, [0, 179, 480, 218, 480, 270, 0, 270]);
        shape(0xffd77a3e, [0, 181, 181, 221, 293, 270, 0, 270]);
        shape(0xff993f2e, [0, 0, 242, 0, 169, 21, 93, 23, 0, 68]);
      default:
        gradient(0, const [
          Color(0xff142453),
          Color(0xff695db3),
          Color(0xffffae96),
        ]);
        disc(0xfffff4d4, 321, 64, 28);
        for (var i = 0; i < 14; i++) {
          final h = (i * 31 % 63) + 32 + (i - 7).abs() * 6.0;
          final x = i * 35.0;
          box(0xff353865, x, 191 - h, 34, h);
          for (var j = 0; j < h / 14 - 1; j++) {
            box(0xffffc975, x + 6, 197 - h + 14 * j, 6, 6);
            if (j.isOdd) box(0xffffc975, x + 20, 197 - h + 14 * j, 6, 6);
          }
        }
        shape(0xffe66572, [
          211,
          184,
          241,
          75,
          244,
          11,
          248,
          75,
          278,
          184,
          266,
          184,
          245,
          127,
          222,
          184,
        ]);
        box(0xffffe59a, 226, 98, 36, 5);
        box(0xffffe59a, 221, 134, 46, 5);
        box(0xff62559c, 0, 190, 480, 80);
        for (var i = 0; i < 11; i++) {
          box(
            0xffffa085,
            (i * 53 % 430).toDouble(),
            194 + (i * 11 % 60).toDouble(),
            48,
            4,
          );
        }
        shape(0xff172241, [0, 126, 108, 166, 188, 270, 0, 270]);
        shape(0xff172241, [480, 125, 437, 152, 354, 270, 480, 270]);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(QuickSetupArt oldDelegate) => scene != oldDelegate.scene;
}
