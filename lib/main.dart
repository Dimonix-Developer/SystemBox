import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'vm_engine.dart';
import 'v86_vm_screen.dart';
import 'qemu_vm_screen.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    required this.createdAt,
    this.memoryMb = 1024,
    this.cpuCount = 2,
    this.resolution = '1280x720',
    this.graphicsMode = 'software',
    this.networkEnabled = true,
    this.deviceType = 'Неизвестное устройство',
    this.sourcePath = '',
    this.isPackage = false,
  });

  final String id;
  final String name;
  final String os;
  final String architecture;
  final String image;
  final String archiveName;
  final String createdAt;
  final int memoryMb;
  final int cpuCount;
  final String resolution;
  final String graphicsMode;
  final bool networkEnabled;
  final String deviceType;
  final String sourcePath;
  final bool isPackage;

  VmProfile copyWith({
    String? os,
    String? architecture,
    String? deviceType,
    int? memoryMb,
    int? cpuCount,
    String? resolution,
    String? graphicsMode,
    bool? networkEnabled,
  }) => VmProfile(
        id: id,
        name: name,
        os: os ?? this.os,
        architecture: architecture ?? this.architecture,
        image: image,
        archiveName: archiveName,
        createdAt: createdAt,
        memoryMb: memoryMb ?? this.memoryMb,
        cpuCount: cpuCount ?? this.cpuCount,
        resolution: resolution ?? this.resolution,
        graphicsMode: graphicsMode ?? this.graphicsMode,
        networkEnabled: networkEnabled ?? this.networkEnabled,
        deviceType: deviceType ?? this.deviceType,
        sourcePath: sourcePath,
        isPackage: isPackage,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'os': os,
        'architecture': architecture,
        'image': image,
        'archiveName': archiveName,
        'createdAt': createdAt,
        'memoryMb': memoryMb,
        'cpuCount': cpuCount,
        'resolution': resolution,
        'graphicsMode': graphicsMode,
        'networkEnabled': networkEnabled,
        'deviceType': deviceType,
        'sourcePath': sourcePath,
        'isPackage': isPackage,
      };

  factory VmProfile.fromJson(Map<String, dynamic> json) => VmProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        os: json['os'] as String? ?? 'Unknown OS',
        architecture: json['architecture'] as String? ?? 'Unknown',
        image: json['image'] as String,
        archiveName: json['archiveName'] as String,
        createdAt: json['createdAt'] as String,
        memoryMb: (json['memoryMb'] as num?)?.toInt() ?? 1024,
        cpuCount: (json['cpuCount'] as num?)?.toInt() ?? 2,
        resolution: json['resolution'] as String? ?? '1280x720',
        graphicsMode: json['graphicsMode'] as String? ?? 'software',
        networkEnabled: json['networkEnabled'] as bool? ?? true,
        deviceType: json['deviceType'] as String? ?? 'Неизвестное устройство',
        sourcePath: json['sourcePath'] as String? ?? '',
        isPackage: json['isPackage'] as bool? ?? false,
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
  final VmEngine _engine = VmEngine();
  final Set<String> _running = {};
  static const _storageKey = 'systembox.vmProfiles.v1';
  final List<VmProfile> _machines = [];
  bool _loading = true;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _loadMachines();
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
    InputFileStream? zipInputStream;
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
      String importedImagePath = file.path ?? '';
      ArchiveFile? zipImageEntry;
      Map<String, dynamic> manifest = {};
      bool importAsPackage = false;
      String detectedFormat = _formatLabel(lowerName);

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
        final isPixelFactoryZip =
            lowerName.contains('komodo-ap3a') && lowerName.endsWith('.zip');
        if (isPixelFactoryZip) {
          // Pixel factory bundles contain nested archives and several flash
          // partitions. Never extract the first random .img as a VM disk.
          selectedImage = name;
          detectedFormat = 'Android Factory Image ZIP · Pixel · ARM64';
          manifest = {
            'os': 'Android (Pixel Factory Image)',
            'architecture': 'ARM64',
            'name': 'Android Pixel Factory Image',
          };
          importedImagePath = path;
        } else {
          // Generic ZIP import: find a single conventional VM image.
          zipInputStream = InputFileStream(path);
          final archive = ZipDecoder().decodeStream(zipInputStream);
          if (archive.isEmpty) {
            _showMessage('Архив пустой или повреждён.');
            return;
          }
          String? foundImage;
          const imageExtensions = ['.qcow2','.qcow','.img','.iso','.vhdx','.vhd','.vdi','.vmdk','.raw','.bin','.elf','.ipsw','.dmg','.ovf','.ova','.payload.bin'];
          for (final entry in archive) {
            if (!entry.isFile) continue;
            final normalized = entry.name.replaceAll('\\', '/');
            if (normalized.startsWith('/') || normalized.split('/').contains('..')) continue;
            if (foundImage == null && imageExtensions.any(normalized.toLowerCase().endsWith)) {
              foundImage = normalized;
              zipImageEntry = entry;
            }
          }
          if (foundImage == null) {
            if (lowerName.endsWith('.ipsw')) {
              selectedImage = name;
              detectedFormat = 'Apple IPSW firmware package';
            } else {
              final addAsPackage = await showDialog<bool>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Образ не найден'),
                  content: Text(
                    'В архиве «$name» не найден известный загрузочный образ. '
                    'Можно сохранить ZIP в библиотеке как обычный пакет. '
                    'Такой пакет нельзя запустить как виртуальную машину.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Отмена'),
                    ),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('Добавить как пакет'),
                    ),
                  ],
                ),
              );
              if (addAsPackage != true) return;
              importAsPackage = true;
              selectedImage = name;
              detectedFormat = 'ZIP-пакет · без загрузочного образа';
              manifest = {
                'os': 'Пакет файлов (не загрузочный образ)',
                'architecture': 'Не определена',
                'name': name.replaceAll(RegExp(r'\.zip$', caseSensitive: false), ''),
              };
            }
          } else {
            selectedImage = foundImage;
            detectedFormat = _formatLabel(foundImage.toLowerCase());
          }
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz'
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
      if (isZip && zipImageEntry != null) {
        final support = await getApplicationSupportDirectory();
        final imageDir = Directory('${support.path}${Platform.pathSeparator}vm_images');
        await imageDir.create(recursive: true);
        final safeName = selectedImage.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final extracted = File('${imageDir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        final output = OutputFileStream(extracted.path);
        try { zipImageEntry.writeContent(output); } finally { output.closeSync(); }
        importedImagePath = extracted.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        createdAt: DateTime.now().toIso8601String(),
        sourcePath: importedImagePath,
        isPackage: importAsPackage,
        memoryMb: guessedOs.toLowerCase().contains('android') ? 1536 : 1024,
        cpuCount: 2,
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      zipInputStream?.closeSync();
      if (mounted) setState(() => _importing = false);
    }
  }


  Future<_ZipScanResult> _scanZipDirectory(File file) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final length = await raf.length();
      if (length < 22) throw const FormatException('ZIP header is missing');

      // The end-of-central-directory record is within the final 65,557 bytes.
      final tailLength = length < 65557 ? length : 65557;
      await raf.setPosition(length - tailLength);
      final tail = await raf.read(tailLength);
      final tailData = ByteData.sublistView(tail);
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tailData.getUint32(i, Endian.little) == 0x06054b50) {
          final commentLength = tailData.getUint16(i + 20, Endian.little);
          if (i + 22 + commentLength <= tail.length) {
            eocd = i;
            break;
          }
        }
      }
      if (eocd < 0) throw const FormatException('ZIP directory not found');

      var entryCount = tailData.getUint16(eocd + 10, Endian.little);
      var directoryOffset = tailData.getUint32(eocd + 16, Endian.little).toInt();

      // Read ZIP64 directory coordinates when the classic fields overflow.
      if (entryCount == 0xffff || directoryOffset == 0xffffffff) {
        final eocdAbsolute = length - tailLength + eocd;
        if (eocdAbsolute < 20) {
          throw const FormatException('ZIP64 locator is missing');
        }
        await raf.setPosition(eocdAbsolute - 20);
        final locator = await raf.read(20);
        if (locator.length != 20 ||
            ByteData.sublistView(locator).getUint32(0, Endian.little) != 0x07064b50) {
          throw const FormatException('Invalid ZIP64 locator');
        }
        final zip64Offset = ByteData.sublistView(locator).getUint64(8, Endian.little);
        await raf.setPosition(zip64Offset);
        final zip64 = await raf.read(56);
        if (zip64.length != 56 ||
            ByteData.sublistView(zip64).getUint32(0, Endian.little) != 0x06064b50) {
          throw const FormatException('Invalid ZIP64 directory');
        }
        final zip64Data = ByteData.sublistView(zip64);
        final count64 = zip64Data.getUint64(32, Endian.little);
        if (count64 > 0x7fffffff) {
          throw const FormatException('Too many ZIP entries to scan');
        }
        entryCount = count64.toInt();
        directoryOffset = zip64Data.getUint64(48, Endian.little).toInt();
      }

      String? imagePath;
      var position = directoryOffset;
      for (var index = 0; index < entryCount; index++) {
        await raf.setPosition(position);
        final header = await raf.read(46);
        if (header.length != 46 ||
            ByteData.sublistView(header).getUint32(0, Endian.little) != 0x02014b50) {
          throw const FormatException('Invalid ZIP directory entry');
        }
        final data = ByteData.sublistView(header);
        final nameLength = data.getUint16(28, Endian.little);
        final extraLength = data.getUint16(30, Endian.little);
        final commentLength = data.getUint16(32, Endian.little);
        final nameBytes = await raf.read(nameLength);
        if (nameBytes.length != nameLength) {
          throw const FormatException('Truncated ZIP filename');
        }
        final normalized = utf8.decode(nameBytes, allowMalformed: true)
            .replaceAll(String.fromCharCode(92), '/');
        final safePath = !normalized.startsWith('/') &&
            !normalized.split('/').contains('..');
        final lower = normalized.toLowerCase();
        const extensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin'
        ];
        if (imagePath == null &&
            safePath &&
            !normalized.endsWith('/') &&
            extensions.any(lower.endsWith)) {
          imagePath = normalized;
        }
        position += 46 + nameLength + extraLength + commentLength;
      }
      return _ZipScanResult(entryCount, imagePath);
    } finally {
      await raf.close();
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
    if (value.contains('android') || value.contains('pixel')) return 'Android';
    if (value.contains('windows')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('linux')) return 'Linux';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  Future<void> _configureMachine(VmProfile vm) async {
    var selectedOs = vm.os;
    var selectedArchitecture = vm.architecture;
    var deviceType = vm.deviceType;
    var memoryMb = vm.memoryMb.clamp(512, 2048).toInt();
    var cpuCount = vm.cpuCount.clamp(1, 4).toInt();
    var resolution = vm.resolution;
    var graphicsMode = vm.graphicsMode;
    var networkEnabled = vm.networkEnabled;

    final updated = await showDialog<VmProfile>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text('Настройки · ${vm.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 64,
              maxHeight: MediaQuery.sizeOf(context).height * 0.62,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Тип устройства'),
                  const Text(
                    'Если SystemBox не распознал устройство, выбери «Неизвестное устройство» и задай параметры вручную ниже.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: deviceType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Неизвестное устройство', child: Text('Неизвестное устройство · вручную')),
                      DropdownMenuItem(value: 'Универсальное устройство', child: Text('Универсальное устройство')),
                      DropdownMenuItem(value: 'Телефон', child: Text('Телефон')),
                      DropdownMenuItem(value: 'Планшет', child: Text('Планшет')),
                      DropdownMenuItem(value: 'Компьютер', child: Text('Компьютер')),
                      DropdownMenuItem(value: 'Сервер', child: Text('Сервер')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => deviceType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Операционная система'),
                  const SizedBox(height: 6),
                  TextFormField(
                    initialValue: selectedOs,
                    decoration: const InputDecoration(hintText: 'Например, Android или Linux'),
                    onChanged: (value) => selectedOs = value,
                  ),
                  const SizedBox(height: 12),
                  const Text('Архитектура'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: const ['ARM64', 'ARM32', 'x86_64', 'x86'].contains(selectedArchitecture)
                        ? selectedArchitecture
                        : 'Авто',
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Авто', child: Text('Авто / неизвестна')),
                      DropdownMenuItem(value: 'ARM64', child: Text('ARM64 (aarch64)')),
                      DropdownMenuItem(value: 'ARM32', child: Text('ARM 32-bit')),
                      DropdownMenuItem(value: 'x86_64', child: Text('x86_64')),
                      DropdownMenuItem(value: 'x86', child: Text('x86 32-bit')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedArchitecture = value == 'Авто' ? 'Не определена' : value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('Оперативная память · экономный режим')),
                      Text('${memoryMb} МБ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: memoryMb.toDouble(),
                    min: 512,
                    max: 2048,
                    divisions: 6,
                    label: '${memoryMb} МБ',
                    onChanged: (value) => setDialogState(() => memoryMb = value.round()),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Количество ядер CPU')),
                      Text('$cpuCount', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: cpuCount.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    label: '$cpuCount',
                    onChanged: (value) => setDialogState(() => cpuCount = value.round()),
                  ),
                  const SizedBox(height: 8),
                  const Text('Разрешение экрана'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: resolution,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '800x600', child: Text('800 × 600')),
                      DropdownMenuItem(value: '1024x768', child: Text('1024 × 768')),
                      DropdownMenuItem(value: '1280x720', child: Text('1280 × 720')),
                      DropdownMenuItem(value: '1920x1080', child: Text('1920 × 1080')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => resolution = value);
                    },
                  ),
                  const SizedBox(height: 14),
                  const Text('Графика'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: graphicsMode,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'software', child: Text('Программная (совместимая)')),
                      DropdownMenuItem(value: 'accelerated', child: Text('Ускоренная (если поддерживается)')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => graphicsMode = value);
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Сетевое подключение'),
                    value: networkEnabled,
                    onChanged: (value) => setDialogState(() => networkEnabled = value),
                  ),
                  const Text(
                    'Android-профиль стартует с 1,5 ГБ RAM. Максимум — 2 ГБ, чтобы оставить больше памяти телефону.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                vm.copyWith(
                  os: selectedOs.trim().isEmpty ? 'Неизвестная ОС' : selectedOs.trim(),
                  architecture: selectedArchitecture,
                  deviceType: deviceType,
                  memoryMb: memoryMb,
                  cpuCount: cpuCount,
                  resolution: resolution,
                  graphicsMode: graphicsMode,
                  networkEnabled: networkEnabled,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (updated == null || !mounted) return;
    final index = _machines.indexWhere((item) => item.id == vm.id);
    if (index < 0) return;
    setState(() => _machines[index] = updated);
    await _saveMachines();
    _showMessage('Настройки «${vm.name}» сохранены.');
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
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Тип устройства', vm.deviceType),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            _detail('ОЗУ', '${vm.memoryMb} МБ'),
            _detail('CPU', '${vm.cpuCount} ядра'),
            _detail('Экран', vm.resolution),
            _detail('Графика', vm.graphicsMode == 'accelerated' ? 'Ускоренная' : 'Программная'),
            _detail('Сеть', vm.networkEnabled ? 'Включена' : 'Выключена'),
            const SizedBox(height: 16),
            const Text(
              'v86 запускает совместимые x86-системы прямо внутри SystemBox на Android, Windows, macOS и iOS. Для Windows дополнительно доступен прежний QEMU.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _launchVm(vm);
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Запустить внутри SystemBox (v86)'),
              ),
            ),
            if (Platform.isWindows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _launchQemuVm(vm);
                    },
                    icon: const Icon(Icons.desktop_windows_outlined),
                    label: const Text('Дополнительно: запуск через QEMU'),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _configureMachine(vm);
                },
                icon: const Icon(Icons.tune),
                label: const Text('Настроить виртуальную машину'),
              ),
            ),
            const SizedBox(height: 8),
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
        ),
      ),
    );
  }

  Future<void> _launchVm(VmProfile vm) async {
    if (vm.isPackage) {
      _showMessage('Это сохранённый ZIP-пакет, а не загрузочный образ. Запуск недоступен.');
      return;
    }
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    if (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
      final extension = vm.sourcePath.toLowerCase().split('.').last;
      if (extension == 'zip' &&
          vm.architecture.toLowerCase() == 'arm64' &&
          (vm.archiveName.toLowerCase().contains('komodo-ap3a') ||
           vm.name.toLowerCase().contains('pixel'))) {
        _showMessage(
          'Factory ZIP распознан: Android Pixel · ARM64. '
          'Для запуска внутри SystemBox ещё требуется встроенный ARM64-виртуализатор '
          'и настройка виртуального устройства Pixel. Архив сохранён, но запуск пока недоступен.',
        );
        return;
      }
      if (Platform.isAndroid &&
          const {'arm64', 'arm32', 'x86_64', 'x86'}
              .contains(vm.architecture.toLowerCase().replaceAll(' ', ''))) {
        if (!const {'iso', 'img', 'raw', 'bin', 'qcow2'}.contains(extension)) {
          _showMessage('QubeVM QGE поддерживает ISO, IMG, RAW, BIN и QCOW2.');
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => QemuVmScreen(
              title: vm.name,
              imagePath: vm.sourcePath,
              memoryMb: vm.memoryMb,
              cpuCount: vm.cpuCount,
              architecture: vm.architecture,
            ),
          ),
        );
        return;
      }
      if (!const {'iso', 'img', 'raw', 'bin'}.contains(extension)) {
        _showMessage('Встроенный v86 поддерживает ISO и RAW/IMG. QCOW2, VDI и VMDK не поддерживаются.');
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V86VmScreen(
            title: vm.name,
            imagePath: vm.sourcePath,
            isIso: extension == 'iso',
            memoryMb: vm.memoryMb.clamp(128, 512).toInt(),
          ),
        ),
      );
      return;
    }
    _showMessage('Эта платформа пока не поддерживается.');
  }

  Future<void> _launchQemuVm(VmProfile vm) async {
    if (!Platform.isWindows) return;
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    try {
      await _engine.start(
        vm.id,
        vm.sourcePath,
        architecture: vm.architecture,
        memoryMb: vm.memoryMb,
        cpuCount: vm.cpuCount,
        networkEnabled: vm.networkEnabled,
      );
      if (mounted) setState(() => _running.add(vm.id));
      _showMessage('QEMU запущен. Окно гостевой системы открыто.');
    } catch (e) {
      _showMessage('Не удалось запустить QEMU: $e');
    }
  }

  Future<void> _stopVm(VmProfile vm) async {
    await _engine.stop(vm.id);
    if (mounted) setState(() => _running.remove(vm.id));
    _showMessage('Виртуальная машина остановлена.');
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
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  12,
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  100,
                ),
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
                            subtitle: Text('${vm.os} • ${vm.architecture}\n${vm.memoryMb} МБ RAM · ${vm.cpuCount} CPU · профиль готов',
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
                    'Важно: сейчас SystemBox импортирует архивы и сохраняет профили. Для реального запуска гостевых ОС требуется отдельный совместимый виртуализатор.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ZipScanResult {
  const _ZipScanResult(this.entryCount, this.imagePath);
  final int entryCount;
  final String? imagePath;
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
, caseSensitive: false), ''),
              };
              importedImagePath = path;
            }
          } else {
            selectedImage = foundImage;
            detectedFormat = _formatLabel(foundImage.toLowerCase());
          }
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz'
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
      if (isZip && zipImageEntry != null) {
        final support = await getApplicationSupportDirectory();
        final imageDir = Directory('${support.path}${Platform.pathSeparator}vm_images');
        await imageDir.create(recursive: true);
        final safeName = selectedImage.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final extracted = File('${imageDir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        final output = OutputFileStream(extracted.path);
        try { zipImageEntry.writeContent(output); } finally { output.closeSync(); }
        importedImagePath = extracted.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        createdAt: DateTime.now().toIso8601String(),
        sourcePath: importedImagePath,
        memoryMb: guessedOs.toLowerCase().contains('android') ? 1536 : 1024,
        cpuCount: 2,
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      zipInputStream?.closeSync();
      if (mounted) setState(() => _importing = false);
    }
  }


  Future<_ZipScanResult> _scanZipDirectory(File file) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final length = await raf.length();
      if (length < 22) throw const FormatException('ZIP header is missing');

      // The end-of-central-directory record is within the final 65,557 bytes.
      final tailLength = length < 65557 ? length : 65557;
      await raf.setPosition(length - tailLength);
      final tail = await raf.read(tailLength);
      final tailData = ByteData.sublistView(tail);
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tailData.getUint32(i, Endian.little) == 0x06054b50) {
          final commentLength = tailData.getUint16(i + 20, Endian.little);
          if (i + 22 + commentLength <= tail.length) {
            eocd = i;
            break;
          }
        }
      }
      if (eocd < 0) throw const FormatException('ZIP directory not found');

      var entryCount = tailData.getUint16(eocd + 10, Endian.little);
      var directoryOffset = tailData.getUint32(eocd + 16, Endian.little).toInt();

      // Read ZIP64 directory coordinates when the classic fields overflow.
      if (entryCount == 0xffff || directoryOffset == 0xffffffff) {
        final eocdAbsolute = length - tailLength + eocd;
        if (eocdAbsolute < 20) {
          throw const FormatException('ZIP64 locator is missing');
        }
        await raf.setPosition(eocdAbsolute - 20);
        final locator = await raf.read(20);
        if (locator.length != 20 ||
            ByteData.sublistView(locator).getUint32(0, Endian.little) != 0x07064b50) {
          throw const FormatException('Invalid ZIP64 locator');
        }
        final zip64Offset = ByteData.sublistView(locator).getUint64(8, Endian.little);
        await raf.setPosition(zip64Offset);
        final zip64 = await raf.read(56);
        if (zip64.length != 56 ||
            ByteData.sublistView(zip64).getUint32(0, Endian.little) != 0x06064b50) {
          throw const FormatException('Invalid ZIP64 directory');
        }
        final zip64Data = ByteData.sublistView(zip64);
        final count64 = zip64Data.getUint64(32, Endian.little);
        if (count64 > 0x7fffffff) {
          throw const FormatException('Too many ZIP entries to scan');
        }
        entryCount = count64.toInt();
        directoryOffset = zip64Data.getUint64(48, Endian.little).toInt();
      }

      String? imagePath;
      var position = directoryOffset;
      for (var index = 0; index < entryCount; index++) {
        await raf.setPosition(position);
        final header = await raf.read(46);
        if (header.length != 46 ||
            ByteData.sublistView(header).getUint32(0, Endian.little) != 0x02014b50) {
          throw const FormatException('Invalid ZIP directory entry');
        }
        final data = ByteData.sublistView(header);
        final nameLength = data.getUint16(28, Endian.little);
        final extraLength = data.getUint16(30, Endian.little);
        final commentLength = data.getUint16(32, Endian.little);
        final nameBytes = await raf.read(nameLength);
        if (nameBytes.length != nameLength) {
          throw const FormatException('Truncated ZIP filename');
        }
        final normalized = utf8.decode(nameBytes, allowMalformed: true)
            .replaceAll(String.fromCharCode(92), '/');
        final safePath = !normalized.startsWith('/') &&
            !normalized.split('/').contains('..');
        final lower = normalized.toLowerCase();
        const extensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin'
        ];
        if (imagePath == null &&
            safePath &&
            !normalized.endsWith('/') &&
            extensions.any(lower.endsWith)) {
          imagePath = normalized;
        }
        position += 46 + nameLength + extraLength + commentLength;
      }
      return _ZipScanResult(entryCount, imagePath);
    } finally {
      await raf.close();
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
    if (value.contains('android') || value.contains('pixel')) return 'Android';
    if (value.contains('windows')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('linux')) return 'Linux';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  Future<void> _configureMachine(VmProfile vm) async {
    var selectedOs = vm.os;
    var selectedArchitecture = vm.architecture;
    var deviceType = vm.deviceType;
    var memoryMb = vm.memoryMb.clamp(512, 2048).toInt();
    var cpuCount = vm.cpuCount.clamp(1, 4).toInt();
    var resolution = vm.resolution;
    var graphicsMode = vm.graphicsMode;
    var networkEnabled = vm.networkEnabled;

    final updated = await showDialog<VmProfile>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text('Настройки · ${vm.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 64,
              maxHeight: MediaQuery.sizeOf(context).height * 0.62,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Тип устройства'),
                  const Text(
                    'Если SystemBox не распознал устройство, выбери «Неизвестное устройство» и задай параметры вручную ниже.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: deviceType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Неизвестное устройство', child: Text('Неизвестное устройство · вручную')),
                      DropdownMenuItem(value: 'Универсальное устройство', child: Text('Универсальное устройство')),
                      DropdownMenuItem(value: 'Телефон', child: Text('Телефон')),
                      DropdownMenuItem(value: 'Планшет', child: Text('Планшет')),
                      DropdownMenuItem(value: 'Компьютер', child: Text('Компьютер')),
                      DropdownMenuItem(value: 'Сервер', child: Text('Сервер')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => deviceType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Операционная система'),
                  const SizedBox(height: 6),
                  TextFormField(
                    initialValue: selectedOs,
                    decoration: const InputDecoration(hintText: 'Например, Android или Linux'),
                    onChanged: (value) => selectedOs = value,
                  ),
                  const SizedBox(height: 12),
                  const Text('Архитектура'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: const ['ARM64', 'ARM32', 'x86_64', 'x86'].contains(selectedArchitecture)
                        ? selectedArchitecture
                        : 'Авто',
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Авто', child: Text('Авто / неизвестна')),
                      DropdownMenuItem(value: 'ARM64', child: Text('ARM64 (aarch64)')),
                      DropdownMenuItem(value: 'ARM32', child: Text('ARM 32-bit')),
                      DropdownMenuItem(value: 'x86_64', child: Text('x86_64')),
                      DropdownMenuItem(value: 'x86', child: Text('x86 32-bit')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedArchitecture = value == 'Авто' ? 'Не определена' : value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('Оперативная память · экономный режим')),
                      Text('${memoryMb} МБ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: memoryMb.toDouble(),
                    min: 512,
                    max: 2048,
                    divisions: 6,
                    label: '${memoryMb} МБ',
                    onChanged: (value) => setDialogState(() => memoryMb = value.round()),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Количество ядер CPU')),
                      Text('$cpuCount', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: cpuCount.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    label: '$cpuCount',
                    onChanged: (value) => setDialogState(() => cpuCount = value.round()),
                  ),
                  const SizedBox(height: 8),
                  const Text('Разрешение экрана'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: resolution,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '800x600', child: Text('800 × 600')),
                      DropdownMenuItem(value: '1024x768', child: Text('1024 × 768')),
                      DropdownMenuItem(value: '1280x720', child: Text('1280 × 720')),
                      DropdownMenuItem(value: '1920x1080', child: Text('1920 × 1080')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => resolution = value);
                    },
                  ),
                  const SizedBox(height: 14),
                  const Text('Графика'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: graphicsMode,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'software', child: Text('Программная (совместимая)')),
                      DropdownMenuItem(value: 'accelerated', child: Text('Ускоренная (если поддерживается)')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => graphicsMode = value);
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Сетевое подключение'),
                    value: networkEnabled,
                    onChanged: (value) => setDialogState(() => networkEnabled = value),
                  ),
                  const Text(
                    'Android-профиль стартует с 1,5 ГБ RAM. Максимум — 2 ГБ, чтобы оставить больше памяти телефону.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                vm.copyWith(
                  os: selectedOs.trim().isEmpty ? 'Неизвестная ОС' : selectedOs.trim(),
                  architecture: selectedArchitecture,
                  deviceType: deviceType,
                  memoryMb: memoryMb,
                  cpuCount: cpuCount,
                  resolution: resolution,
                  graphicsMode: graphicsMode,
                  networkEnabled: networkEnabled,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (updated == null || !mounted) return;
    final index = _machines.indexWhere((item) => item.id == vm.id);
    if (index < 0) return;
    setState(() => _machines[index] = updated);
    await _saveMachines();
    _showMessage('Настройки «${vm.name}» сохранены.');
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
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Тип устройства', vm.deviceType),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            _detail('ОЗУ', '${vm.memoryMb} МБ'),
            _detail('CPU', '${vm.cpuCount} ядра'),
            _detail('Экран', vm.resolution),
            _detail('Графика', vm.graphicsMode == 'accelerated' ? 'Ускоренная' : 'Программная'),
            _detail('Сеть', vm.networkEnabled ? 'Включена' : 'Выключена'),
            const SizedBox(height: 16),
            const Text(
              'v86 запускает совместимые x86-системы прямо внутри SystemBox на Android, Windows, macOS и iOS. Для Windows дополнительно доступен прежний QEMU.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _launchVm(vm);
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Запустить внутри SystemBox (v86)'),
              ),
            ),
            if (Platform.isWindows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _launchQemuVm(vm);
                    },
                    icon: const Icon(Icons.desktop_windows_outlined),
                    label: const Text('Дополнительно: запуск через QEMU'),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _configureMachine(vm);
                },
                icon: const Icon(Icons.tune),
                label: const Text('Настроить виртуальную машину'),
              ),
            ),
            const SizedBox(height: 8),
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
        ),
      ),
    );
  }

  Future<void> _launchVm(VmProfile vm) async {
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    if (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
      final extension = vm.sourcePath.toLowerCase().split('.').last;
      if (extension == 'zip' &&
          vm.architecture.toLowerCase() == 'arm64' &&
          (vm.archiveName.toLowerCase().contains('komodo-ap3a') ||
           vm.name.toLowerCase().contains('pixel'))) {
        _showMessage(
          'Factory ZIP распознан: Android Pixel · ARM64. '
          'Для запуска внутри SystemBox ещё требуется встроенный ARM64-виртуализатор '
          'и настройка виртуального устройства Pixel. Архив сохранён, но запуск пока недоступен.',
        );
        return;
      }
      if (Platform.isAndroid &&
          const {'arm64', 'arm32', 'x86_64', 'x86'}
              .contains(vm.architecture.toLowerCase().replaceAll(' ', ''))) {
        if (!const {'iso', 'img', 'raw', 'bin', 'qcow2'}.contains(extension)) {
          _showMessage('QubeVM QGE поддерживает ISO, IMG, RAW, BIN и QCOW2.');
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => QemuVmScreen(
              title: vm.name,
              imagePath: vm.sourcePath,
              memoryMb: vm.memoryMb,
              cpuCount: vm.cpuCount,
              architecture: vm.architecture,
            ),
          ),
        );
        return;
      }
      if (!const {'iso', 'img', 'raw', 'bin'}.contains(extension)) {
        _showMessage('Встроенный v86 поддерживает ISO и RAW/IMG. QCOW2, VDI и VMDK не поддерживаются.');
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V86VmScreen(
            title: vm.name,
            imagePath: vm.sourcePath,
            isIso: extension == 'iso',
            memoryMb: vm.memoryMb.clamp(128, 512).toInt(),
          ),
        ),
      );
      return;
    }
    _showMessage('Эта платформа пока не поддерживается.');
  }

  Future<void> _launchQemuVm(VmProfile vm) async {
    if (!Platform.isWindows) return;
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    try {
      await _engine.start(
        vm.id,
        vm.sourcePath,
        architecture: vm.architecture,
        memoryMb: vm.memoryMb,
        cpuCount: vm.cpuCount,
        networkEnabled: vm.networkEnabled,
      );
      if (mounted) setState(() => _running.add(vm.id));
      _showMessage('QEMU запущен. Окно гостевой системы открыто.');
    } catch (e) {
      _showMessage('Не удалось запустить QEMU: $e');
    }
  }

  Future<void> _stopVm(VmProfile vm) async {
    await _engine.stop(vm.id);
    if (mounted) setState(() => _running.remove(vm.id));
    _showMessage('Виртуальная машина остановлена.');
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
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  12,
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  100,
                ),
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
                            subtitle: Text('${vm.os} • ${vm.architecture}\n${vm.memoryMb} МБ RAM · ${vm.cpuCount} CPU · профиль готов',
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
                    'Важно: сейчас SystemBox импортирует архивы и сохраняет профили. Для реального запуска гостевых ОС требуется отдельный совместимый виртуализатор.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ZipScanResult {
  const _ZipScanResult(this.entryCount, this.imagePath);
  final int entryCount;
  final String? imagePath;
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
, caseSensitive: false), ''),
              };
            } else {
              selectedImage = foundImage;
            detectedFormat = _formatLabel(foundImage.toLowerCase());
          }
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz'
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
      if (isZip && zipImageEntry != null) {
        final support = await getApplicationSupportDirectory();
        final imageDir = Directory('${support.path}${Platform.pathSeparator}vm_images');
        await imageDir.create(recursive: true);
        final safeName = selectedImage.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final extracted = File('${imageDir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        final output = OutputFileStream(extracted.path);
        try { zipImageEntry.writeContent(output); } finally { output.closeSync(); }
        importedImagePath = extracted.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        createdAt: DateTime.now().toIso8601String(),
        sourcePath: importedImagePath,
        isPackage: importAsPackage,
        memoryMb: guessedOs.toLowerCase().contains('android') ? 1536 : 1024,
        cpuCount: 2,
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      zipInputStream?.closeSync();
      if (mounted) setState(() => _importing = false);
    }
  }


  Future<_ZipScanResult> _scanZipDirectory(File file) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final length = await raf.length();
      if (length < 22) throw const FormatException('ZIP header is missing');

      // The end-of-central-directory record is within the final 65,557 bytes.
      final tailLength = length < 65557 ? length : 65557;
      await raf.setPosition(length - tailLength);
      final tail = await raf.read(tailLength);
      final tailData = ByteData.sublistView(tail);
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tailData.getUint32(i, Endian.little) == 0x06054b50) {
          final commentLength = tailData.getUint16(i + 20, Endian.little);
          if (i + 22 + commentLength <= tail.length) {
            eocd = i;
            break;
          }
        }
      }
      if (eocd < 0) throw const FormatException('ZIP directory not found');

      var entryCount = tailData.getUint16(eocd + 10, Endian.little);
      var directoryOffset = tailData.getUint32(eocd + 16, Endian.little).toInt();

      // Read ZIP64 directory coordinates when the classic fields overflow.
      if (entryCount == 0xffff || directoryOffset == 0xffffffff) {
        final eocdAbsolute = length - tailLength + eocd;
        if (eocdAbsolute < 20) {
          throw const FormatException('ZIP64 locator is missing');
        }
        await raf.setPosition(eocdAbsolute - 20);
        final locator = await raf.read(20);
        if (locator.length != 20 ||
            ByteData.sublistView(locator).getUint32(0, Endian.little) != 0x07064b50) {
          throw const FormatException('Invalid ZIP64 locator');
        }
        final zip64Offset = ByteData.sublistView(locator).getUint64(8, Endian.little);
        await raf.setPosition(zip64Offset);
        final zip64 = await raf.read(56);
        if (zip64.length != 56 ||
            ByteData.sublistView(zip64).getUint32(0, Endian.little) != 0x06064b50) {
          throw const FormatException('Invalid ZIP64 directory');
        }
        final zip64Data = ByteData.sublistView(zip64);
        final count64 = zip64Data.getUint64(32, Endian.little);
        if (count64 > 0x7fffffff) {
          throw const FormatException('Too many ZIP entries to scan');
        }
        entryCount = count64.toInt();
        directoryOffset = zip64Data.getUint64(48, Endian.little).toInt();
      }

      String? imagePath;
      var position = directoryOffset;
      for (var index = 0; index < entryCount; index++) {
        await raf.setPosition(position);
        final header = await raf.read(46);
        if (header.length != 46 ||
            ByteData.sublistView(header).getUint32(0, Endian.little) != 0x02014b50) {
          throw const FormatException('Invalid ZIP directory entry');
        }
        final data = ByteData.sublistView(header);
        final nameLength = data.getUint16(28, Endian.little);
        final extraLength = data.getUint16(30, Endian.little);
        final commentLength = data.getUint16(32, Endian.little);
        final nameBytes = await raf.read(nameLength);
        if (nameBytes.length != nameLength) {
          throw const FormatException('Truncated ZIP filename');
        }
        final normalized = utf8.decode(nameBytes, allowMalformed: true)
            .replaceAll(String.fromCharCode(92), '/');
        final safePath = !normalized.startsWith('/') &&
            !normalized.split('/').contains('..');
        final lower = normalized.toLowerCase();
        const extensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin'
        ];
        if (imagePath == null &&
            safePath &&
            !normalized.endsWith('/') &&
            extensions.any(lower.endsWith)) {
          imagePath = normalized;
        }
        position += 46 + nameLength + extraLength + commentLength;
      }
      return _ZipScanResult(entryCount, imagePath);
    } finally {
      await raf.close();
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
    if (value.contains('android') || value.contains('pixel')) return 'Android';
    if (value.contains('windows')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('linux')) return 'Linux';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  Future<void> _configureMachine(VmProfile vm) async {
    var selectedOs = vm.os;
    var selectedArchitecture = vm.architecture;
    var deviceType = vm.deviceType;
    var memoryMb = vm.memoryMb.clamp(512, 2048).toInt();
    var cpuCount = vm.cpuCount.clamp(1, 4).toInt();
    var resolution = vm.resolution;
    var graphicsMode = vm.graphicsMode;
    var networkEnabled = vm.networkEnabled;

    final updated = await showDialog<VmProfile>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text('Настройки · ${vm.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 64,
              maxHeight: MediaQuery.sizeOf(context).height * 0.62,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Тип устройства'),
                  const Text(
                    'Если SystemBox не распознал устройство, выбери «Неизвестное устройство» и задай параметры вручную ниже.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: deviceType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Неизвестное устройство', child: Text('Неизвестное устройство · вручную')),
                      DropdownMenuItem(value: 'Универсальное устройство', child: Text('Универсальное устройство')),
                      DropdownMenuItem(value: 'Телефон', child: Text('Телефон')),
                      DropdownMenuItem(value: 'Планшет', child: Text('Планшет')),
                      DropdownMenuItem(value: 'Компьютер', child: Text('Компьютер')),
                      DropdownMenuItem(value: 'Сервер', child: Text('Сервер')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => deviceType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Операционная система'),
                  const SizedBox(height: 6),
                  TextFormField(
                    initialValue: selectedOs,
                    decoration: const InputDecoration(hintText: 'Например, Android или Linux'),
                    onChanged: (value) => selectedOs = value,
                  ),
                  const SizedBox(height: 12),
                  const Text('Архитектура'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: const ['ARM64', 'ARM32', 'x86_64', 'x86'].contains(selectedArchitecture)
                        ? selectedArchitecture
                        : 'Авто',
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Авто', child: Text('Авто / неизвестна')),
                      DropdownMenuItem(value: 'ARM64', child: Text('ARM64 (aarch64)')),
                      DropdownMenuItem(value: 'ARM32', child: Text('ARM 32-bit')),
                      DropdownMenuItem(value: 'x86_64', child: Text('x86_64')),
                      DropdownMenuItem(value: 'x86', child: Text('x86 32-bit')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedArchitecture = value == 'Авто' ? 'Не определена' : value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('Оперативная память · экономный режим')),
                      Text('${memoryMb} МБ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: memoryMb.toDouble(),
                    min: 512,
                    max: 2048,
                    divisions: 6,
                    label: '${memoryMb} МБ',
                    onChanged: (value) => setDialogState(() => memoryMb = value.round()),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Количество ядер CPU')),
                      Text('$cpuCount', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: cpuCount.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    label: '$cpuCount',
                    onChanged: (value) => setDialogState(() => cpuCount = value.round()),
                  ),
                  const SizedBox(height: 8),
                  const Text('Разрешение экрана'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: resolution,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '800x600', child: Text('800 × 600')),
                      DropdownMenuItem(value: '1024x768', child: Text('1024 × 768')),
                      DropdownMenuItem(value: '1280x720', child: Text('1280 × 720')),
                      DropdownMenuItem(value: '1920x1080', child: Text('1920 × 1080')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => resolution = value);
                    },
                  ),
                  const SizedBox(height: 14),
                  const Text('Графика'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: graphicsMode,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'software', child: Text('Программная (совместимая)')),
                      DropdownMenuItem(value: 'accelerated', child: Text('Ускоренная (если поддерживается)')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => graphicsMode = value);
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Сетевое подключение'),
                    value: networkEnabled,
                    onChanged: (value) => setDialogState(() => networkEnabled = value),
                  ),
                  const Text(
                    'Android-профиль стартует с 1,5 ГБ RAM. Максимум — 2 ГБ, чтобы оставить больше памяти телефону.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                vm.copyWith(
                  os: selectedOs.trim().isEmpty ? 'Неизвестная ОС' : selectedOs.trim(),
                  architecture: selectedArchitecture,
                  deviceType: deviceType,
                  memoryMb: memoryMb,
                  cpuCount: cpuCount,
                  resolution: resolution,
                  graphicsMode: graphicsMode,
                  networkEnabled: networkEnabled,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (updated == null || !mounted) return;
    final index = _machines.indexWhere((item) => item.id == vm.id);
    if (index < 0) return;
    setState(() => _machines[index] = updated);
    await _saveMachines();
    _showMessage('Настройки «${vm.name}» сохранены.');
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
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Тип устройства', vm.deviceType),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            _detail('ОЗУ', '${vm.memoryMb} МБ'),
            _detail('CPU', '${vm.cpuCount} ядра'),
            _detail('Экран', vm.resolution),
            _detail('Графика', vm.graphicsMode == 'accelerated' ? 'Ускоренная' : 'Программная'),
            _detail('Сеть', vm.networkEnabled ? 'Включена' : 'Выключена'),
            const SizedBox(height: 16),
            const Text(
              'v86 запускает совместимые x86-системы прямо внутри SystemBox на Android, Windows, macOS и iOS. Для Windows дополнительно доступен прежний QEMU.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _launchVm(vm);
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Запустить внутри SystemBox (v86)'),
              ),
            ),
            if (Platform.isWindows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _launchQemuVm(vm);
                    },
                    icon: const Icon(Icons.desktop_windows_outlined),
                    label: const Text('Дополнительно: запуск через QEMU'),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _configureMachine(vm);
                },
                icon: const Icon(Icons.tune),
                label: const Text('Настроить виртуальную машину'),
              ),
            ),
            const SizedBox(height: 8),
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
        ),
      ),
    );
  }

  Future<void> _launchVm(VmProfile vm) async {
    if (vm.isPackage) {
      _showMessage('Это сохранённый ZIP-пакет, а не загрузочный образ. Запуск недоступен.');
      return;
    }
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    if (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
      final extension = vm.sourcePath.toLowerCase().split('.').last;
      if (extension == 'zip' &&
          vm.architecture.toLowerCase() == 'arm64' &&
          (vm.archiveName.toLowerCase().contains('komodo-ap3a') ||
           vm.name.toLowerCase().contains('pixel'))) {
        _showMessage(
          'Factory ZIP распознан: Android Pixel · ARM64. '
          'Для запуска внутри SystemBox ещё требуется встроенный ARM64-виртуализатор '
          'и настройка виртуального устройства Pixel. Архив сохранён, но запуск пока недоступен.',
        );
        return;
      }
      if (Platform.isAndroid &&
          const {'arm64', 'arm32', 'x86_64', 'x86'}
              .contains(vm.architecture.toLowerCase().replaceAll(' ', ''))) {
        if (!const {'iso', 'img', 'raw', 'bin', 'qcow2'}.contains(extension)) {
          _showMessage('QubeVM QGE поддерживает ISO, IMG, RAW, BIN и QCOW2.');
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => QemuVmScreen(
              title: vm.name,
              imagePath: vm.sourcePath,
              memoryMb: vm.memoryMb,
              cpuCount: vm.cpuCount,
              architecture: vm.architecture,
            ),
          ),
        );
        return;
      }
      if (!const {'iso', 'img', 'raw', 'bin'}.contains(extension)) {
        _showMessage('Встроенный v86 поддерживает ISO и RAW/IMG. QCOW2, VDI и VMDK не поддерживаются.');
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V86VmScreen(
            title: vm.name,
            imagePath: vm.sourcePath,
            isIso: extension == 'iso',
            memoryMb: vm.memoryMb.clamp(128, 512).toInt(),
          ),
        ),
      );
      return;
    }
    _showMessage('Эта платформа пока не поддерживается.');
  }

  Future<void> _launchQemuVm(VmProfile vm) async {
    if (!Platform.isWindows) return;
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    try {
      await _engine.start(
        vm.id,
        vm.sourcePath,
        architecture: vm.architecture,
        memoryMb: vm.memoryMb,
        cpuCount: vm.cpuCount,
        networkEnabled: vm.networkEnabled,
      );
      if (mounted) setState(() => _running.add(vm.id));
      _showMessage('QEMU запущен. Окно гостевой системы открыто.');
    } catch (e) {
      _showMessage('Не удалось запустить QEMU: $e');
    }
  }

  Future<void> _stopVm(VmProfile vm) async {
    await _engine.stop(vm.id);
    if (mounted) setState(() => _running.remove(vm.id));
    _showMessage('Виртуальная машина остановлена.');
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
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  12,
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  100,
                ),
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
                            subtitle: Text('${vm.os} • ${vm.architecture}\n${vm.memoryMb} МБ RAM · ${vm.cpuCount} CPU · профиль готов',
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
                    'Важно: сейчас SystemBox импортирует архивы и сохраняет профили. Для реального запуска гостевых ОС требуется отдельный совместимый виртуализатор.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ZipScanResult {
  const _ZipScanResult(this.entryCount, this.imagePath);
  final int entryCount;
  final String? imagePath;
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
, caseSensitive: false), ''),
              };
              importedImagePath = path;
            }
          } else {
            selectedImage = foundImage;
            detectedFormat = _formatLabel(foundImage.toLowerCase());
          }
        }
      } else {
        const supported = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.tar', '.gz', '.xz'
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
      if (isZip && zipImageEntry != null) {
        final support = await getApplicationSupportDirectory();
        final imageDir = Directory('${support.path}${Platform.pathSeparator}vm_images');
        await imageDir.create(recursive: true);
        final safeName = selectedImage.split('/').last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final extracted = File('${imageDir.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_$safeName');
        final output = OutputFileStream(extracted.path);
        try { zipImageEntry.writeContent(output); } finally { output.closeSync(); }
        importedImagePath = extracted.path;
      }
      final vm = VmProfile(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: profileName,
        os: guessedOs,
        architecture: guessedArch,
        image: selectedImage,
        archiveName: name,
        createdAt: DateTime.now().toIso8601String(),
        sourcePath: importedImagePath,
        memoryMb: guessedOs.toLowerCase().contains('android') ? 1536 : 1024,
        cpuCount: 2,
      );
      setState(() => _machines.insert(0, vm));
      await _saveMachines();
      _showMessage('«$profileName» добавлена в библиотеку систем.');
    } on FormatException {
      _showMessage('Не удалось прочитать файл. Проверь его целостность.');
    } catch (error) {
      _showMessage('Ошибка импорта: $error');
    } finally {
      zipInputStream?.closeSync();
      if (mounted) setState(() => _importing = false);
    }
  }


  Future<_ZipScanResult> _scanZipDirectory(File file) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final length = await raf.length();
      if (length < 22) throw const FormatException('ZIP header is missing');

      // The end-of-central-directory record is within the final 65,557 bytes.
      final tailLength = length < 65557 ? length : 65557;
      await raf.setPosition(length - tailLength);
      final tail = await raf.read(tailLength);
      final tailData = ByteData.sublistView(tail);
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tailData.getUint32(i, Endian.little) == 0x06054b50) {
          final commentLength = tailData.getUint16(i + 20, Endian.little);
          if (i + 22 + commentLength <= tail.length) {
            eocd = i;
            break;
          }
        }
      }
      if (eocd < 0) throw const FormatException('ZIP directory not found');

      var entryCount = tailData.getUint16(eocd + 10, Endian.little);
      var directoryOffset = tailData.getUint32(eocd + 16, Endian.little).toInt();

      // Read ZIP64 directory coordinates when the classic fields overflow.
      if (entryCount == 0xffff || directoryOffset == 0xffffffff) {
        final eocdAbsolute = length - tailLength + eocd;
        if (eocdAbsolute < 20) {
          throw const FormatException('ZIP64 locator is missing');
        }
        await raf.setPosition(eocdAbsolute - 20);
        final locator = await raf.read(20);
        if (locator.length != 20 ||
            ByteData.sublistView(locator).getUint32(0, Endian.little) != 0x07064b50) {
          throw const FormatException('Invalid ZIP64 locator');
        }
        final zip64Offset = ByteData.sublistView(locator).getUint64(8, Endian.little);
        await raf.setPosition(zip64Offset);
        final zip64 = await raf.read(56);
        if (zip64.length != 56 ||
            ByteData.sublistView(zip64).getUint32(0, Endian.little) != 0x06064b50) {
          throw const FormatException('Invalid ZIP64 directory');
        }
        final zip64Data = ByteData.sublistView(zip64);
        final count64 = zip64Data.getUint64(32, Endian.little);
        if (count64 > 0x7fffffff) {
          throw const FormatException('Too many ZIP entries to scan');
        }
        entryCount = count64.toInt();
        directoryOffset = zip64Data.getUint64(48, Endian.little).toInt();
      }

      String? imagePath;
      var position = directoryOffset;
      for (var index = 0; index < entryCount; index++) {
        await raf.setPosition(position);
        final header = await raf.read(46);
        if (header.length != 46 ||
            ByteData.sublistView(header).getUint32(0, Endian.little) != 0x02014b50) {
          throw const FormatException('Invalid ZIP directory entry');
        }
        final data = ByteData.sublistView(header);
        final nameLength = data.getUint16(28, Endian.little);
        final extraLength = data.getUint16(30, Endian.little);
        final commentLength = data.getUint16(32, Endian.little);
        final nameBytes = await raf.read(nameLength);
        if (nameBytes.length != nameLength) {
          throw const FormatException('Truncated ZIP filename');
        }
        final normalized = utf8.decode(nameBytes, allowMalformed: true)
            .replaceAll(String.fromCharCode(92), '/');
        final safePath = !normalized.startsWith('/') &&
            !normalized.split('/').contains('..');
        final lower = normalized.toLowerCase();
        const extensions = [
          '.qcow2', '.qcow', '.img', '.iso', '.vhdx', '.vhd',
          '.vdi', '.vmdk', '.raw', '.bin', '.elf', '.ipsw',
          '.dmg', '.ovf', '.ova', '.payload.bin'
        ];
        if (imagePath == null &&
            safePath &&
            !normalized.endsWith('/') &&
            extensions.any(lower.endsWith)) {
          imagePath = normalized;
        }
        position += 46 + nameLength + extraLength + commentLength;
      }
      return _ZipScanResult(entryCount, imagePath);
    } finally {
      await raf.close();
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
    if (value.contains('android') || value.contains('pixel')) return 'Android';
    if (value.contains('windows')) return 'Windows';
    if (value.contains('ubuntu') || value.contains('linux')) return 'Linux';
    if (value.endsWith('.iso')) return 'Загрузочный ISO (ОС не определена)';
    return 'Неизвестная ОС';
  }

  Future<void> _deleteMachine(VmProfile vm) async {
    setState(() => _machines.removeWhere((item) => item.id == vm.id));
    await _saveMachines();
  }

  Future<void> _configureMachine(VmProfile vm) async {
    var selectedOs = vm.os;
    var selectedArchitecture = vm.architecture;
    var deviceType = vm.deviceType;
    var memoryMb = vm.memoryMb.clamp(512, 2048).toInt();
    var cpuCount = vm.cpuCount.clamp(1, 4).toInt();
    var resolution = vm.resolution;
    var graphicsMode = vm.graphicsMode;
    var networkEnabled = vm.networkEnabled;

    final updated = await showDialog<VmProfile>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          title: Text('Настройки · ${vm.name}', maxLines: 2, overflow: TextOverflow.ellipsis),
          content: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 64,
              maxHeight: MediaQuery.sizeOf(context).height * 0.62,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Тип устройства'),
                  const Text(
                    'Если SystemBox не распознал устройство, выбери «Неизвестное устройство» и задай параметры вручную ниже.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: deviceType,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Неизвестное устройство', child: Text('Неизвестное устройство · вручную')),
                      DropdownMenuItem(value: 'Универсальное устройство', child: Text('Универсальное устройство')),
                      DropdownMenuItem(value: 'Телефон', child: Text('Телефон')),
                      DropdownMenuItem(value: 'Планшет', child: Text('Планшет')),
                      DropdownMenuItem(value: 'Компьютер', child: Text('Компьютер')),
                      DropdownMenuItem(value: 'Сервер', child: Text('Сервер')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => deviceType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Операционная система'),
                  const SizedBox(height: 6),
                  TextFormField(
                    initialValue: selectedOs,
                    decoration: const InputDecoration(hintText: 'Например, Android или Linux'),
                    onChanged: (value) => selectedOs = value,
                  ),
                  const SizedBox(height: 12),
                  const Text('Архитектура'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: const ['ARM64', 'ARM32', 'x86_64', 'x86'].contains(selectedArchitecture)
                        ? selectedArchitecture
                        : 'Авто',
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'Авто', child: Text('Авто / неизвестна')),
                      DropdownMenuItem(value: 'ARM64', child: Text('ARM64 (aarch64)')),
                      DropdownMenuItem(value: 'ARM32', child: Text('ARM 32-bit')),
                      DropdownMenuItem(value: 'x86_64', child: Text('x86_64')),
                      DropdownMenuItem(value: 'x86', child: Text('x86 32-bit')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => selectedArchitecture = value == 'Авто' ? 'Не определена' : value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Text('Оперативная память · экономный режим')),
                      Text('${memoryMb} МБ', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: memoryMb.toDouble(),
                    min: 512,
                    max: 2048,
                    divisions: 6,
                    label: '${memoryMb} МБ',
                    onChanged: (value) => setDialogState(() => memoryMb = value.round()),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Количество ядер CPU')),
                      Text('$cpuCount', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  Slider(
                    value: cpuCount.toDouble(),
                    min: 1,
                    max: 4,
                    divisions: 3,
                    label: '$cpuCount',
                    onChanged: (value) => setDialogState(() => cpuCount = value.round()),
                  ),
                  const SizedBox(height: 8),
                  const Text('Разрешение экрана'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: resolution,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '800x600', child: Text('800 × 600')),
                      DropdownMenuItem(value: '1024x768', child: Text('1024 × 768')),
                      DropdownMenuItem(value: '1280x720', child: Text('1280 × 720')),
                      DropdownMenuItem(value: '1920x1080', child: Text('1920 × 1080')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => resolution = value);
                    },
                  ),
                  const SizedBox(height: 14),
                  const Text('Графика'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    value: graphicsMode,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: 'software', child: Text('Программная (совместимая)')),
                      DropdownMenuItem(value: 'accelerated', child: Text('Ускоренная (если поддерживается)')),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => graphicsMode = value);
                    },
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Сетевое подключение'),
                    value: networkEnabled,
                    onChanged: (value) => setDialogState(() => networkEnabled = value),
                  ),
                  const Text(
                    'Android-профиль стартует с 1,5 ГБ RAM. Максимум — 2 ГБ, чтобы оставить больше памяти телефону.',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                vm.copyWith(
                  os: selectedOs.trim().isEmpty ? 'Неизвестная ОС' : selectedOs.trim(),
                  architecture: selectedArchitecture,
                  deviceType: deviceType,
                  memoryMb: memoryMb,
                  cpuCount: cpuCount,
                  resolution: resolution,
                  graphicsMode: graphicsMode,
                  networkEnabled: networkEnabled,
                ),
              ),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (updated == null || !mounted) return;
    final index = _machines.indexWhere((item) => item.id == vm.id);
    if (index < 0) return;
    setState(() => _machines[index] = updated);
    await _saveMachines();
    _showMessage('Настройки «${vm.name}» сохранены.');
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
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(vm.name, style: Theme.of(context).textTheme.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            _detail('Операционная система', vm.os),
            _detail('Тип устройства', vm.deviceType),
            _detail('Архитектура', vm.architecture),
            _detail('Образ', vm.image),
            _detail('ZIP-архив', vm.archiveName),
            _detail('ОЗУ', '${vm.memoryMb} МБ'),
            _detail('CPU', '${vm.cpuCount} ядра'),
            _detail('Экран', vm.resolution),
            _detail('Графика', vm.graphicsMode == 'accelerated' ? 'Ускоренная' : 'Программная'),
            _detail('Сеть', vm.networkEnabled ? 'Включена' : 'Выключена'),
            const SizedBox(height: 16),
            const Text(
              'v86 запускает совместимые x86-системы прямо внутри SystemBox на Android, Windows, macOS и iOS. Для Windows дополнительно доступен прежний QEMU.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _launchVm(vm);
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Запустить внутри SystemBox (v86)'),
              ),
            ),
            if (Platform.isWindows)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      _launchQemuVm(vm);
                    },
                    icon: const Icon(Icons.desktop_windows_outlined),
                    label: const Text('Дополнительно: запуск через QEMU'),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  _configureMachine(vm);
                },
                icon: const Icon(Icons.tune),
                label: const Text('Настроить виртуальную машину'),
              ),
            ),
            const SizedBox(height: 8),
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
        ),
      ),
    );
  }

  Future<void> _launchVm(VmProfile vm) async {
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    if (Platform.isAndroid || Platform.isWindows || Platform.isMacOS || Platform.isIOS) {
      final extension = vm.sourcePath.toLowerCase().split('.').last;
      if (extension == 'zip' &&
          vm.architecture.toLowerCase() == 'arm64' &&
          (vm.archiveName.toLowerCase().contains('komodo-ap3a') ||
           vm.name.toLowerCase().contains('pixel'))) {
        _showMessage(
          'Factory ZIP распознан: Android Pixel · ARM64. '
          'Для запуска внутри SystemBox ещё требуется встроенный ARM64-виртуализатор '
          'и настройка виртуального устройства Pixel. Архив сохранён, но запуск пока недоступен.',
        );
        return;
      }
      if (Platform.isAndroid &&
          const {'arm64', 'arm32', 'x86_64', 'x86'}
              .contains(vm.architecture.toLowerCase().replaceAll(' ', ''))) {
        if (!const {'iso', 'img', 'raw', 'bin', 'qcow2'}.contains(extension)) {
          _showMessage('QubeVM QGE поддерживает ISO, IMG, RAW, BIN и QCOW2.');
          return;
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => QemuVmScreen(
              title: vm.name,
              imagePath: vm.sourcePath,
              memoryMb: vm.memoryMb,
              cpuCount: vm.cpuCount,
              architecture: vm.architecture,
            ),
          ),
        );
        return;
      }
      if (!const {'iso', 'img', 'raw', 'bin'}.contains(extension)) {
        _showMessage('Встроенный v86 поддерживает ISO и RAW/IMG. QCOW2, VDI и VMDK не поддерживаются.');
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V86VmScreen(
            title: vm.name,
            imagePath: vm.sourcePath,
            isIso: extension == 'iso',
            memoryMb: vm.memoryMb.clamp(128, 512).toInt(),
          ),
        ),
      );
      return;
    }
    _showMessage('Эта платформа пока не поддерживается.');
  }

  Future<void> _launchQemuVm(VmProfile vm) async {
    if (!Platform.isWindows) return;
    if (vm.sourcePath.isEmpty || !await File(vm.sourcePath).exists()) {
      _showMessage('Файл образа недоступен. Импортируй образ повторно.');
      return;
    }
    try {
      await _engine.start(
        vm.id,
        vm.sourcePath,
        architecture: vm.architecture,
        memoryMb: vm.memoryMb,
        cpuCount: vm.cpuCount,
        networkEnabled: vm.networkEnabled,
      );
      if (mounted) setState(() => _running.add(vm.id));
      _showMessage('QEMU запущен. Окно гостевой системы открыто.');
    } catch (e) {
      _showMessage('Не удалось запустить QEMU: $e');
    }
  }

  Future<void> _stopVm(VmProfile vm) async {
    await _engine.stop(vm.id);
    if (mounted) setState(() => _running.remove(vm.id));
    _showMessage('Виртуальная машина остановлена.');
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
                padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  12,
                  MediaQuery.sizeOf(context).width < 400 ? 12 : 20,
                  100,
                ),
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
                            subtitle: Text('${vm.os} • ${vm.architecture}\n${vm.memoryMb} МБ RAM · ${vm.cpuCount} CPU · профиль готов',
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
                    'Важно: сейчас SystemBox импортирует архивы и сохраняет профили. Для реального запуска гостевых ОС требуется отдельный совместимый виртуализатор.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ZipScanResult {
  const _ZipScanResult(this.entryCount, this.imagePath);
  final int entryCount;
  final String? imagePath;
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
