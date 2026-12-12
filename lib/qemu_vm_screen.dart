import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class QemuVmScreen extends StatefulWidget {
  const QemuVmScreen({
    super.key,
    required this.title,
    required this.imagePath,
    required this.memoryMb,
    required this.cpuCount,
  });

  final String title;
  final String imagePath;
  final int memoryMb;
  final int cpuCount;

  @override
  State<QemuVmScreen> createState() => _QemuVmScreenState();
}

class _QemuVmScreenState extends State<QemuVmScreen> {
  static const _methods = MethodChannel('systembox/qemu');
  static const _events = EventChannel('systembox/qemu/events');
  final _input = TextEditingController();
  final _scroll = ScrollController();
  StreamSubscription<dynamic>? _subscription;
  String _output = '';
  String _status = 'Подготовка QEMU…';
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _subscription = _events.receiveBroadcastStream().listen((event) {
      if (!mounted) return;
      final value = event.toString();
      setState(() {
        if (value.startsWith('__SYSTEMBOX_EXIT__:')) {
          _running = false;
          _status = 'Виртуальная машина остановлена';
        } else {
          _output = (_output + value);
          if (_output.length > 60000) _output = _output.substring(_output.length - 60000);
          _status = 'QEMU работает';
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    }, onError: (Object error) {
      if (mounted) setState(() => _status = 'Ошибка канала: $error');
    });
    _start();
  }

  Future<void> _start() async {
    try {
      await _methods.invokeMethod<void>('start', {
        'imagePath': widget.imagePath,
        'memoryMb': widget.memoryMb.clamp(256, 4096),
        'cpuCount': widget.cpuCount.clamp(1, 4),
      });
      if (mounted) setState(() { _running = true; _status = 'QEMU запущен, загрузка системы…'; });
    } on PlatformException catch (e) {
      if (mounted) setState(() => _status = e.message ?? 'Не удалось запустить QEMU');
    }
  }

  Future<void> _sendInput() async {
    final text = _input.text;
    if (text.isEmpty) return;
    _input.clear();
    await _methods.invokeMethod<void>('write', {'text': text});
  }

  Future<void> _stop() async {
    try { await _methods.invokeMethod<void>('stop'); } catch (_) {}
    if (mounted) setState(() { _running = false; _status = 'Остановка…'; });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _input.dispose();
    _scroll.dispose();
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [IconButton(
        tooltip: 'Остановить виртуальную машину',
        onPressed: _running ? _stop : null,
        icon: const Icon(Icons.stop_circle_outlined),
      )],
    ),
    body: Column(children: [
      ListTile(
        dense: true,
        leading: Icon(_running ? Icons.play_circle : Icons.info_outline, color: _running ? Colors.greenAccent : null),
        title: Text(_status, style: const TextStyle(fontSize: 13)),
        subtitle: Text('ARM64 · ${widget.memoryMb} МБ RAM · ${widget.cpuCount} CPU'),
      ),
      const Divider(height: 1),
      Expanded(child: Container(
        width: double.infinity,
        color: const Color(0xFF05070B),
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          controller: _scroll,
          child: SelectableText(
            _output.isEmpty ? 'Консоль QEMU готова. Ожидание вывода гостевой системы…' : _output,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFFB7F7C5)),
          ),
        ),
      )),
      SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          Expanded(child: TextField(
            controller: _input,
            enabled: _running,
            onSubmitted: (_) => _sendInput(),
            decoration: const InputDecoration(hintText: 'Команда для консоли', border: OutlineInputBorder(), isDense: true),
          )),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: _running ? _sendInput : null, icon: const Icon(Icons.send)),
        ]),
      )),
    ]),
  );
}
