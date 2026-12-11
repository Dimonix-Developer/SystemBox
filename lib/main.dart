import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SystemBoxApp());
}

class VmProfile {
  const VmProfile({
    required this.id,
    required this.name,
    required this.os,
    required this.architecture,
    required this.image,
    required this.archiveName,
    required this.sourcePath,
    required this.createdAt,
    this.diskPath = '',
  });

  final String id;
  final String name;
  final String os;
  final String architecture;
  final String image;
  final String archiveName;
  final String sourcePath;
  final String createdAt;
  final String diskPath;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'os': os,
        'architecture': architecture,
        'image': image,
        'archiveName': archiveName,
        'sourcePath': sourcePath,
        'createdAt': createdAt,
        'diskPath': diskPath,
      };

  factory VmProfile.fromJson(Map<String, dynamic> json) => VmProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        os: json['os'] as String? ?? 'Unknown OS',
        architecture: json['architecture'] as String? ?? 'Unknown',
        image: json['image'] as String,
        archiveName: json['archiveName'] as String,
        sourcePath: json['sourcePath'] as String? ?? '',
        createdAt: json['createdAt'] as String,
        diskPath: json['diskPath'] as String? ?? '',
      );
}

class SystemBoxApp extends StatelessWidget {
  const SystemBoxApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF6D8EFF);
    return MaterialApp(
      title: 'SystemBox',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
          surface: const Color(0xFF111522),
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0E17),
        cardTheme: CardThemeData(
          color: const Color(0xFF171D2C),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: Color(0xFF293248)),
          ),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _storageKey = 'systembox.vmProfiles.v1';
  final List<VmProfile> _machines = [];
  bool _loading = true;
  bool _importing = false;
  String? _qemuExecutable;
  Process? _vmProcess;
  String? _runningVmId;
  bool _installingQemu = false;

  @override
  void initState() {
    super.initState();
    _loadMachines();
    _loadQemuExecutable();
  }


  static const _qemuPathKey = 'systembox.qemuExecutable.v1';

  Future<void> _loadQemuExecutable() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_qemuPathKey);
    if (saved != null && saved.isNotEmpty && await File(saved).exists()) {
      if (mounted) setState(() => _qemuExecutable = saved);
      return;
    }
    final discovered = await _discoverQemu();
    if (discovered != null) {
      await prefs.setString(_qemuPathKey, discovered);
      if (mounted) setState(() => _qemuExecutable = discovered);
    }
  }

  Future<String?> _discoverQemu() async {
    if (!Platform.isWindows) return null;
    final candidates = <String>[];
    final pathValue = Platform.environment['PATH'] ?? '';
    for (final folder in pathValue.split(';')) {
      if (folder.trim().isNotEmpty) {
        candidates.add(folder.trim() + r'\qemu-system-x86_64.exe');
      }
    }
    final programFiles = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
    final programFilesX86 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
    candidates.addAll([
      '$programFiles\\qemu\\qemu-system-x86_64.exe',
      '$programFilesX86\\qemu\\qemu-system-x86_64.exe',
      r'C:\QEMU\qemu-system-x86_64.exe',
    ]);
    for (final candidate in candidates) {
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }


  Future<void> _installQemu() async {
    if (!Platform.isWindows) {
      _showMessage('Автоматическая установка QEMU доступна в Windows-версии SystemBox.');
      return;
    }
    if (_installingQemu) return;
    setState(() => _installingQemu = true);
    try {
      final check = await Process.run('winget', ['--version'], runInShell: false);
      if (check.exitCode != 0) {
        _showMessage('На этом Windows-компьютере не найден winget. Установи App Installer из Microsoft Store или выбери QEMU вручную.');
        return;
      }
      final process = await Process.start(
        'winget',
        [
          'install',
          '--exact',
          '--id',
          'SoftwareFreedomConservancy.QEMU',
          '--silent',
          '--accept-package-agreements',
          '--accept-source-agreements',
        ],
        runInShell: false,
      );
      process.stdout.listen((_) {});
      process.stderr.listen((_) {});
      final code = await process.exitCode;
      if (code != 0) {
        _showMessage('Установка QEMU завершилась с кодом $code. Можно выбрать уже установленный qemu-system-x86_64.exe через настройки.');
        return;
      }
      final found = await _discoverQemu();
      if (found == null) {
        _showMessage('QEMU установлен, но SystemBox пока не нашёл qemu-system-x86_64.exe. Перезапусти приложение или укажи путь вручную.');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_qemuPathKey, found);
      if (mounted) setState(() => _qemuExecutable = found);
      _showMessage('QEMU установлен и подключён. Теперь можно запускать совместимые x86_64-образы.');
    } on ProcessException {
      _showMessage('Не удалось запустить winget. Установи App Installer или выбери QEMU вручную.');
    } catch (error) {
      _showMessage('Ошибка установки QEMU: $error');
    } finally {
      if (mounted) setState(() => _installingQemu = false);
    }
  }

  Future<void> _stopVm() async {
    final process = _vmProcess;
    if (process == null) return;
    process.kill(ProcessSignal.sigterm);
    if (mounted) {
      setState(() {
        _vmProcess = null;
        _runningVmId = null;
      });
      _showMessage('Команда остановки виртуальной машины отправлена.');
    }
  }

  Future<void> _chooseQemuExecutable() async {
    if (!Platform.isWindows) {
      _showMessage('Выбор Windows QEMU доступен только в Windows-версии SystemBox.');
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['exe'],
      withData: false,
    );
    if (result == null || result.files.isEmpty) return;
    final path = result.files.single.path;
    if (path == null || !path.toLowerCase().endsWith('qemu-system-x86_64.exe')) {
      _showMessage('Выбери именно qemu-system-x86_64.exe.');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_qemuPathKey, path);
    if (mounted) setState(() => _qemuExecutable = path);
    _showMessage('Путь к QEMU сохранён.');
  }

  Future<void> _loadMachines() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_storageKey) ?? [];
    final loaded = <VmProfile>[];
    for (final item in saved) {
      try {
        loaded.add(VmProfile.fromJson(jsonDecode(item) as Map<String, dynamic>));
      } catch (_) {
        // Ignore an invalid saved profile rather than preventing app startup.
      }
    }
    if (!mounted) return;
    setState(() {
      _machines
        ..clear()
        ..addAll(loaded);
      _loading = false;
    });
  }

  Future<void> _saveMachines() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _storageKey,
      _machines.map((vm) => jsonEncode(vm.toJson())).toList(),
    );
  }

  Future<void> _importZip() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      // Allow the user to choose any file. We classify known VM images and
      // firmware packages instead of pretending every file is bootable.
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: false,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final name = file.name;
      final lowerName = name.toLowerCase();
      final isZip = lowerName.endsWith('.zip');

      String selectedImage = name;
      Map<String, dynamic> manifest = {};
      String detectedFormat = _formatLabel(lowerName);
      List<int>? zipImageBytes;
      String? zipImageEntry;

      if (isZip) {
        final path = file.path;
        if (path == null) {
          _showMessage('Не удалось получить путь к ZIP-файлу.');
          return;
        }
        final zipFile = File(path);
        final fileSize = await zipFile.length();
        if (fileSize == 0) {
          _showMessage('ZIP-файл пустой.');
          return;
        }
        if (fileSize > 512 * 1024 * 1024) {
          _showMessage('ZIP больше лимита прототипа (512 МБ).');
          return;
        }
        final archiveBytes = await zipFile.readAsBytes();
        final archive = ZipDecoder().decodeBytes(Uint8List.fromList(archiveBytes));
        if (archive.isEmpty) {
          _showMessage('Архив пустой или повреждён.');
          return;
        }
        if (archive.length > 5000) {
          _showMessage('В архиве слишком много файлов.');
          return;
        }

        final imageExtensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin', '.simg', '.sparsechunk', '.vhd', '.vdi', '.vmdk', '.tar', '.gz', '.xz', '.7z'
        ];
        String? foundImage;
        for (final entry in archive) {
          if (!entry.isFile) continue;
          final normalized = entry.name.replaceAll('\\', '/');
          if (normalized.split('/').contains('..') || normalized.startsWith('/')) {
            continue;
          }
          final lower = normalized.toLowerCase();
          if (lower.endsWith('systembox.json')) {
            try {
              manifest = jsonDecode(utf8.decode(entry.content as List<int>))
                  as Map<String, dynamic>;
            } catch (_) {
              _showMessage('systembox.json повреждён; продолжаем без метаданных.');
            }
          }
          if (foundImage == null && imageExtensions.any(lower.endsWith)) {
            foundImage = normalized;
            zipImageEntry = normalized;
            zipImageBytes = entry.content as List<int>;
          }
        }
        if (foundImage == null) {
          // Firmware and OS packages can have their own internal layouts.
          // Keep the package as an imported item, but mark it as unclassified.
          if (lowerName.endsWith('.ipsw')) {
            selectedImage = name;
            detectedFormat = 'Apple IPSW firmware package';
          } else {
            _showMessage('В ZIP не найден известный образ. Добавить архив как пакет без проверки загрузки?');
            return;
          }
        } else {
          selectedImage = foundImage;
          detectedFormat = _formatLabel(foundImage.toLowerCase());
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz', '.7z', '.simg', '.sparsechunk', '.ab', '.zip', '.apk', '.aab', '.wim', '.esd', '.vbox'
        ];
        if (!supported.any(lowerName.endsWith)) {
          _showMessage(
            'Файл выбран, но его формат пока не распознаётся как образ ОС или пакет прошивки. '
            'Можно добавить поддержку формата позже.',
          );
          return;
        }
      }

      final guessedOs = _guessOs(selectedImage, manifest);
      final guessedArch = (manifest['architecture'] ?? 'Не определена').toString();
      final suggestedName = (manifest['name'] ?? name.replaceAll(
        RegExp(r'\.(zip|iso|img|qcow2|vhdx|vdi|vmdk|ipsw|dmg)$', caseSensitive: false),
        '',
      )).toString();

      if (!mounted) return;
      final nameController = TextEditingController(text: suggestedName);
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Добавить систему?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Тип: $guessedOs'),
              Text('Формат: $detectedFormat'),
              Text('Архитектура: $guessedArch'),
              Text('Файл образа: $selectedImage'),
              const SizedBox(height: 16),
              TextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: 'Название системы'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Импорт поддерживает разные типы файлов, но фактический запуск зависит от совместимого движка и формата образа. Apple IPSW не является готовым образом виртуальной машины.',
                style: TextStyle(fontSize: 12, color: Colors.orangeAccent),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Добавить'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      final profileName = nameController.text.trim();
      if (profileName.isEmpty) {
        _showMessage('Укажи название системы.');
        return;
      }
      var importedSourcePath = isZip ? '' : (file.path ?? '');
      if (isZip && zipImageBytes != null && zipImageEntry != null) {
        final supportDirectory = await getApplicationSupportDirectory();
        final importDirectory = Directory(
          supportDirectory.path + Platform.pathSeparator + 'imports' +
          Platform.pathSeparator + DateTime.now().microsecondsSinceEpoch.toString(),
        );
        await importDirectory.create(recursive: true);
        final safeName = zipImageEntry.split('/').last;
        final extractedImage = File(importDirectory.path + Platform.pathSeparator + safeName);
        await extractedImage.writeAsBytes(zipImageBytes, flush: true);
        importedSourcePath = extractedImage.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        sourcePath: importedSourcePath,
        createdAt: DateTime.now().toIso8601String(),
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  String _formatLabel(String name) {
    final formats = <String, String>{
      '.qcow2': 'QEMU QCOW2 disk',
      '.qcow': 'QEMU QCOW disk',
      '.img': 'Raw disk image',
      '.iso': 'Bootable ISO image',
      '.vhdx': 'Hyper-V virtual disk',
      '.vhd': 'Virtual hard disk',
      '.vdi': 'VirtualBox disk',
      '.vmdk': 'VMware virtual disk',
      '.raw': 'Raw disk image',
      '.bin': 'Binary firmware/image',
      '.elf': 'ELF boot image',
      '.ipsw': 'Apple IPSW firmware package',
      '.dmg': 'Apple disk image',
      '.ovf': 'Open Virtualization Format',
      '.ova': 'Open Virtualization Appliance',
      '.tar': 'TAR archive',
      '.gz': 'GZIP archive',
      '.xz': 'XZ archive',
      '.7z': '7-Zip archive',
      '.simg': 'Android sparse system image',
      '.sparsechunk': 'Android sparse image chunk',
      '.ab': 'Android backup archive',
      '.apk': 'Android application package (not an OS image)',
      '.aab': 'Android app bundle (not an OS image)',
      '.wim': 'Windows Imaging Format',
      '.esd': 'Windows electronic software download image',
      '.vbox': 'VirtualBox machine configuration',
      '.payload.bin': 'Android OTA payload image',
      '.zip': 'ZIP package',
    };
    for (final entry in formats.entries) {
      if (name.endsWith(entry.key)) return entry.value;
    }
    return 'Неизвестный формат';
  }

  String _guessOs(String image, Map<String, dynamic> manifest) {
    final declared = manifest['os']?.toString();
    if (declared != null && declared.isNotEmpty) return declared;
    final value = image.toLowerCase();
    if (value.contains('android') || value.contains('pixel') || value.contains('lineage') || value.contains('aosp')) return 'Android';
    if (value.contains('iphone') || value.contains('ipad') || value.contains('ios') || value.endsWith('.ipsw')) return 'iOS / Apple firmware';
    if (value.contains('macos') || value.contains('mac os') || value.contains('darwin')) return 'macOS';
    if (value.contains('windows') || value.endsWith('.wim') || value.endsWith('.esd')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('debian') || value.contains('fedora') || value.contains('linux')) return 'Linux';
    if (value.contains('freebsd') || value.contains('openbsd') || value.contains('netbsd')) return 'BSD';
    if (value.contains('chromeos') || value.contains('chromium')) return 'ChromeOS';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }



  Future<String?> _ensureVmDisk(VmProfile vm, String qemuPath) async {
    if (vm.diskPath.isNotEmpty && await File(vm.diskPath).exists()) {
      return vm.diskPath;
    }
    final qemuImg = File(qemuPath).parent.path +
        Platform.pathSeparator + 'qemu-img.exe';
    if (!await File(qemuImg).exists()) {
      _showMessage('Не найден qemu-img.exe. Переустанови QEMU или выбери полную папку установки.');
      return null;
    }
    final supportDirectory = await getApplicationSupportDirectory();
    final vmDirectory = Directory(
      supportDirectory.path + Platform.pathSeparator + 'virtual-machines' +
      Platform.pathSeparator + vm.id,
    );
    await vmDirectory.create(recursive: true);
    final disk = File(vmDirectory.path + Platform.pathSeparator + 'system-disk.qcow2');
    final result = await Process.run(
      qemuImg,
      ['create', '-f', 'qcow2', disk.path, '32G'],
      runInShell: false,
      environment: {
        ...Platform.environment,
        'PATH': File(qemuPath).parent.path + ';' + (Platform.environment['PATH'] ?? ''),
      },
    );
    if (result.exitCode != 0 || !await disk.exists()) {
      _showMessage('Не удалось создать виртуальный диск. Проверь установку QEMU и свободное место.');
      return null;
    }
    final updated = VmProfile(
      id: vm.id,
      name: vm.name,
      os: vm.os,
      architecture: vm.architecture,
      image: vm.image,
      archiveName: vm.archiveName,
      sourcePath: vm.sourcePath,
      createdAt: vm.createdAt,
      diskPath: disk.path,
    );
    final index = _machines.indexWhere((item) => item.id == vm.id);
    if (index >= 0) {
      setState(() => _machines[index] = updated);
      await _saveMachines();
    }
    return disk.path;
  }

  Future<void> _startVm(VmProfile vm) async {
    if (!Platform.isWindows) {
      _showMessage('На этом устройстве Windows QEMU не запускается. Android-движок ещё не интегрирован.');
      return;
    }
    if (vm.sourcePath.isEmpty || vm.archiveName.toLowerCase().endsWith('.zip')) {
      _showMessage('Сначала импортируй ISO или виртуальный диск напрямую. ZIP пока можно только хранить в библиотеке.');
      return;
    }

    final image = File(vm.sourcePath);
    if (!await image.exists()) {
      _showMessage('Файл образа не найден. Возможно, он был перемещён.');
      return;
    }

    final lowerPath = vm.sourcePath.toLowerCase();
    final ext = lowerPath.split('.').last;
    const diskFormats = {'qcow2', 'qcow', 'img', 'raw', 'vhd', 'vhdx', 'vmdk', 'vdi'};
    if (ext != 'iso' && !diskFormats.contains(ext)) {
      _showMessage('Этот тип файла распознаётся, но пока не поддерживается загрузчиком QEMU. Нужен ISO или виртуальный диск.');
      return;
    }

    final architecture = vm.architecture.toLowerCase().replaceAll('-', '_');
    if (architecture.contains('arm') || architecture.contains('aarch64')) {
      _showMessage('Этот образ ARM. Текущий загрузчик SystemBox поддерживает только x86_64; ARM-движок ещё не подключён.');
      return;
    }
    if (architecture.contains('32') || architecture == 'x86' || architecture == 'i386') {
      _showMessage('32-битный образ пока не поддерживается этим загрузчиком. Сейчас доступен профиль x86_64.');
      return;
    }

    final qemu = _qemuExecutable ?? await _discoverQemu();
    if (qemu == null || !await File(qemu).exists()) {
      _showMessage('QEMU не найден. Установи QEMU или укажи путь к qemu-system-x86_64.exe через настройки SystemBox.');
      return;
    }

    if (_vmProcess != null) {
      _showMessage('Сначала останови уже запущенную виртуальную машину.');
      return;
    }

    String? installDisk;
    if (ext == 'iso') {
      installDisk = await _ensureVmDisk(vm, qemu);
      if (installDisk == null) return;
    }
    final args = <String>[
      '-machine', 'pc',
      '-m', '2048',
      '-smp', '2',
      '-nic', 'user,model=e1000',
      if (ext == 'iso') ...[
        '-drive', 'file=' + installDisk! + ',format=qcow2,if=ide',
        '-cdrom', vm.sourcePath,
        '-boot', 'order=d',
      ],
      if (diskFormats.contains(ext))
        ...['-drive', 'file=' + vm.sourcePath + ',format=' + _qemuFormat(ext) + ',if=ide'],
      '-display', 'sdl',
    ];

    try {
      final process = await Process.start(
        qemu,
        args,
        runInShell: false,
        environment: {
          ...Platform.environment,
          'PATH': File(qemu).parent.path + ';' + (Platform.environment['PATH'] ?? ''),
        },
      );
      process.stdout.listen((_) {});
      process.stderr.listen((_) {});
      if (mounted) {
        setState(() {
          _vmProcess = process;
          _runningVmId = vm.id;
        });
      }
      process.exitCode.then((code) {
        if (!mounted) return;
        setState(() {
          _vmProcess = null;
          _runningVmId = null;
        });
        _showMessage('Окно виртуальной машины закрыто (код завершения: $code).');
      });
      _showMessage('QEMU запущен. Окно виртуальной машины должно открыться отдельно.');
    } on ProcessException {
      _showMessage('Не удалось запустить выбранный QEMU. Проверь установку и зависимости QEMU.');
    } catch (error) {
      _showMessage('Не удалось запустить виртуальную машину: $error');
    }
  }

  String _qemuFormat(String ext) {
    switch (ext) {
      case 'qcow2': return 'qcow2';
      case 'qcow': return 'qcow';
      case 'vmdk': return 'vmdk';
      case 'vdi': return 'vdi';
      case 'vhd': return 'vpc';
      case 'vhdx': return 'vhdx';
      default: return 'raw';
    }
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _showVmInfo(VmProfile vm) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            const SizedBox(height: 16),
            const Text(
              'Windows: QEMU x86_64. ZIP-образ извлекается в хранилище приложения; для ISO автоматически создаётся виртуальный диск 32 ГБ. Android, ARM, macOS и iOS пока не запускаются этим backend.',
              style: TextStyle(color: Colors.orangeAccent),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _runningVmId == vm.id || _vmProcess != null ? null : () => _startVm(vm),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Запустить виртуальную машину'),
              ),
            ),
            if (_runningVmId == vm.id) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _stopVm,
                  icon: const Icon(Icons.stop),
                  label: const Text('Остановить виртуальную машину'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _deleteMachine(vm);
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Удалить профиль'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String title, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 112, child: Text(title, style: const TextStyle(color: Colors.white60))),
            Expanded(child: Text(value)),
          ],
        ),
      );

  IconData _iconFor(String os) {
    final value = os.toLowerCase();
    if (value.contains('android') || value.contains('pixel')) return Icons.phone_android;
    if (value.contains('windows')) return Icons.desktop_windows;
    if (value.contains('linux') || value.contains('ubuntu')) return Icons.terminal;
    return Icons.devices_other;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Row(
          children: [
            Icon(Icons.widgets_rounded, color: Color(0xFF91A9FF)),
            SizedBox(width: 10),
            Text('SystemBox', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Установить QEMU',
            onPressed: _installingQemu ? null : _installQemu,
            icon: _installingQemu
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download),
          ),
          IconButton(
            tooltip: 'Выбрать QEMU вручную',
            onPressed: _chooseQemuExecutable,
            icon: const Icon(Icons.settings),
          ),
          IconButton(
            tooltip: 'О приложении',
            onPressed: () => showAboutDialog(
              context: context,
              applicationName: 'SystemBox',
              applicationVersion: '0.1.0',
              children: const [
                Text('Менеджер импортированных образов и профилей виртуальных машин.'),
              ],
            ),
            icon: const Icon(Icons.info_outline),
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _importZip,
        icon: _importing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.add),
        label: Text(_importing ? 'Проверка файла…' : 'Добавить систему'),
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF263B70), Color(0xFF17233F)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Твои системы.\nВ одном месте.',
                            style: TextStyle(fontSize: 27, height: 1.15, fontWeight: FontWeight.w800)),
                        SizedBox(height: 10),
                        Text('Импортируй образ или архив операционной системы и добавь его в библиотеку.',
                            style: TextStyle(color: Color(0xFFD4DDF8))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Text('Мои устройства', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      Text('${_machines.length}', style: const TextStyle(color: Colors.white60)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_machines.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
                        child: Column(
                          children: [
                            const Icon(Icons.inventory_2_outlined, size: 44, color: Colors.white54),
                            const SizedBox(height: 12),
                            const Text('Пока нет виртуальных устройств', style: TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 6),
                            const Text('Выбери образ или архив ОС, чтобы добавить первую систему.',
                                textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)),
                            const SizedBox(height: 16),
                            OutlinedButton.icon(
                              onPressed: _importing ? null : _importZip,
                              icon: const Icon(Icons.file_upload_outlined),
                              label: const Text('Выбрать файл'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    ..._machines.map((vm) => Card(
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFF29395F),
                              child: Icon(_iconFor(vm.os), color: const Color(0xFFB8C8FF)),
                            ),
                            title: Text(vm.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('${vm.os} • ${vm.architecture}\nОткрыть для управления',
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _showVmInfo(vm),
                          ),
                        )),
                  const SizedBox(height: 20),
                  Text('Возможности', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  const Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _FeatureChip(icon: Icons.file_open_outlined, label: 'Много форматов'),
                      _FeatureChip(icon: Icons.memory, label: 'VM Profiles'),
                      _FeatureChip(icon: Icons.devices, label: 'Windows + Android'),
                      _FeatureChip(icon: Icons.security, label: 'Без автозапуска файлов'),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Windows: запуск x86_64 ISO и виртуальных дисков через QEMU. SystemBox может установить QEMU через winget, найти его автоматически или принять путь вручную. Android, ARM, macOS и iOS backends пока не реализованы.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Chip(
        avatar: Icon(icon, size: 17),
        label: Text(label),
        side: BorderSide.none,
        backgroundColor: const Color(0xFF1B2335),
      );
}
