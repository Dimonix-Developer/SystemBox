import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class QemuVmScreen extends StatefulWidget {
  const QemuVmScreen({
    super.key,
    required this.title,
    required this.imagePath,
    required this.memoryMb,
    required this.cpuCount,
    required this.architecture,
  });

  final String title;
  final String imagePath;
  final int memoryMb;
  final int cpuCount;
  final String architecture;

  @override
  State<QemuVmScreen> createState() => _QemuVmScreenState();
}

class _QemuVmScreenState extends State<QemuVmScreen> {
  static const _methods = MethodChannel('systembox/qube');
  String _status = 'Запуск QubeVM QGE…';
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _status = 'Подключение графического движка QGE…';
    });
    try {
      await _methods.invokeMethod<bool>('open', {
        'imagePath': widget.imagePath,
        'name': widget.title,
        'memoryMb': widget.memoryMb.clamp(512, 4096),
        'cpuCount': widget.cpuCount.clamp(1, 8),
        'architecture': widget.architecture,
      });
      if (mounted) setState(() => _status = 'Окно QubeVM открыто. Ожидается запуск гостевой системы…');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _status = error.message ?? 'Не удалось запустить QubeVM.');
    } catch (error) {
      if (mounted) setState(() => _status = 'Ошибка запуска: $error');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
    ),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.desktop_windows_rounded, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 18),
            Text(_status, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Text(
              'QGE · ${widget.architecture} · ${widget.memoryMb} МБ RAM · ${widget.cpuCount} CPU\nЗапуск гостевой ОС зависит от совместимости образа.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _opening ? null : _open,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Открыть графическую систему'),
            ),
          ],
        ),
      ),
    ),
  );
}
