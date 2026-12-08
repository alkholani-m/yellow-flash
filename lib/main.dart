import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:app_settings/app_settings.dart';
import 'transfer_engine.dart';
import 'shuriken_progress.dart';

void main() {
  runApp(const YellowFlashApp());
}

class YellowFlashApp extends StatelessWidget {
  const YellowFlashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الوميض الأصفر',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0B0E),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFFFD600),
          secondary: Color(0xFFFF9100),
        ),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(),
      ),
    );
  }
}

enum AppMode { idle, receiving, sending }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final YellowFlashEngine _engine = YellowFlashEngine();
  MobileScannerController? _scannerController;
  StreamSubscription<String>? _statusSub;
  StreamSubscription<TransferProgress>? _progressSub;

  AppMode _mode = AppMode.idle;
  String? _qrData;
  String? _receiverDisplayInfo;
  String? _targetIp;
  int? _targetPort;
  List<File> _selectedFiles = [];

  String _statusMessage = 'جاهز للانتقال الآني بسرعة البرق';
  String? _errorDetail;
  bool _showSystemButtons = false;

  String _currentFileName = '';
  double _progress = 0.0;
  double _speedMBps = 0.0;
  bool _isTransferring = false;
  bool _isPickingFiles = false;

  @override
  void initState() {
    super.initState();
    _statusSub = _engine.statusStream.listen((msg) {
      if (!mounted) return;
      setState(() => _statusMessage = msg);
    });

    _progressSub = _engine.progressStream.listen((info) {
      if (!mounted) return;
      setState(() {
        _isTransferring = !info.isCompleted;
        _currentFileName = info.fileName;
        _progress = info.progress;
        _speedMBps = info.speedMBps;
        if (info.isCompleted) {
          _statusMessage = 'اكتمل الانتقال الآني بنجاح (${info.fileName})!';
        }
      });
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _progressSub?.cancel();
    _scannerController?.dispose();
    _engine.stopAll();
    super.dispose();
  }

  void _setError(String title, String detail, {bool showNetworkBtns = false}) {
    setState(() {
      _statusMessage = title;
      _errorDetail = detail;
      _showSystemButtons = showNetworkBtns;
    });
  }

  void _clearError() {
    setState(() {
      _errorDetail = null;
      _showSystemButtons = false;
    });
  }

  Future<bool> _checkPermissionsAndServices() async {
    _clearError();

    final statuses = await [
      Permission.camera,
      Permission.locationWhenInUse,
      Permission.storage,
      Permission.nearbyWifiDevices,
    ].request();

    if (statuses[Permission.camera]?.isPermanentlyDenied == true) {
      _setError(
        'إذن الكاميرا مرفوض نهائياً',
        'افتح إعدادات التطبيق وفعّل إذن الكاميرا لمسح الباركود.',
      );
      return false;
    }

    final locationService = await Permission.locationWhenInUse.serviceStatus;
    if (!locationService.isEnabled) {
      _setError(
        'الموقع (GPS) مغلق حالياً',
        'أندرويد يشترط تشغيل الموقع لاكتشاف الشبكة المحلية وعنوان IP.',
        showNetworkBtns: true,
      );
      return false;
    }

    return true;
  }

  void _initScannerController() {
    _scannerController?.dispose();
    _scannerController = MobileScannerController(
      facing: CameraFacing.back,
      detectionSpeed: DetectionSpeed.noDuplicates,
      formats: [BarcodeFormat.qrCode],
    );
  }

  Future<void> _startReceiving() async {
    if (!await _checkPermissionsAndServices()) return;

    try {
      final serverInfo = await _engine.startReceiverServer();
      final jsonPayload = jsonEncode(serverInfo);

      final String displayLabel = serverInfo['mode'] == 'hotspot'
          ? 'نقطة اتصال: ${serverInfo['ssid']}'
          : 'شبكة محلية: ${serverInfo['ip']}';

      setState(() {
        _mode = AppMode.receiving;
        _qrData = jsonPayload;
        _receiverDisplayInfo = displayLabel;
        _statusMessage = 'امسح الباركود من هاتف المرسل للبدء فوراً';
      });
    } catch (e) {
      _setError(
        'تعذر بدء وضع الاستقبال',
        'تأكد من تفعيل الواي فاي أو الموقع. التفاصيل: $e',
        showNetworkBtns: true,
      );
    }
  }

  Future<void> _startSending() async {
    if (!await _checkPermissionsAndServices()) return;

    _initScannerController();
    setState(() {
      _mode = AppMode.sending;
      _targetIp = null;
      _targetPort = null;
      _selectedFiles = [];
      _statusMessage = 'وجّه الكاميرا نحو باركود المستقبِل...';
    });
  }

  bool _isSameSubnet(String? ip1, String? ip2) {
    if (ip1 == null || ip2 == null) return true;
    final p1 = ip1.split('.');
    final p2 = ip2.split('.');
    if (p1.length != 4 || p2.length != 4) return true;
    return p1[0] == p2[0] && p1[1] == p2[1] && p1[2] == p2[2];
  }

  Future<void> _onQrDetected(BarcodeCapture capture) async {
    if (_targetIp != null) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw == null || raw.isEmpty) return;

    try {
      Map<String, dynamic> data;
      if (raw.startsWith('{')) {
        data = jsonDecode(raw) as Map<String, dynamic>;
      } else if (raw.contains(':')) {
        final parts = raw.split(':');
        data = {
          'mode': 'same_wifi',
          'ip': parts[0],
          'port': int.parse(parts[1]),
        };
      } else {
        return;
      }

      await _scannerController?.stop();
      setState(() {
        _statusMessage = 'تم التقاط الختم! جاري التحقق من الشبكة...';
      });

      final String receiverIp = data['ip'];
      final String? myIp = await _engine.getLocalIpAddress();

      if (data['mode'] == 'same_wifi' && !_isSameSubnet(myIp, receiverIp)) {
        _setError(
          'الهاتفان على شبكتين مختلفتين!',
          'عنوان المستقبِل ($receiverIp) يختلف عن شبكتك (${myIp ?? "غير متصل"}). وصّل الهاتفين بنفس الشبكة أو نقطة الاتصال ثم أعد المحاولة.',
          showNetworkBtns: true,
        );
        return;
      }

      final connected = await _engine.connectToReceiver(data);
      if (connected && mounted) {
        setState(() {
          _targetIp = receiverIp;
          _targetPort = data['port'] ?? YellowFlashEngine.defaultPort;
          _statusMessage = 'متصل بـ ($_targetIp) — اختر الملفات للإرسال';
        });
      }
    } catch (e) {
      _setError(
        'فشل الاتصال بالمستقبل',
        'تعذر الربط بالشبكة المستهدفة: $e',
        showNetworkBtns: true,
      );
    }
  }

  Future<void> _pickFiles() async {
    if (_isPickingFiles) return;
    _isPickingFiles = true;
    _clearError();
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      if (result != null && result.paths.isNotEmpty) {
        setState(() {
          _selectedFiles = result.paths.whereType<String>().map((p) => File(p)).toList();
          _statusMessage = 'تم تحديد ${_selectedFiles.length} ملف جاهز للإرسال';
        });
      }
    } catch (e) {
      _setError('فشل اختيار الملفات', 'التفاصيل التقنية: $e');
    } finally {
      _isPickingFiles = false;
    }
  }

  Future<void> _sendNow() async {
    if (_targetIp == null || _targetPort == null || _selectedFiles.isEmpty) {
      _setError('بيانات الإرسال غير مكتملة', 'تأكد من مسح الباركود واختيار ملف واحد على الأقل.');
      return;
    }

    _clearError();
    try {
      await _engine.sendFiles(_targetIp!, _targetPort!, _selectedFiles);
    } catch (e) {
      setState(() => _isTransferring = false);
      _setError(
        'انقطع الاتصال أثناء النقل',
        'تأكد أن الهاتفين متصلان ببعضهما. الخطأ: $e',
        showNetworkBtns: true,
      );
    }
  }

  void _reset() {
    _scannerController?.dispose();
    _scannerController = null;
    _engine.stopAll();
    _clearError();
    setState(() {
      _mode = AppMode.idle;
      _qrData = null;
      _receiverDisplayInfo = null;
      _targetIp = null;
      _targetPort = null;
      _selectedFiles = [];
      _isTransferring = false;
      _isPickingFiles = false;
      _statusMessage = 'جاهز للانتقال الآني بسرعة البرق';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/images/minato_bg.jpg',
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, __, ___) => Container(color: const Color(0xFF0B0B0E)),
          ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x220B0B0E),
                  Color(0x880B0B0E),
                  Color(0xF50B0B0E),
                  Color(0xFF0B0B0E),
                ],
                stops: [0.0, 0.45, 0.82, 1.0],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.bolt, color: Color(0xFFFFD600), size: 28),
                          SizedBox(width: 6),
                          Text(
                            'الوميض الأصفر',
                            style: TextStyle(
                              color: Color(0xFFFFD600),
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                      if (_mode != AppMode.idle)
                        IconButton(
                          onPressed: _reset,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white10,
                          ),
                          icon: const Icon(Icons.close, color: Colors.white),
                        ),
                    ],
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_mode == AppMode.receiving && _qrData != null)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xEB121218),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: const Color(0xFFFFD600), width: 2),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: QrImageView(
                                  data: _qrData!,
                                  version: QrVersions.auto,
                                  size: 180,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _receiverDisplayInfo ?? 'ختم الوميض نشط',
                                style: const TextStyle(
                                  color: Color(0xFFFFD600),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_mode == AppMode.sending && _targetIp == null && _scannerController != null)
                        Container(
                          width: 250,
                          height: 250,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: const Color(0xFFFFD600), width: 3),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: MobileScanner(
                            controller: _scannerController!,
                            onDetect: _onQrDetected,
                            errorBuilder: (context, error, child) {
                              return Container(
                                color: const Color(0xFF14141A),
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.videocam_off, color: Colors.redAccent, size: 36),
                                    const SizedBox(height: 8),
                                    Text(
                                      'تعذر تشغيل الكاميرا\nالرمز: ${error.errorCode.name}',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Color(0xFFFFD600),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                    if (error.errorDetails?.message != null) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        error.errorDetails!.message!,
                                        textAlign: TextAlign.center,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                                      ),
                                    ],
                                    const SizedBox(height: 10),
                                    ElevatedButton.icon(
                                      onPressed: () {
                                        _initScannerController();
                                        setState(() {});
                                      },
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(0xFFFFD600),
                                        foregroundColor: Colors.black,
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      ),
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: const Text('إعادة المحاولة', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      if (_mode == AppMode.sending && _targetIp != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xEB121218),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'الملفات المحددة: ${_selectedFiles.length}',
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _isPickingFiles ? null : _pickFiles,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFFFD600),
                                      side: const BorderSide(color: Color(0xFFFFD600)),
                                    ),
                                    icon: const Icon(Icons.folder_open, size: 18),
                                    label: const Text('اختيار ملفات'),
                                  ),
                                ],
                              ),
                              if (_selectedFiles.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  height: 50,
                                  child: ElevatedButton.icon(
                                    onPressed: _isTransferring ? null : _sendNow,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFFFFD600),
                                      foregroundColor: Colors.black,
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                    ),
                                    icon: const Icon(Icons.bolt),
                                    label: const Text(
                                      'إرسال الآن بسرعة البرق',
                                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (_isTransferring) ...[
                        const SizedBox(height: 14),
                        ShurikenProgressBar(
                          fileName: _currentFileName,
                          progress: _progress,
                          speedMBps: _speedMBps,
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (_errorDetail != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0x33FF1744),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.redAccent),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.error_outline, color: Colors.redAccent, size: 20),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _statusMessage,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _errorDetail!,
                                style: const TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                              if (_showSystemButtons) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () => AppSettings.openAppSettings(type: AppSettingsType.location),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFFFFD600),
                                          foregroundColor: Colors.black,
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                        icon: const Icon(Icons.location_on, size: 18),
                                        label: const Text('تشغيل الموقع', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () => AppSettings.openAppSettings(type: AppSettingsType.wifi),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.white12,
                                          foregroundColor: const Color(0xFFFFD600),
                                          side: const BorderSide(color: Color(0xFFFFD600)),
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                        icon: const Icon(Icons.wifi, size: 18),
                                        label: const Text('فتح الواي فاي', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        )
                      else
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: Text(
                            _statusMessage,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 56,
                              child: ElevatedButton.icon(
                                onPressed: _startSending,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFFFD600),
                                  foregroundColor: Colors.black,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                ),
                                icon: const Icon(Icons.qr_code_scanner),
                                label: const Text('إرسال', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: SizedBox(
                              height: 56,
                              child: OutlinedButton.icon(
                                onPressed: _startReceiving,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFFFD600),
                                  backgroundColor: Colors.black54,
                                  side: const BorderSide(color: Color(0xFFFFD600), width: 2),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                ),
                                icon: const Icon(Icons.qr_code_2),
                                label: const Text('استقبال', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}