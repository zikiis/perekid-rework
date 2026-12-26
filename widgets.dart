import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

import '../core/engine.dart';
import 'theme.dart';

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final radius = BorderRadius.circular(24);
    return Material(
      color: color ?? p.surface.withValues(alpha: 0.82),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: borderColor ?? p.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 46});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF4F8DFF), Color(0xFF2456E6)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(Icons.swap_horiz_rounded,
            color: Colors.white, size: size * 0.66),
      );
}

/// Точка статуса и подпись о состоянии сети.
class StatusLine extends StatelessWidget {
  const StatusLine(this.engine, {super.key});
  final Engine engine;

  @override
  Widget build(BuildContext context) {
    final (color, label) = engine.startError != null
        ? (Palette.red, engine.startError!)
        : !engine.ready
            ? (Palette.amber, 'Подготовка защиты…')
            : engine.addresses.isEmpty
                ? (Palette.red, 'Нет сети — включите Wi-Fi')
                : (Palette.green, 'В сети · ${engine.addresses.first}');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  TextStyle(color: context.palette.muted, fontSize: 12.5)),
        ),
      ],
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 0, 10),
        child: Row(
          children: [
            Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700)),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      required this.message});
  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Column(
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: p.surfaceHigh,
            child: Icon(icon, size: 28, color: p.muted),
          ),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(message,
              textAlign: TextAlign.center, style: TextStyle(color: p.muted)),
        ],
      ),
    );
  }
}

/// Пульсирующий индикатор ожидания.
class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.label});
  final String label;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Palette.blue.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: Palette.blue.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: Tween(begin: 0.25, end: 1.0).animate(_animation),
              child:
                  const Icon(Icons.wifi_tethering_rounded, color: Palette.blue),
            ),
            const SizedBox(width: 10),
            Flexible(child: Text(widget.label, textAlign: TextAlign.center)),
          ],
        ),
      );
}

/// Настоящий QR-код, нарисованный без сторонних виджетов.
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key, this.size = 230});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(QrCode.fromData(
        data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(22)),
      child: CustomPaint(
          size: Size.square(size), painter: _QrPainter(image, data)),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image, this.data);
  final QrImage image;
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.width / count;
    final paint = Paint()
      ..color = const Color(0xFF0B1220)
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var column = 0; column < count; column++) {
        if (image.isDark(row, column)) {
          canvas.drawRect(
              Rect.fromLTWH(column * cell, row * cell, cell + 0.4, cell + 0.4),
              paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}

class CodeDisplay extends StatelessWidget {
  const CodeDisplay(this.code, {super.key, required this.onCopied});
  final String code;
  final VoidCallback onCopied;

  @override
  Widget build(BuildContext context) => Panel(
        color: context.palette.surfaceHigh,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${code.substring(0, 3)} ${code.substring(3)}',
                  style: const TextStyle(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 5),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Скопировать код',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                onCopied();
              },
            ),
          ],
        ),
      );
}

/// Поле ввода 6-значного кода с кнопкой.
class CodeField extends StatefulWidget {
  const CodeField(
      {super.key,
      required this.onSubmit,
      this.hint = 'Код отправителя',
      this.autofocus = false});
  final void Function(String code) onSubmit;
  final String hint;
  final bool autofocus;

  @override
  State<CodeField> createState() => _CodeFieldState();
}

class _CodeFieldState extends State<CodeField> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.length != 6) return;
    final code = _text.text;
    _text.clear();
    setState(() {});
    widget.onSubmit(code);
  }

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(
            child: TextField(
              controller: _text,
              autofocus: widget.autofocus,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 4),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: TextStyle(
                    fontSize: 14,
                    letterSpacing: 0,
                    color: context.palette.muted),
                filled: true,
                fillColor: context.palette.surfaceHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(
            onPressed: _text.text.length == 6 ? _submit : null,
            child: const Text('OK'),
          ),
        ],
      );
}

IconData fileIcon(String name) {
  final ext = name.split('.').last.toLowerCase();
  if (const ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp']
      .contains(ext)) {
    return Icons.image_rounded;
  }
  if (const ['mp4', 'mkv', 'mov', 'avi', 'webm'].contains(ext)) {
    return Icons.movie_rounded;
  }
  if (const ['mp3', 'wav', 'flac', 'ogg', 'm4a'].contains(ext)) {
    return Icons.music_note_rounded;
  }
  if (const ['zip', 'rar', '7z', 'tar', 'gz'].contains(ext)) {
    return Icons.folder_zip_rounded;
  }
  if (ext == 'pdf') return Icons.picture_as_pdf_rounded;
  if (const ['apk', 'exe', 'msi'].contains(ext)) return Icons.apps_rounded;
  return Icons.insert_drive_file_rounded;
}

IconData deviceIcon(String os) =>
    os == 'windows' ? Icons.laptop_windows_rounded : Icons.smartphone_rounded;
