import 'dart:io';

/// Minimal real VM process controller for Windows QEMU.
/// QEMU must be installed separately and available on PATH.
class VmEngine {
  final Map<String, Process> _processes = {};

  Future<String> _findQemu() async {
    if (!Platform.isWindows) {
      throw UnsupportedError('QEMU launch is currently implemented for Windows only.');
    }
    final result = await Process.run('where.exe', ['qemu-system-x86_64.exe']);
    if (result.exitCode != 0) {
      throw Exception('QEMU не найден. Установи QEMU для Windows и добавь папку с qemu-system-x86_64.exe в PATH.');
    }
    final paths = result.stdout.toString().split(RegExp(r'\r?\n')).where((s) => s.trim().isNotEmpty);
    if (paths.isEmpty) throw Exception('Не удалось определить путь к QEMU.');
    return paths.first.trim();
  }

  Future<void> start(String id, String imagePath, {int memoryMb = 2048, int cpuCount = 2}) async {
    if (_processes.containsKey(id)) throw Exception('Эта виртуальная машина уже запущена.');
    final image = File(imagePath);
    if (!await image.exists()) throw Exception('Файл образа не найден: $imagePath');
    final qemu = await _findQemu();
    final ext = image.path.toLowerCase().split('.').last;
    const diskFormats = {'qcow2': 'qcow2', 'qcow': 'qcow', 'img': 'raw', 'raw': 'raw', 'vmdk': 'vmdk', 'vdi': 'vdi', 'vhd': 'vpc'};
    final args = <String>['-machine', 'q35', '-m', '$memoryMb', '-smp', '$cpuCount', '-nic', 'user'];
    if (ext == 'iso') {
      args.addAll(['-cdrom', image.path, '-boot', 'd']);
    } else {
      final format = diskFormats[ext];
      if (format == null) throw Exception('Формат .$ext пока не поддержан движком QEMU.');
      args.addAll(['-drive', 'file=${image.path},format=$format,if=virtio']);
    }
    args.addAll(['-display', 'sdl']);
    final process = await Process.start(qemu, args, mode: ProcessStartMode.inheritStdio);
    _processes[id] = process;
    process.exitCode.then((_) => _processes.remove(id));
  }

  Future<void> stop(String id) async {
    final process = _processes.remove(id);
    if (process == null) return;
    process.kill();
    await process.exitCode;
  }

  bool isRunning(String id) => _processes.containsKey(id);
}
