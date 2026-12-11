import 'dart:io';

/// Initial Windows QEMU process backend. Android requires a separate native
/// QEMU build and an in-app display/input bridge and is not enabled here.
class VmEngine {
  final Map<String, Process> _processes = {};

  ({String executable, String machine}) _target(String value) {
    final arch = value.toLowerCase();
    if (arch.contains('arm64') || arch.contains('aarch64')) return (executable: 'qemu-system-aarch64.exe', machine: 'virt');
    if (arch.contains('arm32') || arch == 'arm') return (executable: 'qemu-system-arm.exe', machine: 'virt');
    if (arch.contains('riscv64')) return (executable: 'qemu-system-riscv64.exe', machine: 'virt');
    if (arch.contains('x86') || arch.contains('amd64') || arch.contains('не определ') || arch.isEmpty) return (executable: 'qemu-system-x86_64.exe', machine: 'q35');
    throw UnsupportedError('Архитектура «$value» не поддержана этой сборкой QEMU.');
  }

  Future<String> _findQemu(String name) async {
    if (!Platform.isWindows) throw UnsupportedError('Этот движок пока работает только на Windows.');
    final dir = File(Platform.resolvedExecutable).parent.path;
    for (final path in ['$dir\\qemu\\bin\\$name', '$dir\\qemu\\$name']) {
      if (await File(path).exists()) return path;
    }
    final result = await Process.run('where.exe', [name]);
    if (result.exitCode == 0) {
      final paths = result.stdout.toString().split(RegExp(r'\\r?\\n')).where((x) => x.trim().isNotEmpty);
      if (paths.isNotEmpty) return paths.first.trim();
    }
    throw Exception('QEMU не найден. Установи QEMU для Windows и добавь папку с qemu-system в PATH либо положи её в папку qemu рядом с SystemBox.');
  }

  Future<void> start(String id, String imagePath, {String architecture='x86_64', int memoryMb=2048, int cpuCount=2, bool networkEnabled=true}) async {
    if (_processes.containsKey(id)) throw Exception('Эта виртуальная машина уже запущена.');
    final image = File(imagePath);
    if (!await image.exists()) throw Exception('Образ не найден: $imagePath');
    final target = _target(architecture);
    final executable = await _findQemu(target.executable);
    final ext = image.path.toLowerCase().split('.').last;
    const formats = {'qcow2':'qcow2','qcow':'qcow','img':'raw','raw':'raw','vmdk':'vmdk','vdi':'vdi','vhd':'vpc','vhdx':'vhdx'};
    final args = <String>['-machine',target.machine,'-m','$memoryMb','-smp','$cpuCount','-accel','tcg,thread=multi'];
    args.addAll(networkEnabled ? ['-nic','user'] : ['-nic','none']);
    if (ext == 'iso') { args.addAll(['-cdrom',image.path,'-boot','order=d']); }
    else {
      final format = formats[ext];
      if (format == null) throw Exception('Формат .$ext не поддерживается QEMU-запуском.');
      args.addAll(['-drive','file=${image.path},format=$format,if=virtio']);
    }
    args.addAll(['-display','sdl']);
    final process = await Process.start(executable,args, mode: ProcessStartMode.detached);
    _processes[id] = process;
    process.exitCode.then((_) => _processes.remove(id));
  }

  Future<void> stop(String id) async {
    final process = _processes.remove(id);
    if (process == null) return;
    process.kill();
    await process.exitCode;
  }
}
